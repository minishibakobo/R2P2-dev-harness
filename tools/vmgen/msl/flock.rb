# 群れ: `ps.each { |p| ... }` を、1 個ずつでなく「全部に、この仕事を」として、欄の列の計算に変える (Ruby コード、CRuby と Prism で走る)。
# 書く側の mruby ソースコードは変えない: 普通のクラス、@x、attr_accessor、each、メソッド呼び出し。注釈も要らない。
#
# 出す物は 1 個分の関数 (欄の今の値と、外の変数の値 → 欄の次の値と、やり直しの印)。本体は C99、C++17、Metal に共通 (rb2msl.rb の Ranges と Emit)。
#
# 群れとして扱ってよいのは、1 個の仕事がほかの 1 個に関わらない時だけ。本体から言えなければ Error (行つき)。黙って別の意味にしない:
#   触ってよい物: その物の欄、局所変数、外の変数を読む事。だめな物: 外の変数へ書く (carry: true なら、並べずに順に回す約束で許す。外の配列の要素を読み書きするのも同じ)、ほかの物を触る、出力、確保、順番に頼る事
# 走らせる時に確かめる物 (Herd#each): 全部が同じクラス、同じ物が 2 度入っていない
#
# 1 個ずつの時と同じに見えるための決まり:
#   欄の値が Integer でない、64 bit をあふれる、0 で割る → その 1 個だけ、元のブロックでやり直す (答えも例外も、元の Ruby が決める)
#   新しい値は別の列に書き、終わりに確定する。やり直しが例外を出したら、その番号より後ろは確定しない (1 個ずつなら、まだ走っていない)
require "prism"
require_relative "rb2msl"

module Flock
  Error = Rb2Msl::Error

  # クラスの中身: 欄を読む・書くだけのメソッドと、本体のあるメソッド
  Klass = Struct.new(:name, :readers, :writers, :methods)

  module_function

  def classes(root)
    out = {}
    walk(root) do |n|
      next unless n.is_a?(Prism::ClassNode)
      k = out[n.constant_path.slice] ||= Klass.new(n.constant_path.slice, [], [], {})
      (n.body&.body || []).each do |s|
        if s.is_a?(Prism::DefNode) && s.receiver.nil? 
          k.methods[s.name] = s
          k.readers.delete(s.name) # 後から書いた def が勝つ
          k.writers.delete(s.name.to_s.chomp("=").to_sym) if s.name.end_with?("=")
        elsif s.is_a?(Prism::CallNode) && s.receiver.nil? && %i[attr_accessor attr_reader attr_writer].include?(s.name)
          names = s.arguments.arguments.map { |a| a.unescaped.to_sym }
          names.each { |x| k.methods.delete(x) unless s.name == :attr_writer }
          k.readers.concat(names) unless s.name == :attr_writer
          k.writers.concat(names) unless s.name == :attr_reader
        end
      end
    end
    out
  end

  def walk(node, &) = (yield node; node.compact_child_nodes.each { |c| walk(c, &) })

  # source の中の each のブロックを、上から
  def eaches(root)
    out = []
    walk(root) { |n| out << n if n.is_a?(Prism::CallNode) && n.name == :each && n.block.is_a?(Prism::BlockNode) && n.block.parameters }
    out
  end

  # ブロックの本体 → 小さい木 (rb2msl.rb の Lower と同じ形)。欄は変数 f_<名前>、外の変数は o_<名前>
  class Lower < Rb2Msl::Lower
    attr_reader :fields, :outer, :written, :carried, :arrays, :uses # carried: 書く外の変数。arrays: 要素を読み書きする外の配列 {名前 => 書くか}。uses: 使ったメソッド [種類, 名前, 呼んだメソッド (nil はブロック), def]。呼ぶ順

    def initialize(each, klass, scopes, carry: false) # rubocop:disable Lint/MissingSuper -- 親は注釈つきの def から始める
      @k = klass
      @name = "each"
      @nid = 0
      @fields = []
      @outer = []
      @written = []
      @carried = []
      @arrays = {}
      @around = carry ? scopes.flat_map(&:locals) : []
      ps = each.block.parameters.parameters
      bad(each, "the block needs exactly one argument") unless ps && ps.requireds.size == 1 && ps.optionals.empty? && ps.rest.nil?
      @it = ps.requireds[0].name
      @scope = [""] # 局所変数の名前の頭 (埋め込んだメソッドごとに変える)
      @inlined = []
      @uses = []
      @own = [locals_of(each.block)]
      @set = []
      body = each.block.body ? stmts(each.block.body) : []
      params = @fields.map { |f| :"f_#{f}" } + (@outer - @arrays.keys).map { |o| :"o_#{o}" }
      bad(each, "an array is also used as a number") if @arrays.keys.any? { |a| @carried.include?(a) || @set.include?(:"o_#{a}") }
      @func = Rb2Msl::Func.new("each_#{klass.name}", params, body, each.location.start_line, {}, {}, @nid)
    end

    # ブロックやメソッドの中だけの局所変数
    def locals_of(node) = node.locals - [@it]

    def field(name, write: false)
      @fields |= [name]
      @written |= [name] if write
      @set |= [:"f_#{name}"]
      :"f_#{name}"
    end

    # 今いる所の self が群れの 1 個か (メソッドの中)
    def inside? = @scope.size > 1
    def me?(node) = node.nil? || node.is_a?(Prism::SelfNode) ? inside? : node.is_a?(Prism::LocalVariableReadNode) && !inside? && node.name == @it
    def mine(name) = :"#{@scope.last}#{name}"

    def stmt(n)
      case n
      when Prism::LocalVariableWriteNode
        e = expr(n.value)
        put(target(n, n.name), e)
      when Prism::LocalVariableOperatorWriteNode
        e = bin(op(n), var(n, n.name), expr(n.value))
        put(target(n, n.name), e)
      when Prism::InstanceVariableWriteNode
        bad(n, "@ of another object") unless inside?
        e = expr(n.value)
        put(field(n.name.to_s.delete_prefix("@").to_sym, write: true), e)
      when Prism::InstanceVariableOperatorWriteNode
        bad(n, "@ of another object") unless inside?
        f = n.name.to_s.delete_prefix("@").to_sym
        e = bin(op(n), [:var, field(f)], expr(n.value))
        put(field(f, write: true), e)
      when Prism::CallOperatorWriteNode # p.x += 1
        bad(n, "another object") unless me?(n.receiver)
        reader(n, n.read_name)
        writer(n, n.read_name)
        e = bin(op(n), [:var, field(n.read_name)], expr(n.value))
        put(field(n.read_name, write: true), e)
      when Prism::IndexOperatorWriteNode # a[i] += 1。添字は 1 度だけ計算する
        a = array(n, n.receiver, true)
        bad(n, "exactly one index") unless n.arguments&.arguments&.size == 1 && n.block.nil?
        i = :"_i#{@nid += 1}"
        put(i, expr(n.arguments.arguments[0])) + [[:aset, a, [:var, i], bin(op(n), [:aget, a, [:var, i]], expr(n.value))]]
      when Prism::CallNode
        return call(n) unless n.name == :[]= && array?(n.receiver)
        args = n.arguments.arguments
        bad(n, "exactly one index") unless args.size == 2
        [[:aset, array(n, n.receiver, true), expr(args[0]), expr(args[1])]]
      when Prism::ParenthesesNode, Prism::StatementsNode then (n.is_a?(Prism::StatementsNode) ? n.body : [n.body]).flat_map { |s| stmt(s) }
      when Prism::IfNode, Prism::UnlessNode, Prism::WhileNode, Prism::UntilNode then super
      # 値だけの行 (メソッドの最後の式など)。副作用は無いが、あふれや型の違いは元の Ruby と同じに起こす
      else [[:set, :"_value", expr(n)]].tap { @set |= [:_value] }
      end
    end

    def put(name, e) = (@set |= [name]; [[:set, name, e]])
    def op(n) = BIN.include?(n.binary_operator) ? n.binary_operator : bad(n, "operator #{n.binary_operator}=")
    def use(kind, name, node = nil) = @uses |= [[kind, name.to_s, @inlined.last&.to_s, node]]
    def reader(n, name) = (use(:reader, name) if @k.readers.include?(name)) || bad(n, "#{@k.name}##{name} is not an attr_reader")
    def writer(n, name) = (use(:writer, "#{name}=") if @k.writers.include?(name)) || bad(n, "#{@k.name}##{name}= is not an attr_writer")

    # 書く先。外の変数は、順に回す時だけ
    def target(n, name)
      return mine(name) if @own.last.include?(name)
      bad(n, "#{name} lives outside the block: the result would depend on the order") if inside? || name == @it || !@around.include?(name)
      @outer |= [name]
      @carried |= [name]
      :"o_#{name}"
    end

    # 外の配列か。順に回す時だけ
    def array?(n) = n.is_a?(Prism::LocalVariableReadNode) && !inside? && n.name != @it && !@own.last.include?(n.name) && @around.include?(n.name)
    def array(n, recv, write)
      bad(n, "only an array outside the block can be indexed") unless array?(recv)
      @outer |= [recv.name]
      @arrays[recv.name] ||= write
      recv.name
    end

    def var(n, name)
      return super(n, mine(name)) if @own.last.include?(name)
      bad(n, "#{name}: the object itself, not a number") if name == @it
      @outer |= [name]
      @set |= [:"o_#{name}"]
      [:var, :"o_#{name}"]
    end

    # 文としての呼び出し: p.x = e、p.step(...)
    def call(n)
      args = n.arguments&.arguments || []
      bad(n, "a call that is not to the object itself") unless me?(n.receiver)
      if n.name.end_with?("=") && args.size == 1 && @k.writers.include?(n.name.to_s.chomp("=").to_sym)
        f = n.name.to_s.chomp("=").to_sym
        e = expr(args[0])
        writer(n, f)
        return put(field(f, write: true), e)
      end
      return [[:set, :_value, expr(n)]].tap { @set |= [:_value] } if @k.readers.include?(n.name) && args.empty?
      inline(n, args)
    end

    # メソッドを、その場に埋め込む (戻り値は使わない)
    def inline(n, args)
      m = @k.methods[n.name] or bad(n, "#{@k.name}##{n.name} is not defined in the class body")
      bad(n, "#{n.name} calls itself") if @inlined.include?(n.name)
      bad(n, "a block") if n.block
      ps = m.parameters
      names = (ps&.requireds || []).map(&:name)
      bad(n, "#{n.name}: only plain arguments") if args.size != names.size || (ps && (ps.optionals.any? || ps.rest || ps.keywords.any? || ps.block))
      vals = args.map { |a| expr(a) }
      @serial = (@serial || 0) + 1
      use(:method, n.name, m)
      @scope << "#{n.name}#{@serial}_".gsub(/\W/, "_")
      @inlined << n.name
      @own << m.locals
      out = names.zip(vals).flat_map { |name, e| put(mine(name), e) }
      out += m.body ? stmts(m.body) : []
      [@scope, @inlined, @own].each(&:pop)
      out
    end

    def expr(n)
      case n
      when Prism::InstanceVariableReadNode
        bad(n, "@ of another object") unless inside?
        [:var, field(n.name.to_s.delete_prefix("@").to_sym)]
      when Prism::CallNode
        args = n.arguments&.arguments || []
        return [:aget, array(n, n.receiver, false), expr(args[0])] if n.name == :[] && args.size == 1 && array?(n.receiver)
        if me?(n.receiver) && args.empty? && n.block.nil?
          return (reader(n, n.name); [:var, field(n.name)]) if @k.readers.include?(n.name)
          # 式 1 つだけのメソッドは、値としても使える
          m = @k.methods[n.name]
          if m && m.parameters.nil? && m.body.is_a?(Prism::StatementsNode) && m.body.body.size == 1 && !@inlined.include?(n.name)
            use(:method, n.name, m)
            @scope << "#{n.name}_".gsub(/\W/, "_")
            @inlined << n.name
            @own << m.locals
            e = expr(m.body.body[0])
            [@scope, @inlined, @own].each(&:pop)
            return e
          end
        end
        bad(n, "call of #{n.name} reaches outside the object") if n.receiver.nil?
        super
      else super
      end
    end
  end

  # 配列の要素は、どんな整数でもあり得る
  class Ranges < Rb2Msl::Ranges
    def run(list, env)
      list.each_with_index do |s, i|
        next unless s[0] == :aset
        env = super(list[0...i], env)
        return env if env.nil?
        s[2..].each { |e| ev(e, env) }
        return run(list[i + 1..], env)
      end
      super
    end

    def ev(e, env) = e[0] == :aget ? (ev(e[2], env); Rb2Msl::FULL) : super
  end

  # 1 個分の関数。欄の次の値の組と印を返す
  class Emit < Rb2Msl::Emit
    def initialize(func, fields, outer, carried, arrays)
      super(func)
      @fields = fields
      @outer = outer
      @carried = carried
      @arrays = arrays.keys
    end

    # 配列 (C だけ)。読めない、書けない添字は trap。書く物は、後で元に戻せるように控える (../flock_vm.rb の herd_get、herd_set)
    def ex(e)
      return super unless e[0] == :aget
      pre, i = ex(e[2])
      t = temp
      [pre + ["#{t} = herd_get(M, &arys[#{@arrays.index(e[1])}], #{i}, &trap);"], t]
    end

    def block(list, ind)
      list.flat_map do |s|
        next super([s], ind) unless s[0] == :aset
        pi, i = ex(s[2])
        pv, v = ex(s[3])
        pi + pv + ["herd_set(M, &arys[#{@arrays.index(s[1])}], #{i}, #{v}, undo, &trap);"]
      end
    end

    def function
      s = "S_#{@f.name}"
      body = block(@f.body, 1)
      locals = (@f.ranges.keys - @f.params).map { |n| "v_#{n}" } + @temps
      o = +"struct #{s} { #{(@fields + @carried.map { |c| "o_#{c}" }).map { |f| "i64 #{f};" }.join(' ')} i64 trap; };\n"
      o << "static inline struct #{s} #{@f.name}(#{(@f.params.map { |p| "i64 v_#{p}" } + (@arrays.empty? ? [] : ['uint64_t *const M', 'const herd_ary_t *const arys', 'herd_undo_t *const undo'])).join(', ')}) {\n  struct #{s} r;\n  i64 trap = 0L;\n"
      locals.each_slice(8) { |g| o << "  i64 #{g.map { |n| "#{n} = 0L" }.join(', ')};\n" }
      body.each { |l| o << "  #{l}\n" }
      @fields.each { |f| o << "  r.#{f} = v_f_#{f};\n" }
      @carried.each { |c| o << "  r.o_#{c} = v_o_#{c};\n" }
      o << "  r.trap = trap;\n  return r;\n}\n"
    end

    def args = (@fields.map { |f| "#{f}[i]" } + @outer.each_index.reject { |k| @arrays.include?(@outer[k]) }.map { |k| "outer[#{k}]" } + (@arrays.empty? ? [] : %w[M arys undo])).join(", ")
    def written(lower) = @fields & lower.written

    # Metal: 欄ごとの列。書かない欄は読むだけ
    def kernel(lower)
      k = -1
      ins = @fields.map { |f| "device const long *#{f} [[buffer(#{k += 1})]]" }
      outs = written(lower).map { |f| "device long *new_#{f} [[buffer(#{k += 1})]]" }
      ins += outs + ["device uchar *trap [[buffer(#{k += 1})]]"]
      ins << "constant long *outer [[buffer(#{k += 1})]]" unless @outer.empty?
      "kernel void #{@f.name}_kernel(#{(ins + ['uint i [[thread_position_in_grid]]']).join(",\n    ")})\n{\n" \
        "  struct S_#{@f.name} r = #{@f.name}(#{args});\n#{written(lower).map { |f| "  new_#{f}[i] = r.#{f};\n" }.join}  trap[i] = (uchar)r.trap;\n}\n"
    end

    # CPU: 同じ事を順に。横に並べるのはコンパイラに任せる
    def loop_c(lower)
      ins = @fields.map { |f| "const i64 *restrict #{f}" } + written(lower).map { |f| "i64 *restrict new_#{f}" }
      "void #{@f.name}_run(#{(ins + ['unsigned char *restrict trap', 'const i64 *restrict outer', 'unsigned from', 'unsigned to']).join(', ')}) {\n" \
        "  for (unsigned i = from; i < to; i++) {\n    struct S_#{@f.name} r = #{@f.name}(#{args});\n#{written(lower).map { |f| "    new_#{f}[i] = r.#{f};\n" }.join}    trap[i] = (unsigned char)r.trap;\n  }\n}\n"
    end
  end

  # node を囲む、局所変数の入れ物 (外から): プログラム、def、ブロック
  def scopes(root, node)
    out = []
    dig = lambda do |n, path|
      return out = path if n.equal?(node)
      path += [n] if n.respond_to?(:locals)
      n.compact_child_nodes.each { |c| dig.(c, path) }
    end
    dig.(root, [])
    out
  end

  # fn は 1 個分の関数、args はそれを列から呼ぶ引数。each、scopes、uses は、バイトコードと照合する時の材料 (../flock_vm.rb)
  Made = Struct.new(:name, :klass, :fields, :written, :outer, :core, :c, :msl, :fn, :args, :each, :scopes, :uses, :carried, :arrays)

  # source の、at 番目の each を、クラス klass の物の群れとして
  def compile(source, klass, at: 0, carry: false)
    root = Prism.parse(source).then { |r| r.errors.empty? ? r.value : raise(Error, r.errors.first.message) }
    k = classes(root).fetch(klass) { raise Error, "no class #{klass}" }
    each = eaches(root).fetch(at) { raise Error, "no each" }
    around = scopes(root, each)
    low = Lower.new(each, k, around, carry: carry)
    Ranges.new(low.func)
    e = Emit.new(low.func, low.fields, low.outer, low.carried, low.arrays)
    fn = e.function
    Made.new(low.func.name, klass, low.fields, low.fields & low.written, low.outer, Rb2Msl::PRELUDE + "\n" + fn,
             Rb2Msl::PRELUDE + "\n" + fn + "\n" + e.loop_c(low), "#include <metal_stdlib>\nusing namespace metal;\n\n" + Rb2Msl::PRELUDE + "\n" + fn + "\n" + e.kernel(low), fn, e.args, each, around, low.uses, low.carried, low.arrays)
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    puts Flock.compile(File.read(ARGV.fetch(0)), ARGV.fetch(1), at: ARGV.fetch(2, "0").to_i).msl
  rescue Flock::Error => e
    warn "refused: #{e.message}"
    exit 1
  end
end
