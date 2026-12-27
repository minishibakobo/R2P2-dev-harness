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
    attr_reader :fields, :outer, :written, :carried, :arrays, :consts, :uses, :objects, :props # objects: 欄を読み書きする外の物。props: その欄 {仮の外の変数の名前 => [物、欄、書くか]}。consts: 読む定数 {名前 => 読むメソッド (nil はブロック)}。 carried: 書く外の変数。arrays: 要素を読み書きする外の配列 {名前 => 書くか}。uses: 使ったメソッド [種類, 名前, 呼んだメソッド (nil はブロック), def]。呼ぶ順

    def initialize(each, klass, scopes, carry: false) # rubocop:disable Lint/MissingSuper -- 親は注釈つきの def から始める
      @k = klass
      @name = "each"
      @nid = 0
      @fields = []
      @outer = []
      @written = []
      @carried = []
      @arrays = {}
      @objects = []
      @props = {}
      @consts = {}
      @pre = []
      @loops = 0
      @plain = false # 値を返すメソッドの中: 書かない
      @around = carry ? scopes.flat_map(&:locals) : []
      ps = each.block.parameters.parameters
      bad(each, "the block needs exactly one argument") unless ps && ps.requireds.size == 1 && ps.optionals.empty? && ps.rest.nil?
      @it = ps.requireds[0].name
      @scope = [""] # 局所変数の名前の頭 (埋め込んだメソッドごとに変える)
      @inlined = []
      @uses = []
      @own = [locals_of(each.block)]
      @set = []
      body = each.block.body ? list(each.block.body.body) : []
      params = @fields.map { |f| :"f_#{f}" } + (@outer - @arrays.keys - @objects).map { |o| :"o_#{o}" }
      bad(each, "an array is also used as a number") if @arrays.keys.any? { |a| @carried.include?(a) || @set.include?(:"o_#{a}") }
      bad(each, "an object is also used as a number or an array") if @objects.any? { |a| @carried.include?(a) || @set.include?(:"o_#{a}") || @arrays.key?(a) }
      # 外の物は、群れの中の 1 個かもしれないし、外の物どうしが同じ物かもしれない。だから、片方が書く欄に、もう片方は触れない
      @props.each_value do |o, f, w|
        bad(each, "#{o}.#{f}: the block also writes @#{f} of each object") if @written.include?(f)
        bad(each, "#{o}.#{f} is written, and the block also reads @#{f} of each object") if w && @fields.include?(f)
        bad(each, "#{f} of two objects that may be the same") if w && @props.values.any? { |o2, f2,| f2 == f && o2 != o }
      end
      @func = Rb2Msl::Func.new("each_#{klass.name}", params, body, each.location.start_line, {}, {}, @nid)
    end

    # ブロックやメソッドの中だけの局所変数
    def locals_of(node) = node.locals - [@it]

    def field(name, write: false)
      raise Error, "a method used as a value writes @#{name}" if write && @plain
      @fields |= [name]
      @written |= [name] if write
      @set |= [:"f_#{name}"]
      :"f_#{name}"
    end

    # 今いる所の self が群れの 1 個か (メソッドの中)
    def inside? = @scope.size > 1
    def me?(node) = node.nil? || node.is_a?(Prism::SelfNode) ? inside? : node.is_a?(Prism::LocalVariableReadNode) && !inside? && node.name == @it
    def mine(name) = :"#{@scope.last}#{name}"

    # ブロックやメソッドの一番外の文の並び。`next if c` と `return if c` は、残りの全部を「そうでない時」に入れる。
    # もっと内側 (case や if の中) で抜ける時は、抜けた印を立て、残りを「印が無ければ」に入れる
    def list(nodes)
      kept, @left = @left, [:"_left#{@nid += 1}", 0]
      out = inner(nodes, top: true)
      @left[1].zero? ? out : put(@left[0], [:int, 0]) + out
    ensure
      @left = kept
    end

    def stmts(node) = node ? inner(node.body) : []

    def inner(nodes, top: false)
      out = []
      nodes.each_with_index do |n, i|
        if leave?(n) # 後ろは走らない
          return out if top
          bad(n, "leaving from inside a loop") if @loops.positive?
          bad(n, "leaving from the middle of a method used as a value") if @left.nil?
          @left[1] += 1
          return out + [[:set, @left[0], [:int, 1]]]
        end
        seen = @left&.last
        body = (n.statements&.body || [] if n.is_a?(Prism::IfNode) || n.is_a?(Prism::UnlessNode))
        other = n.is_a?(Prism::IfNode) ? n.subsequent : n.else_clause if body
        if top && body&.any? && other.nil? && leave?(body.last)
          moved = hoisted do
            c = cond(n.predicate)
            before = @set.dup
            a = inner(body[0...-1])
            after = @set
            @set = before
            b = inner(nodes[i + 1..], top: true) # 抜けなかった時だけ来るので、印は要らない
            @set &= after
            n.is_a?(Prism::IfNode) ? [[:if, c, a, b]] : [[:if, c, b, a]]
          end
          return out + moved
        end
        out.concat(stmt(n))
        next if @left&.last == seen
        before = @set.dup
        rest = inner(nodes[i + 1..])
        @set = before
        return rest.empty? ? out : out + [[:if, staying, rest, []]]
      end
      out
    end
    def staying = [:cmp, :==, [:var, @left[0]], [:int, 0]]

    # 値の無い、ブロックの next か、メソッドの return
    def leave?(n) = n.is_a?(inside? ? Prism::ReturnNode : Prism::NextNode) && n.arguments.nil?

    # 式の前に要る文 (値を返すメソッドの中身) を、その文の前に置く
    def hoisted
      kept = @pre
      @pre = []
      out = yield
      @pre + out
    ensure
      @pre = kept
    end

    alias_method :super_stmt, :stmt
    def stmt(n) = hoisted { stmt_of(n) }

    def stmt_of(n)
      case n
      when Prism::NilNode, Prism::TrueNode, Prism::FalseNode, Prism::SelfNode then [] # 値だけ
      when Prism::MultiWriteNode then many(n)
      when Prism::CaseNode then choose(n)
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
        bad(n, "another object") unless me?(n.receiver) || outside?(n.receiver)
        reader(n, n.read_name)
        writer(n, n.read_name)
        if outside?(n.receiver)
          e = bin(op(n), [:var, prop(n, n.receiver, n.read_name)], expr(n.value))
          return put(prop(n, n.receiver, n.read_name, write: true), e)
        end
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
      when Prism::IfNode, Prism::UnlessNode then super_stmt(n)
      when Prism::WhileNode, Prism::UntilNode
        size = @pre.size
        @loops += 1
        super_stmt(n).tap { @loops -= 1; bad(n, "a method with more than one line in a loop condition") if @pre.size > size }
      # 値だけの行 (メソッドの最後の式など)。副作用は無いが、あふれや型の違いは元の Ruby と同じに起こす
      else [[:set, :"_value", expr(n)]].tap { @set |= [:_value] }
      end
    end

    # a, b = 式, 式: 右を全部計算してから入れる
    def many(n)
      bad(n, "only a, b = x, y") unless n.rest.nil? && n.rights.empty? && n.value.is_a?(Prism::ArrayNode) && n.value.elements.size == n.lefts.size
      vals = n.value.elements.map { |e| put(:"_m#{@nid += 1}", expr(e))[0] }
      vals + n.lefts.zip(vals).flat_map do |to, (_, name, _)|
        case to
        when Prism::LocalVariableTargetNode then put(target(n, to.name), [:var, name])
        when Prism::InstanceVariableTargetNode
          bad(n, "@ of another object") unless inside?
          put(field(to.name.to_s.delete_prefix("@").to_sym, write: true), [:var, name])
        else bad(n, "this target")
        end
      end
    end

    # case 整数 when 整数, ...
    def choose(n)
      bad(n, "case needs a value") unless n.predicate
      x = :"_c#{@nid += 1}"
      first = put(x, expr(n.predicate))
      before = @set.dup
      sets = []
      arms = n.conditions.map do |w|
        c = w.conditions.map { |v| [:cmp, :==, whole(v), [:var, x]] }.reduce { |a, b| [:or, a, b] }
        @set = before.dup
        [c, stmts(w.statements).tap { sets << @set }]
      end
      @set = before.dup
      last = n.else_clause ? stmts(n.else_clause.statements) : []
      @set = [*sets, @set].reduce(:&)
      first + arms.reverse.reduce(last) { |rest, (c, body)| [[:if, c, body, rest]] }
    end
    def whole(v) = v.is_a?(Prism::IntegerNode) || v.is_a?(Prism::ConstantReadNode) ? expr(v) : bad(v, "when needs an integer")

    def put(name, e) = (@set |= [name]; [[:set, name, e]])
    def op(n) = BIN.include?(n.binary_operator) ? n.binary_operator : bad(n, "operator #{n.binary_operator}=")
    def use(kind, name, node = nil) = @uses |= [[kind, name.to_s, @inlined.last&.to_s, node]]
    def reader(n, name) = (use(:reader, name) if @k.readers.include?(name)) || bad(n, "#{@k.name}##{name} is not an attr_reader")
    def writer(n, name) = (use(:writer, "#{name}=") if @k.writers.include?(name)) || bad(n, "#{@k.name}##{name}= is not an attr_writer")

    # 書く先。外の変数は、順に回す時だけ
    def target(n, name)
      bad(n, "a method used as a value writes outside") if @plain && !@own.last.include?(name)
      return mine(name) if @own.last.include?(name)
      bad(n, "#{name} lives outside the block: the result would depend on the order") if inside? || name == @it || !@around.include?(name)
      @outer |= [name]
      @carried |= [name]
      :"o_#{name}"
    end

    # 外の物の欄 (a.x)。同じクラスの attr_* だけ。値は始めに 1 度読み、書くなら、順に回して終わりに 1 度書く (仮の外の変数にする)
    def outside?(n) = array?(n)
    def prop(n, recv, f, write: false)
      bad(n, "a method used as a value writes another object") if write && @plain
      name = :"#{recv.name}__of_#{f}"
      bad(n, "#{name} is also a local variable") if @around.include?(name) || @own.any? { |l| l.include?(name) }
      @outer |= [recv.name]
      @objects |= [recv.name]
      @outer |= [name]
      @props[name] = [recv.name, f, write || @props.dig(name, 2) || false]
      @carried |= [name] if write
      @set |= [:"o_#{name}"]
      :"o_#{name}"
    end

    # 外の配列か。順に回す時だけ
    def array?(n) = n.is_a?(Prism::LocalVariableReadNode) && !inside? && n.name != @it && !@own.last.include?(n.name) && @around.include?(n.name)
    def array(n, recv, write)
      bad(n, "only an array outside the block can be indexed") unless array?(recv)
      bad(n, "a method used as a value writes an array") if write && @plain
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
      if n.name.end_with?("=") && args.size == 1 && outside?(n.receiver)
        f = n.name.to_s.chomp("=").to_sym
        e = expr(args[0])
        writer(n, f)
        return put(prop(n, n.receiver, f, write: true), e)
      end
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
    def inline(n, args) = enter(n, args) { |m, given| given + (m.body ? list(m.body.body) : []) }

    # 引数を入れて、メソッドの中へ
    def enter(n, args)
      m = @k.methods[n.name] or bad(n, "#{@k.name}##{n.name} is not defined in the class body")
      bad(n, "#{n.name} calls itself") if @inlined.include?(n.name)
      bad(n, "a block") if n.block
      bad(n, "rescue") if m.body && !m.body.is_a?(Prism::StatementsNode)
      ps = m.parameters
      names = (ps&.requireds || []).map(&:name)
      bad(n, "#{n.name}: only plain arguments") if args.size != names.size || (ps && (ps.optionals.any? || ps.rest || ps.keywords.any? || ps.block))
      vals = args.map { |a| expr(a) }
      @serial = (@serial || 0) + 1
      use(:method, n.name, m)
      @scope << "#{n.name}#{@serial}_".gsub(/\W/, "_")
      @inlined << n.name
      @own << m.locals
      inside = true
      yield(m, names.zip(vals).flat_map { |name, e| put(mine(name), e) })
    ensure
      [@scope, @inlined, @own].each(&:pop) if inside
    end

    # メソッドを値として: 終わりの式より前の文は @pre へ。書くメソッドは断る (式の中の順番が変わるため)。as は :expr か :cond
    def value(n, args, as)
      plain, left, @left = @plain, @left, nil
      enter(n, args) do |m, given|
        @plain = true
        @pre.concat(given)
        bad(n, "#{n.name} has no value") unless m.body
        result(n, m.body.body, as)
      end
    ensure
      @plain = plain
      @left = left
    end

    # 文の並びの値。`return 値 if 条件` は選ぶ式に
    def result(n, nodes, as)
      nodes.each_with_index do |x, i|
        x = x.arguments&.arguments&.then { |a| a.size == 1 ? a[0] : nil } || bad(n, "return without a value") if x.is_a?(Prism::ReturnNode)
        return as == :cond ? cond(x) : expr(x) if i == nodes.size - 1 || nodes[i].is_a?(Prism::ReturnNode)
        body = x.is_a?(Prism::IfNode) || x.is_a?(Prism::UnlessNode) ? x.statements&.body : nil
        unless body&.last.is_a?(Prism::ReturnNode)
          @pre.concat(stmt(x))
          next
        end
        bad(n, "only `return value if condition`") if body.size != 1 || (x.is_a?(Prism::IfNode) ? x.subsequent : x.else_clause) || body[0].arguments&.arguments&.size != 1
        c = cond(x.predicate)
        c = [:not, c] if x.is_a?(Prism::UnlessNode)
        a = body[0].arguments.arguments[0]
        return [:or, [:and, c, cond(a)], [:and, [:not, c], result(n, nodes[i + 1..], as)]] if as == :cond
        return [:sel, c, expr(a), result(n, nodes[i + 1..], as)]
      end
    end

    # 真偽を返すメソッドと、整数の問い合わせ
    def cond(n)
      if n.is_a?(Prism::CallNode)
        args = n.arguments&.arguments || []
        return value(n, args, :cond) if me?(n.receiver) && n.block.nil? && @k.methods.key?(n.name) && !n.name.end_with?("=")
        zero = [:int, 0]
        if n.receiver && args.empty? && n.block.nil?
          case n.name
          when :zero? then return [:cmp, :==, expr(n.receiver), zero]
          when :positive? then return [:cmp, :>, expr(n.receiver), zero]
          when :negative? then return [:cmp, :<, expr(n.receiver), zero]
          when :even? then return [:cmp, :==, bin(:&, expr(n.receiver), [:int, 1]), zero]
          when :odd? then return [:cmp, :!=, bin(:&, expr(n.receiver), [:int, 1]), zero]
          end
        end
      end
      super
    end

    def branch(n)
      list = n.is_a?(Prism::ElseNode) ? n.statements&.body : (n.is_a?(Prism::StatementsNode) ? n.body : [n])
      list&.size == 1 ? expr(list[0]) : bad(n, "each side of a value must be one expression")
    end

    def neg(e) = [:neg, e, (@nid += 1)]

    def expr(n)
      case n
      when Prism::FloatNode then [:float, n.value]
      when Prism::IfNode, Prism::UnlessNode # 条件 ? 値 : 値
        other = n.is_a?(Prism::IfNode) ? n.subsequent : n.else_clause
        bad(n, "a value needs both sides") unless n.statements && other
        c = cond(n.predicate)
        a, b = branch(n.statements), branch(other)
        n.is_a?(Prism::IfNode) ? [:sel, c, a, b] : [:sel, c, b, a]
      when Prism::ConstantReadNode
        @consts[n.name] = @inlined.last&.to_s unless @consts.key?(n.name)
        @outer |= [n.name]
        @set |= [:"o_#{n.name}"]
        [:var, :"o_#{n.name}"]
      when Prism::InstanceVariableReadNode
        bad(n, "@ of another object") unless inside?
        [:var, field(n.name.to_s.delete_prefix("@").to_sym)]
      when Prism::CallNode
        args = n.arguments&.arguments || []
        return [:aget, array(n, n.receiver, false), expr(args[0])] if n.name == :[] && args.size == 1 && array?(n.receiver)
        if me?(n.receiver) && args.empty? && n.block.nil?
          return (reader(n, n.name); [:var, field(n.name)]) if @k.readers.include?(n.name)
        end
        return (reader(n, n.name); [:var, prop(n, n.receiver, n.name)]) if args.empty? && n.block.nil? && outside?(n.receiver) && @k.readers.include?(n.name)
        return value(n, args, :expr) if me?(n.receiver) && n.block.nil? && @k.methods.key?(n.name) && !n.name.end_with?("=")
        if n.name == :abs && args.empty? && n.receiver && n.block.nil?
          x = :"_a#{@nid += 1}"
          @pre.concat(put(x, expr(n.receiver)))
          return [:sel, [:cmp, :<, [:var, x], [:int, 0]], neg([:var, x]), [:var, x]]
        end
        if n.receiver && args.empty? && n.block.nil?
          return neg(expr(n.receiver)) if n.name == :-@
          return [n.name, expr(n.receiver)] if %i[to_i to_f].include?(n.name)
        end
        bad(n, "call of #{n.name} reaches outside the object") if n.receiver.nil?
        super
      else super
      end
    end
  end

  # 値の種類 (:i 整数、:f 小数) を、欄と外の変数の種類から決めて、小数の計算を別の形にする。小数は IEEE 754 の double で、mruby と同じ。
  # 入れ物の種類が変わる代入 (小数の欄に 0 を入れるなど) は、そこへ来た物だけできない (trap)。いつも通る所なら、この組み合わせは使えない
  class Types
    class Mismatch < Error; end
    attr_reader :func, :kinds, :traps

    def initialize(func, kinds)
      @kinds = kinds.dup
      @depth = @traps = 0
      @func = Rb2Msl::Func.new(func.name, func.params, list(func.body), func.line, {}, {}, func.nops)
    end

    def list(l) = l.map { |s| stmt(s) }
    def deeper = (@depth += 1; yield.tap { @depth -= 1 })
    def mismatch(what) = raise(Mismatch, what)

    def stmt(s)
      case s[0]
      when :set
        e, k = ex(s[2])
        name = s[1] == :_value ? :"_value#{k}" : s[1]
        return [:set, name, e] if (@kinds[name] ||= k) == k
        mismatch("#{name} changes its type") if @depth.zero?
        @traps += 1
        [:trap]
      when :if then [:if, cd(s[1]), deeper { list(s[2]) }, deeper { list(s[3]) }]
      when :while then [:while, cd(s[1]), deeper { list(s[2]) }]
      when :aset then [:aset, s[1], int(s[2]), int(s[3])]
      else raise "statement #{s[0]}"
      end
    end

    def int(e) = ex(e).then { |x, k| k == :i ? x : mismatch("a float where an integer is needed") }
    def flo((x, k)) = k == :f ? x : (x[0] == :int && x[1].abs < 2**53 ? [:float, x[1].to_f] : [:i2f, x])

    def ex(e)
      case e[0]
      when :int then [e, :i]
      when :float then [e, :f]
      when :var then [e, @kinds.fetch(e[1])]
      when :aget then [[:aget, e[1], int(e[2])], :i]
      when :neg then ex(e[1]).then { |x, k| k == :i ? [[:bin, :-, [:int, 0], x, e[2]], :i] : [[:fneg, x], :f] }
      when :to_i then ex(e[1]).then { |x, k| [k == :i ? x : [:f2i, x], :i] }
      when :to_f then [flo(ex(e[1])), :f]
      when :sel
        c = cd(e[1])
        (a, ka), (b, kb) = ex(e[2]), ex(e[3])
        mismatch("the two sides differ in type") unless ka == kb
        [[:sel, c, a, b, ka], ka]
      when :bin
        l, r = ex(e[2]), ex(e[3])
        return [[:bin, e[1], l[0], r[0], e[4]], :i] if l[1] == :i && r[1] == :i
        mismatch("#{e[1]} on a float") unless %i[+ - * /].include?(e[1])
        [[:fbin, e[1], flo(l), flo(r)], :f]
      else raise "expression #{e[0]}"
      end
    end

    def cd(c)
      case c[0]
      when :cmp
        l, r = ex(c[2]), ex(c[3])
        l[1] == :i && r[1] == :i ? [:cmp, c[1], l[0], r[0]] : [:fcmp, c[1], flo(l), flo(r)]
      when :not then [:not, cd(c[1])]
      else [c[0], cd(c[1]), cd(c[2])]
      end
    end
  end

  # 配列の要素は、どんな整数でもあり得る
  class Ranges < Rb2Msl::Ranges
    def run(list, env)
      list.each_with_index do |s, i|
        next unless %i[aset trap].include?(s[0])
        env = super(list[0...i], env)
        return nil if env.nil? || s[0] == :trap
        s[2..].each { |e| ev(e, env) }
        return run(list[i + 1..], env)
      end
      super
    end

    def ev(e, env)
      case e[0]
      when :aget then (ev(e[2], env); Rb2Msl::FULL)
      when :float then Rb2Msl::FULL
      when :fneg, :i2f, :f2i then (ev(e[1], env); Rb2Msl::FULL)
      when :fbin then (e[2..].each { |x| ev(x, env) }; Rb2Msl::FULL)
      when :sel
        a, b = [[e[2], true], [e[3], false]].map { |x, want| (k = refine(e[1], env, want)) && ev(x, k) }
        join(a, b) || Rb2Msl::FULL
      else super
      end
    end

    def refine(c, env, want)
      return super unless c[0] == :fcmp && env
      c[2..].each { |x| ev(x, env) }
      env
    end
  end

  # 1 個分の関数。欄の次の値の組と印を返す
  class Emit < Rb2Msl::Emit
    def initialize(func, fields, outer, carried, arrays, objects, kinds)
      super(func)
      @kinds = kinds
      @ftemps = []
      @fields = fields
      @outer = outer
      @carried = carried
      @arrays = arrays.keys
      @bare = @arrays + objects # 数として渡さない外の変数
    end

    # 配列 (C だけ)。読めない、書けない添字は trap。書く物は、後で元に戻せるように控える (../flock_vm.rb の herd_get、herd_set)
    # 小数の一時の値。1 つの演算を 1 つの文にする (掛けて足すのを 1 度に丸める命令にまとめさせない)
    def ftemp = "d#{@tmp += 1}".tap { |t| @ftemps << t }
    def float?(name) = @kinds[name] == :f
    def type(name) = float?(name) ? "f64" : "i64"

    def ex(e)
      case e[0]
      when :float then return [[], format("%a", e[1])]
      when :i2f then return ex(e[1]).then { |p, x| [p, "(f64)#{x}"] }
      when :fneg then return ex(e[1]).then { |p, x| [p, "(-#{x})"] }
      when :fbin
        (pl, l), (pr, r) = ex(e[2]), ex(e[3])
        t = ftemp
        return [pl + pr + ["#{t} = #{l} #{e[1]} #{r};", "trap |= (i64)(#{t} != #{t});"], t] # NaN の中身は計算機で違う
      when :f2i
        p, x = ex(e[1])
        t = ftemp
        return [p + ["#{t} = #{x};", "trap |= (i64)!(#{t} > -9.0e18 && #{t} < 9.0e18);"], "f2i(#{t})"]
      end
      if e[0] == :sel # 選ばれた側だけを計算する
        pc, c = cd(e[1])
        t = e[4] == :f ? ftemp : temp
        (pa, a), (pb, b) = ex(e[2]), ex(e[3])
        return [pc + ["if #{c} {", *pa.map { |l| "  #{l}" }, "  #{t} = #{a};", "} else {", *pb.map { |l| "  #{l}" }, "  #{t} = #{b};", "}"], t]
      end
      return super unless e[0] == :aget
      pre, i = ex(e[2])
      t = temp
      [pre + ["#{t} = herd_get(M, &arys[#{@arrays.index(e[1])}], #{i}, &trap);"], t]
    end

    def cd(c)
      return super unless c[0] == :fcmp
      (pl, l), (pr, r) = ex(c[2]), ex(c[3])
      [pl + pr, "(#{l} #{c[1]} #{r})"]
    end

    def block(list, ind)
      list.flat_map do |s|
        next ["trap = 1L;"] if s[0] == :trap
        next super([s], ind) unless s[0] == :aset
        pi, i = ex(s[2])
        pv, v = ex(s[3])
        pi + pv + ["herd_set(M, &arys[#{@arrays.index(s[1])}], #{i}, #{v}, undo, &trap);"]
      end
    end

    def function
      s = "S_#{@f.name}"
      body = block(@f.body, 1)
      floats, ints = (@f.ranges.keys - @f.params).partition { |n| float?(n) }
      locals = ints.map { |n| "v_#{n}" } + @temps
      reals = floats.map { |n| "v_#{n}" } + @ftemps
      o = +"struct #{s} { #{(@fields.map { |f| "#{type(:"f_#{f}")} f_#{f};" } + @carried.map { |c| "#{type(:"o_#{c}")} o_#{c};" }).join(' ')} i64 trap; };\n"
      o << "static inline struct #{s} #{@f.name}(#{(@f.params.map { |p| "#{type(p)} v_#{p}" } + (@arrays.empty? ? [] : ['uint64_t *const M', 'const herd_ary_t *const arys', 'herd_undo_t *const undo'])).join(', ')}) {\n  struct #{s} r;\n  i64 trap = 0L;\n"
      locals.each_slice(8) { |g| o << "  i64 #{g.map { |n| "#{n} = 0L" }.join(', ')};\n" }
      reals.each_slice(8) { |g| o << "  f64 #{g.map { |n| "#{n} = 0.0" }.join(', ')};\n" }
      body.each { |l| o << "  #{l}\n" }
      @fields.each { |f| o << "  r.f_#{f} = v_f_#{f};\n" }
      @carried.each { |c| o << "  r.o_#{c} = v_o_#{c};\n" }
      o << "  r.trap = trap;\n  return r;\n}\n"
    end

    def args = (@fields.map { |f| "col_#{f}[i]" } + @outer.each_index.reject { |k| @bare.include?(@outer[k]) }.map { |k| "outer[#{k}]" } + (@arrays.empty? ? [] : %w[M arys undo])).join(", ")
    def written(lower) = @fields & lower.written

    # Metal: 欄ごとの列。書かない欄は読むだけ
    def kernel(lower)
      k = -1
      ins = @fields.map { |f| "device const long *col_#{f} [[buffer(#{k += 1})]]" }
      outs = written(lower).map { |f| "device long *new_#{f} [[buffer(#{k += 1})]]" }
      ins += outs + ["device uchar *trap [[buffer(#{k += 1})]]"]
      ins << "constant long *outer [[buffer(#{k += 1})]]" unless @outer.empty?
      "kernel void #{@f.name}_kernel(#{(ins + ['uint i [[thread_position_in_grid]]']).join(",\n    ")})\n{\n" \
        "  struct S_#{@f.name} r = #{@f.name}(#{args});\n#{written(lower).map { |f| "  new_#{f}[i] = r.f_#{f};\n" }.join}  trap[i] = (uchar)r.trap;\n}\n"
    end

    # CPU: 同じ事を順に。横に並べるのはコンパイラに任せる
    def loop_c(lower)
      ins = @fields.map { |f| "const i64 *restrict col_#{f}" } + written(lower).map { |f| "i64 *restrict new_#{f}" }
      "void #{@f.name}_run(#{(ins + ['unsigned char *restrict trap', 'const i64 *restrict outer', 'unsigned from', 'unsigned to']).join(', ')}) {\n" \
        "  for (unsigned i = from; i < to; i++) {\n    struct S_#{@f.name} r = #{@f.name}(#{args});\n#{written(lower).map { |f| "    new_#{f}[i] = r.f_#{f};\n" }.join}    trap[i] = (unsigned char)r.trap;\n  }\n}\n"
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
  Made = Struct.new(:name, :klass, :fields, :written, :outer, :core, :c, :msl, :fn, :args, :each, :scopes, :uses, :carried, :arrays, :consts, :kinds, :objects, :props)

  # source の、at 番目の each を、クラス klass の物の群れとして。値は全部整数
  def compile(source, klass, at: 0, carry: false)
    low, *rest = lower(source, klass, at, carry)
    made(klass, low, Types.new(low.func, low.func.params.to_h { |p| [p, :i] }), *rest)
  end

  # 欄と外の変数が整数か小数かの、あり得る組み合わせごとに。できない所の少ない順に、多くて MOST 通り
  MOST = 12
  def variants(source, klass, at: 0, carry: false)
    low, *rest = lower(source, klass, at, carry)
    names = low.func.params
    raise Error, "too many values" if names.size > 10
    all = [:i, :f].repeated_permutation(names.size).filter_map do |ks|
      Types.new(low.func, names.zip(ks).to_h)
    rescue Types::Mismatch
      nil
    end
    raise Error, "no types fit" if all.empty?
    all.sort_by.with_index { |t, i| [t.traps, i] }.first(MOST).map { |t| made(klass, low, t, *rest) }
  end

  def lower(source, klass, at, carry)
    root = Prism.parse(source).then { |r| r.errors.empty? ? r.value : raise(Error, r.errors.first.message) }
    k = classes(root).fetch(klass) { raise Error, "no class #{klass}" }
    each = eaches(root).fetch(at) { raise Error, "no each" }
    around = scopes(root, each)
    [Lower.new(each, k, around, carry: carry), each, around]
  end

  # f64 は CPU だけ。GPU (Metal) に 64 bit の小数は無い
  REAL = "typedef double f64;\nstatic inline i64 f2i(f64 x) { return x > -9.0e18 && x < 9.0e18 ? (i64)x : 0L; }\n"
  def made(klass, low, types, each, around)
    func = types.func
    Ranges.new(func)
    e = Emit.new(func, low.fields, low.outer, low.carried, low.arrays, low.objects, types.kinds)
    fn = e.function
    real = low.func.params.any? { |p| types.kinds[p] == :f } || fn.include?("f64")
    msl = "#include <metal_stdlib>\nusing namespace metal;\n\n#{Rb2Msl::PRELUDE}\n#{fn}\n#{e.kernel(low)}" unless real
    Made.new(func.name, klass, low.fields, low.fields & low.written, low.outer, Rb2Msl::PRELUDE + "\n" + fn, Rb2Msl::PRELUDE + (real ? REAL : "") + "\n" + fn + "\n" + (real ? "" : e.loop_c(low)),
             msl, fn, e.args, each, around, low.uses, low.carried, low.arrays, low.consts, types.kinds, low.objects, low.props)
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
