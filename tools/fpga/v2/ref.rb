# v2 のコアの参照 (Ruby コード)。回路がする命令の実行と罠 (設計 §1・§5・§14) を写す。firmware (mruby ソースコード) はこの上で走る。
#
# - 記憶は起動の像 (image.rb) のバイト列。値は 16 バイト (layout.rb)。VM のスタックも記憶の中 (firmware の GC が根として読む)
# - 呼び出し: 特権の primitive の表 (symbol で引く) → メソッドの cache ({クラス, シンボル}) → 外れたら回路がクラスの表を親へ歩いて探す。
#   見つからなければ引数の前に :名前 を入れて method_missing を引き直す (mruby の vm.c の OP_SEND と同じ順)
# - 回路が持たない命令は罠 `__fpga_op_<命令の名前>(a, b, c)`。firmware は `__fpga_reg` / `__fpga_setreg` で罠を起こしたフレームのレジスタを読み書きする
# - コンソールは __fpga_putc のバイト列
#
# この file は CRuby で走り、Spinel (AOT compiler) で native にもなる (ref_native.rb)。どちらでも同じ意味になる書き方だけを使う:
# - Integer は符号つき 64bit に収める (桁あふれは、計算する前に調べる)。値の 64bit は符号つきで持つ
# - 1 つの変数や Array に型を混ぜない (nil は混ぜてよい)。send と、実行の時に名前を作る定数を使わない
# - よく通る所は値を (タグ, 64bit) の 2 つの Integer で渡し、Array を作らない。ほかは [タグ, 64bit]
require_relative "ref_consts"
require_relative "ops"
require_relative "board"
require_relative "ref_gen"

module FpgaV2
  class Ref
    include Layout
    class Error < StandardError; end
    class Halt < StandardError; end

    # 型の注釈 (RBS の inline 記法。CRuby には comment、Spinel は型を決めるのに読む)

    # @rbs @m: IO::Buffer
    # @rbs @f: Ci?
    # @rbs @dcache: Array[Decoded]
    # @rbs @cache: Hash[Integer, Integer]
    # @rbs @sym_ids: Hash[String, Integer]
    # @rbs @fpga_syms: Hash[Integer, Integer]
    # @rbs @stats: Hash[Symbol, Integer]
    # @rbs @max: Integer
    # @rbs @steps: Integer
    # @rbs @ctx: Integer
    # @rbs @stbase: Integer
    # @rbs @stend: Integer
    # @rbs @ciend: Integer
    # @rbs @core: Integer
    # @rbs @prim_of: Array[Integer]
    # @rbs @main: Integer
    # @rbs @entry: Integer
    # @rbs @object: Integer
    # @rbs @heap_start: Integer
    # @rbs @ai: Integer
    # @rbs @run_insns: Integer
    # @rbs @pc_next: Integer
    # @rbs @n_insn: Integer
    # @rbs @n_prim: Integer
    # @rbs @n_call: Integer
    # @rbs @n_hit: Integer
    # @rbs @n_trap: Integer
    # @rbs @arena_max: Integer
    # @rbs @sym_missing: Integer
    # @rbs @jumped: bool
    # @rbs @opsyms: Array[Integer]
    # @rbs @n_op_trap: Array[Integer]
    # @rbs @console: String

    INT_MAX = 0x7FFF_FFFF_FFFF_FFFF
    INT_MIN = -0x8000_0000_0000_0000

    # 命令を終えた時に arena を ai へ戻す命令 (R2、ref_consts.rb が ops.tsv から作る)
    RESTORE_OPS = FpgaV2::RESTORE_OPS

    # 回路が自分で実行する命令 (ほかは罠)
    HW_OPS = %w[
      NOP MOVE LOADL LOADI8 LOADINEG LOADI__1 LOADI_0 LOADI_1 LOADI_2 LOADI_3 LOADI_4 LOADI_5 LOADI_6 LOADI_7 LOADI16 LOADI32
      LOADSYM LOADNIL LOADSELF LOADTRUE LOADFALSE JMP JMPIF JMPNOT JMPNIL SEND SEND0 SSEND SSEND0 SENDB SSENDB ENTER
      RETURN RETURN_BLK RETNIL RETSELF RETTRUE RETFALSE STOP ADD ADDI SUB SUBI MUL DIV EQ LT LE GT GE ADDILV SUBILV
      GETIDX GETIDX0 SETIDX GETIV SETIV ARRAY ARRAY2 ARYCAT ARYPUSH GETUPVAR SETUPVAR BLKPUSH CALL BLKCALL GETCONST
    ].freeze

    # フレーム = 記憶の中の mrb_callinfo (layout.rb の CI_*、計画 S2b)。Ci はその番地を読み書きする窓で、回路の ci のレジスタに当たる。
    # フレームの間変わらない欄 (proc、irep と、その iseq の番地と長さ、窓の先頭の番地 base) だけを持ち (cache)、ほかは記憶を読み書きする
    # - tclass: 定義の入れ物 (ci->u.target_class)。メソッドは Proc の target_class、EXEC はそのクラス、一番外は Object
    # - argc: 呼ばれた時の引数の数 (ci->n と延長の argc、D12。ENTER が読む。罠をはさんでも変わらない)
    # - kind / cont / dst: 罠の続き (延長の語、D11)
    class Ci
      include Layout
      attr_reader :addr, :proc, :irep, :base, :iseq, :ilen #: Integer
      attr_reader :fw #: bool

      #: (Ref, Integer) -> void
      def initialize(ref, addr)
        @r = ref
        @addr = addr
        @proc = ref.r32(addr + CI_PROC)
        @irep = ref.r32(@proc + P_BODY)
        @fw = @irep < ref.heap_start # firmware のフレーム (C の関数): irep が像の中 (ROM)
        @base = ref.r32(addr + CI_STACK)
        @iseq = ref.r32(@irep + I_ISEQ)
        @ilen = ref.r32(@irep + I_ILEN)
      end

      def pc = @r.r32(@addr + CI_PC) - @iseq

      #: (Integer) -> void
      def pc=(v)
        @r.w32(@addr + CI_PC, @iseq + v)
      end
      def mid = @r.r32(@addr + CI_MID)

      def tclass
        u = @r.r32(@addr + CI_U)
        @r.env?(u) ? @r.r32(u + H_CLASS) : u
      end
      def argc = @r.r32(@addr + CI_ARGC)

      #: (Integer) -> void
      def argc=(n)
        c = n & CALL_ARGS
        @r.w8(@addr + CI_N, (c < 15 ? c : 15) | ((n & CALL_KW).zero? ? 0 : CI_KW_BIT))
        @r.w32(@addr + CI_ARGC, c)
      end

      def kw? = (@r.r8(@addr + CI_N) & CI_KW_BIT) != 0

      # フレームの既定の可視性を置く (0 public、1 private。記憶の中は mruby の bit)。読むのは firmware (find_visibility_scope)
      #: (Integer) -> void
      def vis=(v)
        keep = @r.r8(@addr + CI_VIS) & ~(3 | CI_MODFUNC_BIT) # VISIBILITY_BREAK と GIVEN_CLASS の印は残す
        @r.w8(@addr + CI_VIS, keep | (v == 3 ? VIS_PRIVATE | CI_MODFUNC_BIT : v))
      end

      def cont = @r.r8(@addr + CI_CONT)

      def kind
        c = cont
        if @r.trap_cont?(c) then :trap
        elsif c == CONT_BOOT then :boot
        elsif c == CONT_RUN then :run
        else :call
        end
      end

      #: () -> Integer?
      def dst
        d = @r.r32(@addr + CI_CDST)
        d.zero? ? nil : d - 1
      end

      # 延長の語の fcall
      def fcall
        case @r.r32(@addr + CI_CFCALL)
        when 1 then :self
        when 2 then :op
        else :no
        end
      end
    end

    # 罠の続き (延長の語、D11)。kind: :advance 次の命令へ (restore なら arena を戻す命令、R2)、:value 結果を R[a] へ、:enter フレームを頭から
    # (a は残すレジスタの数)、:kwsend / :blksend 引数を整えた後の SEND
    Cont = Struct.new(:kind, :a, :n, :sym, :ret_pc, :dst, :fcall)
    CONT_NEXT = Cont.new(:advance, 0, 0, 0, 0, nil, :no).freeze
    CONT_NEXT_RESTORE = Cont.new(:advance, 1, 0, 0, 0, nil, :no).freeze
    #: (Integer) -> Cont
    def cont_value(a) = Cont.new(:value, a, 0, 0, 0, nil, :no)
    #: (Integer) -> Cont
    def cont_enter(keep) = Cont.new(:enter, keep, 0, 0, 0, nil, :no)

    #: (Symbol) -> Integer
    def cont_code(kind)
      case kind
      when :advance then CONT_ADVANCE
      when :value then CONT_VALUE
      when :kwsend then CONT_KWSEND
      when :blksend then CONT_BLKSEND
      else CONT_ENTER
      end
    end

    # 呼び出しの引数の数 n の中の印: CALL_KW はキーワードの Hash が引数の後ろにある (ci->kw)。窓は受け手、引数、kdict、ブロック
    CALL_KW = 0x100_0000
    CALL_ARGS = 0xFF_FFFF

    # fcall (可視性の見方、延長の語では番号): :no SEND 系 (0)、:self SSEND 系と super (1)、:op 演算の命令の送り (2、受け手が self なら private も)
    #: (Symbol) -> Integer
    def fcall_code(fcall)
      case fcall
      when :self then 1
      when :op then 2
      else 0
      end
    end

    attr_reader :console, :steps, :stbase, :heap_start, :ai
    attr_writer :board, :max

    # 板のモデル (mmio、board.rb)。番地が MMIO_BASE 以上の __fpga_ld32 / __fpga_st32 はここへ
    def board = @board ||= Board.new

    # gc_check: GC の検査 (gc_check.rb) を付ける。stress の像 (D87) はいつも付く
    def initialize(image, max_steps: 100_000_000, gc_check: false)
      @m = Ref.buffer(image)
      @max = max_steps
      @steps = 0
      @console = "".b
      @stats = Hash.new(0)
      @n_insn = @n_prim = @n_call = @n_hit = @n_trap = @arena_max = 0
      @n_op_trap = Array.new(Ops::NAMES.size, 0)
      @cache = {}
      blank = Decoded.new(-1, 0, 0, 0, Ops.decode("\0", 0)) # どの番地にも当たらない行
      @dcache = [blank]
      @dcache.push(blank) while @dcache.length < DCACHE_SIZE
      @sym_ids = {}
      @fpga_syms = {}
      @pc_next = 0
      @jumped = false
      # 回路のレジスタに当たるもの (mrb_state と mrb_context から起動の時に読む定数の番地)。context のレジスタ (@ctx と、その stbase、stend、ciend)
      # は起動の root の context から始め、__fpga_vm_exec で mrb_state.c を読み直し、抜ける時に c->prev へ戻る (vm_exec、vm_exec_leave)
      @heap_start = r32(At::HEAP_START)
      @ctx = r32(At::C)
      @stbase = r32(@ctx + CTX_STBASE)
      @stend = r32(@ctx + CTX_STEND)
      @ciend = r32(@ctx + CTX_CIEND)
      @core = r32(At::CORE_CLASSES)
      @prim_of = Array.new(r32(At::SYMCAPA), -1) # 特権の primitive の表 (ROM) をシンボルで引ける形に: 番号、無ければ -1
      load_prims(r32(At::PRIMS))
      @main = r32(At::TOP_SELF)
      @entry = r32(At::FW_ENTRY)
      @object = r32(At::OBJECT_CLASS)
      @f = nil
      @run_insns = 0 # 前の tick から走った、firmware でない命令の数 (板の timer、clock)
      @ai = 0 # 今の活性化の ai (mrb_vm_exec の C の局所変数、記憶の正本は SKIP のフレームの CI_AI、D82)
      @opsyms = Array.new(Ops::NAMES.size, 0) # 演算の命令 → 送る名前のシンボル
      OPSYM.each { |op, name| @opsyms[op] = sym_id(name) }
      @sym_missing = sym_id("method_missing")
      # stress の像 (D87) は検査も (gc_check.rb: 各 GC の後の到達、gray stack の tt、解放後の使用。計画 S6 §3.6 / §9.4)
      check_gc if gc_check || !r32(At::GC_STRESS_PROGRAMS).zero?
    end

    # GC の検査を付ける (native では ref_native.rb が、検査つきの class を別の program にする)
    unless RUBY_ENGINE == "spinel"
      def check_gc
        singleton_class.prepend(GcCheck)
        gc_check_init
      end
    end

    # 起動の像を写した記憶 (IO::Buffer は CRuby 3.3 で experimental の警告を出すので、作る間だけ黙らせる)
    def self.buffer(image)
      warn = Warning[:experimental]
      Warning[:experimental] = false
      buf = IO::Buffer.new(image.bytesize)
      buf.set_string(image.b)
      buf
    ensure
      Warning[:experimental] = warn
    end

    # 数えたもの {名前 => 数} (無い名前は 0)。よく数える物は変数で数え、ここで足す
    def stats
      h = @stats.dup
      { insn: @n_insn, prim: @n_prim, call: @n_call, mcache_hit: @n_hit, trap: @n_trap, arena_max: @arena_max }.each { |k, n| h[k] = n if n.positive? }
      @n_op_trap.each_with_index { |n, op| h[:"op_#{Ops::NAMES[op]}"] = n if n.positive? }
      h
    end

    # 使ったヒープのバイト数 (accept の記録): estalloc の pool の used (est_take_statistics と同じ数え方の、使っているブロックの合計)
    #: () -> Integer
    def heap_used
      pool = r32(At::EST_HEAP)
      pool_end = pool + r32(pool + MP_SIZE)
      b = pool + POOL_HEADER_SIZE
      used = 0
      while b < pool_end
        size = r32(b) & ~ALIGNMENT_MASK
        break if size.zero?
        used += size if r32(b).anybits?(1)
        b += size
      end
      used
    end

    # --- 記憶
    # 記憶は IO::Buffer (big endian の語を 1 回で読み書きする)。バイト列は bytes_at / put_bytes
    #: (Integer) -> Integer
    def r8(a) = @m.get_value(:U8, a)
    #: (Integer) -> Integer
    def r16(a) = @m.get_value(:U16, a)
    #: (Integer) -> Integer
    def r32(a) = @m.get_value(:U32, a)
    #: (Integer) -> Integer
    def r64(a) = @m.get_value(:S64, a)

    #: (Integer, Integer) -> void
    def w8(a, v)
      @m.set_value(:U8, a, v & 0xFF)
      nil
    end

    #: (Integer, Integer) -> void
    def w32(a, v)
      @m.set_value(:U32, a, v & 0xFFFF_FFFF)
      nil
    end

    #: (Integer, Integer) -> String
    def bytes_at(a, n) = @m.get_string(a, n)

    #: (Integer, String) -> void
    def put_bytes(a, s)
      @m.set_string(s, a)
      nil
    end

    # 値の枠 (VALUE バイト): タグの語、0 の語、64bit の値。put が枠に書く唯一の道 (gc_check.rb が見張る)
    #: (Integer, Integer, Integer) -> void
    def put(a, tag, v)
      @m.set_value(:S64, a, tag << 32)
      @m.set_value(:S64, a + 8, v)
      nil
    end

    #: (Integer, Integer) -> void
    def copyv(dst, src) = put(dst, r32(src), r64(src + 8))
    #: (Integer) -> Array[Integer]
    def rv(a) = [r32(a), r64(a + 8)]
    #: (Integer, Array[Integer]) -> void
    def wv(a, val) = put(a, val[0], val[1])

    NIL = [TAG_NIL, 0].freeze
    TRUE_ = [TAG_TRUE, 0].freeze
    FALSE_ = [TAG_FALSE, 0].freeze
    #: (Integer) -> Array[Integer]
    def int(v) = [TAG_INT, v]
    #: (Integer) -> Array[Integer]
    def obj(a) = [TAG_OBJ, a]
    #: (Integer) -> bool
    def truthy?(tag) = tag != TAG_NIL && tag != TAG_FALSE

    # --- レジスタ (今のフレームの窓)
    #: (Integer) -> Integer
    def reg_at(i) = @f.base + i * VALUE
    #: (Integer) -> Integer
    def rtag(i) = @m.get_value(:U32, @f.base + i * VALUE)
    #: (Integer) -> Integer
    def rval(i) = @m.get_value(:S64, @f.base + i * VALUE + 8)
    #: (Integer) -> Array[Integer]
    def reg(i) = rv(reg_at(i))

    # 書く番地 (スタックの上限を調べる)
    #: (Integer) -> Integer
    def wreg_at(i)
      a = @f.base + i * VALUE
      raise Error, "stack overflow" if a + VALUE > @stend

      a
    end

    #: (Integer, Integer, Integer) -> void
    def set(i, tag, v) = put(wreg_at(i), tag, v)
    #: (Integer, Array[Integer]) -> void
    def setreg(i, v) = put(wreg_at(i), v[0], v[1])
    #: (Integer) -> void
    def set_nil(i) = put(wreg_at(i), TAG_NIL, 0)
    #: (Integer, Integer) -> void
    def set_int(i, v) = put(wreg_at(i), TAG_INT, v)
    #: (Integer, bool) -> void
    def set_bool(i, v) = put(wreg_at(i), v ? TAG_TRUE : TAG_FALSE, 0)

    # MOVE: R[a] = R[b] (タグの語、0 の語、値の 64bit をそのまま)
    #: (Integer, Integer) -> void
    def move(a, b) = copyv(wreg_at(a), reg_at(b))

    # --- クラス
    #: (Integer, Integer) -> Integer
    def class_of(tag, v)
      tag == TAG_OBJ ? r32(v + H_CLASS) : r32(@core + tag * WORD)
    end

    #: (Integer, Integer) -> Integer
    def irep_sym(ir, i) = r32(r32(ir + I_SYMS) + i * WORD)
    #: (Integer, Integer) -> Integer
    def irep_rep(ir, i) = r32(r32(ir + I_REPS) + i * WORD)

    # 物 o の型 (見出しの語の tt)
    #: (Integer) -> Integer
    def tt_of(o) = r32(o + H_FLAGS) & 0xFF
    #: (Integer, Integer) -> bool
    def proc?(tag, v) = tag == TAG_OBJ && tt_of(v) == Tt::PROC
    #: (Integer, Integer) -> bool
    def array?(tag, v) = tag == TAG_OBJ && tt_of(v) == Tt::ARRAY

    # クラス c の MRB_FL_CLASS_EQ_DEFINED (起動の後に c か祖先が == を定義した。firmware の eq_defined_mark が付ける)
    #: (Integer) -> bool
    def eq_defined?(c) = r32(c + H_FLAGS).anybits?(CLASS_EQ_DEFINED)

    # 表 (メソッド表の形、layout.rb) を引く。無ければ nil
    #: (Integer, Integer) -> Integer?
    def table_get(head, sym)
      capa = r32(head + MT_CAPA)
      rows = r32(head + MT_ROWS)
      i = sym & (capa - 1)
      k = 0
      while k < capa
        s = r32(rows + i * MT_ENTRY)
        return nil if s == MT_EMPTY
        return r32(rows + i * MT_ENTRY + 4) if s == sym
        i = (i + 1) & (capa - 1)
        k += 1
      end
      nil
    end

    #: (Integer) -> void
    def load_prims(table)
      rows = r32(table + MT_ROWS)
      r32(table + MT_CAPA).times do |k|
        sym = r32(rows + k * MT_ENTRY)
        @prim_of[sym] = r32(rows + k * MT_ENTRY + 4) unless sym == MT_EMPTY
      end
    end

    #: (String) -> Integer
    def trap_proc(name)
      pr = table_get(r32(@object + C_ROM), sym_id(name))
      raise Error, "firmware has no Object##{name}" if pr.nil?

      pr
    end

    #: (String) -> Integer
    def sym_id(name)
      id = @sym_ids[name]
      return id unless id.nil?

      @sym_ids[name] = find_sym(name)
    end

    #: (String) -> Integer
    def find_sym(name)
      tab = r32(At::SYMTBL)
      capa = r32(At::SYMCAPA)
      i = Image.sym_hash(name) & (capa - 1)
      while true
        p = r32(tab + i * 8)
        raise Error, "symbol #{name} is not in the image" if p.zero?
        return i if r32(tab + i * 8 + 4) == name.bytesize && bytes_at(p, name.bytesize) == name

        i = (i + 1) & (capa - 1)
      end
    end

    #: (Integer) -> String
    def sym_name(id)
      tab = r32(At::SYMTBL)
      bytes_at(r32(tab + id * 8), r32(tab + id * 8 + 4))
    end

    # --- 実行
    def run
      start unless @f
      while true
        raise Error, "step limit #{@max}" if @steps >= @max

        step
      end
    rescue Halt
      @console
    end

    def start = push_call(@entry, obj(@main), kind: :boot, mid: sym_id("__fpga_boot"))

    # 起動だけを走らせる: firmware の __fpga_boot が像の見出しの programs を読む命令の手前で止まる。ここまでの計算はプログラムに依らない
    # (image.rb がプログラムを最後に置く)。この後 programs= でプログラムを置いて run を呼ぶと続きから走る
    def boot
      start
      base = @f.addr
      sym = sym_id("__fpga_image")
      word = At::PROGRAMS / WORD
      while true
        if @f.addr == base
          i = fetch
          return self if i.op == Op::SSEND && irep_sym(@f.irep, i.b) == sym && rtag(i.a + 1) == TAG_INT && rval(i.a + 1) == word
        end
        raise Error, "step limit #{@max}" if @steps >= @max

        step
      end
    rescue Halt
      raise Error, "halted in the boot: #{@console}"
    end

    # boot で止めた所にプログラムを置く (像を作る時に置くのと同じ番地とバイト列)
    def programs=(programs)
      at = r32(At::PROGRAMS)
      rows = Image.program_rows(at, programs)
      raise Error, "programs too large for the pool at #{@heap_start}" if at + rows.bytesize > @heap_start
      put_bytes(at, rows)
      w32(At::NPROGRAMS, programs.size)
    end

    # 命令の長さの上限 (EXT1 + LOADI32 + 2 バイトの a + 4 バイト)
    INSN_MAX = 8

    # デコードした命令: 命令の番号と名前、オペランド (無いものは 0)、次の pc、回路が実行するか、終えた時に arena を戻すか (R2)。
    # addr、base (iseq の先頭)、w0 と w1 (命令の頭から 8 バイト) は、cache が今も正しいかを調べるため
    class Decoded
      attr_reader :addr, :base, :w0, :w1, :op, :a, :b, :c, :next_pc #: Integer
      attr_reader :name #: String
      attr_reader :hw, :restore #: bool

      def initialize(addr, base, w0, w1, d)
        @addr = addr
        @base = base
        @w0 = w0
        @w1 = w1
        @name = d.name.to_s
        @op = Ops::NAMES.index(d.name).to_i
        @a = d.a.to_i
        @b = d.b.to_i
        @c = d.c.to_i
        @next_pc = d.next_pc.to_i
        @hw = HW_OPS.include?(d.name)
        @restore = RESTORE_OPS.key?(d.name)
      end
    end

    # デコードの cache の行の数 (番地の下の bit で引く)
    DCACHE_SIZE = 0x4_0000
    DCACHE_MASK = 0x3_FFFF

    # 命令の読み出しとデコード。デコードの cache (@dcache) は回路の命令 cache に当たる記憶の写し。
    # 使う前に記憶の今のバイト列と比べるので、書き込み (自己書き換え) の後は外れてデコードし直す
    #: () -> Decoded
    def fetch
      f = @f
      base = f.iseq
      addr = r32(f.addr + CI_PC)
      w0 = r32(addr)
      w1 = r32(addr + 4)
      i = @dcache[addr & DCACHE_MASK]
      return i if i.addr == addr && i.w0 == w0 && i.w1 == w1 && i.base == base && i.next_pc <= f.ilen

      decode(f.ilen, base, addr, w0, w1)
    end

    #: (Integer, Integer, Integer, Integer, Integer) -> Decoded
    def decode(len, base, addr, w0, w1)
      pc = addr - base
      i = Decoded.new(addr, base, w0, w1, Ops.decode(bytes_at(base, len < pc + INSN_MAX ? len : pc + INSN_MAX), pc))
      @dcache[addr & DCACHE_MASK] = i
      i
    end

    # 走る命令の時間 (D100): firmware でない命令 Board::INSNS_PER_TICK 個ごとに板の時刻を 1 tick 進め、tick の割り込みを今の命令の手前で受ける。
    # firmware の命令は C の関数の中に当たり、数えない (host の code fetch hook も bytecode だけを数える)。割り込みは firmware のフレームの
    # 間は待つ (C の mrb_task_disable_irq の間に当たる)。戻った後にもう一度読む今の命令は数えてあるので -1 から
    #: () -> void
    def clock
      @run_insns += 1
      return if @run_insns < Board::INSNS_PER_TICK

      @run_insns = -1
      @stats[:clock_tick] += 1
      board.tick
      @pc_next = @f.pc
      trap_call("__fpga_task_irq", NO_ARGS)
      @jumped = false
    end

    #: () -> void
    def step
      @steps += 1
      clock unless @f.fw
      i = fetch
      @pc_next = i.next_pc
      @n_insn += 1
      if i.hw
        exec(i)
        arena_restore if i.restore && !@f.fw
      else
        trap_op(i)
      end
      idx = arena_idx
      @arena_max = idx if idx > @arena_max
      raise Error, "arena_idx #{idx} < ai #{@ai}" if idx < @ai && !@f.fw # 像の外の命令の切れ目の不変条件 (S6-3)
      # @f.pc = @pc_next を開いたもの。w32 を通さない (gc_check.rb は w32 で、GC が枠に FREE を書く所を見張る。pc の下の byte と取り違えない)
      @m.set_value(:U32, @f.addr + CI_PC, @f.iseq + @pc_next) unless @jumped
      @jumped = false
    end

    #: (Integer) -> void
    def jump(target)
      @f.pc = target
      @jumped = true
    end

    #: (Decoded) -> void
    def exec(i)
      a = i.a
      b = i.b
      c = i.c
      case i.op
      when Op::NOP then nil
      when Op::MOVE then move(a, b)
      when Op::LOADL then loadl(a, b)
      when Op::LOADI8 then set_int(a, b)
      when Op::LOADINEG then set_int(a, -b)
      when Op::LOADI__1 then set_int(a, -1)
      when Op::LOADI_0, Op::LOADI_1, Op::LOADI_2, Op::LOADI_3, Op::LOADI_4, Op::LOADI_5, Op::LOADI_6, Op::LOADI_7 then set_int(a, i.op - Op::LOADI_0)
      when Op::LOADI16 then set_int(a, s16(b))
      when Op::LOADI32 then set_int(a, s32((b << 16) | c))
      when Op::LOADSYM then set(a, TAG_SYM, irep_sym(@f.irep, b))
      when Op::LOADNIL then set_nil(a)
      when Op::LOADSELF then copyv(wreg_at(a), reg_at(0))
      when Op::LOADTRUE then set_bool(a, true)
      when Op::LOADFALSE then set_bool(a, false)
      # 飛ぶ jump は切り替えの所 (vm.c の OP_JMP ほかの RETURN_IF_TASK_STOPPED)
      when Op::JMP
        jump(@pc_next + s16(a))
        task_check unless @f.fw
      when Op::JMPIF
        if truthy?(rtag(a))
          jump(@pc_next + s16(b))
          task_check unless @f.fw
        end
      when Op::JMPNOT
        unless truthy?(rtag(a))
          jump(@pc_next + s16(b))
          task_check unless @f.fw
        end
      when Op::JMPNIL
        if rtag(a) == TAG_NIL
          jump(@pc_next + s16(b))
          task_check unless @f.fw
        end
      when Op::SEND then send_op(a, irep_sym(@f.irep, b), c, false, :no)
      when Op::SENDB then send_op(a, irep_sym(@f.irep, b), c, true, :no)
      when Op::SSEND
        sym = irep_sym(@f.irep, b)
        prim = c < 15 ? @prim_of[sym].to_i : -1
        if prim >= 0 # primitive は名前だけで決まる。受け手とブロックの枠は書かない
          @n_prim += 1
          return prim_call(prim, a, c)
        end
        move(a, 0)
        send_op(a, sym, c, false, :self)
      when Op::SSENDB
        move(a, 0)
        send_op(a, irep_sym(@f.irep, b), c, true, :self)
      when Op::SEND0 then send_op(a, irep_sym(@f.irep, b), 0, false, :no)
      when Op::SSEND0
        sym = irep_sym(@f.irep, b)
        prim = @prim_of[sym].to_i
        if prim >= 0
          @n_prim += 1
          return prim_call(prim, a, 0)
        end
        move(a, 0)
        send_op(a, sym, 0, false, :self)
      when Op::ENTER then enter(a)
      when Op::RETURN then return_op(rtag(a), rval(a))
      when Op::RETURN_BLK # env のある strict でないブロックは罠 (vm.c の OP_RETURN_BLK)。ほかは RETURN と同じ
        f = r32(@f.proc + P_FLAGS)
        if (f & PROC_ENVSET) != 0 && (f & PROC_STRICT).zero? then trap_op(i)
        else return_op(rtag(a), rval(a))
        end
      when Op::RETNIL then return_op(TAG_NIL, 0)
      when Op::RETSELF then return_op(rtag(0), rval(0))
      when Op::RETTRUE then return_op(TAG_TRUE, 0)
      when Op::RETFALSE then return_op(TAG_FALSE, 0)
      when Op::STOP then stop
      when Op::ADD, Op::SUB, Op::MUL then arith(i.op, a)
      when Op::DIV then div(a)
      # ARRAY: R[a] = [R[a] .. R[a+b-1]]、ARRAY2: R[a] = [R[b] .. R[b+c-1]] (配列は回路が作る、vm.c の OP_ARRAY)
      when Op::ARRAY then b <= A_EMBED ? small_array(i, a, a, b) : trap_op(i)
      when Op::ARRAY2 then c <= A_EMBED ? small_array(i, a, b, c) : trap_op(i)
      when Op::GETCONST then getconst(i, a, irep_sym(@f.irep, b))
      when Op::GETIV then getiv(i, a, r32(r32(@f.irep + I_SYMS) + b * WORD))
      when Op::SETIV then setiv(i, a, r32(r32(@f.irep + I_SYMS) + b * WORD))
      # ARYCAT (vm.c): R[a] が nil なら splat(R[a+1])、そうでなければ R[a] にその場で足す。ARYPUSH: R[a] にその場で R[a+1..a+b] を足す。
      # 回路は Array 同士だけ。splat が to_a を送る時 (mrb_ary_splat) と R[a] が Array でない時 (mrb_ensure_array_type) は罠
      when Op::ARYCAT then arycat(i, a)
      when Op::ARYPUSH then arypush(i, a, b)
      when Op::GETIDX then getidx(i, a, a, rtag(a + 1), rval(a + 1))
      when Op::GETIDX0 then getidx(i, a, b, TAG_INT, 0)
      when Op::SETIDX then setidx(i, a)
      when Op::ADDI then addi(a, b, Op::ADD)
      when Op::SUBI then addi(a, b, Op::SUB)
      when Op::ADDILV then addilv(a, b, c, Op::ADD)
      when Op::SUBILV then addilv(a, b, c, Op::SUB)
      when Op::EQ, Op::LT, Op::LE, Op::GT, Op::GE then compare(i.op, a)
      when Op::GETUPVAR then getupvar(a, b, c)
      when Op::SETUPVAR then setupvar(a, b, c)
      when Op::BLKPUSH then blkpush(i, a, b)
      when Op::CALL then vm_call_proc(rval(0), @f.argc + (@f.kw? ? 1 : 0) + 2) # ci_bidx(ci) + 1
      when Op::BLKCALL then blkcall(i, a, b)
      else raise Error, "unhandled #{i.name}"
      end
      nil
    end

    #: (Integer) -> Integer
    def s16(v) = v >= 0x8000 ? v - 0x10000 : v
    #: (Integer) -> Integer
    def s32(v) = v >= 1 << 31 ? v - (1 << 32) : v

    # LOADL: 数でない pool (文字列) は nil (vm.c の OP_LOADL の default)、64bit に収まらない数の印は桁あふれの罠
    #: (Integer, Integer) -> void
    def loadl(a, b)
      p = r32(@f.irep + I_POOL) + b * VALUE
      tag = r32(p)
      v = r64(p + 8)
      return trap_call("__fpga_op_overflow", [int(a), NIL]) if tag == TAG_UNDEF && v.zero?

      tag == TAG_UNDEF ? set_nil(a) : set(a, tag, v)
    end

    # mrb_state.bop_redefined の bit (mruby.h の MRB_BOP_*): 演算子を再定義したら、回路の近道をやめて送る (vm.c の OP_ADD / OP_CMP / OP_EQ)。
    # firmware (像の中の Proc、C の関数の写し) の命令は再定義を見ない (C の演算子は Ruby のメソッドを呼ばない)
    #: () -> Integer
    def bop = @f.proc < @heap_start ? 0 : r32(At::BOP_REDEFINED)

    #: (Integer) -> Integer
    def bop_slot(op)
      case op
      when Op::ADD then 0
      when Op::SUB then 1
      when Op::MUL then 2
      when Op::DIV then 3
      when Op::EQ then 4
      when Op::LT then 5
      when Op::LE then 6
      when Op::GT then 7
      else 8 # GE
      end
    end

    #: (Integer) -> bool
    def bop_int?(op) = @f.proc < @heap_start || (bop & (1 << bop_slot(op))).zero?

    # 命令 → 送る名前
    OPSYM = { Op::ADD => "+", Op::SUB => "-", Op::MUL => "*", Op::DIV => "/", Op::EQ => "==", Op::LT => "<", Op::LE => "<=", Op::GT => ">", Op::GE => ">=",
              Op::GETIDX => "[]", Op::SETIDX => "[]=" }.freeze

    # 64bit の桁あふれ (計算する前に調べる)
    #: (Integer, Integer) -> bool
    def add_over?(x, y) = y >= 0 ? x > INT_MAX - y : x < INT_MIN - y
    #: (Integer, Integer) -> bool
    def sub_over?(x, y) = y >= 0 ? x < INT_MIN + y : x > INT_MAX + y

    #: (Integer, Integer) -> bool
    def mul_over?(x, y)
      return false if x < 0x8000_0000 && x >= -0x8000_0000 && y < 0x8000_0000 && y >= -0x8000_0000
      return false if x.zero? || y.zero?
      return y.positive? ? x > INT_MAX.div(y) : y < ceil_div(INT_MIN, x) if x.positive?

      y.positive? ? x < ceil_div(INT_MIN, y) : x < ceil_div(INT_MAX, y)
    end

    # n / d を上へ丸めた商 (|n| は INT_MAX か INT_MIN、d は INT_MIN / -1 にならない)
    #: (Integer, Integer) -> Integer
    def ceil_div(n, d) = n.modulo(d).zero? ? n.div(d) : n.div(d) + 1

    # 整数同士なら回路で (64bit、桁あふれは罠)。ほかはメソッドを送る (mruby の OP_ADD と同じ)
    #: (Integer, Integer) -> void
    def arith(op, a)
      return send_op(a, @opsyms[op], 1, false, :op) unless rtag(a) == TAG_INT && rtag(a + 1) == TAG_INT && bop_int?(op)

      x = rval(a)
      y = rval(a + 1)
      case op
      when Op::ADD then add_over?(x, y) ? overflow(op, a) : set_int(a, x + y)
      when Op::SUB then sub_over?(x, y) ? overflow(op, a) : set_int(a, x - y)
      else mul_over?(x, y) ? overflow(op, a) : set_int(a, x * y)
      end
    end

    # DIV: 整数同士は floor の商 (mruby の OP_DIV、int_div)。0 で割ると罠 __fpga_op_zerodiv、INT_MIN / -1 は桁あふれ
    #: (Integer) -> void
    def div(a)
      return send_op(a, @opsyms[Op::DIV], 1, false, :op) unless rtag(a) == TAG_INT && rtag(a + 1) == TAG_INT && bop_int?(Op::DIV)

      x = rval(a)
      y = rval(a + 1)
      return trap_call("__fpga_op_zerodiv", [int(a)]) if y.zero?
      return overflow(Op::DIV, a) if x == INT_MIN && y == -1

      set_int(a, x.div(y))
    end

    # ADDI / SUBI: R[a] = R[a] ± b (op は Op::ADD か Op::SUB)。整数でなければ R[a+1] = b にしてメソッドを送る
    #: (Integer, Integer, Integer) -> void
    def addi(a, imm, op)
      if rtag(a) == TAG_INT && bop_int?(op)
        x = rval(a)
        return overflow(op, a) if op == Op::ADD ? add_over?(x, imm) : sub_over?(x, imm)

        return set_int(a, op == Op::ADD ? x + imm : x - imm)
      end
      set_int(a + 1, imm)
      send_op(a, @opsyms[op], 1, false, :op)
    end

    # ADDILV / SUBILV (mruby の OP_MATHILV): R[a] = R[a] ± c (a は局所変数の枠)。整数でなければ作業の枠 R[b] から送り、結果を R[a] へ
    #: (Integer, Integer, Integer, Integer) -> void
    def addilv(a, b, imm, op)
      if rtag(a) == TAG_INT && bop_int?(op)
        x = rval(a)
        return overflow(op, a) if op == Op::ADD ? add_over?(x, imm) : sub_over?(x, imm)

        return set_int(a, op == Op::ADD ? x + imm : x - imm)
      end
      copyv(wreg_at(b), reg_at(a))
      set_int(b + 1, imm)
      set_nil(b + 2)
      dispatch(b, @opsyms[op], 1, @pc_next, dst: a, fcall: :op)
    end

    # 比較。整数同士は回路で。OP_EQ の近道 (同じ即値は真、Symbol は偽) は、Integer / Float / Symbol の == と nil / true / false の == の
    # どれも再定義されていない時だけ。heap の物は送る (mruby は同じ物で EQ_DEFINED の無いクラスなら真だが、送っても BasicObject#== が同じ答え)。
    # Float は firmware (D50)
    EQ_MASK = 0xC_2010 # bop_slot(Op::EQ) の 4、Float の 9 + 4、BOP_SYMBOL_EQ_SLOT、BOP_NIL_TRUE_FALSE_EQ (ref_native_test が layout.rb と比べる)
    #: (Integer, Integer) -> void
    def compare(op, a)
      xt = rtag(a)
      yt = rtag(a + 1)
      x = rval(a)
      y = rval(a + 1)
      return set_bool(a, int_compare(op, x, y)) if xt == TAG_INT && yt == TAG_INT && bop_int?(op)

      if op == Op::EQ && (bop & EQ_MASK).zero? && xt != TAG_FLOAT
        same = xt == yt && x == y
        if xt == TAG_OBJ # 同じ物で、クラスが == を定義していない (MRB_FL_CLASS_EQ_DEFINED が無い)
          return set_bool(a, true) if same && !eq_defined?(class_of(xt, x))
        else
          return set_bool(a, true) if same
          # Symbol と、違う即値 (nil / true / false / Integer と Symbol の組): 送っても BasicObject#== と Integer#== が偽
          return set_bool(a, false) if xt == TAG_SYM || (yt != TAG_OBJ && yt != TAG_FLOAT)
        end
      end
      send_op(a, @opsyms[op], 1, false, :op)
    end

    #: (Integer, Integer, Integer) -> bool
    def int_compare(op, x, y)
      case op
      when Op::EQ then x == y
      when Op::LT then x < y
      when Op::LE then x <= y
      when Op::GT then x > y
      else x >= y
      end
    end

    # 桁あふれ: 罠 __fpga_op_overflow(a, 演算) (firmware が RangeError を上げる)
    #: (Integer, Integer) -> void
    def overflow(op, a)
      @stats[:overflow] += 1
      trap_call("__fpga_op_overflow", [int(a), [TAG_SYM, @opsyms[op]]])
    end

    # --- 呼び出し
    # SEND 系: c = 引数の数 n | キーワードの数 << 4。n = 15 は R[a+1] の配列を引数に広げる (splat)。fcall は可視性の見方 (SSEND 系は self に送る、private も呼べる)
    #: (Integer, Integer, Integer, bool, Symbol) -> void
    def send_op(a, sym, c, blk, fcall)
      n = c & 0x0F
      nk = (c >> 4) & 0x0F
      if nk.positive? && nk < 15 # キーワードを Hash にまとめる (vm.c の hash_new_from_regs、確保があるので罠)
        return trap_call("__fpga_op_kwpack", [int(a), int(n), int(nk), blk ? TRUE_ : FALSE_],
                         resume: Cont.new(:kwsend, a, n, sym, @pc_next, nil, fcall), above: a + (n == 15 ? 1 : n) + nk * 2 + 2)
      end
      send_kw(a, sym, n, nk == 15, blk, fcall, @pc_next)
    end

    # SEND の本体 (kw ならキーワードの Hash は引数の後ろ)。n = 15 は配列を窓に広げる (mruby は ENTER が広げる、D12)
    #: (Integer, Integer, Integer, bool, bool, Symbol, Integer) -> void
    def send_kw(a, sym, n, kw, blk, fcall, ret_pc)
      kn = kw ? 1 : 0
      bidx = a + (n == 15 ? 1 : n) + kn + 1
      if blk # vm.c の ensure_block: nil でも Proc でもないブロックは to_proc で Proc に (罠)
        unless rtag(bidx) == TAG_NIL || proc?(rtag(bidx), rval(bidx))
          return trap_call("__fpga_op_ensure_block", [int(bidx)], resume: Cont.new(:blksend, a, n | (kw ? CALL_KW : 0), sym, ret_pc, nil, fcall), above: bidx + 1)
        end
      else
        set_nil(bidx)
      end
      if n == 15
        # 配列を広げる所が足りなければ、先に伸ばしてからこの SEND をやり直す (blksend の続きは、ここまでに済んだことを繰り返しても同じ)
        ary = rval(a + 1)
        return if spread_check(a, r32(ary + A_LEN), Cont.new(:blksend, a, n | (kw ? CALL_KW : 0), sym, ret_pc, nil, fcall), above: a + kn + 3)

        kd = reg(a + 2)
        b = reg(a + 2 + kn)
        n = spread(a + 1, ary)
        setreg(a + n + 1, kd) if kw
        setreg(a + n + kn + 1, b)
        @stats[:splat] += 1
      end
      dispatch(a, sym, n | (kw ? CALL_KW : 0), ret_pc, fcall: fcall)
    end

    # 配列 ary の中身を R[i] から並べ、数を返す
    #: (Integer, Integer) -> Integer
    def spread(i, ary)
      len = r32(ary + A_LEN)
      ptr = r32(ary + A_PTR)
      k = 0
      while k < len
        copyv(wreg_at(i + k), ptr + k * VALUE)
        k += 1
      end
      len
    end

    # 窓の中の引数の枠の数 (キーワードの Hash も数える)
    #: (Integer) -> Integer
    def wlen(n) = (n & CALL_ARGS) + ((n & CALL_KW).zero? ? 0 : 1)

    # メソッドの cache: {クラス, シンボル} (どちらも 32bit) → {見つかったクラス, メソッド表の値} (vm.c の mrb_cache_entry の c0 と、
    # mrb_vm_find_method の *cp)。どちらの組も 1 つの Integer (番地は 26bit に収まる)
    #: (Integer, Integer) -> Integer
    def mkey(cls, sym) = (cls << 32) | sym

    # 引いて呼ぶ。ret_pc は呼び出しの後に続ける pc (罠から戻った時も同じ所へ)。dst は結果を置く呼んだ側のレジスタ
    #: (Integer, Integer, Integer, Integer, ?dst: Integer?, ?fcall: Symbol) -> void
    def dispatch(a, sym, n, ret_pc, dst: nil, fcall: :no)
      prim = @prim_of[sym].to_i
      if prim >= 0
        @n_prim += 1
        raise Error, "primitive with dst" unless dst.nil?
        return prim_call(prim, a, n & CALL_ARGS)
      end
      cls = class_of(rtag(a), rval(a))
      e = @cache[mkey(cls, sym)]
      unless e.nil?
        @n_hit += 1
        return call_entry(e & 0xFFFF_FFFF, a, n, sym, ret_pc, dst, fcall, e >> 32)
      end
      @stats[:mcache_miss] += 1
      # firmware の helper (__fpga_、C の関数の直接の呼び出し、D14) を self に呼ぶ所は、self が Object の子でなくても (BasicObject の子)
      # Object の表から引く。C の関数は self のクラスに依らない
      from = fcall == :self && fpga_sym?(sym) && !below_object?(cls) ? @object : cls
      found = method_owner(from, sym)
      return missing(a, n, sym, ret_pc, dst) if found.zero?

      v = method_in(found, sym)
      @cache[mkey(cls, sym)] = (found << 32) | v
      call_entry(v, a, n, sym, ret_pc, dst, fcall, found)
    end

    # クラス c から親へ sym を探し、見つかったクラス (無いか undef なら 0)
    # C: src/class.c mrb_vm_find_method
    #: (Integer, Integer) -> Integer
    def method_owner(c, sym)
      until c.zero?
        v = method_in(c, sym)
        return 0 if v.zero? # undef: 親をたどらずに無い
        return c unless v == MT_REMOVED

        c = r32(c + C_SUPER)
      end
      0
    end

    # クラス c の表 (実行時の層、次に ROM の層、D05) の sym の値。0 は undef、無ければ MT_REMOVED
    # (remove_method の印も同じ値で、ROM の表は引かずに親へ進む)
    #: (Integer, Integer) -> Integer
    def method_in(c, sym)
      v = nil
      t = r32(c + C_MT)
      v = table_get(t, sym) unless t.zero?
      return v unless v.nil?

      t = r32(c + C_ROM)
      v = table_get(t, sym) unless t.zero?
      v.nil? ? MT_REMOVED : v
    end

    # クラス c の親の鎖に Object があるか
    #: (Integer) -> bool
    def below_object?(c)
      until c.zero?
        return true if c == @object

        c = r32(c + C_SUPER)
      end
      false
    end

    # メソッド表の値 (Proc の番地 | 可視性) を呼ぶ。private は fcall でなければ見つからないのと同じ (mruby の vm.c: NoMethodError)
    # found は見つかったクラス (呼ばれるフレームの ci->u.target_class、vm.c の L_SENDB_SYM)
    # vm.c の L_SENDB_SYM の可視性: SEND 系は見る、SSEND 系と super は見ない、演算の命令の送りは受け手が呼んだ側の self なら見ない。
    # private は vis_error、protected は呼んだ側の self が見つかったクラスの子でなければ vis_error (罠 __fpga_vis_error)
    #: (Integer, Integer, Integer, Integer, Integer, Integer?, Symbol, Integer?) -> void
    def call_entry(e, a, n, sym, ret_pc, dst, fcall, found)
      vis = e & VIS_MASK
      if (vis == VIS_PRIVATE || vis == VIS_PROTECTED) && fcall != :self && !(fcall == :op && rtag(a) == rtag(0) && rval(a) == rval(0))
        if vis == VIS_PRIVATE || !obj_is_kind_of?(rtag(0), rval(0), found.nil? ? class_of(rtag(a), rval(a)) : found)
          @stats[:vis_error] += 1
          @pc_next = ret_pc
          return trap_call("__fpga_vis_error", [int(a), int(n & CALL_ARGS), [TAG_SYM, sym], vis == VIS_PRIVATE ? TRUE_ : FALSE_], above: a + wlen(n) + 2)
        end
      end
      call_proc(e & ~VIS_MASK, a, n, sym, ret_pc, dst, found)
    end

    # object.c の mrb_obj_is_kind_of (c は見つかったクラス。表を共有する iclass も同じと見る)
    #: (Integer, Integer, Integer) -> bool
    def obj_is_kind_of?(tag, v, c)
      k = class_of(tag, v)
      mt = r32(c + C_MT)
      until k.zero?
        return true if k == c || (!mt.zero? && r32(k + C_MT) == mt)
        k = r32(k + C_SUPER)
      end
      false
    end

    # 罠: firmware のメソッドを、今の命令のレジスタの窓の上で呼ぶ。self は main。戻ったら resume。
    # 置き場は nregs の 1 つ後ろ、呼び出しの途中なら その窓 (受け手・引数・ブロック、above) の後ろ (__fpga_sendv の窓は nregs から始まる)。
    # 1 つ空けるのは、mruby-compiler の begin/rescue/ensure (codegen.c の OP_EXCEPT の idx) が nregs に数えない R[nregs] を使うため。
    # mruby の C の関数 (罠の写し元) は VM のスタックを使わないので、その R[nregs] を壊さない (D11)
    # at を渡すと置き場はそこ (まだ走っていないフレームの窓の中)
    NO_ARGS = [[0, 0]].drop(1).freeze # 型は [タグ, 64bit] の並び
    #: (String, Array[Array[Integer]], ?resume: Cont, ?above: Integer, ?at: Integer?) -> void
    def trap_call(name, args, resume: CONT_NEXT, above: 0, at: nil)
      @n_trap += 1
      pr = trap_proc(name)
      base = r16(@f.irep + I_NREGS) + 1
      base = above if above > base
      base = at unless at.nil?
      set(base, TAG_OBJ, @main)
      args.each_with_index { |v, k| setreg(base + 1 + k, v) }
      set_nil(base + args.size + 1)
      push_frame(pr, base, args.size, kind: :trap, mid: sym_id(name), ret_pc: @pc_next, resume: resume)
    end

    #: (Integer, Integer, Integer, Integer, Integer, Integer?, Integer?, ?via: Symbol, ?given: bool) -> void
    def call_proc(pr, a, n, mid, ret_pc, dst, found, via: :send, given: false)
      flags = r32(pr + P_FLAGS)
      if (flags & PROC_ALIAS) != 0 # vm.c の MRB_PROC_RESOLVE_ALIAS: 元の名前と、元の Proc の見つかったクラスで呼ぶ
        mid = r32(pr + P_BODY)
        found = alias_owner(pr, found.nil? ? r32(pr + P_TCLASS) : found)
        pr = r32(pr + P_UPPER)
        flags = r32(pr + P_FLAGS)
      end
      case flags & 3
      when PROC_PRIM
        raise Error, "primitive procs with dst" unless dst.nil?
        prim_call(r32(pr + P_BODY), a, n & CALL_ARGS)
        # C の関数の戻り (vm.c の OP_SEND の cfunc epilogue の RETURN_IF_TASK_STOPPED)。続きは次の命令から
        if !@f.fw && task_stopped?
          @f.pc = @pc_next
          vm_exec_leave(TAG_NIL, 0)
        end
      when PROC_IVGET, PROC_IVSET # attr_reader / attr_writer (class.c の attr の C の closure): 罠で iv を読み書きする
        @pc_next = ret_pc
        want = (flags & 3) == PROC_IVGET ? 0 : 1 # reader は MRB_PROC_NOARG、writer は mrb_get_arg1
        return trap_call("__fpga_raise_argnum", [int(wlen(n)), int(want), int(want)], above: a + wlen(n) + 2) unless wlen(n) == want
        @stats[:attr] += 1
        return if attr_fast(r32(pr + P_BODY), a, wlen(n), dst.nil? ? a : dst)

        args = [reg(a), [TAG_SYM, r32(pr + P_BODY)]]
        args << reg(a + 1) if n == 1
        trap_call(n == 1 ? "__fpga_op_ivset" : "__fpga_op_ivget", args, resume: cont_value(dst.nil? ? a : dst), above: a + n + 2)
      else
        push_frame(pr, a, n, kind: :call, mid: mid, ret_pc: ret_pc, dst: dst, tclass: found, via: via)
        blk = wlen(n) + 1
        w32(@f.addr + CI_BLK, rval(blk)) if proc?(rtag(blk), rval(blk))
        # vm.c の yield_with_attr: MRB_CI_SET_VISIBILITY_BREAK と MRB_CI_SET_GIVEN_CLASS
        w8(@f.addr + CI_VIS, r8(@f.addr + CI_VIS) | CI_VISIBILITY_BREAK_BIT | CI_GIVEN_CLASS_BIT) if given
        return if frame_check(wlen(n) + 2)

        task_check unless @f.fw # method の入口 (vm.c の OP_SEND の irep の道の RETURN_IF_TASK_STOPPED)
      end
      nil
    end

    # vm.c の ci_set_alias_owner: 別名の Proc の target_class (元のメソッドの見つかったクラス、prepend の後は origin)。
    # module (か その iclass) なら、呼ぶフレームの target_class k (別名の見つかったクラス) の祖先の中のその module の iclass
    #: (Integer, Integer) -> Integer
    def alias_owner(alias_pr, k)
      owner = r32(alias_pr + P_TCLASS)
      return k if owner.zero?
      if (r32(owner + H_FLAGS) & CLASS_IS_PREPENDED) != 0 # MRB_CLASS_ORIGIN
        owner = r32(owner + C_SUPER)
        owner = r32(owner + C_SUPER) while (r32(owner + H_FLAGS) & CLASS_IS_ORIGIN).zero?
      end
      t = tt_of(owner)
      if t == Tt::MODULE || t == Tt::ICLASS
        mod = t == Tt::MODULE ? owner : r32(owner + H_CLASS)
        c = k
        c = r32(c + C_SUPER) while !c.zero? && !(tt_of(c) == Tt::ICLASS && r32(c + H_CLASS) == mod)
        return k if c.zero? && t == Tt::MODULE

        owner = c unless c.zero?
      end
      owner
    end

    # vm.c の CI_LEVEL: context の ci の数と、fiber の context の base_level (重ねた fiber の深さ)
    #: (Integer) -> Integer
    def ci_level(ci)
      (ci - r32(@ctx + CTX_CIBASE)) / CI_SIZE + (fiber_ctx?(@ctx) ? r32(@ctx + FIBER_CTX_BASE_LEVEL) : 0)
    end

    # フレームを積む。呼んだ側は ret_pc から続ける。dst は結果を置く呼んだ側のレジスタ (nil は呼ばれた側の R0 = 呼んだ側の R[a])
    # 既定の可視性は、一番外は private、ほかは public (mruby の MRB_CI_VISIBILITY)。
    # via: :send (名前で呼んだ、C の mrb_funcall に当たる)、:yield (ブロック、mrb_yield)、:run (mrb_vm_run)。R1 の protect を決める
    #: (Integer, Integer, Integer, kind: Symbol, mid: Integer, ret_pc: Integer, ?resume: Cont, ?dst: Integer?, ?tclass: Integer?, ?via: Symbol) -> void
    def push_frame(pr, a, n, kind:, mid:, ret_pc:, resume: CONT_NEXT, dst: nil, tclass: nil, via: :send)
      ci = @f.addr + CI_SIZE
      # vm.c の cipush: ci の数が MRB_CALL_LEVEL_MAX に届いたら mrb->stack_err を上げる (罠は上げるための余りの枠を使う)
      # firmware (像の中の Proc) のフレームからの呼び出しは数えない (上げる途中の firmware が同じ罠に入らないため)
      if kind != :trap && @f.proc >= @heap_start && ci_level(ci) >= MRB_CALL_LEVEL_MAX
        @pc_next = ret_pc
        return trap_call("__fpga_op_stack_err", NO_ARGS, above: a + wlen(n) + 2)
      end
      raise Error, "call depth" if ci + CI_SIZE > @ciend
      @f.pc = ret_pc
      below_fw = @f.fw
      write_ci(ci, pr, reg_at(a), mid, kind, resume, dst, n, tclass)
      activation_at(ci, below_fw, kind == :run ? :run : via)
      @jumped = true
      @n_call += 1
      nil
    end

    # --- task と fiber の context の stack と ci を伸ばす (vm.c の stack_extend と cipush の realloc、D140)
    # 今積んだフレーム (Ruby のフレームか、名前で送った firmware の def) の窓の上に余り (STACK_RESERVE と CI_RESERVE) が無ければ、
    # フレームを頭から走らせる前に罠 __fpga_op_stack_extend を呼ぶ (C の cipush の後の stack_extend と同じ所)。keep は残すレジスタの数。
    # firmware の helper (__fpga_) と罠のフレームは余りの中で走る (C の関数は C のスタックで走る)。root の context も同じ (始めの領域だけ像の中、D81)
    #: (Integer) -> bool
    def frame_check(keep)
      return false if @f.fw && fpga_sym?(@f.mid)

      nregs = r16(@f.irep + I_NREGS)
      extend_ctx(nregs > keep ? nregs : keep, cont_enter(keep), above: keep)
    end

    # 引数の配列 (len 個) を今のフレームの窓の上に広げる前の検査。続きは呼ぶ側の resume で
    #: (Integer, Integer, Cont, above: Integer) -> bool
    def spread_check(at, len, resume, above:)
      top = r16(@f.irep + I_NREGS) + 1
      extend_ctx(at + len + 4, resume, above: top > above ? top : above)
    end

    # __fpga_sendv などの引数の配列: 足りなければ伸ばしてから、この primitive の SEND をやり直す
    #: (Array[Integer]) -> bool
    def args_check(args)
      return false unless args[0] == TAG_OBJ

      next_pc = @pc_next
      @pc_next = @f.pc
      return true if spread_check(r16(@f.irep + I_NREGS), r32(args[1] + A_LEN), CONT_NEXT, above: 0)

      @pc_next = next_pc
      false
    end

    # 今のフレームの窓に room 個の値と余りが入らなければ罠を呼び、真
    #: (Integer, Cont, above: Integer) -> bool
    def extend_ctx(room, resume, above:)
      need = (@f.base - @stbase) / VALUE + room + STACK_RESERVE
      return false if @stbase + need * VALUE <= @stend && @f.addr + (CI_RESERVE + 1) * CI_SIZE <= @ciend

      @stats[:stack_extend] += 1
      frames = (@f.addr - r32(@ctx + CTX_CIBASE)) / CI_SIZE + 1 + CI_RESERVE
      @pc_next = 0 if resume.kind == :enter
      trap_call("__fpga_op_stack_extend", [int(@ctx), int(need), int(frames)], resume: resume, at: above)
      true
    end

    # 今のフレームの R[from] から to の手前まで nil (stack_clear)
    #: (Integer, ?Integer) -> void
    def clear_regs(from, to = r16(@f.irep + I_NREGS))
      while from < to
        set_nil(from)
        from += 1
      end
      nil
    end

    # __fpga_ctx_move(stbase, stend, cibase, ciend): firmware が今の context の stack と ci を写し終えた所へ、回路の context のレジスタと
    # mrb_context の欄を移す (vm.c の stack_extend_alloc と cipush の終わりの代入)。今のフレームは同じ添字の ci で続く
    #: (Integer, Integer, Integer, Integer) -> void
    def ctx_move(stbase, stend, cibase, ciend)
      ci = cibase + (@f.addr - r32(@ctx + CTX_CIBASE))
      @stbase = stbase
      @stend = stend
      @ciend = ciend
      w32(@ctx + CTX_STBASE, stbase)
      w32(@ctx + CTX_STEND, stend)
      w32(@ctx + CTX_CIBASE, cibase)
      w32(@ctx + CTX_CIEND, ciend)
      w32(@ctx + CTX_CI, ci)
      @f = Ci.new(self, ci)
      nil
    end

    # mrb_callinfo を 1 つ書いて今のフレームにする (ctx->ci も)
    #: (Integer, Integer, Integer, Integer, Symbol, Cont, Integer?, Integer, Integer?) -> void
    def write_ci(ci, pr, stack, mid, kind, resume, dst, n, tclass)
      # 罠の続きの語 (CI_CA〜CI_CRET) は、続きのある時だけ意味を持つので消さない
      @m.clear(0, ci, CI_CA)
      @m.clear(0, ci + CI_CDST, CI_SIZE - CI_CDST)
      w8(ci + CI_CCI, kind == :call ? CINFO_NONE : CINFO_DIRECT)
      w32(ci + CI_MID, mid)
      w32(ci + CI_PROC, pr)
      w32(ci + CI_STACK, stack)
      w32(ci + CI_U, tclass.nil? ? r32(pr + P_TCLASS) : tclass)
      w32(ci + CI_CDST, dst + 1) unless dst.nil?
      case kind
      when :trap then write_cont(ci, resume)
      when :boot then w8(ci + CI_CONT, CONT_BOOT)
      when :run then w8(ci + CI_CONT, CONT_RUN)
      end
      sv = r32(@ctx + CTX_SVARS) # cipush: c->svars[ci - c->cibase] = NULL
      w32(sv + (ci - r32(@ctx + CTX_CIBASE)) / CI_SIZE * WORD, 0) unless sv.zero?
      w32(@ctx + CTX_CI, ci)
      f = Ci.new(self, ci)
      @f = f
      f.pc = 0
      f.vis = kind == :run ? VIS_PRIVATE : VIS_PUBLIC
      f.argc = n
      nil
    end

    # 罠の続きを延長の語に書く (D11)。:advance の CI_CFCALL は、罠から戻ったら arena を戻す命令の印 (R2)
    #: (Integer, Cont) -> void
    def write_cont(ci, resume)
      w8(ci + CI_CONT, cont_code(resume.kind))
      w32(ci + CI_CA, 0)
      w32(ci + CI_CN, 0)
      w32(ci + CI_CSYM, 0)
      w32(ci + CI_CRET, 0)
      return w32(ci + CI_CFCALL, resume.a) if resume.kind == :advance

      w32(ci + CI_CA, resume.a)
      w32(ci + CI_CN, resume.n)
      w32(ci + CI_CSYM, resume.sym)
      w32(ci + CI_CRET, resume.ret_pc)
      w32(ci + CI_CFCALL, fcall_code(resume.fcall))
      d = resume.dst
      w32(ci + CI_CDST, d + 1) unless d.nil?
    end

    # 最初の呼び出し (起動)
    #: (Integer, Array[Integer], kind: Symbol, mid: Integer) -> void
    def push_call(pr, recv, kind:, mid:)
      write_ci(r32(@ctx + CTX_CIBASE), pr, @stbase, mid, kind, CONT_NEXT, nil, 0, nil)
      setreg(0, recv)
      set_nil(1)
    end

    # ENTER (mruby の vm_op_enter、aspec: m1 5bit, o 5bit, r 1bit, m2 5bit, k 5bit, kd 1bit, b 1bit)。
    # 必須・省略可能・残り (配列を回路が作る)・後ろの必須・ブロックを回路で並べる。キーワード (k, kd) は罠 __fpga_op_enter_kw
    #: (Integer) -> void
    def enter(aspec)
      m1 = (aspec >> 18) & 0x1F
      o = (aspec >> 13) & 0x1F
      r = (aspec >> 12) & 1
      m2 = (aspec >> 7) & 0x1F
      kw = (aspec >> 2) & 0x1F
      kd = (aspec >> 1) & 1
      noblock = (aspec >> 23) & 1 # `&nil` (MRB_ASPEC_NOBLOCK): ブロックを渡されたら ArgumentError
      # 罠の窓は、渡された引数 (nregs より多いことがある) とキーワードの Hash とブロックの後ろから
      argc = @f.argc
      above = argc + (@f.kw? ? 1 : 0) + 2
      return trap_call("__fpga_op_enter_kw", [int(aspec), int(argc)], above: above) unless (kw | kd | noblock).zero? && !@f.kw?

      len = m1 + o + r + m2
      # 必須だけで数が合う時は、引数もブロックも、もう在るべき所にある
      enter_args(aspec, m1, o, r, m2, len, argc, above) unless argc == len && (o | r | m2).zero?
      return if @jumped # 罠

      clear_regs(len + 2, r16(@f.irep + I_NLOCALS)) # ブロックの後ろを nlocals まで nil (stack_clear)
      @f.argc = len # ci->n は引数の枠の数 (15 で飽和)
      nil
    end

    # 引数とブロックを並べ直す
    #: (Integer, Integer, Integer, Integer, Integer, Integer, Integer, Integer) -> void
    def enter_args(aspec, m1, o, r, m2, len, argc, above)
      args = (1..argc).map { |k| reg(k) }
      blk = reg(argc + 1)
      if (r32(@f.proc + P_FLAGS) & PROC_STRICT) != 0
        if argc < m1 + m2 || (r.zero? && argc > len)
          return trap_call("__fpga_op_argc", [int(argc), int(m1 + m2), int(r.zero? ? m1 + o + m2 : -1)], above: above)
        end
      elsif len > 1 && argc == 1 && array?(rtag(1), rval(1)) # strict でない Proc (ブロック) は 1 つの配列を広げる
        args = ary_values(rval(1))
        argc = args.size
      end
      # rest の配列を作る (確保) のは、要素が枠の中に入り速い道の条件に合う時だけ回路。始める前に決める (計画 S6 §5.1)
      if r == 1 && (argc > m1 + o + m2 + A_EMBED || !obj_alloc_fast?)
        return trap_call("__fpga_op_enter_kw", [int(aspec), int(@f.argc)], above: above)
      end
      regs = Array.new(len, NIL)
      if argc < len
        mlen = m2
        mlen = m1 < argc ? argc - m1 : 0 if argc < m1 + m2
        args[0, argc - mlen].each_with_index { |v, k| regs[k] = v } # m1 と o の前から
        args[argc - mlen, mlen].each_with_index { |v, k| regs[len - m2 + k] = v } # 後ろの必須
        regs[m1 + o] = new_array_fast([]) if r == 1
        @pc_next += (argc - m1 - m2) * 3 if o.positive? && argc > m1 + m2 # 渡された省略可能の数だけ初期値の JMP の表を飛ばす
      else
        rnum = r == 1 ? argc - m1 - o - m2 : 0 # 残りが無ければ余りの引数は捨てる (strict でないブロック)
        args[0, m1 + o].each_with_index { |v, k| regs[k] = v }
        regs[m1 + o] = new_array_fast(args[m1 + o, rnum]) if r == 1
        args[m1 + o + rnum, m2].each_with_index { |v, k| regs[m1 + o + r + k] = v } if m2.positive? && argc - m2 > m1
        @pc_next += o * 3
      end
      regs.each_with_index { |v, k| setreg(k + 1, v) }
      setreg(len + 1, blk)
    end

    # --- arena (計画 S6 §3.4 の R1〜R5)
    #: () -> Integer
    def arena_idx = r32(At::GC_ARENA_IDX)
    # vm.c の mrb_gc_arena_restore(mrb, ai)
    #: (?Integer) -> void
    def arena_restore(ai = @ai) = w32(At::GC_ARENA_IDX, ai)

    # 活性化の ai: ci から下で一番近い CINFO_SKIP のフレームの CI_AI。無ければ context の cibase の CI_AI
    # (task の context は __fpga_vm_exec の時の ai、root の起動のフレームは 0)
    #: (Integer) -> Integer
    def activation_ai(ci)
      base = r32(@ctx + CTX_CIBASE)
      while ci >= base
        return (r32(ci + CI_AI) & ~CI_AI_PROTECT) - 1 if r8(ci + CI_CCI) == CINFO_SKIP

        ci -= CI_SIZE
      end
      saved = r32(base + CI_AI)
      saved.zero? ? 0 : (saved & ~CI_AI_PROTECT) - 1
    end

    # gc.c の mrb_gc_protect: 即値と RED の物は積まない。arena はいつも 1 つ空いている (D91) ので確保は要らない
    #: (Integer, Integer) -> void
    def arena_protect(tag, v)
      return unless tag == TAG_OBJ
      return if gc_color(v) == GC_RED

      idx = arena_idx
      raise Error, "arena has no room for the protect" if idx >= r32(At::GC_ARENA_CAPA)

      w32(r32(At::GC_ARENA) + idx * WORD, v)
      w32(At::GC_ARENA_IDX, idx + 1)
    end

    # firmware の helper の名前 (__fpga_ で始まる。C の関数の直接の呼び出し、D14)
    #: (Integer) -> bool
    def fpga_sym?(sym)
      known = @fpga_syms[sym]
      return known == 1 unless known.nil?

      yes = sym_name(sym).start_with?("__fpga_")
      @fpga_syms[sym] = yes ? 1 : 0
      yes
    end

    # R1 / R1': ci (今積んだフレーム) の proc を置いた所で、下のフレームが firmware なら C から VM を点けた (SKIP) か、C から名前で
    # C の関数を呼んだ (DIRECT)。protect は戻りで値を arena に積むか (mrb_funcall は積む、yield は積まない)
    #: (Integer, bool, Symbol) -> void
    def activation_at(ci, below_fw, via)
      return unless below_fw

      if r32(r32(ci + CI_PROC) + P_BODY) < @heap_start
        return unless via == :send && !fpga_sym?(r32(ci + CI_MID)) # R1': firmware の def を名前で (mrb_funcall の cfunc の道)

        return if r8(ci + CI_CONT) != CONT_NONE # 罠のフレームは D11 のまま

        w8(ci + CI_CCI, CINFO_DIRECT)
        save_ai(ci, CI_AI_PROTECT)
        return
      end
      return if r8(ci + CI_CCI) == CINFO_SKIP # BLKCALL は write_ci と vm_call_proc の両方で当たる。2 回目は何もしない

      w8(ci + CI_CCI, CINFO_SKIP)
      # protect は mrb_funcall だけ (yield_with_attr も mrb_vm_run の cipush も積まない)。R1' が先に置いたら上書きしない
      save_ai(ci, via == :send ? CI_AI_PROTECT : 0) if r32(ci + CI_AI).zero?
      @ai = (r32(ci + CI_AI) & ~CI_AI_PROTECT) - 1
      nil
    end

    # CI_AI に ai + 1 と protect の bit を置く。保存した ai はどれも arena_capa より小さい (D91、S6-3 の不変条件)
    #: (Integer, Integer) -> void
    def save_ai(ci, protect)
      ai = arena_idx
      raise Error, "saved ai #{ai} is not below arena_capa (D91)" unless ai < r32(At::GC_ARENA_CAPA)

      w32(ci + CI_AI, (ai + 1) | protect)
    end

    # --- write barrier の回路 (gc.c の mrb_write_barrier / mrb_field_write_barrier の写し。回路が物へ書く命令: SETUPVAR と、容量の中の
    # ARYPUSH / ARYCAT。計画 S6 §5.1。firmware の写しは gc.rb の __fpga_write_barrier / __fpga_field_write_barrier)
    #: (Integer) -> Integer
    def gc_color(o) = (r32(o + H_FLAGS) >> H_COLOR_SHIFT) & GC_COLOR_MASK

    #: (Integer, Integer) -> void
    def gc_paint(o, color)
      w32(o + H_FLAGS, (r32(o + H_FLAGS) & ~(GC_COLOR_MASK << H_COLOR_SHIFT)) | (color << H_COLOR_SHIFT))
    end

    # gray stack に積む (add_gray_list の後ろ半分。溢れたら gray_overflow)
    #: (Integer) -> void
    def gray_push(o)
      top = r32(At::GC_GRAY_STACK_TOP)
      return w32(At::GC_GRAY_OVERFLOW, 1) if top >= MRB_GRAY_STACK_SIZE

      w32(At::GC_GRAY_STACK + top * WORD, o)
      w32(At::GC_GRAY_STACK_TOP, top + 1)
    end

    # C: src/gc.c mrb_write_barrier
    #: (Integer) -> void
    def write_barrier(o)
      return unless gc_color(o) == GC_BLACK

      gc_paint(o, GC_GRAY)
      gray_push(o)
    end

    # C: src/gc.c mrb_field_write_barrier (include/mruby.h mrb_field_write_barrier_value)
    #: (Integer, Integer, Integer) -> void
    def field_write_barrier_value(o, tag, v)
      return unless tag == TAG_OBJ && gc_color(o) == GC_BLACK

      c = gc_color(v)
      return unless c.anybits?(GC_WHITES) && c != GC_RED

      if r32(At::GC_STATE) == MRB_GC_STATE_MARK || !r32(At::GC_GENERATIONAL).zero?
        gc_paint(v, GC_GRAY) # add_gray_list
        gray_push(v)
      else
        gc_paint(o, r32(At::GC_CURRENT_WHITE_PART))
      end
    end

    # --- 確保の速い道 (gc.c の mrb_obj_alloc_core の freelist から外す所、計画 S6 §5.1)。記憶の中の mrb_gc を読み書きする
    #: () -> Integer
    def gc_debt = r64(At::GC_DEBT) # gc_debt と gc_debt_lo の 2 語

    # 枠を 1 つ、罠に落ちずに作れるか (負債が正にならない、free_heaps が空でない、arena に積んでも 1 つ空く D91)
    #: () -> bool
    def obj_alloc_fast?
      stress = r32(At::GC_STRESS)
      (stress.zero? || r32(At::GC_STRESS_COUNT) + 1 < stress) && gc_debt + 1 <= 0 && !r32(At::GC_FREE_HEAPS).zero? && r32(At::GC_ARENA_IDX) + 2 <= r32(At::GC_ARENA_CAPA)
    end

    # 枠を 1 つ (obj_alloc_fast? を確かめてから)。回路は負債を数え、freelist から外し、live を数え、arena に積み、0 で埋めて見出しを書く
    #: (Integer, Integer) -> Integer
    def obj_alloc(tt, cls)
      w32(At::GC_STRESS_COUNT, r32(At::GC_STRESS_COUNT) + 1) unless r32(At::GC_STRESS).zero?
      d = gc_debt + 1
      w32(At::GC_DEBT, d >> 32)
      w32(At::GC_DEBT_LO, d)
      page = r32(At::GC_FREE_HEAPS)
      p = r32(page + HP_FREELIST)
      w32(page + HP_FREELIST, r32(p + FREE_NEXT))
      w32(At::GC_FREE_HEAPS, r32(page + HP_FREE_NEXT)) if r32(page + HP_FREELIST).zero?
      w32(At::GC_LIVE, r32(At::GC_LIVE) + 1)
      idx = r32(At::GC_ARENA_IDX)
      w32(r32(At::GC_ARENA) + idx * WORD, p)
      w32(At::GC_ARENA_IDX, idx + 1)
      @m.clear(0, p, SLOT)
      w32(p + H_CLASS, cls)
      w32(p + H_FLAGS, tt | (r32(At::GC_CURRENT_WHITE_PART) << H_COLOR_SHIFT))
      @stats[:obj_alloc_fast] += 1
      p
    end

    # GC の collecting の間は物を作らない (C は作れるが、firmware に RData の dfree が無いので作る道が無い。ref だけの検査、乖離表 D137)
    #: () -> void
    def no_alloc_while_collecting!
      raise Error, "object allocation while the GC is collecting (plan S6 section 3.5: firmware has no RData dfree)" unless r32(At::GC_COLLECTING).zero?
    end

    # 要素が A_EMBED 個までの配列 (ary_new_capa: 中身は枠の中、空なら番地 0 と容量 0)。速い道の条件を確かめてから
    #: (Array[Array[Integer]]) -> Array[Integer]
    def new_array_fast(vals)
      no_alloc_while_collecting!
      @stats[:array_alloc] += 1
      o = obj_alloc(Tt::ARRAY, r32(@core + CORE_ARRAY * WORD))
      n = vals.size
      if n.positive?
        w32(o + A_LEN, n)
        w32(o + A_CAPA, A_EMBED)
        w32(o + A_PTR, o + A_EMBED_AT)
        vals.each_with_index { |v, k| wv(o + A_EMBED_AT + k * VALUE, v) }
      end
      obj(o)
    end

    # ARRAY / ARRAY2 の要素が A_EMBED 個まで: 速い道に乗れば回路、乗らなければ命令ごと罠
    #: (Decoded, Integer, Integer, Integer) -> void
    def small_array(i, a, from, n)
      return trap_op(i) unless obj_alloc_fast?

      setreg(a, new_array_fast((0...n).map { |k| reg(from + k) }))
    end

    # --- インスタンス変数 (variable.c の mrb_iv_get / mrb_iv_set)。枠に iv の表を持つ型 (obj_iv_p) の、表にある名前は回路で引く
    # iv の表の行 (無ければ 0)
    # C: src/variable.c iv_get (D06)
    #: (Integer, Integer) -> Integer
    def iv_row(o, sym)
      t = r32(o + IV)
      return 0 if t.zero?

      capa = r32(t + MT_CAPA)
      rows = r32(t + MT_ROWS)
      k = sym & (capa - 1)
      n = 0
      while n < capa
        e = r32(rows + k * IV_ENTRY)
        return rows + k * IV_ENTRY if e == sym
        return 0 if e == MT_EMPTY

        k = (k + 1) & (capa - 1)
        n += 1
      end
      0
    end

    # C: src/variable.c obj_iv_p
    #: (Integer, Integer) -> bool
    def iv_obj?(tag, v) = tag == TAG_OBJ && tt_of(v).between?(Tt::OBJECT, Tt::EXCEPTION)

    # 値を置いてよい、表にある行 (frozen、新しい名前、枠に表の無い型は 0 で、罠が扱う)
    #: (Integer, Integer, Integer) -> Integer
    def iv_slot(tag, v, sym)
      return 0 if !iv_obj?(tag, v) || (r32(v + H_FLAGS) & H_FROZEN) != 0

      iv_row(v, sym)
    end

    # C: src/vm.c OP_GETIV
    #: (Decoded, Integer, Integer) -> void
    def getiv(i, a, sym)
      return trap_op(i) unless iv_obj?(rtag(0), rval(0))

      row = iv_row(rval(0), sym)
      row.zero? ? set_nil(a) : copyv(wreg_at(a), row + IV_VAL)
    end

    # GETCONST: 定数の cache (像の見出しの const_cache) に当たれば回路が、外れたら罠 (firmware が探して入れる)
    # C: src/vm.c OP_GETCONST
    #: (Decoded, Integer, Integer) -> void
    def getconst(i, a, sym)
      e = At::CONST_CACHE + (((@f.irep >> 3) + sym) & (CONST_CACHE_SIZE - 1)) * CONST_CACHE_ROW
      return trap_op(i) unless r32(e) == @f.irep && r32(e + 4) == sym

      copyv(wreg_at(a), e + 8)
    end

    # C: src/vm.c OP_SETIV
    #: (Decoded, Integer, Integer) -> void
    def setiv(i, a, sym)
      row = iv_slot(rtag(0), rval(0), sym)
      return trap_op(i) if row.zero?

      copyv(row + IV_VAL, reg_at(a))
      field_write_barrier_value(rval(0), rtag(a), rval(a))
    end

    # attr_reader / attr_writer を回路で。扱えない時は false
    # C: src/class.c mrb_attr_reader (D15)
    #: (Integer, Integer, Integer, Integer) -> bool
    def attr_fast(sym, a, n, dst)
      if n.zero?
        return false unless iv_obj?(rtag(a), rval(a))

        row = iv_row(rval(a), sym)
        row.zero? ? set_nil(dst) : copyv(wreg_at(dst), row + IV_VAL)
      else
        o = rval(a)
        row = iv_slot(rtag(a), o, sym)
        return false if row.zero?

        copyv(row + IV_VAL, reg_at(a + 1))
        field_write_barrier_value(o, rtag(a + 1), rval(a + 1))
        copyv(wreg_at(dst), reg_at(a + 1))
      end
      if !@f.fw && task_stopped? # C の関数の戻り
        @f.pc = @pc_next
        vm_exec_leave(TAG_NIL, 0)
      end
      true
    end

    # irep に catch handler があるか (vm.c の irep->clen > 0)
    #: () -> bool
    def catch? = r32(@f.irep + I_CLEN).positive?

    # RETURN 系 (vm.c の L_RETURN): catch があれば ensure を見るので罠 __fpga_op_return(v)、無ければ回路で戻る
    #: (Integer, Integer) -> void
    def return_op(tag, v)
      return trap_call("__fpga_op_return", [[tag, v]]) if catch? || env_to_close?(@f.addr)

      ret(tag, v)
    end

    # vm.c の cipop: env を unshare し、渡したブロック (ci->blk) が strict でなく、その env が 1 つ下の ci の env なら ORPHAN にする
    #: (Integer) -> void
    def cipop(ci)
      raise Error, "cipop needs an allocation (the firmware closes the env first)" if env_to_close?(ci)

      env_unshare(r32(ci + CI_U))
      b = r32(ci + CI_BLK)
      return if b.zero?

      bf = r32(b + P_FLAGS)
      below = r32(ci - CI_SIZE + CI_U)
      if (bf & PROC_STRICT).zero? && (bf & PROC_ENVSET) != 0 && env?(below) && r32(b + P_ENV) == below
        w32(b + P_FLAGS, bf | PROC_ORPHAN)
      end
    end

    # ci の env がスタックを指していて、閉じると確保が要るか (vm.c の cipop の mrb_env_detach)。中身があるか、svar の入れ物を
    # 持っていくか (ci の svar、持たない scopeless のフレームは svar_owner_adopt が入れ物を作る)
    #: (Integer) -> bool
    def env_to_close?(ci)
      u = r32(ci + CI_U)
      return false unless env?(u) && !r32(u + E_CXT).zero?
      return true if env_len(u).positive?

      sv = r32(@ctx + CTX_SVARS)
      return true if !sv.zero? && !r32(sv + (ci - r32(@ctx + CTX_CIBASE)) / CI_SIZE * WORD).zero?

      scopeless?(ci)
    end

    # vm.c の svar_scopeless_frame_p: scope も env も持たない irep の Proc (firmware の Proc は C の関数)
    #: (Integer) -> bool
    def scopeless?(ci)
      pr = r32(ci + CI_PROC)
      return false if pr.zero? || pr < @heap_start || (r32(pr + P_FLAGS) & 3) != PROC_IREP

      (r32(pr + P_FLAGS) & (PROC_SCOPE | PROC_ENVSET)).zero?
    end

    #: (Integer, Integer) -> void
    def ret(tag, v)
      done = @f
      cipop(done.addr)
      return ret_base(tag, v) if done.addr == r32(@ctx + CTX_CIBASE)
      saved = r32(done.addr + CI_AI)
      skip = r8(done.addr + CI_CCI) == CINFO_SKIP
      w32(@ctx + CTX_CI, done.addr - CI_SIZE)
      @f = Ci.new(self, done.addr - CI_SIZE)
      @jumped = true
      if done.kind == :trap
        resume_trap(done, tag, v)
      else
        dst = done.dst
        if dst.nil? then put(done.base, tag, v) # 呼んだ側の R[a] は呼ばれた側の R0 (同じ場所)
        else set(dst, tag, v)
        end
      end
      # ここから下の done.kind と done.cont は、続きが積んだフレーム (同じ番地) があればその欄を読む
      if !saved.zero? # R4: 活性化 (SKIP) か、名前で呼んだ C の関数 (DIRECT) の終わり。mrb_funcall_with_block の restore と protect
        arena_restore((saved & ~CI_AI_PROTECT) - 1)
        arena_protect(tag, v) if saved.anybits?(CI_AI_PROTECT)
        @ai = activation_ai(@f.addr) if skip
      elsif !@f.fw && done.kind != :trap # R3 (C の関数の後、shrink は D94) と、Ruby から Ruby への戻り (L_RETURN の restore)
        arena_restore
      end
      # C の関数の戻り (vm.c の OP_SEND の cfunc epilogue の RETURN_IF_TASK_STOPPED): firmware の def と attr の罠から Ruby のフレームへ
      task_check if done.fw && !@f.fw && (done.kind == :call || done.cont == CONT_VALUE)
      nil
    end

    # context の cibase のフレームが戻った。root は起動の終わり。task は vm.c の L_RETURN の ci == cibase (toplevel の戻り):
    # TASK_STOP、arena を mrb_vm_exec の ai に戻し、__fpga_vm_exec を呼んだ firmware のフレームへ値を返す
    #: (Integer, Integer) -> void
    def ret_base(tag, v)
      raise Halt if @ctx == r32(At::ROOT_C)
      if fiber_ctx?(@ctx) # vm.c の L_RETURN の fiber_terminate (task の context は下)
        arena_restore(activation_ai(@f.addr))
        return fiber_end(tag, v)
      end

      w32(@ctx + CTX_STATUS, TASK_STOPPED)
      arena_restore(activation_ai(@f.addr))
      vm_exec_leave(tag, v)
    end

    # 罠から戻った: 続き (延長の語) のとおり続ける (呼んだ側の pc は push_frame で ret_pc にしてある)
    #: (Ci, Integer, Integer) -> void
    def resume_trap(done, tag, v)
      ci = done.addr
      a = r32(ci + CI_CA)
      n = r32(ci + CI_CN)
      sym = r32(ci + CI_CSYM)
      ret_pc = r32(ci + CI_CRET)
      fcall = done.fcall
      dst = done.dst
      case done.cont
      when CONT_ADVANCE # R2: 罠で終えた命令の restore
        arena_restore if r32(ci + CI_CFCALL) == 1 && !@f.fw
      when CONT_ENTER # 積んだフレームのために伸ばした後: 引数の後ろを nil にして (罠のフレームが使った所)、フレームを頭から
        clear_regs(a)
        task_check unless @f.fw
      when CONT_VALUE then set(a, tag, v) # 罠の結果を R[a] へ (attr)
      when CONT_BLKSEND # ブロックを Proc にした後の SEND
        @pc_next = ret_pc
        send_kw(a, sym, n & CALL_ARGS, (n & CALL_KW) != 0, true, fcall, ret_pc)
      when CONT_KWSEND # キーワードを Hash にまとめた後の SEND (ブロックは firmware が kdict の後ろに置いた)
        @pc_next = ret_pc
        send_kw(a, sym, n, true, true, fcall, ret_pc)
      end
      nil
    end

    # 見つからない: method_missing(:名前, 引数...)。引数とブロックの枠を1つずらして前に :名前 (mruby の vm.c と同じ)
    #: (Integer, Integer, Integer, Integer, Integer?) -> void
    def missing(a, n, sym, ret_pc, dst)
      raise Error, "method_missing is not found either (#{sym_name(sym)})" if sym == @sym_missing

      k = wlen(n) + 1
      while k >= 1
        copyv(wreg_at(a + k + 1), reg_at(a + k))
        k -= 1
      end
      set(a + 1, TAG_SYM, sym)
      @stats[:method_missing] += 1
      dispatch(a, @sym_missing, n + 1, ret_pc, dst: dst, fcall: :self)
    end

    # OP_STOP: __fpga_run のフレームは nil を返す。task の cibase は mrb->exc か regs[irep->nlocals] を返して task を終える (TASK_STOP、ret_base)
    #: () -> void
    def stop
      task = @f.addr == r32(@ctx + CTX_CIBASE) && @ctx != r32(At::ROOT_C)
      raise Halt unless @f.kind == :run || task

      tag = TAG_NIL
      v = 0
      if task
        exc = r32(At::EXC)
        nl = r16(@f.irep + I_NLOCALS)
        tag = exc.zero? ? rtag(nl) : TAG_OBJ
        v = exc.zero? ? rval(nl) : exc
      end
      return trap_call("__fpga_op_stop", [[tag, v]]) if catch? || env_to_close?(@f.addr)

      ret(tag, v)
    end

    # --- task の context の切り替え (vm.c の mrb_vm_exec と RETURN_IF_TASK_STOPPED、計画 S7-6)
    # 回路の context のレジスタに context c を読む
    #: (Integer) -> void
    def load_ctx(c)
      @ctx = c
      @stbase = r32(c + CTX_STBASE)
      @stend = r32(c + CTX_STEND)
      @ciend = r32(c + CTX_CIEND)
      nil
    end

    # __fpga_vm_exec(proc, pc): mrb_vm_exec。firmware (execute_task) が mrb->c に置いた context を回路の context のレジスタに読み、
    # その ci を proc と pc から走らせる。ai はその時の arena_idx で、cibase の CI_AI に置く (D82)。呼んだ firmware のフレームは
    # SEND の所で待ち (pc を進めない)、vm_exec_leave が結果を SEND の R[a] に置いて次へ進める (C の関数の呼び出しの戻りと同じ)
    #: (Integer, Integer) -> void
    def vm_exec(pr, pc)
      c = r32(At::C)
      raise Error, "__fpga_vm_exec on the context it already runs" if c == @ctx

      load_ctx(c)
      w32(At::EXC, 0) # mrb->exc = NULL
      ci = r32(c + CTX_CI)
      w32(ci + CI_PROC, pr)
      w32(ci + CI_PC, pc)
      @f = Ci.new(self, ci)
      @ai = arena_idx
      w32(r32(c + CTX_CIBASE) + CI_AI, @ai + 1)
      @jumped = true
      @stats[:vm_exec] += 1
      # Task#raise を受けた task は止まった所から上げる (mrb->task.raise を mrb->exc にして L_RAISE)。上げるのは firmware の mrb_exc_raise の罠
      raise_exc = r32(At::TASK_RAISE)
      unless raise_exc.zero?
        w32(At::TASK_RAISE, 0)
        @pc_next = @f.pc
        return trap_call("__fpga_exc_raise", [obj(raise_exc)])
      end
      task_check unless @f.fw # INIT_DISPATCH の RETURN_IF_TASK_STOPPED
    end

    # mrb_vm_exec から C の呼んだ側へ戻る: 回路の context を task の c->prev (execute_task が置いた scheduler の context) に戻し、
    # __fpga_vm_exec の SEND の R[a] に v を置いて次の命令へ。mrb->c は呼んだ firmware が戻す。slice が task から resume した
    # fiber の中で終わる時は、今の context は fiber なので、resumer (無ければ fiber の根、D183) を辿って task の context へ
    #: (Integer, Integer) -> void
    def vm_exec_leave(tag, v)
      c = @ctx
      while fiber_ctx?(c)
        prev = r32(c + CTX_PREV)
        c = prev.zero? ? r32(c + FIBER_CTX_ROOT) : prev
      end
      prev = r32(c + CTX_PREV)
      raise Error, "leaving mrb_vm_exec of a context with no prev" if prev.zero?

      continue_ctx(prev, tag, v)
    end

    # context c の一番上の ci (SEND で待っている firmware のフレーム) の R[a] に v を置いて、次の命令から続ける
    #: (Integer, Integer, Integer) -> void
    def continue_ctx(c, tag, v)
      load_ctx(c)
      @f = Ci.new(self, r32(c + CTX_CI))
      i = fetch
      set(i.a, tag, v)
      @f.pc = i.next_pc
      @jumped = true
      @ai = activation_ai(@f.addr)
      nil
    end

    # Fiber の切り替え (計画の 18.): firmware の resume / transfer / yield が fiber_switch_context で mrb->c を置いてから呼ぶ。
    # C は C の関数が mrb->c を差し替えて戻り、OP_SEND の C の関数の後 (!ci->u.keep_context) が新しい context の一番上の ci から値で戻る。
    # ここはその一番上の ci (前に切り替えた firmware のフレーム、__fpga_ctx_switch の SEND で待つ) の R[a] に v を置いて続ける。
    # 呼んだ firmware のフレームは元の context の一番上で SEND のまま待つ。mode 0: 続ける、1: 作ったばかりの fiber の ci を頭から走らせる、
    # 2: 一番上の ci の所で v (例外) を上げる (cibase を越えた例外を prev で上げ直す、vm.c の L_RAISE の fiber の道)
    #: (Integer, Integer, Integer) -> void
    def ctx_switch(tag, v, mode)
      c = r32(At::C)
      raise Error, "__fpga_ctx_switch to the context it already runs" if c == @ctx

      @stats[:ctx_switch] += 1
      return continue_ctx(c, tag, v) if mode.zero?

      load_ctx(c)
      @f = Ci.new(self, r32(c + CTX_CI))
      @jumped = true
      if mode == 1
        @ai = arena_idx
        w32(r32(c + CTX_CIBASE) + CI_AI, @ai + 1)
        return
      end
      @ai = activation_ai(@f.addr)
      @pc_next = @f.pc
      trap_call("__fpga_exc_raise", [[tag, v]])
    end

    # fiber の context (RFiber を持ち、Fiber.current が借りた物でない)。task の context は持たないか借りた物
    #: (Integer) -> bool
    def fiber_ctx?(c)
      fib = r32(c + CTX_FIB)
      !fib.zero? && (r32(fib + H_FLAGS) & FIBER_BORROWED).zero?
    end

    # vm.c の fiber_terminate (stack と ci の解放は GC が Fiber の物を返す時、D182) と、その後の L_RETURN: prev の context の一番上の
    # ci (resume の firmware のフレーム) へ値を返す
    #: (Integer, Integer) -> void
    def fiber_end(tag, v)
      c = @ctx
      w32(c + CTX_STATUS, FIBER_TERMINATED)
      prev = r32(c + CTX_PREV)
      if prev.zero?
        prev = r32(c + FIBER_CTX_ROOT) # mrb->root_c の代わりに fiber の根 (D183)
      else
        w32(c + CTX_PREV, 0)
      end
      w32(At::C, prev)
      w32(prev + CTX_STATUS, FIBER_RUNNING)
      continue_ctx(prev, tag, v)
    end

    # RETURN_IF_TASK_STOPPED の条件: task の context で、(switching かつ例外が飛んでおらず ObjectSpace を回しておらず C の関数の中でない)
    # か、context が STOPPED
    #: () -> bool
    def task_stopped?
      return false if @ctx == r32(At::ROOT_C)
      return true if r32(@ctx + CTX_STATUS) == TASK_STOPPED

      !r32(At::TASK_SWITCHING).zero? && r32(At::EXC).zero? && r32(At::GC_ITERATING).zero? && !across_c_boundary?
    end

    # 切り替えの所 (ci->pc が次に走る命令を指す所): 条件が立てば __fpga_vm_exec を呼んだ firmware のフレームへ nil で戻る
    #: () -> void
    def task_check
      return unless task_stopped?
      return stopped_inner_return if across_c_boundary?

      @stats[:task_switch] += 1
      vm_exec_leave(TAG_NIL, 0)
    end

    # STOPPED の task が C の関数の中 (入れ子の mrb_vm_exec) にいる: 内側の mrb_vm_exec が nil で C の関数へ戻る。
    # 一番近い C の関数の写し (firmware のフレーム) か cci > 0 のフレームの活性化の頭のフレームから nil を返し、その上のフレームは捨てる。
    # C は ci を戻さずに返る (task は終わるので使わない)。C の関数は続き、Ruby のフレームへ戻る所で外側の mrb_vm_exec が戻る (D141)
    #: () -> void
    def stopped_inner_return
      base = r32(@ctx + CTX_CIBASE)
      ci = @f.addr
      head = 0
      inline = false
      while ci > base
        k = 0
        unless trap_cont?(r8(ci + CI_CONT))
          k = inline_caller(ci, base)
          if fw_ci?(ci) && !inline
            head = ci + CI_SIZE
            break
          end
          if r8(ci + CI_CCI) > 0 && !trap_cont?(r8(ci - CI_SIZE + CI_CONT)) && k.zero?
            head = ci
            break
          end
        end
        inline = k.positive?
        ci = inline ? k : ci - CI_SIZE
      end
      raise Error, "no C function activation to return from" unless head.positive? && head <= @f.addr

      @stats[:task_switch] += 1
      return trap_call("__fpga_unwind_close", [int(head), NIL, TRUE_]) if envs_to_close?(head, true)

      unwind_ret(head, TAG_NIL, 0)
    end

    # 命令の罠のフレームの続きの種類 (D11)。vm.c の中の道なので、C の関数の境に数えない (D105)
    #: (Integer) -> bool
    def trap_cont?(cont) = (cont >= CONT_ADVANCE && cont <= CONT_VALUE) || (cont >= CONT_KWSEND && cont <= CONT_ENTER)

    # ci が firmware のフレーム (C の関数の写し) か
    #: (Integer) -> bool
    def fw_ci?(ci) = r32(r32(ci + CI_PROC) + P_BODY) < @heap_start

    # C では自分の ci を block やメソッドに置き換える def (D184)。call と bind_call は Method と UnboundMethod のほかに firmware の def が無い
    INLINE_DEFS = %w[send __send__ public_send instance_eval instance_exec class_eval module_eval class_exec module_exec call bind_call].freeze

    # fiber.rb の __fpga_vm_inline_caller と同じ: ci を呼んだ firmware の def (間の __fpga_ の helper は飛ばす) が INLINE_DEFS なら、
    # そのフレーム。無ければ 0
    #: (Integer, Integer) -> Integer
    def inline_caller(ci, base)
      k = ci - CI_SIZE
      k -= CI_SIZE while k > base && sym_name(r32(k + CI_MID)).start_with?("__fpga_")
      k >= base && fw_ci?(k) && INLINE_DEFS.include?(sym_name(r32(k + CI_MID))) ? k : 0
    end

    # vm.c の mrb_task_across_c_boundary: cibase より上に cci > 0 のフレームか firmware のフレーム (C の関数の写し) がある。
    # INLINE_DEFS のフレームは数えず、その def を呼んだ所の cci だけを見る (D184)
    #: () -> bool
    def across_c_boundary?
      c = @ctx
      ci = @f.addr
      while true
        base = r32(c + CTX_CIBASE)
        # resumer の context の一番上の firmware のフレーム (Fiber#resume の写し) は数えない
        ci -= CI_SIZE while c != @ctx && ci > base && fw_ci?(ci)
        inline = false
        while ci > base
          k = 0
          unless trap_cont?(r8(ci + CI_CONT))
            k = inline_caller(ci, base)
            by_trap = trap_cont?(r8(ci - CI_SIZE + CI_CONT)) # 罠が呼んだフレームの cci (CINFO_SKIP) も数えない
            return true if (r8(ci + CI_CCI) > 0 && !by_trap && k.zero?) || (fw_ci?(ci) && !inline)
          end
          inline = k.positive?
          ci = inline ? k : ci - CI_SIZE
        end
        # 借りた物 (Fiber.current) は root か task の context。resumer の無い fiber (transfer) は越えると見る (vm.c と同じ)
        return c == r32(At::ROOT_C) && c != @ctx unless fiber_ctx?(c)

        prev = r32(c + CTX_PREV)
        return true if prev.zero?

        c = prev
        ci = r32(c + CTX_CI)
      end
    end

    # --- 回路が持たない命令: __fpga_op_<名前>(a, b, c)
    #: (Decoded) -> void
    def trap_op(i)
      @n_op_trap[i.op] += 1
      trap_call("__fpga_op_#{i.name}", [int(i.a), int(i.b), int(i.c)], resume: i.restore ? CONT_NEXT_RESTORE : CONT_NEXT)
    end

    # firmware の def から生成した primitive (ref_gen.rb) が使う、記憶の読み書きと計算
    #: (Integer) -> Integer
    def gen_ld32(a)
      raise Error, "load of a word at #{a}" if a & 3 != 0
      a >= MMIO_BASE ? mmio_ld32(a) : r32(a)
    end

    #: (Integer, Integer) -> void
    def gen_st32(a, v)
      raise Error, "store of a word at #{a}" if a & 3 != 0
      a >= MMIO_BASE ? mmio_st32(a, v) : w32(a, v)
    end

    #: (Integer) -> Integer
    def gen_image(k) = r32(k * WORD)
    #: (Integer, Integer) -> Integer
    def gen_and(x, y) = x & y
    #: (Integer, Integer) -> Integer
    def gen_or(x, y) = x | y
    #: (Integer, Integer) -> Integer
    def gen_xor(x, y) = x ^ y
    #: (Integer, Integer) -> Integer
    def gen_shl(x, n)
      raise Error, "a shift by #{n}" if n.negative? # 生成した手順は、負の回数を逆向きにしない
      shift_left(x, n)
    end
    #: (Integer, Integer) -> Integer
    def gen_shr(x, n)
      raise Error, "a shift by #{n}" if n.negative?
      shift_left(x, -n)
    end
    #: (Integer, Integer, Integer) -> void
    def gen_fill(to, byte, len) = len.positive? ? @m.clear(to, byte, len) : nil
    #: (Integer) -> Integer
    def gen_clz(x) = 32 - (x & 0xFFFF_FFFF).bit_length
    #: (Integer) -> Integer
    def gen_hi(x) = (x >> 32) & 0xFFFF_FFFF
    #: (Integer) -> Integer
    def gen_lo(x) = x & 0xFFFF_FFFF
    #: (Integer) -> Integer
    def gen_addr(x) = x
    #: (Integer) -> Integer
    def gen_int(x) = x

    # --- 特権の primitive (Image::PRIMS の並び)。k は番号、R[a] は受け手で結果の置き場、引数は R[a+1] から n 個
    #: (Integer, Integer, Integer) -> void
    def prim_call(k, a, n)
      x = n > 0 ? rval(a + 1) : 0 # 1 つ目と 2 つ目の引数の 64bit
      y = n > 1 ? rval(a + 2) : 0
      case k
      when Prim::LD8 then set_int(a, r8(x))
      when Prim::ST8
        w8(x, y)
        set_nil(a)
      when Prim::LD32
        raise Error, "load of a word at #{x}" if x & 3 != 0 # 回路の記憶の語は 4 バイト境界だけ
        set_int(a, x >= MMIO_BASE ? mmio_ld32(x) : r32(x))
      when Prim::ST32
        raise Error, "store of a word at #{x}" if x & 3 != 0
        x >= MMIO_BASE ? mmio_st32(x, y) : w32(x, y)
        set_nil(a)
      when Prim::LDV
        raise Error, "value at #{x}" if x & 7 != 0 # 回路の値の口は 8 バイト境界だけ
        copyv(wreg_at(a), x)
      when Prim::STV
        raise Error, "value at #{x}" if x & 7 != 0
        copyv(x, reg_at(a + 2))
        set_nil(a)
      when Prim::ADDR then set_int(a, x)
      when Prim::OBJ then set(a, TAG_OBJ, x)
      when Prim::TAG then set_int(a, rtag(a + 1))
      when Prim::MKVAL then set(a, x & 0xFFFF_FFFF, y)
      when Prim::INT then set_int(a, x) # 値のビットを Integer に (Float のビットなど)
      when Prim::HI then set_int(a, (x >> 32) & 0xFFFF_FFFF)
      when Prim::LO then set_int(a, x & 0xFFFF_FFFF)
      when Prim::AND then set_int(a, x & y)
      when Prim::OR then set_int(a, x | y)
      when Prim::XOR then set_int(a, x ^ y)
      when Prim::SHL then set_int(a, shift_left(x, y))
      when Prim::SHR then set_int(a, shift_left(x, -y))
      when Prim::REM then set_int(a, remainder(x, y))
      when Prim::CLZ then set_int(a, 32 - (x & 0xFFFF_FFFF).bit_length) # 下の 32bit の、上の 0 の数
      when Prim::COPY # 記憶の写し (dst, src, n)
        put_bytes(x, bytes_at(y, rval(a + 3)))
        set_nil(a)
      when Prim::FILL # 記憶を 1 バイトで埋める (memset、D17。dst, byte, n)
        len = rval(a + 3)
        @m.clear(y, x, len) if len.positive?
        set_nil(a)
      when Prim::PUTC
        @console << (x & 0xFF).chr
        set_nil(a)
      when Prim::MCACHE_CLEAR
        @cache.clear
        set_nil(a)
      when Prim::MCACHE_CLEAR_ID # class.c の mc_clear_by_id
        @cache.delete_if { |key, _| (key & 0xFFFF_FFFF) == x }
        set_nil(a)
      when Prim::CLASS_OF then set(a, TAG_OBJ, class_of(rtag(a + 1), x)) # 回路の class_of (特異クラスと iclass も含む)
      when Prim::IMAGE then set_int(a, r32(x * WORD)) # 起動の像の見出しの語
      when Prim::CORE then set(a, TAG_OBJ, r32(@core + x * WORD)) # 組み込みのクラスの表
      # 罠を起こしたフレーム: レジスタ、メソッドの名前 (ci->mid)、Proc (定数の字句の鎖、super、def の upper)、irep、mrb_callinfo の番地 (計画 S2b)、定義の入れ物
      when Prim::REG then copyv(wreg_at(a), trapped.base + x * VALUE)
      when Prim::SETREG
        copyv(trapped.base + x * VALUE, reg_at(a + 2))
        set_nil(a)
      when Prim::MID then set(a, TAG_SYM, trapped.mid)
      when Prim::PROC then set_int(a, trapped.proc)
      when Prim::IREP then set_int(a, trapped.irep)
      when Prim::CI then set_int(a, trapped.addr)
      when Prim::TCLASS then set(a, TAG_OBJ, trapped.tclass)
      when Prim::HALT then raise Halt
      when Prim::OBJ_ALLOC # (tt, cls): 枠を 1 つ。速い道に乗らなければ primitive ごと firmware の mrb_obj_alloc_core へ
        no_alloc_while_collecting!
        if obj_alloc_fast?
          set_int(a, obj_alloc(x, y))
        else
          @stats[:obj_alloc_trap] += 1
          trap_call("__fpga_obj_alloc_core", [reg(a + 1), reg(a + 2)], resume: cont_value(a), above: a + n + 2)
        end
      when Prim::CTX_MOVE # (stbase, stend, cibase, ciend)
        ctx_move(x, y, rval(a + 3), rval(a + 4))
        set_nil(a)
      when Prim::UNWIND # 例外と break の巻き戻し (vm.c の L_RAISE の cipop と ci->pc)
        if envs_to_close?(x, false) then trap_call("__fpga_unwind_close", [reg(a + 1), reg(a + 2), FALSE_], above: a + n + 2)
        else unwind(x, y)
        end
      when Prim::UNWIND_RET # ci から値を返す (vm.c の L_RETURN)
        if envs_to_close?(x, true) then trap_call("__fpga_unwind_close", [reg(a + 1), reg(a + 2), TRUE_], above: a + n + 2)
        else unwind_ret(x, rtag(a + 2), y)
        end
      when Prim::VM_EXEC then vm_exec(x, y) # (proc, pc): 今の mrb->c の ci から (vm.c の mrb_vm_exec)
      when Prim::CTX_SWITCH then ctx_switch(rtag(a + 1), x, y) # (v, mode): mrb->c の context へ (Fiber、計画の 18.)
      when Prim::RUN then run_irep(x, reg(a + 2), a) # (proc, self): Proc は firmware が作る (load.c の mrb_load_exec)
      when Prim::EXEC_IREP then exec_irep(reg(a + 1), y, reg(a + 3), reg(a + 4), a) # (self, proc, args の配列, blk): vm.c の mrb_exec_irep
      when Prim::SENDV # (recv, sym, args の配列, blk, fcall, kdict): 名前で送る (send / __send__ / public_send)
        sendv(reg(a + 1), y, reg(a + 3), reg(a + 4), n > 4 && truthy?(rtag(a + 5)) ? :self : :no, a, n > 5 ? reg(a + 6) : NIL)
      when Prim::INVOKE # (recv, proc, args の配列, blk, mid, tclass, kdict, クラスを与えた印)
        invoke(reg(a + 1), y, reg(a + 3), n > 3 ? reg(a + 4) : NIL, n > 4 ? reg(a + 5) : NIL, a, n > 5 ? reg(a + 6) : NIL, n > 6 ? reg(a + 7) : NIL,
               n > 7 && truthy?(rtag(a + 8)))
      else gen_call(k, a, n) || raise(Error, "primitive #{Image::PRIMS[k]} is not implemented")
      end
      nil
    end

    #: (Integer) -> Integer
    def mmio_ld32(a)
      @stats[:mmio] += 1
      board.ld32(a)
    end

    #: (Integer, Integer) -> void
    def mmio_st32(a, v)
      @stats[:mmio] += 1
      board.st32(a, v)
      nil
    end

    # 0 に向けて切った剰余 (C の %、除算器の余り)。0 で割るのは呼ぶ側が調べる
    #: (Integer, Integer) -> Integer
    def remainder(x, y)
      m = x.modulo(y)
      !m.zero? && m.negative? != x.negative? ? m - y : m
    end

    # 64bit の中の左シフト (溢れた bit は捨てる)。n が負なら右へ (符号を広げる)
    #: (Integer, Integer) -> Integer
    def shift_left(v, n)
      return v if n.zero?
      return v >> (n < -63 ? 63 : -n) if n.negative?
      return 0 if n > 63

      low = (v & ((1 << (63 - n)) - 1)) << n
      ((v >> (63 - n)) & 1).zero? ? low : low + INT_MIN
    end

    # 上の ci を cipop して ci を今のフレームにする
    #: (Integer) -> void
    def pop_to(ci)
      top = r32(@ctx + CTX_CI)
      raise Error, "unwind to a frame that is not below" unless ci <= top && ci >= r32(@ctx + CTX_CIBASE)

      k = top
      while k > ci
        cipop(k)
        k -= CI_SIZE
      end
      w32(@ctx + CTX_CI, ci)
      @f = Ci.new(self, ci)
      @ai = activation_ai(ci) # R5
      nil
    end

    # __fpga_unwind(ci, pc): ci の上を捨て、ci の pc (iseq の中の位置) から続ける
    #: (Integer, Integer) -> void
    def unwind(ci, pc)
      pop_to(ci)
      arena_restore unless @f.fw # R5: mrb_vm_exec の RETRY_TRY_BLOCK の restore
      jump(pc)
      nil
    end

    # __fpga_unwind_ret(ci, v): ci の上を捨て、ci から v を返す (続きは ret のとおり)
    #: (Integer, Integer, Integer) -> void
    def unwind_ret(ci, tag, v)
      pop_to(ci)
      ret(tag, v)
    end

    # 罠を起こしたフレーム: 一番近い罠のフレームの 1 つ下
    #: () -> Ci
    def trapped
      base = r32(@ctx + CTX_CIBASE)
      ci = @f.addr
      ci -= CI_SIZE while ci > base && !trap_cont?(r8(ci + CI_CONT))
      raise Error, "not inside a trap" unless ci > base

      Ci.new(self, ci - CI_SIZE)
    end

    # 巻き戻しで捨てる ci (上から ci の 1 つ上まで、ret なら ci 自身も) に、閉じると確保の要る env があるか
    #: (Integer, bool) -> bool
    def envs_to_close?(ci, ret)
      k = r32(@ctx + CTX_CI)
      last = ret ? ci : ci + CI_SIZE
      while k >= last
        return true if env_to_close?(k)
        k -= CI_SIZE
      end
      false
    end

    # __fpga_exec_irep(self, proc, args, blk): VM から呼ばれた C の関数 (firmware の def) のフレームを、proc の irep のフレームにして
    # 頭から走らせる (vm.c の exec_irep: ci->proc を置き換え、C の関数の終わりの arena の shrink と RETURN_IF_TASK_STOPPED)。
    # C の関数は firmware の def と、その中から呼ぶ __fpga_ の helper (C の static 関数) のフレームの並びなので、helper のフレームは降ろす。
    # VM から呼ばれていない (C から呼ばれた) def は、mrb_exec_irep の cipush と mrb_vm_run の道で上にフレームを積む
    #: (Array[Integer], Integer, Array[Integer], Array[Integer], Integer) -> void
    def exec_irep(recv, pr, args, blk, a)
      ci = @f.addr
      base = r32(@ctx + CTX_CIBASE)
      ci -= CI_SIZE while ci > base && fw_call_ci?(ci) && fpga_sym?(r32(ci + CI_MID))
      return invoke(recv, pr, args, blk, NIL, a, NIL, NIL, false) unless ci > base && fw_call_ci?(ci) && r8(ci + CI_CCI) == CINFO_NONE && !fw_ci?(ci - CI_SIZE)

      return if args_check(args)

      pop_to(ci) unless ci == @f.addr
      setreg(0, recv)
      n = args[0] == TAG_OBJ ? spread(1, args[1]) : 0
      setreg(n + 1, blk)
      w32(ci + CI_PROC, pr)
      f = Ci.new(self, ci)
      @f = f
      f.argc = n
      w32(ci + CI_BLK, proc?(blk[0], blk[1]) ? blk[1] : 0)
      @ai = activation_ai(ci)
      arena_restore
      @stats[:exec_irep] += 1
      jump(0)
      return if frame_check(n + 2)

      clear_regs(n + 2)
      task_check
    end

    # ci が、罠でも起動でもない firmware のフレームか
    #: (Integer) -> bool
    def fw_call_ci?(ci) = fw_ci?(ci) && Ci.new(self, ci).kind == :call

    # __fpga_run(proc, self): プログラムの一番外の Proc (firmware が mrb_proc_new で作った) を、firmware のフレームの上で実行する。戻り値は R[a] へ
    # mrb_top_run は mrb_vm_exec の入口で mrb->exc を消す (前の program が残した例外を、次の program の後で印字しない)
    #: (Integer, Array[Integer], Integer) -> void
    def run_irep(pr, recv, a)
      w32(At::EXC, 0)
      base = r16(@f.irep + I_NREGS)
      setreg(base, recv)
      set_nil(base + 1)
      push_frame(pr, base, 0, kind: :run, mid: 0, ret_pc: @pc_next, dst: a)
      frame_check(2)
      nil
    end

    # __fpga_invoke(recv, proc, args の配列, blk, mid, tclass, kdict): proc (メソッド表の値でも可、可視性の bit は見ない) を recv で呼ぶ。
    # mid は呼ばれるフレームのメソッドの名前 (super の先も元の名前、mruby の ci->mid)。戻り値は R[a] へ
    # tclass を渡すと、呼ばれるフレームの ci->u.target_class をそれにする (super の見つかったクラス)。
    # given が真なら、クラスを与えられたフレームの印も付ける (vm.c の yield_with_attr: MRB_CI_SET_VISIBILITY_BREAK と MRB_CI_SET_GIVEN_CLASS、class_eval / instance_exec)
    #: (Array[Integer], Integer, Array[Integer], Array[Integer], Array[Integer], Integer, Array[Integer], Array[Integer], bool) -> void
    def invoke(recv, pr, args, blk, mid, a, tclass, kdict, given)
      base = r16(@f.irep + I_NREGS)
      return if args_check(args)

      n = window(base, recv, args, blk, kdict)
      pr &= ~VIS_MASK
      tc = tclass[0] == TAG_OBJ && (r32(pr + P_FLAGS) & 3) == PROC_IREP ? tclass[1] : nil
      call_proc(pr, base, n, mid[0] == TAG_SYM ? mid[1] : @f.mid, @pc_next, a, tc, via: given ? :yield : :send, given: given && !tc.nil?)
    end

    # __fpga_sendv(recv, sym, args の配列, blk, fcall): 名前で引いて呼ぶ (探索は回路と同じ、fcall なら private も)。戻り値は R[a] へ
    #: (Array[Integer], Integer, Array[Integer], Array[Integer], Symbol, Integer, Array[Integer]) -> void
    def sendv(recv, sym, args, blk, fcall, a, kdict)
      base = r16(@f.irep + I_NREGS)
      return if args_check(args)

      n = window(base, recv, args, blk, kdict)
      dispatch(base, sym, n, @pc_next, dst: a, fcall: fcall)
    end

    # 今のフレームの窓の上に {recv, 引数..., blk} を並べ、引数の数を返す
    # kdict (Hash) があれば引数の後ろに置き、数に CALL_KW を付ける (ci->kw)
    #: (Integer, Array[Integer], Array[Integer], Array[Integer], Array[Integer]) -> Integer
    def window(base, recv, args, blk, kdict)
      setreg(base, recv)
      n = args[0] == TAG_OBJ ? spread(base + 1, args[1]) : 0
      kw = kdict[0] == TAG_OBJ
      setreg(base + n + 1, kdict) if kw
      setreg(base + n + (kw ? 2 : 1), blk)
      n | (kw ? CALL_KW : 0)
    end

    # --- ブロックと env (計画 S4-1)
    #: (Integer) -> bool
    def env?(u) = !u.zero? && tt_of(u) == Tt::ENV
    #: (Integer) -> Integer
    def env_len(e) = (r32(e + H_FLAGS) >> H_FLAGS_SHIFT) & 0xFF

    # vm.c の uvenv: 今の Proc から up 段の upper の env (無ければ 0)
    #: (Integer) -> Integer
    def uvenv(up)
      pr = @f.proc
      while up.positive?
        pr = r32(pr + P_UPPER)
        return 0 if pr.zero?

        up -= 1
      end
      (r32(pr + P_FLAGS) & PROC_ENVSET).zero? ? 0 : r32(pr + P_ENV)
    end

    # OP_GETUPVAR: R[a] = uvenv(c)[b] (長さの外は nil)
    #: (Integer, Integer, Integer) -> void
    def getupvar(a, b, c)
      e = uvenv(c)
      return set_nil(a) if e.zero? || b >= env_len(e)

      copyv(wreg_at(a), r32(e + E_STACK) + b * VALUE)
    end

    # OP_SETUPVAR: uvenv(c)[b] = R[a]
    #: (Integer, Integer, Integer) -> void
    def setupvar(a, b, c)
      e = uvenv(c)
      return if e.zero? || b >= env_len(e)

      copyv(r32(e + E_STACK) + b * VALUE, reg_at(a))
      write_barrier(e) # vm.c OP_SETUPVAR
    end

    # OP_BLKPUSH (vm.c の vm_op_blkpush): 外の枠のブロックを R[a] へ。無ければ LocalJumpError (罠)
    #: (Decoded, Integer, Integer) -> void
    def blkpush(i, a, b)
      m1 = (b >> 11) & 0x3F
      r = (b >> 10) & 1
      m2 = (b >> 5) & 0x1F
      kd = (b >> 4) & 1
      lv = b & 0xF
      offset = m1 + r + m2 + kd
      at = reg_at(1 + offset)
      if lv.positive?
        e = uvenv(lv - 1)
        return trap_op(i) if e.zero? || (r32(e + E_CXT).zero? && r32(e + E_MID).zero?) || env_len(e) <= offset + 1
        at = r32(e + E_STACK) + (1 + offset) * VALUE
      end
      return trap_op(i) if r32(at) == TAG_NIL
      copyv(wreg_at(a), at)
    end

    # OP_BLKCALL: R[a] の Proc を R[a+1..a+b] で呼ぶ (cipush の後に vm_call_proc)。Proc でなければ TypeError (罠)
    #: (Decoded, Integer, Integer) -> void
    def blkcall(i, a, b)
      pr = rval(a)
      return trap_op(i) unless proc?(rtag(a), pr)

      push_frame(pr, a, b, kind: :call, mid: 0, ret_pc: @pc_next, via: :yield)
      vm_call_proc(pr, b + 1)
    end

    # vm.c の vm_call_proc: 今のフレームで Proc pr を実行する (OP_CALL は Proc#call の irep の中から、OP_BLKCALL は積んだフレームで)。
    # nargs より上を nregs まで nil、env があれば self は env の self
    #: (Integer, Integer) -> void
    def vm_call_proc(pr, nargs)
      ci = @f.addr
      envset = (r32(pr + P_FLAGS) & PROC_ENVSET) != 0
      env = envset ? r32(pr + P_ENV) : 0
      w32(ci + CI_MID, r32(env + E_MID)) if envset
      w32(ci + CI_U, envset ? r32(env + H_CLASS) : r32(pr + P_TCLASS)) # MRB_PROC_TARGET_CLASS
      raise Error, "calling a C function proc is S5" unless (r32(pr + P_FLAGS) & 3) == PROC_IREP
      w32(ci + CI_PROC, pr)
      @f = Ci.new(self, ci)
      activation_at(ci, ci > r32(@ctx + CTX_CIBASE) && fw_ci?(ci - CI_SIZE), :yield) # R1 (Proc#call)
      copyv(wreg_at(0), r32(env + E_STACK)) if envset
      jump(0)
      return if frame_check(nargs)

      clear_regs(nargs)
      task_check unless @f.fw # block の入口 (vm.c の OP_CALL と OP_BLKCALL の RETURN_IF_TASK_STOPPED)
    end

    # vm.c の cipop の mrb_env_unshare: 戻るフレームの env がスタックを指していれば、中身を写して閉じる
    #: (Integer) -> void
    def env_unshare(u)
      return unless env?(u) && !r32(u + E_CXT).zero?
      raise Error, "env_unshare needs an allocation (the firmware closes it first)" unless env_len(u).zero?

      w32(u + E_STACK, 0)
      w32(u + E_CXT, 0)
    end

    #: (Decoded, Integer) -> void
    def arycat(i, a)
      ary = rval(a)
      v = rval(a + 1)
      # R[a] が nil なら mrb_ary_splat は複製 (確保)
      return trap_op(i) unless array?(rtag(a + 1), v) && array?(rtag(a), ary)

      n = r32(v + A_LEN)
      return trap_op(i) if r32(ary + A_LEN) + n > r32(ary + A_CAPA) # ary_expand_capa (確保)

      ary_append(ary, r32(v + A_PTR), n)
      write_barrier(ary) # array.c ary_concat
    end

    #: (Decoded, Integer, Integer) -> void
    def arypush(i, a, b)
      ary = rval(a)
      return trap_op(i) unless array?(rtag(a), ary)
      return trap_op(i) if r32(ary + A_LEN) + b > r32(ary + A_CAPA) # ary_expand_capa (確保)

      ary_append(ary, reg_at(a + 1), b)
      k = 1
      while k <= b # array.c mrb_ary_push
        field_write_barrier_value(ary, rtag(a + k), rval(a + k))
        k += 1
      end
    end

    # mrb_state.idx_class の k 番目 (MRB_IDX_OP_*): 添字の命令がメソッドを引かずに答えてよいクラス。再定義されていれば 0
    #: (Integer) -> Integer
    def idx_class(k) = r32(At::IDX_CLASS + k * WORD)

    # GETIDX / GETIDX0 (vm.c の vm_op_getidx): R[a] = R[b][添字 (tag, n)]。Array そのものと整数は回路で (範囲の外は nil)、Hash と String そのものは
    # 罠 (mrb_hash_get / mrb_str_aref)、ほか (子クラス、再定義、ほかの型) は [] を送る
    #: (Decoded, Integer, Integer, Integer, Integer) -> void
    def getidx(i, a, b, tag, n)
      if rtag(b) == TAG_OBJ
        o = rval(b)
        c = r32(o)
        case tt_of(o)
        when Tt::ARRAY
          if c == idx_class(0) && tag == TAG_INT
            len = r32(o + A_LEN)
            n += len if n < 0
            return n >= 0 && n < len ? copyv(wreg_at(a), r32(o + A_PTR) + n * VALUE) : set_nil(a)
          end
        when Tt::HASH then return trap_op(i) if c == idx_class(1)
        when Tt::STRING then return trap_op(i) if c == idx_class(2) && str_index?(tag, a)
        end
      end
      if i.op == Op::GETIDX0
        copyv(wreg_at(a), reg_at(b))
        set_int(a + 1, 0)
      end
      send_op(a, @opsyms[Op::GETIDX], 1, false, :op)
    end

    # String の添字のうち、命令が自分で答える型 (整数、String、Range)
    #: (Integer, Integer) -> bool
    def str_index?(tag, a)
      return true if tag == TAG_INT
      return false unless tag == TAG_OBJ

      t = tt_of(rval(a + 1))
      t == Tt::STRING || t == Tt::RANGE
    end

    # SETIDX (vm.c の vm_op_setidx): R[a][R[a+1]] = R[a+2]、R[a] = R[a+2]。Array そのものと整数で、今ある要素の中で frozen でなければ回路で
    # (mrb_ary_set)。Array の残り、Hash、String そのものは罠、ほかは []= を送る
    #: (Decoded, Integer) -> void
    def setidx(i, a)
      if rtag(a) == TAG_OBJ
        o = rval(a)
        c = r32(o)
        case tt_of(o)
        when Tt::ARRAY
          if c == idx_class(3) && rtag(a + 1) == TAG_INT
            n = rval(a + 1)
            len = r32(o + A_LEN)
            n += len if n < 0
            return trap_op(i) if n < 0 || n >= len || (r32(o + H_FLAGS) & H_FROZEN) != 0

            copyv(r32(o + A_PTR) + n * VALUE, reg_at(a + 2))
            field_write_barrier_value(o, rtag(a + 2), rval(a + 2))
            copyv(wreg_at(a), reg_at(a + 2))
            return
          end
        when Tt::HASH then return trap_op(i) if c == idx_class(4)
        when Tt::STRING
          return trap_op(i) if c == idx_class(5) && rtag(a + 2) == TAG_OBJ && tt_of(rval(a + 2)) == Tt::STRING && str_index?(rtag(a + 1), a)
        end
      end
      send_op(a, @opsyms[Op::SETIDX], 2, false, :op)
    end

    # 配列の後ろに、番地 src から並ぶ n 個の値を足す (array.c の mrb_ary_push / mrb_ary_concat の容量の中の所。容量を越えるのは罠)
    #: (Integer, Integer, Integer) -> void
    def ary_append(ary, src, n)
      len = r32(ary + A_LEN)
      ptr = r32(ary + A_PTR)
      k = 0
      while k < n
        copyv(ptr + (len + k) * VALUE, src + k * VALUE)
        k += 1
      end
      w32(ary + A_LEN, len + n)
    end

    def ary_values(ary)
      ptr = r32(ary + A_PTR)
      n = r32(ary + A_LEN)
      (0...n).map { |k| rv(ptr + k * VALUE) }
    end
  end
end

# GC の検査と native で走らせる道具 (native の program は要る物だけを自分で読む)
unless RUBY_ENGINE == "spinel"
  require_relative "gc_check"
  require_relative "ref_native"
end
