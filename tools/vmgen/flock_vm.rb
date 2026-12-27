# 群れ (msl/flock.rb) を、生成した VM の中の Array#each につなぐ (Ruby コード)。mruby ソースコードもバイトコードも変えない。
#
# `ps.each { |p| ... }` が呼ばれた瞬間に、ブロックのバイトコードが登録した物と同じなら、物の欄を列に集め、一度に計算し、書き戻す。
# 答えは列に置いたままにし、次の命令が物を見るかもしれない時に初めて書き戻す (herd_flush)。each だけが続く間は、集めも書き戻しもしない。違うクラス、整数でない値、あふれ、同じ物の重複、凍結が 1 つでもあれば、**何も書かずに**降りて、いつもの 1 個ずつを初めから
#
# 同じ意味だと言えるための照合 (全部を走る時に見る。名前でなくバイトコードと、引いた結果で見る):
#   - ブロックと、埋め込んだメソッドの、バイトコードとシンボルの並び。登録する側は、その 1 個だけを同じ局所変数の並びの下で compile して作る
#   - メソッドは、物のクラスから今引いた物。attr_* は、読む @x の名前まで
#   - 配列と整数のメソッド (length、%、!= など) が、起動の直後のまま (再定義されていない)
# メソッドの引き直しは重いので、答えをメソッドの cache と同じ時期だけ覚える (MC_CLEAR で vm->gen が進む)。バイト列は毎回比べる (番地は使い回されるため)
require_relative "../fpga/rite"
require_relative "msl/flock"
require_relative "../vmbench/styles"

module VmGen
  class FlockVm
    L = FpgaV2::Layout
    Error = Flock::Error
    # 起動の直後のままであってほしいメソッド: [クラスの出所, 名前]。数字は値の tag
    PRISTINE = [[:array_class, %w[length size [] []=]], [:integer_class, %w[+ - * / % & | ^ << >> -@ == != < > <= >= === abs zero? positive? negative? even? odd? to_i to_f]],
                [5, %w[+ - * / -@ == != < > <= >= abs zero? positive? negative? to_i to_f]], [1, %w[!]], [2, %w[!]]].freeze

    Code = Struct.new(:iseq, :syms, :nregs, :pool) # pool は [tag, 64 bit の中身]
    # from: 名前のシンボルの番号を、どのコードの何番目のシンボルから知るか。kind: 0 本体のあるメソッド、1 attr_reader、2 attr_writer
    Method = Struct.new(:name, :from, :kind, :code, :ivar)
    One = Struct.new(:made, :codes, :methods, :fields, :outer, :consts, :props, :more)

    attr_reader :ones, :refused

    def initialize(sources)
      @ones = []
      @refused = []
      sources.each do |src|
        root = Prism.parse(src).value
        n = Flock.eaches(root).size
        Flock.classes(root).each_key { |k| n.times { |i| add(src, k, i) } }
      end
    end

    def add(src, klass, at)
      group = Flock.variants(src, klass, at: at, carry: true).map { |m| resolve(m) }
      key = group.map { |o| [o.made.c, o.codes, o.methods, o.consts, o.outer] }
      return if (@keys ||= []).include?(key)
      @keys << key
      group.each_with_index { |o, i| o.more = group.size - 1 - i } # 値の種類の違う兄弟が、後ろに何個並ぶか
      @ones.concat(group)
    rescue Error => e
      @refused << "#{klass} #{at}: #{e.message}"
    end

    # --- 登録するバイトコード
    def irep(src) = (@@ireps ||= {})[src] ||= Rite.parse(FpgaV2::Build.compile_source(src))
    def find(ir, path) = path.reduce(ir) { |i, k| i.reps.fetch(k) }

    def code(ir)
      raise Error, "the bytecode has a child or a handler" unless ir.reps.empty? && ir.catches.empty?
      pool = ir.pool.map { |k, a, b| k == :int ? [3, a & (2**64 - 1)] : k == :float ? [5, a << 32 | b] : raise(Error, "the bytecode has a #{k} in its pool") }
      raise Error, "a symbol without a name" if ir.syms.any?(&:nil?)
      Code.new(ir.iseq, ir.syms, ir.nregs, pool)
    end

    # each を囲む物 (外から) を、同じ局所変数の並びで作り直す
    def block_code(made)
      src = "nil.each #{made.each.block.slice}\n"
      path = [0]
      made.scopes.reverse_each do |s|
        ps = s.is_a?(Prism::ProgramNode) ? nil : s.parameters
        ps = ps.parameters if ps.is_a?(Prism::BlockParametersNode)
        given = ps ? ps.compact_child_nodes.filter_map { |p| p.name if p.respond_to?(:name) } : []
        src = (s.locals - given).map { |v| "#{v} = nil\n" }.join + src
        case s
        when Prism::DefNode then src = "def w#{"(#{ps.slice})" if ps}\n#{src}end\n"; path.unshift(0)
        when Prism::BlockNode then src = "w {#{" |#{ps.slice}|" if ps}\n#{src}}\n"; path.unshift(0)
        when Prism::ProgramNode then nil
        else raise Error, "each inside #{s.class}"
        end
      end
      code(find(irep(src), path))
    end

    # 外の変数 → [レジスタ, 段]。GETUPVAR の operand
    def outer(made, code)
      around = made.scopes.reverse
      # 引数の後ろに、書かれていないブロックの場所が 1 つあるかは、入れ物しだい。どちらかは、バイトコードの番号と合う方で決める
      place = lambda do |name, hidden|
        up = around.index { |s| s.locals.include?(name) } or raise Error, "#{name}: not found"
        at = around[up].locals.index(name)
        ps = around[up].is_a?(Prism::ProgramNode) ? nil : around[up].parameters
        ps = ps.parameters if ps.is_a?(Prism::BlockParametersNode)
        [at + 1 + (at >= (ps&.compact_child_nodes&.size || 0) ? hidden[up] : 0), up]
      end
      used = Rite.decode(code.iseq).filter_map { |i| i.operands[1, 2] if %w[GETUPVAR SETUPVAR].include?(i.name) }.uniq.sort
      fits = [0, 1].repeated_permutation(around.size).map { |hidden| (made.outer - made.consts.keys - made.props.keys).map { |name| place.(name, hidden) } }.uniq.select { |out| out.sort == used }
      raise Error, "outer variables do not match the bytecode: #{made.outer} #{used}" unless fits.size == 1
      # 定数は {番号、255}、外の物の欄は {番号、254}
      vars = fits[0].dup
      made.outer.map { |name| made.consts.key?(name) ? [made.consts.keys.index(name), 255] : made.props.key?(name) ? [made.props.keys.index(name), 254] : vars.shift }
    end

    def resolve(made)
      codes = [block_code(made)]
      methods = []
      made.uses.each do |kind, name, by, node| # by: 呼んだ側 (nil はブロック)
        c = by ? methods.find { |m| m.name == by && m.kind.zero? }.code : 0
        from = [c, codes[c].syms.index(name.b) || raise(Error, "#{name} is not in the bytecode of its caller")]
        next if methods.any? { |m| m.name == name }
        if kind == :method
          codes << code(find(irep("class W\n#{node.slice}\nend\n"), [0, 0]))
          methods << Method.new(name, from, 0, codes.size - 1, nil)
        else methods << Method.new(name, from, kind == :reader ? 1 : 2, nil, "@#{name.delete_suffix('=')}")
        end
      end
      # 欄のシンボルの番号の出所: [:code, コード, 何番目] か [:method, attr_* のメソッド]
      fields = made.fields.map do |f|
        c = codes.index { |x| x.syms.include?("@#{f}".b) }
        c ? [:code, c, codes[c].syms.index("@#{f}".b)] : [:method, methods.index { |m| m.ivar == "@#{f}" } || raise(Error, "@#{f}: nowhere")]
      end
      # 定数: それを読むコードと、その中の何番目のシンボルか
      consts = made.consts.map do |name, by|
        c = by ? methods.find { |m| m.name == by && m.kind.zero? }.code : 0
        [c, codes[c].syms.index(name.to_s.b) || raise(Error, "#{name} is not in the bytecode")]
      end
      # 外の物の欄: 物が何番目の外の変数か、欄の名前を持つ attr_* は何番目のメソッドか、書くか
      props = made.props.map { |_, (o, f, w)| [made.outer.index(o), methods.index { |m| m.ivar == "@#{f}" }, w ? 1 : 0] }
      One.new(made, codes, methods, fields, outer(made, codes[0]), consts, props)
    end

    # --- VM の側
    # Array#each のバイトコードの番地 → C の関数の番号。ついでに、起動の直後の表を写す
    def ireps(ref, number)
      ary = ref.r32(L::IMG.fetch(:array_class) * L::WORD)
      each = ref.sym_id("each")
      v = ref.method_in(ary, each)
      @each = [each, v]
      @int_ops = %w[% >> << & | ^].map { |n| ref.sym_id(n) }
      @length, @aref = ref.sym_id("length"), ref.sym_id("[]")
      @pristine = PRISTINE.flat_map do |c, names|
        cls = c.is_a?(Symbol) ? ref.r32(L::IMG.fetch(c) * L::WORD) : ref.class_of(c, 0)
        names.map do |n|
          s = ref.sym_id(n)
          own = ref.method_owner(cls, s)
          raise "#{c} #{n} is not a method" if own.zero?
          [cls, s, ref.method_in(own, s)]
        end
      end
      # LCD.put: 引数が整数なら、firmware の中でも物に触らない (装置へ書くだけ)。[受け手、名前、起動の直後のメソッド] と、その間に走るバイトコードの範囲
      lcd = ref.r32(ref.iv_row(ref.r32(L::IMG.fetch(:object_class) * L::WORD), ref.sym_id("LCD")) + L::IV_VAL + 12)
      put = ref.sym_id("put")
      meta = ref.class_of(L::TAG_OBJ, lcd)
      val = ref.method_in(ref.method_owner(meta, put), put)
      int = ref.method_in(ref.r32(L::IMG.fetch(:object_class) * L::WORD), ref.sym_id("__fpga_as_int"))
      @lcd = [lcd, put, val]
      @quiet = [val, int].map { |m| ir = ref.r32((m & ~7) + L::P_BODY); at = ref.r32(ir + L::I_ISEQ); [at, at + ref.r32(ir + L::I_ILEN)] }
      # Array#each の中の yield の番地と、番号と要素のレジスタ (変な物だけを 1 個ずつにする時に、ここから続ける)
      ir = ref.r32((v & ~7) + L::P_BODY)
      at = ref.r32(ir + L::I_ISEQ)
      code = Rite.decode((0...ref.r32(ir + L::I_ILEN)).map { |i| ref.r8(at + i) }.pack("C*"))
      y = code.index { |i| i.name == "BLKCALL" }
      raise "Array#each has another shape" unless code[y + 1].name == "ADDILV" && code[y + 1].operands[2] == 1 && code.count { |i| i.name == "BLKCALL" } == 1
      @yield = [at + code[y].addr, code[y + 1].operands[0], code[y].operands[0]]
      # 定数が増えた、変わった時に呼ばれる firmware の関数。数えるだけで、中身はいつものバイトコードに任せる
      clear = ref.method_in(ref.r32(L::IMG.fetch(:object_class) * L::WORD), ref.sym_id("__fpga_const_cache_clear"))
      { ir => number, ref.r32((clear & ~7) + L::P_BODY) => number + 1 }
    end

    def bytes(s) = "{#{s.bytes.join(',')}}"

    def source
      wide = [8, *@ones.map { |o| o.fields.size }].max
      <<~C
        // --- 群れ (tools/vmgen/flock_vm.rb)
        // 外の配列。番地と長さ。undo は、書いた所の元の値 (途中でやめる時に戻す)
        typedef struct { uint32_t ptr, len; } herd_ary_t;
        typedef struct { uint32_t n, capa; struct { uint32_t at, t; uint64_t p; } *old; } herd_undo_t;
        static inline int64_t herd_get(const uint64_t *M, const herd_ary_t *a, int64_t i, int64_t *trap) {
          if (i < 0) i += a->len;
          if (UNLIKELY((uint64_t)i >= a->len || GETT(a->ptr + 16 * (uint32_t)i) != 3)) { *trap = 1; return 0; } // 長さの外は nil
          return (int64_t)GETP(a->ptr + 16 * (uint32_t)i);
        }
        static inline void herd_set(uint64_t *M, const herd_ary_t *a, int64_t i, int64_t v, herd_undo_t *undo, int64_t *trap) {
          if (i < 0) i += a->len;
          if (UNLIKELY(*trap || (uint64_t)i >= a->len || undo->n == undo->capa)) { *trap = 1; return; } // 長さの外は、配列が伸びる
          const uint32_t at = a->ptr + 16 * (uint32_t)i;
          undo->old[undo->n].at = at; undo->old[undo->n].t = GETT(at); undo->old[undo->n++].p = GETP(at);
          PUTV(at, 3, v);
        }
        static void herd_undo(uint64_t *M, herd_undo_t *undo, uint32_t to) { while (undo->n > to) { undo->n--; PUTV(undo->old[undo->n].at, undo->old[undo->n].t, undo->old[undo->n].p); } }
        typedef struct { uint32_t ilen, slen, nregs, plen; const uint8_t *iseq; const char *const *syms; const uint64_t (*pool)[2]; } herd_code_t;
        typedef struct { const char *name; uint32_t code, at, kind, body; const char *ivar; } herd_method_t; // code の at 番目のシンボルが名前。body は code の番号
        typedef struct { uint32_t code, at; } herd_field_t;   // code が 0xFFFF なら、at 番目のメソッド (attr_*) の @x
        typedef struct { uint32_t more, ncodes, nmethods, nfields, nwritten, nouter, ncarried, narrays, nconsts, nprops; const herd_code_t *codes; const herd_method_t *methods; const herd_field_t *fields; const uint8_t *written; const uint8_t (*outer)[2]; const uint8_t *carried; const uint8_t (*arrays)[2]; const herd_field_t *consts; const uint8_t (*props)[3]; const uint8_t *fkind, *okind;
                         unsigned (*run)(int64_t *const *in, int64_t *const *out, unsigned char *trap, int64_t *outer, unsigned n, uint64_t *M, const herd_ary_t *arys, herd_undo_t *undo); } herd_t; // props: 外の物の欄 {物は何番目の外の変数か、欄の名前を持つメソッド、書くか}。run は、前から何個できたかを返す。 carried: 書く外の変数。run が outer に入れて返す。arrays: {外の変数の番号、書くか}。fkind、okind: 欄と外の変数の値の tag (3 整数、5 小数)。more: 後ろに並ぶ、値の種類の違う兄弟の数
        #{@ones.each_with_index.map { |o, i| one(o, i) }.join}static const herd_t HERDS[] = {#{@ones.each_index.map { |i| row(@ones[i], i) }.join(",\n")}#{'{0}' if @ones.empty?}};
        #define NHERDS #{@ones.size}
        #define HERD_FIELDS #{wide}
        static const uint32_t PRISTINE[][3] = {#{@pristine.map { |r| "{#{r.join(',')}}" }.join(', ')}};
        #define LCD_PUT_CLASS #{@lcd[0]}u
        #define LCD_PUT_SYM #{@lcd[1]}u
        #define LCD_PUT #{@lcd[2]}u
        #define HERD_QUIET(pc) (#{@quiet.map { |a, b| "((pc) >= #{a}u && (pc) < #{b}u)" }.join(' || ')})
        #define EACH_YIELD #{@yield[0]}u
        #define EACH_INDEX #{@yield[1]}u
        #define EACH_VALUE #{@yield[2]}u
        #define ARRAY_EACH_SYM #{@each[0]}u
        #define ARRAY_EACH #{@each[1]}u
        #define HERD_INT_OP(s) (#{@int_ops.map { |s| "(s) == #{s}u" }.join(' || ')})
        #define LENGTH_SYM #{@length}u
        #define AREF_SYM #{@aref}u
        #{BODY}
      C
    end

    def one(o, i)
      n = o.made.name + "_#{i}"
      f = o.made.fields
      w = o.made.written
      body = o.made.fn.gsub(o.made.name, n)
      out = +"#{Rb2Msl::PRELUDE.sub('typedef long i64;', 'typedef int64_t i64;').sub('typedef unsigned long u64;', 'typedef uint64_t u64;') + Flock::REAL + "static inline f64 herd_real(int64_t x) { f64 r; memcpy(&r, &x, 8); return r; }\nstatic inline int64_t herd_bits(f64 x) { int64_t r; memcpy(&r, &x, 8); return r; }\n" if i.zero?}\n#{body}"
      out << "static unsigned #{n}_run(int64_t *const *in, int64_t *const *out, unsigned char *restrict trap, int64_t *outer, unsigned n, uint64_t *M, const herd_ary_t *arys, herd_undo_t *undo) {\n"
      real = ->(v) { o.made.kinds[v.to_sym] == :f ? "f64" : "int64_t" }
      f.each_with_index { |x, k| out << "  const #{real.("f_#{x}")} *restrict col_#{x} = (const #{real.("f_#{x}")} *)in[#{k}];\n" }
      w.each_with_index { |x, k| out << "  #{real.("f_#{x}")} *restrict new_#{x} = (#{real.("f_#{x}")} *)out[#{k}];\n" }
      # 書く外の変数は、機械のレジスタに置いて順に渡す
      c = o.made.carried.map { |x| o.made.outer.index(x) }
      args = o.made.args.gsub(/\bouter\[(\d+)\]/) { k = $1.to_i; c.include?(k) || real.("o_#{o.made.outer[k]}") == "f64" ? "c#{k}" : $& }
      o.made.outer.each_with_index { |x, k| real.("o_#{x}") == "f64" ? out << "  f64 c#{k} = herd_real(outer[#{k}]);\n" : (out << "  int64_t c#{k} = outer[#{k}];\n" if c.include?(k)) unless o.made.arrays.key?(x) || o.made.objects.include?(x) }
      ordered = !c.empty? || !o.made.arrays.empty?
      out << "  unsigned i;\n  for (i = 0; i < n; i++) {\n#{"    const uint32_t mark = undo->n;\n" unless o.made.arrays.empty?}    const struct S_#{n} r = #{n}(#{args});\n"
      # 順に回す時は、できない 1 個の手前で止まる (その 1 個が途中まで書いた分は戻す)。並べる時は、全部した後で印を見る
      out << "    if (UNLIKELY(r.trap)) { #{'herd_undo(M, undo, mark); ' unless o.made.arrays.empty?}break; }\n" if ordered
      out << w.map { |x| "    new_#{x}[i] = r.f_#{x};\n" }.join
      out << (ordered ? c.map { |k| "    c#{k} = r.o_#{o.made.outer[k]};\n" }.join : "    trap[i] = (unsigned char)r.trap;\n")
      out << "  }\n#{c.map { |k| "  outer[#{k}] = #{real.("o_#{o.made.outer[k]}") == 'f64' ? "herd_bits(c#{k})" : "c#{k}"};\n" }.join}"
      out << "  unsigned char any = 0;\n  for (i = 0; i < n; i++) any |= trap[i];\n  if (any) for (i = 0; !trap[i];) i++;\n" unless ordered
      out << "  return i;\n}\n"
      o.codes.each_with_index do |c, k|
        out << "static const uint8_t herd#{i}_i#{k}[] = #{bytes(c.iseq)};\nstatic const char *const herd#{i}_s#{k}[] = {#{c.syms.map(&:dump).join(', ')}#{'0' if c.syms.empty?}};\n"
        out << "static const uint64_t herd#{i}_p#{k}[][2] = {#{c.pool.empty? ? '{0}' : c.pool.map { |t, v| "{#{t}, #{v}ull}" }.join(', ')}};\n"
      end
      out << "static const herd_code_t herd#{i}_codes[] = {#{o.codes.each_with_index.map { |c, k| "{#{c.iseq.bytesize}, #{c.syms.size}, #{c.nregs}, #{c.pool.size}, herd#{i}_i#{k}, herd#{i}_s#{k}, herd#{i}_p#{k}}" }.join(', ')}};\n"
      out << "static const herd_method_t herd#{i}_methods[] = {#{o.methods.map { |m| "{#{m.name.dump}, #{m.from.join(', ')}, #{m.kind}, #{m.code || 0}, #{m.ivar ? m.ivar.dump : 0}}" }.join(', ')}#{'{0}' if o.methods.empty?}};\n"
      out << "static const herd_field_t herd#{i}_fields[] = {#{o.fields.map { |k, a, b| k == :code ? "{#{a}, #{b}}" : "{0xFFFF, #{a}}" }.join(', ')}};\n"
      out << "static const uint8_t herd#{i}_written[] = {#{w.map { |x| f.index(x) }.join(', ')}#{'0' if w.empty?}};\n"
      out << "static const uint8_t herd#{i}_outer[][2] = {#{o.outer.map { |r, u| "{#{r}, #{u}}" }.join(', ')}#{'{0}' if o.outer.empty?}};\n"
      out << "static const uint8_t herd#{i}_carried[] = {#{c.empty? ? 0 : c.join(', ')}};\n"
      tag = ->(v) { o.made.kinds[v] == :f ? 5 : 3 }
      out << "static const uint8_t herd#{i}_fkind[] = {#{f.map { |x| tag.(:"f_#{x}") }.join(', ')}}, herd#{i}_okind[] = {#{o.outer.empty? ? 0 : o.made.outer.map { |x| tag.(:"o_#{x}") }.join(', ')}};\n"
      out << "static const herd_field_t herd#{i}_consts[] = {#{o.consts.empty? ? '{0}' : o.consts.map { |c, k| "{#{c}, #{k}}" }.join(', ')}};\n"
      out << "static const uint8_t herd#{i}_props[][3] = {#{o.props.empty? ? '{0}' : o.props.map { |x| "{#{x.join(', ')}}" }.join(', ')}};\n"
      out << "static const uint8_t herd#{i}_arrays[][2] = {#{o.made.arrays.map { |a, x| "{#{o.made.outer.index(a)}, #{x ? 1 : 0}}" }.join(', ')}#{'{0}' if o.made.arrays.empty?}};\n"
    end

    def row(o, i)
      "{#{o.more}, #{o.codes.size}, #{o.methods.size}, #{o.fields.size}, #{o.made.written.size}, #{o.outer.size}, #{o.made.carried.size}, #{o.made.arrays.size}, #{o.consts.size}, #{o.props.size}, herd#{i}_codes, herd#{i}_methods, herd#{i}_fields, herd#{i}_written, herd#{i}_outer, herd#{i}_carried, herd#{i}_arrays, herd#{i}_consts, herd#{i}_props, herd#{i}_fkind, herd#{i}_okind, #{o.made.name}_#{i}_run}"
    end

    CALM = %w[NOP MOVE LOADL LOADI8 LOADINEG LOADI__1 LOADI_0 LOADI_1 LOADI_2 LOADI_3 LOADI_4 LOADI_5 LOADI_6 LOADI_7 LOADI16 LOADI32 LOADSYM LOADNIL LOADSELF LOADTRUE LOADFALSE
              GETUPVAR SETUPVAR GETCONST ENTER BLKPUSH BLKCALL RETURN RETSELF RETNIL RETTRUE RETFALSE JMP JMPIF JMPNOT JMPNIL ADD ADDI SUB SUBI ADDILV SUBILV MUL EQ LT LE GT GE BLOCK].freeze

    BODY = <<~C.gsub(/@(\w+)@/) { L.const_get($1).to_s }.gsub(/%(\w+)%/) { (L::IMG.fetch($1.to_sym) * L::WORD).to_s }.gsub(/&(\w+)&/) { L::TT.fetch($1.to_sym).to_s }
      #define HERD_CACHE 64
      #ifdef VM_TRACE
      #define HERD_WINDOW 4 // 検査では、範囲の境目を小さい配列でも踏む
      #else
      #define HERD_WINDOW 64
      #endif
      typedef struct { uint32_t gen, irep, cls, herd, syms[16], fields[HERD_FIELDS], consts[16][2], props[16], known[16], ctag[16]; int64_t value[16]; } herd_seen_t; // consts: {読むコード、名前}。value は、定数の cache で 1 度見た値。known が vm->consts + 1 の間だけ正しい
      // herd は番号 + 1。0 は「群れではない」
      // ary、ptr、len、cls: 列に載っている群れ (vm->live の時)。載せた欄は nf 個で、sym が欄の名前、cur が今の値の列、alt が次の答えの書き先、dirty は物へまだ書き戻していない欄。違う each でも、同じ配列なら使い回す
      typedef struct { herd_seen_t seen[HERD_CACHE]; uint32_t gen, ary, ptr, len, cls, nf, sym[HERD_FIELDS]; uint8_t kind[HERD_FIELDS]; int dirty[HERD_FIELDS], unique, frozen; int64_t *cur[HERD_FIELDS], *alt[HERD_FIELDS]; int64_t *cols; uint32_t *rows; unsigned char *trap; uint64_t *marks; herd_undo_t undo; uint32_t capa; } herd_work_t;
      static _Thread_local herd_work_t herd_work; // 途中の物だけ。覚えは VM の走り始めに捨てる (別の VM の、同じ番地の別の物に当たらないように)
      static void herd_start(void) { memset(herd_work.seen, 0, sizeof herd_work.seen); }

      // tools/fpga/v2/ref.rb の table_get、method_in、method_owner と同じ
      static int herd_table(const uint64_t *M, uint32_t t, uint32_t sym, uint32_t *v) {
        if (!t) return 0;
        const uint32_t capa = (uint32_t)LD32C(t + @MT_CAPA@), rows = (uint32_t)LD32C(t + @MT_ROWS@);
        for (uint32_t i = sym & (capa - 1), k = 0; k < capa; k++, i = (i + 1) & (capa - 1)) {
          const uint32_t s = (uint32_t)LD32C(rows + i * @MT_ENTRY@);
          if (s == @MT_EMPTY@u) return 0;
          if (s == sym) { *v = (uint32_t)LD32C(rows + i * @MT_ENTRY@ + 4); return 1; }
        }
        return 0;
      }
      static uint32_t herd_method(const uint64_t *M, uint32_t cls, uint32_t sym) {
        for (; cls; cls = (uint32_t)LD32C(cls + @C_SUPER@)) {
          uint32_t v;
          if (!herd_table(M, (uint32_t)LD32C(cls + @C_MT@), sym, &v) && !herd_table(M, (uint32_t)LD32C(cls + @C_ROM@), sym, &v)) continue;
          if (v != @MT_REMOVED@) return v;
        }
        return 0;
      }
      static int herd_name(const uint64_t *M, uint32_t sym, const char *name) {
        const uint32_t at = (uint32_t)LD32C(%symtbl%) + sym * 8, p = (uint32_t)LD32C(at), n = (uint32_t)LD32C(at + 4);
        for (uint32_t i = 0; i < n; i++) if (!name[i] || LD8C(p + i) != (uint8_t)name[i]) return 0;
        return !name[n];
      }
      static int herd_same_bytes(const uint64_t *M, uint32_t irep, const herd_code_t *c) {
        if (LD32C(irep + @I_ILEN@) != c->ilen || LD16C(irep + @I_NREGS@) != c->nregs) return 0;
        const uint32_t at = (uint32_t)LD32C(irep + @I_ISEQ@);
      #ifdef MEM_BYTES
        return !memcmp((const u8a *)M + at, c->iseq, c->ilen);
      #else
        for (uint32_t i = 0; i < c->ilen; i++) if (LD8C(at + i) != c->iseq[i]) return 0;
        return 1;
      #endif
      }
      static int herd_same_code(const uint64_t *M, uint32_t irep, const herd_code_t *c) {
        if (!herd_same_bytes(M, irep, c) || LD32C(irep + @I_CLEN@) || LD32C(irep + @I_PLEN@) != c->plen || LD32C(irep + @I_RLEN@) || LD32C(irep + @I_SLEN@) != c->slen) return 0;
        for (uint32_t i = 0; i < c->slen; i++) if (!herd_name(M, (uint32_t)LD32C(LD32C(irep + @I_SYMS@) + 4 * i), c->syms[i])) return 0;
        for (uint32_t i = 0; i < c->plen; i++) { const uint32_t p = (uint32_t)LD32C(irep + @I_POOL@) + 16 * i; if (GETT(p) != c->pool[i][0] || GETP(p) != c->pool[i][1]) return 0; }
        return 1;
      }
      static uint32_t herd_sym(const uint64_t *M, uint32_t irep, uint32_t i) { return (uint32_t)LD32C(LD32C(irep + @I_SYMS@) + 4 * i); }

      // このブロックとクラスの組が、登録した群れのどれかと同じ意味か。答えを s に
      static __attribute__((noinline)) void herd_find(uint64_t *M, uint32_t irep, uint32_t cls, herd_seen_t *s) {
        s->herd = 0;
        if (herd_method(M, (uint32_t)LD32C(%array_class%), ARRAY_EACH_SYM) != ARRAY_EACH) return;
        for (uint32_t i = 0; i < sizeof PRISTINE / sizeof *PRISTINE; i++) if (herd_method(M, PRISTINE[i][0], PRISTINE[i][1]) != PRISTINE[i][2]) return;
        for (uint32_t h = 0; h < NHERDS; h += HERDS[h].more + 1) {
          const herd_t *d = &HERDS[h];
          uint32_t at[16], ivar[16], i;
          if (d->ncodes > 16 || d->nmethods > 16 || d->nconsts > 16 || d->nprops > 16 || d->codes[0].slen > 16 || !herd_same_code(M, irep, &d->codes[0])) continue;
          at[0] = irep;
          for (i = 0; i < d->nmethods; i++) { // 呼ぶ側が先に並んでいる
            const herd_method_t *m = &d->methods[i];
            const uint32_t v = herd_method(M, cls, herd_sym(M, at[m->code], m->at)), proc = v & ~7u;
            if (!proc || (v & 3)) break; // 無い、または public でない
            const uint32_t flags = (uint32_t)LD32C(proc + @P_FLAGS@), body = (uint32_t)LD32C(proc + @P_BODY@);
            if (flags & @PROC_ALIAS@) break;
            if (m->kind) { if ((flags & 3) != m->kind + 1 || !herd_name(M, body, m->ivar)) break; ivar[i] = body; }
            else { if ((flags & 3) != 0 || !herd_same_code(M, body, &d->codes[m->body])) break; at[m->body] = body; }
          }
          if (i < d->nmethods) continue;
          for (i = 0; i < d->nfields; i++) s->fields[i] = d->fields[i].code == 0xFFFF ? ivar[d->fields[i].at] : herd_sym(M, at[d->fields[i].code], d->fields[i].at);
          for (i = 0; i < d->nconsts; i++) { s->known[i] = 0; s->consts[i][0] = at[d->consts[i].code]; s->consts[i][1] = herd_sym(M, at[d->consts[i].code], d->consts[i].at); }
          for (i = 0; i < d->nprops; i++) s->props[i] = ivar[d->props[i][1]];
          for (i = 0; i < d->codes[0].slen; i++) s->syms[i] = herd_sym(M, irep, i);
          s->herd = h + 1;
          return;
        }
      }

      // 物 o の欄の値の番地 (無ければ 0)
      static uint32_t herd_iv(const uint64_t *M, uint32_t o, uint32_t sym) {
        const uint32_t t = (uint32_t)LD32C(o + @O_IV@);
        if (!t) return 0;
        const uint32_t vars = (uint32_t)LD32C(t + @MT_CAPA@), rows = (uint32_t)LD32C(t + @MT_ROWS@);
        for (uint32_t k = sym & (vars - 1), n = 0; n < vars; n++, k = (k + 1) & (vars - 1)) {
          const uint32_t e = (uint32_t)LD32C(rows + k * @IV_ENTRY@);
          if (e == sym) return rows + k * @IV_ENTRY@ + @IV_VAL@;
          if (e == @MT_EMPTY@u) return 0;
        }
        return 0;
      }
      static int herd_room(uint32_t n) {
        herd_work_t *w = &herd_work;
        if (n <= w->capa) return 1;
        uint32_t c = w->capa ? w->capa : 256;
        while (c < n) c *= 2;
        free(w->cols); free(w->rows); free(w->trap);
        w->cols = malloc((size_t)c * 8 * 2 * HERD_FIELDS); w->rows = malloc((size_t)c * 4 * HERD_FIELDS); w->trap = malloc(c);
        if (!w->marks) w->marks = calloc((1u << 27) / @SLOT@ / 64, 8);
        w->capa = w->cols && w->rows && w->trap && w->marks ? c : 0;
        return w->capa != 0;
      }

      // 列にある答えを、物へ書き戻す。整数なので、GC の write barrier は要らない
      static __attribute__((noinline)) void herd_flush(vm_t *vm, uint64_t *M) {
        if (!vm->live) return;
        const herd_work_t *const w = &herd_work;
        for (uint32_t f = 0; f < w->nf; f++) {
          if (!w->dirty[f]) continue;
          const uint32_t *const at = w->rows + (size_t)w->capa * f;
          const int64_t *const from = w->cur[f];
          for (uint32_t i = 0; i < w->len; i++) ST64C(at[i] + 8, from[i]);
        }
        vm->live = 0;
        vm->herd_flushes++;
      }
      // 答えが列にある間に、書き戻さずに走らせてよい命令か。物の欄を読まない、配列を変えない、GC も C の関数も呼ばない物だけ。
      // 足りずに罠へ落ちても、罠の firmware が記憶を読む前に、必ず SSEND を通る (そこで書き戻す)
      static int herd_calm(const uint64_t *M, uint64_t w, uint64_t syms, uint64_t base, uint32_t pc, uint32_t gen) {
        if (HERD_QUIET(pc)) return 1; // LCD.put の中。下の SEND を通って来た時だけ、ここに居る
        const uint32_t v = (uint32_t)(base + (w >> 48 & 255) * 16);
        switch (w >> 56 & 127) {
        #{CALM.map { |n| "case #{FpgaV2::Ops::NUM.fetch(n)}:" }.join(' ')} return 1;
        case #{FpgaV2::Ops::NUM.fetch('SENDB')}: return LD32C(syms + (w >> 40 & 255) * 4) == ARRAY_EACH_SYM; // 中身は herd_each が見る
        // 普通の配列の要素を、整数の番号で。物の欄には触らない。書くのは、列に載っている配列でない時だけ
        case #{FpgaV2::Ops::NUM.fetch('GETIDX')}: case #{FpgaV2::Ops::NUM.fetch('SETIDX')}: {
          if (GETT(v) != 7 || GETT(v + 16) != 3) return 0;
          const uint32_t a = (uint32_t)GETP(v);
          return (LD32C(a + @H_FLAGS@) & 255) == &ARRAY& && LD32C(a + @H_CLASS@) == LD32C(%array_class%) && ((w >> 56 & 127) == #{FpgaV2::Ops::NUM.fetch('GETIDX')} || a != herd_work.ary);
        }
        case #{FpgaV2::Ops::NUM.fetch('SEND')}:
          // 整数どうしの % >> など。起動の直後のメソッドのままの間は、整数を見るだけ
          if (herd_work.gen == gen && (w >> 32 & 255) == 1 && GETT(v) == 3 && GETT(v + 16) == 3) {
            const uint32_t name = (uint32_t)LD32C(syms + (w >> 40 & 255) * 4);
            return HERD_INT_OP(name);
          }
          return (w >> 32 & 255) == 3 && LD32C(syms + (w >> 40 & 255) * 4) == LCD_PUT_SYM && GETT(v) == 7 && GETP(v) == LCD_PUT_CLASS &&
                         GETT(v + 16) == 3 && GETT(v + 32) == 3 && GETT(v + 48) == 3 && herd_method(M, (uint32_t)LD32C(LCD_PUT_CLASS + @H_CLASS@), LCD_PUT_SYM) == LCD_PUT;
        // Array#each の中の length と [] (each の中の each が、外の each へ戻って、また来るまで)。普通の配列で、メソッドが起動の直後のままの間
        case #{FpgaV2::Ops::NUM.fetch('SSEND0')}: case #{FpgaV2::Ops::NUM.fetch('SSEND')}: {
          if (herd_work.gen != gen || GETT(base) != 7) return 0;
          const uint32_t a = (uint32_t)GETP(base), name = (uint32_t)LD32C(syms + (w >> 40 & 255) * 4);
          if ((LD32C(a + @H_FLAGS@) & 255) != &ARRAY& || LD32C(a + @H_CLASS@) != LD32C(%array_class%)) return 0;
          return (w >> 56 & 127) == #{FpgaV2::Ops::NUM.fetch('SSEND0')} ? name == LENGTH_SYM : name == AREF_SYM && (w >> 32 & 255) == 1 && GETT(v + 16) == 3;
        }
        default: return 0;
        }
      }
      // 今の命令が書き戻しを待てるかを、命令ごとに見る仕掛け。時刻の割り込みの数 (left) を負にしておき、本当の数は S->left に。だから普段の費用は無い
      #define HERD_LEFT (-(1 << 30))
      #define HERD_ARM() do { if (UNLIKELY(vm->live) && left > HERD_LEFT) { S->left = left; left = HERD_LEFT; } } while (0)
      // 配列 ary の from 番目から、多くて most 個を群れとして。前から何個できたかを返す (残りの初めの 1 個は、群れにできない物)。
      // whole なら、終わりまで全部できた時だけ (できなければ何も書かずに 0)。答えは列に置いたままにする。whole でなければ、できた分をすぐ物へ
      static uint32_t herd_span(vm_t *vm, uint64_t *M, uint32_t ary, uint32_t blk, uint32_t from, uint32_t most, int whole) {
        herd_work_t *const w = &herd_work;
        if ((LD32C(ary + @H_FLAGS@) & 255) != &ARRAY& || LD32C(ary + @H_CLASS@) != LD32C(%array_class%) || (LD32C(blk + @H_FLAGS@) & 255) != &PROC& || (LD32C(blk + @P_FLAGS@) & 3)) return 0;
        const uint32_t all = (uint32_t)LD32C(ary + @A_LEN@), ptr = (uint32_t)LD32C(ary + @A_PTR@) + 16 * from;
        if (from >= all || GETT(ptr) != 7 || (LD32C(GETP(ptr) + @H_FLAGS@) & 255) != &OBJECT&) return 0;
        uint32_t len = all - from < most ? all - from : most; // できないと分かった所で縮む
        const uint32_t irep = (uint32_t)LD32C(blk + @P_BODY@), cls = (uint32_t)LD32C(GETP(ptr) + @H_CLASS@);
        herd_seen_t *const s = &w->seen[(irep >> 3 ^ cls >> 6) % HERD_CACHE];
        if (s->gen != vm->gen + 1 || s->irep != irep || s->cls != cls) { s->gen = vm->gen + 1; s->irep = irep; s->cls = cls; herd_find(M, irep, cls, s); }
        int same = whole && vm->live && w->ary == ary && w->ptr == ptr && w->len == len && w->cls == cls;
        if (!same) herd_flush(vm, M);
        if (!s->herd) return 0;
        const herd_t *d = &HERDS[s->herd - 1];
        if (!herd_same_bytes(M, irep, &d->codes[0]) || LD32C(irep + @I_SLEN@) != d->codes[0].slen) return 0;
        for (uint32_t i = 0; i < d->codes[0].slen; i++) if (herd_sym(M, irep, i) != s->syms[i]) return 0;

        // 外の変数 (ref.rb の uvenv と getupvar)
        int64_t outer[16];
        uint32_t outer_at[16], outer_env[16];
        uint32_t otag[16];
        herd_ary_t arys[16];
        if (d->nouter > 16) return 0;
        for (uint32_t i = 0; i < d->nouter; i++) {
          if (d->outer[i][1] == 255) { // 定数 (ref.rb の getconst)。cache に無ければできない: 1 個ずつの道が 1 度読めば入る
            const uint32_t *const c = s->consts[d->outer[i][0]], e = %const_cache% + (((c[0] >> 3) + c[1]) & (@CONST_CACHE_SIZE@ - 1)) * @CONST_CACHE_ROW@;
            const uint32_t k = d->outer[i][0];
            if (LD32C(e) == c[0] && LD32C(e + 4) == c[1]) { s->ctag[k] = GETT(e + 8); s->value[k] = (int64_t)GETP(e + 8); s->known[k] = vm->consts + 1; }
            else if (s->known[k] != vm->consts + 1) return 0; // cache は 16 行だけなので、ほかの定数に追い出されていることがある
            outer[i] = s->value[k]; otag[i] = s->ctag[k];
            continue;
          }
          if (d->outer[i][1] == 254) { // 外の物の欄。物は、前に出て来た外の変数。同じクラスの普通の物だけ (メソッドは、そのクラスで引いてある)
            const uint8_t *const r = d->props[d->outer[i][0]];
            const uint32_t o = (uint32_t)outer[r[0]], name = s->props[d->outer[i][0]];
            if (otag[r[0]] != 7 || (LD32C(o + @H_FLAGS@) & 255) != &OBJECT& || LD32C(o + @H_CLASS@) != cls || (r[2] && (LD32C(o + @H_FLAGS@) & @H_FROZEN@))) return 0;
            // その欄が列にもあるなら: まだ書き戻していない答えは物へ。これから書く欄の列は、古くなるので捨てる
            for (uint32_t g = 0; vm->live && g < w->nf; g++) if (w->sym[g] == name && (w->dirty[g] || r[2])) { herd_flush(vm, M); same = 0; }
            const uint32_t at = herd_iv(M, o, name);
            if (!at) return 0;
            otag[i] = GETT(at); outer[i] = (int64_t)GETP(at); outer_at[i] = at; outer_env[i] = 0;
            continue;
          }
          uint32_t pr = blk;
          for (uint32_t up = d->outer[i][1]; up && pr; up--) pr = (uint32_t)LD32C(pr + @P_UPPER@);
          if (!pr || !(LD32C(pr + @P_FLAGS@) & @PROC_ENVSET@)) return 0;
          const uint32_t e = (uint32_t)LD32C(pr + @P_ENV@);
          if (!e || d->outer[i][0] >= ((LD32C(e + @H_FLAGS@) >> @H_FLAGS_SHIFT@) & 255)) return 0;
          const uint32_t at = (uint32_t)LD32C(e + @E_STACK@) + 16 * d->outer[i][0];
          otag[i] = GETT(at);
          outer[i] = (int64_t)GETP(at); outer_at[i] = at; outer_env[i] = e;
        }

        // 外の配列 (ref.rb の getidx と setidx)。書く配列は、凍っていない事と、今回している配列でない事も
        for (uint32_t k = 0; k < d->narrays; k++) {
          const uint32_t o = d->arrays[k][0], a = (uint32_t)outer[o];
          if (otag[o] != 7 || (LD32C(a + @H_FLAGS@) & 255) != &ARRAY& || LD32C(a + @H_CLASS@) != LD32C(%array_class%)) return 0;
          if (d->arrays[k][1] && (a == ary || (LD32C(a + @H_FLAGS@) & @H_FROZEN@))) return 0;
          arys[k] = (herd_ary_t){(uint32_t)LD32C(a + @A_PTR@), (uint32_t)LD32C(a + @A_LEN@)};
          otag[o] = 3; // 配列は済み
        }
        for (uint32_t k = 0; k < d->nprops; k++) otag[d->props[k][0]] = 3; // 外の物も済み (欄の方で見た)
        // 値の種類の合う兄弟を、最初の物の欄と、外の変数から選ぶ (兄弟は、種類と計算のほかは同じ)
        for (uint32_t v = d->more;; v--, d++) {
          uint32_t k = 0;
          while (k < d->nouter && d->okind[k] == otag[k]) k++;
          if (k == d->nouter) {
            for (k = 0; k < d->nfields; k++) { const uint32_t at = herd_iv(M, (uint32_t)GETP(ptr), s->fields[k]); if (!at || GETT(at) != d->fkind[k]) break; }
            if (k == d->nfields) break;
          }
          if (!v) return 0;
        }
        if (d->narrays && w->undo.capa < 4 * len + 64) {
          free(w->undo.old);
          w->undo.capa = 4 * len + 64;
          if (!(w->undo.old = malloc(w->undo.capa * sizeof *w->undo.old))) { w->undo.capa = 0; return 0; }
        }
        w->undo.n = 0;

        // この each の欄が、もう列に載っているか。無い欄だけを集める
        const uint32_t nf = d->nfields;
        uint32_t slot[HERD_FIELDS], miss[HERD_FIELDS], nm, have;
        again:
        have = same ? w->nf : 0;
        nm = 0;
        for (uint32_t f = 0; f < nf; f++) {
          uint32_t g = 0;
          while (g < have && w->sym[g] != s->fields[f]) g++;
          if (g < have && w->kind[g] != d->fkind[f]) { herd_flush(vm, M); same = 0; goto again; }
          if (g == have) { g = have + nm; miss[nm++] = f; }
          slot[f] = g;
        }
        if (have + nm > HERD_FIELDS) { herd_flush(vm, M); same = 0; goto again; }
        if (!same) { if (!herd_room(len)) return 0; w->unique = w->frozen = 0; }
        const uint32_t capa = w->capa;
        uint32_t i;
        // 集める。欄の行の位置は、前の物と同じ所から見る (同じクラスなら、たいてい同じ)
        if (!same || nm) {
          uint32_t hint[HERD_FIELDS] = {0}, last = 0;
          int rising = 1, frozen = 0;
          for (i = 0; i < len; i++) {
            if (GETT(ptr + 16 * i) != 7) break;
            const uint32_t o = (uint32_t)GETP(ptr + 16 * i);
            const uint64_t head = LD64C(o + @H_CLASS@); // クラスと flags
            if ((uint32_t)(head >> 32) != cls || (head & 255) != &OBJECT&) break;
            if ((head & @H_FROZEN@) && d->nwritten) break;
            frozen |= (head & @H_FROZEN@) != 0;
            rising &= o > last;
            last = o;
            const uint32_t t = (uint32_t)LD32C(o + @O_IV@);
            if (!t) break;
            const uint32_t vars = (uint32_t)LD32C(t + @MT_CAPA@), rows = (uint32_t)LD32C(t + @MT_ROWS@);
            uint32_t m;
            for (m = 0; m < nm; m++) {
              const uint32_t name = s->fields[miss[m]];
              uint32_t k = hint[m];
              if (UNLIKELY(k >= vars || LD32C(rows + k * @IV_ENTRY@) != name)) {
                uint32_t tries = 0;
                for (k = name & (vars - 1); tries < vars; tries++, k = (k + 1) & (vars - 1)) {
                  const uint32_t e = (uint32_t)LD32C(rows + k * @IV_ENTRY@);
                  if (e == name) break;
                  if (e == @MT_EMPTY@u) tries = vars;
                }
                if (tries >= vars) break;
                hint[m] = k;
              }
              const uint32_t at = rows + k * @IV_ENTRY@ + @IV_VAL@;
              if (GETT(at) != d->fkind[miss[m]]) break;
              w->cols[(size_t)capa * (have + m) + i] = (int64_t)GETP(at);
              w->rows[(size_t)capa * (have + m) + i] = at;
            }
            if (m < nm) break;
          }
          if (i < len) { if (whole || !i) { herd_flush(vm, M); return 0; } len = i; }
          if (!same) { w->unique = rising; w->frozen = frozen; }
        }
        // 書く each だけの条件: 凍結した物が無い。同じ物が 2 度無い (2 度目は 1 度目の答えを読むはず)。番地が増える一方なら重複は無い
        if (d->nwritten) {
          uint32_t twice = 0;
          if (!w->unique) {
              uint32_t seen = 0;
              for (; seen < len && !twice; seen++) { const uint32_t b = (uint32_t)GETP(ptr + 16 * seen) / @SLOT@; twice = w->marks[b >> 6] >> (b & 63) & 1; w->marks[b >> 6] |= 1ull << (b & 63); }
              for (i = 0; i < seen; i++) w->marks[(uint32_t)GETP(ptr + 16 * i) / @SLOT@ >> 6] = 0;
              w->unique = !twice;
              if (twice && !whole) { len = seen - 1; twice = 0; } // 2 度目の手前まで。続きは次の範囲で
            }
            if (twice || w->frozen) { herd_flush(vm, M); return 0; }
        }

        // 新しく集めた列は、計算の前に載せてよい (物と同じ値で、dirty でない)。場所は、使い回しで入れ替わった後の空きを使わないよう、欄の番号で決まる 2 枚
        for (uint32_t m = 0; m < nm; m++) { const uint32_t g = have + m; w->sym[g] = s->fields[miss[m]]; w->kind[g] = d->fkind[miss[m]]; w->dirty[g] = 0; w->cur[g] = w->cols + (size_t)capa * g; w->alt[g] = w->cols + (size_t)capa * (HERD_FIELDS + g); }
        w->nf = have + nm;
        w->ary = ary; w->ptr = ptr; w->len = len; w->cls = cls; w->gen = vm->gen; // gen: 配列のメソッドが元のままだと確かめた時
        vm->live = 1;
        int64_t *in[HERD_FIELDS], *to[HERD_FIELDS];
        for (uint32_t f = 0; f < nf; f++) in[f] = w->cur[slot[f]];
        for (uint32_t k = 0; k < d->nwritten; k++) to[k] = w->alt[slot[d->written[k]]];
        const uint32_t done = d->run(in, to, w->trap, outer, len, M, arys, &w->undo);
        if (done < len && (whole || !done)) { herd_undo(M, &w->undo, 0); herd_flush(vm, M); vm->live = 0; return 0; } // 列にある、前の each までの答えを返してから
        // 書く外の変数 (ref.rb の setupvar。env への write barrier も)
        for (uint32_t k = 0; k < d->ncarried; k++) {
          const uint32_t o = d->carried[k];
          val_t none;
          PUTV(outer_at[o], d->okind[o], outer[o]);
          if (outer_env[o] && (LD32C(outer_env[o] + @H_FLAGS@) >> @H_COLOR_SHIFT@ & 7) == @GC_BLACK@ && !n___fpga_write_barrier(vm, M, V(0, 0), V(3, outer_env[o]), &none)) LOST();
        }
        for (uint32_t k = 0; k < d->nwritten; k++) { const uint32_t f = slot[d->written[k]]; int64_t *const t = w->cur[f]; w->cur[f] = w->alt[f]; w->alt[f] = t; w->dirty[f] = 1; }
        if (!whole) { w->len = done; herd_flush(vm, M); }
        vm->herd_runs++; vm->herd_objects += done;
        return done;
      }

      // Array#each。ブロックは引数の後ろ (v + 16)。全部を群れにできなければ、いつもの each を始めさせて、その中の yield で続ける (herd_part)
      static int herd_each(vm_t *vm, uint64_t *M, uint32_t v, uint32_t n, val_t *out) {
        const uint32_t ci = vm->ci;
        vm->ci = 0;
        vm->part = 0;
        if (!ci || n || vm->herd_off || GETT(v) != 7 || GETT(v + 16) != 7) return 0;
        const uint32_t ary = (uint32_t)GETP(v), blk = (uint32_t)GETP(v + 16);
        if (!herd_span(vm, M, ary, blk, 0, 0xFFFFFFFF, 1)) { herd_flush(vm, M); vm->part = ary; vm->part_window = HERD_WINDOW; vm->part_tries = vm->part_done = 0; vm->herd_gave_up++; return 0; }
        // each から戻る時に、渡したブロックを「作った枠の外」にする印 (ref.rb の cipop)
        const uint32_t pf = (uint32_t)LD32C(blk + @P_FLAGS@), below = (uint32_t)LD32C(ci + @CI_U@);
        if (!(pf & @PROC_STRICT@) && (pf & @PROC_ENVSET@) && below && (LD32C(below + @H_FLAGS@) & 255) == &ENV& && LD32C(blk + @P_ENV@) == below) ST32C(blk + @P_FLAGS@, pf | @PROC_ORPHAN@);
        *out = V(7, ary);
        return 1;
              }

        static int herd_const_clear(vm_t *vm, uint64_t *M, uint32_t v, uint32_t n, val_t *out) { vm->consts++; return 0; }

      // Array#each の yield の所。今の番号から、群れにできるだけ進める。base は each の枠のレジスタ
        // 0: 今の物は 1 個ずつ (いつもの yield へ。番号は進んでいることがある)、1: 終わりまで済んだ
        static __attribute__((noinline)) int herd_part(vm_t *vm, uint64_t *M, uint32_t base) {
          const uint32_t at = base + 16 * EACH_INDEX, val = base + 16 * EACH_VALUE;
          if (GETP(base) != vm->part || GETT(base) != 7 || GETT(at) != 3 || GETT(val) != 7) return 0;
          const uint32_t ary = vm->part, len = (uint32_t)LD32C(ary + @A_LEN@), start = (uint32_t)GETP(at);
          uint32_t i = start;
          while (i < len) {
            const uint32_t most = vm->part_window, done = herd_span(vm, M, ary, (uint32_t)GETP(val), i, most, 0);
            i += done;
            vm->part_tries++; vm->part_done += done;
            // 失敗した所までの仕事は捨てるので、幅は、うまくいった時だけ倍に。進まないままなら、この each ではあきらめる
            if (done == most) { if (most < 1u << 20) vm->part_window = most * 2; continue; }
            vm->part_window = done < 8 ? 16 : done * 2;
            if (!done) break;
          }
          if (vm->part_tries >= 16 && vm->part_done < 8 * vm->part_tries) vm->part = 0;
          if (i == start) return 0;
          if (i < len) {
            const uint32_t e = (uint32_t)LD32C(ary + @A_PTR@) + 16 * i, t = GETT(e);
            const uint64_t p = GETP(e);
            PUTV(at, 3, i); PUTV(val + 16, t, p);
            PART_SKIPPED(0, i - start + 1);
            return 0;
          }
          PUTV(at, 3, len - 1); PUTV(val, 0, 0);
          PART_SKIPPED(val, len - start);
          return 1;
        }
    C
  end
end
