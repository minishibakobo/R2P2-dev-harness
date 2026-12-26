# v2 のコア (fpga/rtl/rite_v2_core.sv) のマイクロ命令のアセンブラ。手順は fpga/v2/ucode/*.rb (この DSL で書いた Ruby コード)。
# 設計は docs/superpowers/specs/2026-12-24-fpga-v2-core-microarch.md
#
#   label :ADD                                     手順の頭 (命令の名前なら、その命令の入口)
#   u val: [:rdx, :a]                              1 cycle 分。欄は下の FIELDS
#   u op: :add, a: :xp, b: :yp, val: [:wrt, :a, :int], jmpd: [:badadd, :add_slow]
require_relative "ops"
require_relative "layout"
require_relative "image"
require_relative "ref_consts"

module FpgaV2
  class Ucode
    class Error < StandardError; end

    WIDTH = 72
    DEPTH = 3072
    # 名前 → [下の bit, 幅]
    FIELDS = { target: [0, 12], cond: [12, 5], seq: [17, 3], unit: [20, 5], vtag: [25, 3], vsel: [28, 3], val: [31, 3], mem: [34, 4],
               imm: [38, 12], b: [50, 6], a: [56, 6], op: [62, 4], dst: [66, 5], light: [71, 1] }.freeze

    # 作業のレジスタ (0〜31)
    REGS = %i[z base ci proc irep syms ctx stbase stlim cilim ai heap cont2 resumed cibase cifast
              t0 t1 t2 t3 t4 t5 t6 t7 w sym n ret_pc dst found fcall link].freeze
    # レジスタのほかの読み元 (32〜)。mem は読みの結果 (64 bit)、memh / meml はその上と下の 32 bit
    SRCS = %i[mem meml memh xt xp yt yp opa opb opc a16 b16 cn sb sbc sa pcn pc0 int_q mc_val mc_proc mc_found opnum k b4 imm img].freeze
    # b には選べない読み元 (b の選び方を小さくする)。足し算と論理の演算では、アセンブラが a と入れ替える
    A_ONLY = %i[a16 b16 b4 opa cn sb sbc sa pc0 int_q mc_val mc_proc mc_found opnum xt].freeze
    COMMUTES = %i[add and or xor].freeze
    OPS = %i[mov add sub and or xor shl shr sar bfx clz ivrow].freeze # ivrow は (a & (b - 1)) * 24 (iv の表の行の番地の差。b は行の数)
    FIXED = %i[k img imm].freeze # imm の欄を使う読み元
    HEAVY = %i[add sub shl shr sar bfx clz].freeze # 今届いた読みの結果を、その cycle には使えない演算
    # val は値の口 (rdx / rdy 読み、wrx / wry 写し、wrt 決まった tag、wrb 条件を true / false に、wrg tag は x の値) (16 バイト)、
    # vsel はその番地: 今のフレームの R[a]、R[a+1]、R[a+2]、R[b]、R[b+1]、R[a+c+1] (n1)、R[0] か、a + b (alu)
    VALS = %i[none rdx rdy wrx wry wrt wrb wrg].freeze
    VSELS = %i[a a1 a2 b b1 n1 self alu].freeze
    TAGS = { nil: 0, false: 1, true: 2, int: 3, sym: 4, float: 5, undef: 6, obj: 7 }.freeze
    # ldc (64 bit)、ldc8、ldc32、stc ({a, b} の下の 32 bit ずつ)、stc32 (b) の番地は ci + imm。ほかの読みは a + b、書きは a + imm
    MEMS = %i[none ld8 ld16 ld32 ld64 st8 st32 st64 ldc ldc8 ldc32 stc stc32].freeze
    STORES = %i[st8 st32 st64 stc stc32].freeze
    BY_CI = %i[ldc ldc8 ldc32 stc stc32].freeze
    SEQS = %i[next jmp call ret done jmpd table jmpq].freeze
    # mcodd はメソッドの cache が外れたか、見つかった物に可視性の印がある
    CONDS = %i[always z nz neg nneg ltu geu lts ges mcmiss mcodd fw nfw badint xbadint badadd xbadadd int_err cbig prim look noiv more
               nocard xfalsy xtruthy xnil xnnil xobj xnobj].freeze
    # nocard は、枠の控えから戻れない (今の枠が普通の形でないか、呼んだ側の控えが無い)。look は、Ruby のフレームで、task の切り替えの印を見直す必要がある (下の unit calm)。noiv は a の下の 8 bit (型) が、枠に iv の表を持つ型でない
    TAG_CONDS = %i[always xfalsy xtruthy xnil xnnil xobj xnobj].freeze
    ON_RESULT = %i[z nz neg nneg ltu geu lts ges].freeze # noiv は a を直に見る
    UNITS = %i[none setpc mc_look mc_fill mc_clear mc_clear_id int setfw halt err putc setx pt_look pt_fill flush wsize calm count take card plain back fill pop].freeze # card、plain、back、fill、pop: 枠の控え (rite_v2_core.sv)。呼んだ側の行を有効に、積んだ枠は (結果が 0 なら) 普通の形、前の行へ戻る (ci は dst で)、dst へ控えから移す、控えを使わずに戻る。 count と more: 回数を入れ、more は最後の 1 回まで真 (見るたびに 1 減る)。take: 次の命令を取り出すだけ (opa、opb、opc、pc0、pcn に出る)

    L = Layout
    Insn = Struct.new(:fields, :where, keyword_init: true)

    attr_reader :labels, :consts, :code

    def initialize
      @labels = {}
      @consts = []
      @code = []
    end

    def self.build(files = Dir[File.expand_path("../../../fpga/v2/ucode/*.rb", __dir__)].sort, share: true)
      new.tap do |m|
        files.each { |f| m.instance_eval(File.read(f, encoding: "UTF-8"), f) }
        Ugen.emit(m)
        Ushare.new(m).run(m.entries) if share
      end
    end

    def label(name)
      raise Error, "label #{name} twice" if @labels.key?(name)
      @labels[name] = @code.size
    end

    # 罠の番号 (像の表 hw_traps の行)
    def trap_no(name) = Ops::NAMES.size + (Image::HW_TRAPS.index(name.to_s) || raise(Error, "no trap #{name}"))

    # 像の見出し (mrb_state) の欄の番地を b に出す
    def img(name) = k(Layout::IMG.fetch(name) * Layout::WORD)

    # 書きの番地は a + imm なので、像の見出しへ書く時は番地を a に出す (reg は書く物)
    def img_store(name, reg) = k(Layout::IMG.fetch(name) * Layout::WORD).then { |c| { a: c[:b] == :imm ? :z : c[:b], imm: c[:imm], b: reg } }

    # 長い定数 v を b に出す。12 bit に収まる物は imm、像の見出しの番地 (0x1000〜0x1FFF) は img、ほかは定数の表 (imm は番号)
    def k(v)
      return { b: :imm, imm: v } if v.between?(-2048, 2047)
      return { b: :img, imm: v - 0x1000 } if v.between?(0x1000, 0x1FFF)

      v &= (1 << 64) - 1
      @consts << v unless @consts.include?(v)
      { b: :k, imm: @consts.index(v) }
    end

    # b を書かなければ imm が b になる (書く物なら 0)。両方ある足し算 (a + b + imm) は 2 つのマイクロ命令に分ける
    def u(op: nil, dst: nil, a: :z, b: nil, imm: 0, mem: :none, val: nil, unit: :none, tag: nil, **seq)
      raise Error, "one way to go: #{seq}" if seq.size > 1
      kind, arg = seq.first
      cond, to = %i[done ret table].include?(kind) ? [arg == true ? :always : arg] : arg.is_a?(Array) ? arg : [:always, arg]
      store = STORES.include?(mem) || (val && val[1] == :alu && %i[wrt wrb wrg].include?(val[0]))
      op ||= (b || imm != 0) && !store && !BY_CI.include?(mem) ? :add : :mov
      if op == :add && b && !FIXED.include?(b) && imm != 0 && !store && !BY_CI.include?(mem)
        raise Error, "a + b + imm needs dst" if !dst || mem != :none || (val && val[1] == :alu)
        first, rest = b == dst ? [b, a] : [a, b]
        u(dst: dst, a: first, imm: imm)
        a, b, imm = dst, rest, 0
      end
      tested = %i[z nz].include?(cond) && !dst && unit == :none && (!val || val[1] == :alu || !%i[wrt wrb].include?(val[0])) && mem == :none
      if tested && op == :sub && b then op = :xor
      elsif tested && op == :add && !b && imm.negative? then op, imm = :xor, -imm
      elsif tested && op == :bfx # いくつかの bit が 0 か: 回さずに and で見る
        mask = ((1 << (imm >> 6)) - 1) << (imm & 63)
        op = :and
        mask < 2048 ? imm = mask : (b, imm = k(mask).values_at(:b, :imm))
      end
      b ||= store ? :z : :imm unless op == :bfx
      agu = STORES.include?(mem) || BY_CI.include?(mem) || (val && val[1] == :alu && store) ? false : true # 番地が a + b なら入れ替えてよい
      if op == :mov && a == :pcn then a, b, op = :z, :pcn, :or # pcn は b だけ
      elsif agu && A_ONLY.include?(b) && (COMMUTES.include?(op) || (op == :mov && !dst && !kind)) then a, b = b, a
      end
      raise Error, "b cannot be #{b}" if A_ONLY.include?(b)
      raise Error, "a cannot be pcn" if a == :pcn
      f = { op: index(OPS, op), dst: dst ? index(REGS, dst) : 0, a: src(a), b: src(b || :z), imm: imm & 0xFFF, mem: index(MEMS, mem), unit: index(UNITS, unit) }
      raise Error, "imm #{imm} does not fit in 12 bits" unless op == :bfx || a == :img || b == :img ? imm.between?(0, 4095) : imm.between?(-2048, 2047)
      if val
        f[:val] = index(VALS, val[0])
        f[:vsel] = index(VSELS, val[1])
        f[:vtag] = TAGS.fetch(val[2]) if val[2]
      end
      f[:vtag] = TAGS.fetch(tag) if tag # setx: x に決まった tag と演算の結果
      f[:seq] = index(SEQS, kind || :next)
      f[:cond] = index(CONDS, cond) if kind
      f[:target] = to if to
      used = dst || (kind && ON_RESULT.include?(cond)) || %i[wsize setx putc].include?(unit) || (val && val[0] == :wrt && val[1] != :alu)
      f[:light] = used && HEAVY.include?(op) ? 0 : 1
      check(op, a, b, imm, mem, val, unit, kind, cond, store, dst)
      @code << Insn.new(fields: f, where: caller_locations(1, 9).find { |l| l.path != __FILE__ }.then { |l| "#{File.basename(l.path)}:#{l.lineno}" })
    end

    # 回路が守ってくれない組み合わせ
    def check(op, a, b, imm, mem, val, unit, kind, cond, store, dst)
      agu = mem != :none || unit == :setpc
      raise Error, "setpc and mem share the adder" if mem != :none && unit == :setpc
      raise Error, "#{cond} needs op sub" if %i[ltu geu lts ges].include?(cond) && op != :sub
      raise Error, "jmpq takes a tag condition, not #{cond}" if kind == :jmpq && !TAG_CONDS.include?(cond)
      raise Error, "squash does not stop #{mem} #{unit}" if %i[jmpd jmpq].include?(kind) && (mem != :none || !(unit == :none || (kind == :jmpq && unit == :setpc)))
      raise Error, "squash stops only writes to the stack" if %i[jmpd jmpq].include?(kind) && (dst || (val && %i[rdx rdy].include?(val[0])))
      raise Error, "jmpd takes an integer condition, not #{cond}" if kind == :jmpd && !%i[badadd xbadadd].include?(cond)
      raise Error, "the condition #{cond} of done" if kind == :done && cond != :always && val&.first != :wrb
      raise Error, "the store would add imm twice" if store && ([a, b].include?(:imm) && imm != 0) && !(op == :add && b == :imm && val)
      raise Error, "imm is used twice" if imm != 0 && (op == :bfx || op == :shl) && (agu || (val && val[1] == :alu))
      raise Error, "k and an offset" if BY_CI.include?(mem) && ([a, b] & %i[k img]).any?
      raise Error, "mc_look reads the cache in the same cycle" if unit == :mc_look && ([a, b] & %i[mc_val mc_proc mc_found]).any?
      raise Error, "mc_look takes sym" if unit == :mc_look && ![:imm, nil].include?(b)
      raise Error, "store and address" if store && mem != :none && val && val[1] == :alu
    end

    def index(list, name) = list.index(name) || raise(Error, "no #{name} in #{list.first(4).join(' ')} ...")
    def src(name) = REGS.index(name) || (32 + index(SRCS, name))

    def words
      raise Error, "#{@code.size} microinstructions do not fit in #{DEPTH}" if @code.size > DEPTH
      @code.map do |i|
        i.fields.sum(0) do |name, v|
          v = @labels.fetch(v) { raise Error, "no label #{v} (#{i.where})" } if v.is_a?(Symbol)
          at, width = FIELDS.fetch(name)
          raise Error, "#{name} #{v} is too wide (#{i.where})" if v >= 1 << width
          v << at
        end
      end
    end

    def hex = words.map { |w| format("%018x\n", w) }.join

    # 外から入る所: 命令、primitive、罠、割り込み
    def entries = (Ops::NAMES + Image::PRIMS).map(&:to_sym).select { |n| @labels.key?(n) } + %i[op_missing op_missing_restore prim_missing irq]

    # 命令の番号 → 入口。無い命令は罠 __fpga_op_<名前>
    def dispatch = Ops::NAMES.map { |n| @labels[n.to_sym] || @labels.fetch(RESTORE_OPS.key?(n) ? :op_missing_restore : :op_missing) }
    # primitive の番号 → 入口
    def prims(names) = names.map { |n| @labels[n.to_sym] || @labels.fetch(:prim_missing) }

    # 名前の表 (回路の pt_mem、1,024 行) の行は、名前の番号の [13:4] に、残りの 6 bit (タグ) を幾つかの回し方で xor した物。
    # 重ならない回し方を、少ない数から順に探す (タグと行から番号は 1 つに決まるので、どの回し方でも取り違えない)
    def pt_mix(ids)
      (0..4).each do |n|
        (0..9).to_a.combination(n) { |mix| return mix if ids.map { |a| pt_row(a, mix) }.uniq.size == ids.size }
      end
      raise Error, "two primitives share a row of the table (rite_v2_core.sv pt_mem)"
    end

    def pt_row(sym, mix)
      tag = (sym >> 14 & 3) << 4 | (sym & 15)
      mix.reduce(sym >> 4 & 1023) { |row, by| row ^ ((tag << by | tag >> (10 - by)) & 1023) }
    end

    # 回路が読む package (欄の名前と番号、定数、入口の表)
    def package(prim_names)
      mix = pt_mix(prim_names.map { |n| Image.sym_hash(n) })
      o = +"`timescale 1ns / 1ps\n// tools/fpga/v2/ucode.rb の生成物 (rake fpga:v2:ucode)。手で変えない\npackage rite_v2_ucode_pkg;\n"
      o << "  localparam int UW = #{WIDTH};\n  localparam int UDEPTH = #{DEPTH};\n"
      o << "  typedef struct packed {\n"
      FIELDS.sort_by { |_, (at, _)| -at }.each { |n, (_, w)| o << "    logic #{"[#{w - 1}:0] " if w > 1}#{n};\n" }
      o << "  } uop_t;\n"
      { "R" => REGS, "S" => SRCS, "O" => OPS, "V" => VALS, "VS" => VSELS, "M" => MEMS, "Q" => SEQS, "C" => CONDS, "U" => UNITS }.each do |p, list|
        base = p == "S" ? 32 : 0
        width = { "R" => 6, "S" => 6, "O" => 4, "V" => 3, "VS" => 3, "M" => 4, "Q" => 3, "C" => 5, "U" => 5 }[p]
        list.each_with_index { |n, i| o << "  localparam logic [#{width - 1}:0] #{p}_#{n.to_s.upcase} = #{width}'d#{base + i};\n" }
      end
      { TT_IV_LO: Layout::TT[:OBJECT], TT_IV_HI: Layout::TT[:EXCEPTION], CTX_STATUS: Layout::CTX_STATUS, SWITCHING: Layout::IMG.fetch(:task_switching) * Layout::WORD }.each { |n, v| o << "  localparam logic [31:0] #{n} = 32'd#{v};\n" }
      4.times { |i| o << "  localparam int PT_MIX#{i} = #{mix[i] || -1};\n" }
      { CI_PC_AT: Layout::CI_PC, CI_ARGC_AT: Layout::CI_ARGC, CI_N_AT: Layout::CI_N }.each { |n, v| o << "  localparam logic [5:0] #{n} = 6'd#{v};\n" }
      # 手順が a と b に使う読み元 (使わない物の配線を作らない)
      %i[a b].each { |n| o << "  localparam logic [63:0] USED_#{n.upcase} = 64'h#{format('%016x', @code.map { |i| i.fields[n] }.uniq.sum { |s| 1 << s })};\n" }
      o << table_function("const_at", 6, 64, @consts.map { |c| format("64'h%016x", c) })
      o << table_function("op_entry", 7, 12, dispatch.map { |e| "12'd#{e}" })
      o << table_function("prim_entry", 7, 12, prims(prim_names).map { |e| "12'd#{e}" })
      o << "  localparam logic [11:0] IRQ_ENTRY = 12'd#{@labels.fetch(:irq)};\n"
      fmt = Ops::FORMATS
      kinds = %w[Z B BB BBB BS BSS S W]
      o << table_function("op_format", 7, 3, Ops::NAMES.map { |n| "3'd#{kinds.index(fmt.fetch(n))}" })
      kinds.each_with_index { |kd, i| o << "  localparam logic [2:0] F_#{kd} = 3'd#{i};\n" }
      Ops::EXT.each { |n, e| o << "  localparam logic [7:0] OP_EXT#{e} = 8'd#{Ops::NAMES.index(n)};\n" }
      o << "endpackage\n"
    end

    def table_function(name, in_width, out_width, rows)
      "  function automatic logic [#{out_width - 1}:0] #{name}(input logic [#{in_width - 1}:0] i);\n    unique case (i)\n" +
        rows.each_with_index.map { |r, i| "      #{in_width}'d#{i}: #{name} = #{r};\n" }.join +
        "      default: #{name} = '0;\n    endcase\n  endfunction\n"
    end

    # 番地 → 一番近い手順の名前 (追う時の表示)
    def where(at)
      name, base = @labels.select { |_, v| v <= at }.max_by { |_, v| v }
      "#{name}+#{at - base} (#{@code[at]&.where})"
    end
  end
end

require_relative "ushare" # 上の表を使う
