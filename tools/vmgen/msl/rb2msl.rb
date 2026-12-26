# 試作: `#: (Integer, ...) -> Integer` の注釈が付いた関数 (mruby ソースコードとしても Ruby コードとしても読める範囲) を、
# Metal の言語 (MSL) の文字列に変える (Ruby コード、CRuby と Prism で走る)。
#
# - 出す本体は、C99、C++17、MSL のどれでも同じ意味になる部分だけを使う。だから同じ文字列を CPU の native にも使える
# - 整数は 64 bit。値の幅を区間で追い、64 bit に収まると示せた演算はそのまま、示せない演算には検査を付ける。
#   検査に掛かった並び (lane) は trap = 1 を返す。その並びは CPU の VM でやり直す約束 (黙って違う答えを返さない)
# - 変えられない書き方は Error (行つき)。変えられる物: 整数の局所変数、整数の定数、+ - * / % & | ^ << >>、単項 -、
#   比較、&& || !、if / unless / while / until (文と後置)、最後の式か最後の return
require "prism"

module Rb2Msl
  class Error < StandardError
    attr_reader :line
    def initialize(msg, line = nil)
      super(line ? "line #{line}: #{msg}" : msg)
      @line = line
    end
  end

  MIN = -(2**63)
  MAX = 2**63 - 1
  FULL = [MIN, MAX].freeze
  SIG = /\A#: \((.*)\) -> (\S+)\z/

  # C99 / C++17 / MSL で同じ意味になる前置き。符号付きの桁あふれは 3 つとも未定義なので、符号無しで計算して戻す
  PRELUDE = <<~C
    typedef long i64;
    typedef unsigned long u64;
    struct R2 { i64 v; i64 trap; };
    static inline i64 wadd(i64 a, i64 b) { return (i64)((u64)a + (u64)b); }
    static inline i64 wsub(i64 a, i64 b) { return (i64)((u64)a - (u64)b); }
    static inline i64 wmul(i64 a, i64 b) { return (i64)((u64)a * (u64)b); }
    static inline i64 wshl(i64 a, i64 n) { return (i64)((u64)a << (u64)(n & 63L)); }
    static inline i64 wshr(i64 a, i64 n) { return a >> (n & 63L); }
    static inline i64 oadd(i64 a, i64 b, i64 r) { return (i64)(((a ^ r) & (b ^ r)) < 0L); }
    static inline i64 osub(i64 a, i64 b, i64 r) { return (i64)(((a ^ b) & (a ^ r)) < 0L); }
    static inline i64 bad_div(i64 a, i64 b) { return (i64)(b == 0L || (b == -1L && a == (-9223372036854775807L - 1L))); }
    static inline i64 omul(i64 a, i64 b, i64 r) {
      if (a == 0L || b == 0L) return 0L;
      if (bad_div(r, a) != 0L || bad_div(r, b) != 0L) return 1L;
      return (i64)(r / a != b);
    }
    static inline i64 rb_div(i64 a, i64 b) {
      if (bad_div(a, b) != 0L) return 0L;
      i64 q = a / b;
      if (a % b != 0L && ((a < 0L) != (b < 0L))) q = q - 1L;
      return q;
    }
    static inline i64 rb_mod(i64 a, i64 b) {
      if (bad_div(a, b) != 0L) return 0L;
      i64 m = a % b;
      if (m != 0L && ((m < 0L) != (b < 0L))) m = m + b;
      return m;
    }
  C

  Func = Struct.new(:name, :params, :body, :line, :checks, :ranges, :nops)

  module_function

  # source の中の、注釈の付いた関数を全部
  def parse(source)
    parsed = Prism.parse(source)
    raise Error, parsed.errors.first.message unless parsed.errors.empty?
    marks = parsed.comments.to_h { |c| [c.location.start_line, c.slice] }
    out = []
    todo = [parsed.value]
    while (n = todo.shift)
      if n.is_a?(Prism::DefNode) && (m = marks[n.location.start_line - 1]) && m.start_with?("#:")
        out << Lower.new(n, m).func
      else
        todo.concat(n.compact_child_nodes)
      end
    end
    out
  end

  # Prism の木 → 小さい木。式: [:int, v] [:var, name] [:bin, op, l, r, id] / 条件: [:cmp, op, l, r] [:and, l, r] [:or, l, r] [:not, c]
  # 文: [:set, name, e] [:if, c, then, else] [:while, c, body] [:ret, e]
  class Lower
    BIN = %i[+ - * / % & | ^ << >>].freeze
    CMP = %i[== != < <= > >=].freeze
    attr_reader :func

    def initialize(node, mark)
      @name = node.name.to_s
      @nid = 0
      m = SIG.match(mark) or bad(node, "annotation must be `#: (Integer, ...) -> Integer`")
      types = m[1].split(",").map { |t| t.strip.split.first }
      bad(node, "only Integer arguments and result can go to the GPU yet (got #{m[1]} -> #{m[2]})") unless m[2] == "Integer" && types.all?("Integer")
      ps = node.parameters
      bad(node, "only required arguments") if ps && !(ps.optionals.empty? && ps.rest.nil? && ps.keywords.empty? && ps.keyword_rest.nil? && ps.block.nil? && ps.posts.empty?)
      params = (ps&.requireds || []).map(&:name)
      bad(node, "annotation has #{types.size} arguments, def has #{params.size}") unless types.size == params.size
      @set = params.dup
      list = node.body.is_a?(Prism::StatementsNode) ? node.body.body : bad(node, "empty or rescue body")
      body = list[0...-1].flat_map { |s| stmt(s) }
      last = list.last
      last = last.arguments&.arguments&.first || bad(last, "return needs a value") if last.is_a?(Prism::ReturnNode)
      body << [:ret, expr(last)]
      @func = Func.new(@name, params, body, node.location.start_line, {}, {}, @nid)
    end

    def bad(node, what) = raise(Error.new("#{@name}: #{what}: #{node.slice.lines.first.strip}", node.location.start_line))

    def stmts(node) = node ? node.body.flat_map { |s| stmt(s) } : []

    def stmt(n)
      case n
      when Prism::LocalVariableWriteNode
        e = expr(n.value)
        @set |= [n.name]
        [[:set, n.name, e]]
      when Prism::LocalVariableOperatorWriteNode
        bad(n, "operator #{n.binary_operator}=") unless BIN.include?(n.binary_operator)
        [[:set, n.name, bin(n.binary_operator, var(n, n.name), expr(n.value))]]
      when Prism::IfNode, Prism::UnlessNode
        c = cond(n.predicate)
        before = @set.dup
        a = stmts(n.statements)
        after_a = @set
        @set = before.dup
        other = n.is_a?(Prism::IfNode) ? n.subsequent : n.else_clause
        b = case other
            when nil then []
            when Prism::ElseNode then stmts(other.statements)
            else stmt(other)
            end
        @set = after_a & @set # どちらの枝でも入れた変数だけが、後ろで読める
        n.is_a?(Prism::IfNode) ? [[:if, c, a, b]] : [[:if, c, b, a]]
      when Prism::WhileNode, Prism::UntilNode
        c = cond(n.predicate)
        c = [:not, c] if n.is_a?(Prism::UntilNode)
        before = @set.dup
        body = stmts(n.statements)
        @set = before # 輪が 0 回の時もある
        [[:while, c, body]]
      else bad(n, "this statement cannot go to the GPU (#{n.class.name.split('::').last})")
      end
    end

    def var(n, name)
      bad(n, "#{name} may be read before it is set (nil is not an Integer)") unless @set.include?(name)
      [:var, name]
    end

    def bin(op, l, r) = [:bin, op, l, r, (@nid += 1)]

    def expr(n)
      case n
      when Prism::IntegerNode
        bad(n, "integer does not fit in 64 bit") unless n.value.between?(MIN, MAX)
        [:int, n.value]
      when Prism::LocalVariableReadNode then var(n, n.name)
      when Prism::ParenthesesNode
        bad(n, "empty or multi-statement parentheses") unless n.body.is_a?(Prism::StatementsNode) && n.body.body.size == 1
        expr(n.body.body[0])
      when Prism::CallNode
        args = n.arguments&.arguments || []
        if n.receiver && BIN.include?(n.name) && args.size == 1 && n.block.nil?
          bin(n.name, expr(n.receiver), expr(args[0]))
        elsif n.receiver && n.name == :-@ && args.empty?
          bin(:-, [:int, 0], expr(n.receiver))
        else bad(n, "call of #{n.name} cannot go to the GPU")
        end
      else bad(n, "this expression cannot go to the GPU (#{n.class.name.split('::').last})")
      end
    end

    def cond(n)
      case n
      when Prism::AndNode then [:and, cond(n.left), cond(n.right)]
      when Prism::OrNode then [:or, cond(n.left), cond(n.right)]
      when Prism::ParenthesesNode
        bad(n, "empty or multi-statement parentheses") unless n.body.is_a?(Prism::StatementsNode) && n.body.body.size == 1
        cond(n.body.body[0])
      when Prism::TrueNode then [:cmp, :==, [:int, 0], [:int, 0]]
      when Prism::FalseNode then [:cmp, :!=, [:int, 0], [:int, 0]]
      when Prism::CallNode
        args = n.arguments&.arguments || []
        if n.receiver && CMP.include?(n.name) && args.size == 1
          [:cmp, n.name, expr(n.receiver), expr(args[0])]
        elsif n.receiver && n.name == :! && args.empty?
          [:not, cond(n.receiver)]
        else bad(n, "a condition must be a comparison (an Integer is always true in Ruby)")
        end
      else bad(n, "a condition must be a comparison (#{n.class.name.split('::').last})")
      end
    end
  end

  # 値の幅を区間 [lo, hi] で追う。64 bit から出るかもしれない演算の id を f.checks に、変数ごとの幅を f.ranges に入れる。
  # 検査を付けた演算の結果は 64 bit の中 (出た並びは trap) なので、その先は [MIN, MAX] として続ける
  class Ranges
    def initialize(func)
      @f = func
      env = func.params.to_h { |p| [p, FULL] }
      func.params.each { |p| note(p, FULL) }
      run(func.body, env)
    end

    def note(name, r) = @f.ranges[name] = join(@f.ranges[name], r)
    def join(a, b) = a.nil? ? b : (b.nil? ? a : [[a[0], b[0]].min, [a[1], b[1]].max])
    def join_env(a, b) = a.nil? ? b : (b.nil? ? a : (a.keys & b.keys).to_h { |k| [k, join(a[k], b[k])] })

    # env が nil = そこへは届かない
    def run(list, env)
      list.each do |s|
        break if env.nil?
        case s[0]
        when :set
          r = ev(s[2], env)
          note(s[1], r)
          env = env.merge(s[1] => r)
        when :if
          env = join_env(run(s[2], refine(s[1], env, true)), run(s[3], refine(s[1], env, false)))
        when :while
          cur = env
          rounds = 0
          loop do
            nxt = join_env(cur, run(s[2], refine(s[1], cur, true)))
            break if nxt == cur
            rounds += 1
            nxt = nxt.to_h { |k, v| [k, [v[0] < cur[k][0] ? MIN : v[0], v[1] > cur[k][1] ? MAX : v[1]]] } if rounds > 8 # 止まらない端は開く
            cur = nxt
          end
          env = refine(s[1], cur, false)
        when :ret then ev(s[1], env)
        end
      end
      env
    end

    def ev(e, env)
      case e[0]
      when :int then [e[1], e[1]]
      when :var then env.fetch(e[1])
      when :bin
        l = ev(e[2], env)
        r = ev(e[3], env)
        res, risky = op(e[1], l, r)
        risky ||= res[0] < MIN || res[1] > MAX
        @f.checks[e[4]] = true if risky
        risky ? FULL : res
      end
    end

    # [結果の区間, 区間に関係なく検査が要るか]
    def op(o, l, r)
      case o
      when :+ then [[l[0] + r[0], l[1] + r[1]], false]
      when :- then [[l[0] - r[1], l[1] - r[0]], false]
      when :* then (c = l.product(r).map { |a, b| a * b }; [[c.min, c.max], false])
      when :&
        if l[0] >= 0 && r[0] >= 0 then [[0, [l[1], r[1]].min], false]
        elsif r[0] >= 0 then [[0, r[1]], false]
        elsif l[0] >= 0 then [[0, l[1]], false]
        else [FULL, false]
        end
      when :|, :^
        l[0] >= 0 && r[0] >= 0 ? [[0, (1 << [l[1], r[1]].max.bit_length) - 1], false] : [FULL, false]
      when :>>
        r[0] >= 0 && r[1] <= 63 ? [[l[0] >> r[1], l[1] >> r[1]].minmax.then { |a, b| [[a, l[0] >> r[0]].min, [b, l[1] >> r[0]].max] }, false] : [FULL, true]
      when :<<
        r[0] >= 0 && r[1] <= 63 ? [[[l[0] << r[1], l[0] << r[0]].min, [l[1] << r[1], l[1] << r[0]].max], false] : [FULL, true]
      when :/
        return [FULL, true] if r[0] <= 0 && r[1] >= 0 # 0 で割るかもしれない
        return [FULL, true] if r[0] <= -1 && r[1] >= -1 && l[0] == MIN
        m = [l[0].abs, l[1].abs].max
        [[-m, m], false]
      when :%
        return [FULL, true] if r[0] <= 0 && r[1] >= 0
        r[0] > 0 ? [[0, r[1] - 1], false] : [[r[0] + 1, 0], false]
      end
    end

    # 条件が want の時の env (変数と区間の比較だけ絞る)。届かなければ nil
    def refine(c, env, want)
      return nil if env.nil?
      case c[0]
      when :not then refine(c[1], env, !want)
      when :and then want ? refine(c[2], refine(c[1], env, true), true) : join_env(refine(c[1], env, false), refine(c[2], refine(c[1], env, true), false))
      when :or then want ? join_env(refine(c[1], env, true), refine(c[2], refine(c[1], env, false), true)) : refine(c[2], refine(c[1], env, false), false)
      when :cmp
        o = want ? c[1] : { :== => :!=, :!= => :==, :< => :>=, :>= => :<, :> => :<=, :<= => :> }.fetch(c[1])
        l = ev(c[2], env)
        r = ev(c[3], env)
        nl, nr = narrow(o, l, r)
        return nil if nl[0] > nl[1] || nr[0] > nr[1]
        env = env.merge(c[2][1] => nl) if c[2][0] == :var
        env = env.merge(c[3][1] => nr) if c[3][0] == :var
        env
      end
    end

    def narrow(o, l, r)
      case o
      when :< then [[l[0], [l[1], r[1] - 1].min], [[r[0], l[0] + 1].max, r[1]]]
      when :<= then [[l[0], [l[1], r[1]].min], [[r[0], l[0]].max, r[1]]]
      when :> then narrow(:<, r, l).reverse
      when :>= then narrow(:<=, r, l).reverse
      when :== then (m = [[l[0], r[0]].max, [l[1], r[1]].min]; [m, m])
      else [l, r]
      end
    end
  end

  # 小さい木 → C99 / C++17 / MSL に共通の文
  class Emit
    def initialize(func)
      @f = func
      @tmp = 0
      @temps = []
    end

    def lit(v) = v == MIN ? "(-9223372036854775807L - 1L)" : (v.negative? ? "(#{v}L)" : "#{v}L")
    def temp = "t#{@tmp += 1}".tap { |t| @temps << t }

    # [前に置く文, 式]
    def ex(e)
      case e[0]
      when :int then [[], lit(e[1])]
      when :var then [[], "v_#{e[1]}"]
      when :bin
        pl, l = ex(e[2])
        pr, r = ex(e[3])
        pre = pl + pr
        checked = @f.checks[e[4]]
        case e[1]
        when :&, :|, :^ then [pre, "(#{l} #{e[1]} #{r})"]
        when :+, :-, :*
          return [pre, "(#{l} #{e[1]} #{r})"] unless checked
          a, b, t = hold(pre, l), hold(pre, r), temp
          w = { :+ => "add", :- => "sub", :* => "mul" }.fetch(e[1])
          pre << "#{t} = w#{w}(#{a}, #{b});" << "trap |= o#{w}(#{a}, #{b}, #{t});"
          [pre, t]
        when :>>
          return [pre, "(#{l} >> #{r})"] unless checked
          b = hold(pre, r)
          pre << "trap |= (i64)(#{b} < 0L || #{b} > 63L);"
          [pre, "wshr(#{l}, #{b})"]
        when :<<
          return [pre, "(#{l} << #{r})"] unless checked
          a, b, t = hold(pre, l), hold(pre, r), temp
          pre << "#{t} = wshl(#{a}, #{b});" << "trap |= (i64)(#{b} < 0L || #{b} > 63L || wshr(#{t}, #{b}) != #{a});"
          [pre, t]
        when :/, :%
          f = e[1] == :/ ? "rb_div" : "rb_mod"
          return [pre, "#{f}(#{l}, #{r})"] unless checked
          a, b = hold(pre, l), hold(pre, r)
          pre << "trap |= bad_div(#{a}, #{b});"
          [pre, "#{f}(#{a}, #{b})"]
        end
      end
    end

    # 2 度使う式は、1 度だけ計算する
    def hold(pre, s)
      return s if s.match?(/\A(v_\w+|t\d+|\(?-?\d+L\)?)\z/)
      t = temp
      pre << "#{t} = #{s};"
      t
    end

    # 条件。右側の前置きの文は、短絡せずに先に計算する (副作用は trap だけで、余計な trap は CPU のやり直しになるだけ)
    def cd(c)
      case c[0]
      when :cmp
        pl, l = ex(c[2])
        pr, r = ex(c[3])
        [pl + pr, "(#{l} #{c[1]} #{r})"]
      when :not then (p, s = cd(c[1]); [p, "(!#{s})"])
      when :and, :or
        pl, l = cd(c[1])
        pr, r = cd(c[2])
        [pl + pr, "(#{l} #{c[0] == :and ? '&&' : '||'} #{r})"]
      end
    end

    def block(list, ind)
      list.flat_map do |s|
        case s[0]
        when :set then (pre, e = ex(s[2]); pre + ["v_#{s[1]} = #{e};"])
        when :ret then (pre, e = ex(s[1]); pre + ["r.v = #{e};"])
        when :if
          pre, c = cd(s[1])
          out = pre + ["if #{c} {", *block(s[2], ind).map { |l| "  #{l}" }]
          out += ["} else {", *block(s[3], ind).map { |l| "  #{l}" }] unless s[3].empty?
          out << "}"
        when :while
          pre, c = cd(s[1])
          body = block(s[2], ind).map { |l| "  #{l}" }
          pre.empty? ? ["while #{c} {", *body, "}"] : ["while (1) {", *pre.map { |l| "  #{l}" }, "  if (!#{c}) break;", *body, "}"]
        end
      end
    end

    def function
      body = block(@f.body, 1)
      locals = (@f.ranges.keys - @f.params).map { |n| "v_#{n}" } + @temps
      o = +"static inline struct R2 #{@f.name}(#{@f.params.map { |p| "i64 v_#{p}" }.join(', ')}) {\n"
      o << "  struct R2 r;\n  i64 trap = 0L;\n"
      locals.each_slice(8) { |g| o << "  i64 #{g.map { |n| "#{n} = 0L" }.join(', ')};\n" }
      body.each { |l| o << "  #{l}\n" }
      o << "  r.trap = trap;\n  return r;\n}\n"
    end

    # 並び 1 本が 1 回の呼び出し。引数は in に並び順で詰める (64 bit × 引数の数)、答えは out、やり直しの印は trap
    def kernel
      n = @f.params.size
      args = (0...n).map { |i| "in[tid * #{n}u + #{i}u]" }.join(", ")
      <<~MSL
        kernel void #{@f.name}_kernel(device const long *in [[buffer(0)]],
                                      device long *out [[buffer(1)]],
                                      device uchar *trap [[buffer(2)]],
                                      uint tid [[thread_position_in_grid]])
        {
          struct R2 r = #{@f.name}(#{args});
          out[tid] = r.v;
          trap[tid] = (uchar)r.trap;
        }
      MSL
    end
  end

  # source → { funcs:, core: (C / C++ / MSL に共通の本体), msl: (Metal に渡す文字列) }
  def convert(source)
    funcs = parse(source)
    raise Error, "no `#:` annotated def" if funcs.empty?
    funcs.each { |f| Ranges.new(f) }
    emits = funcs.map { |f| Emit.new(f) }
    core = PRELUDE + "\n" + emits.map(&:function).join("\n")
    msl = "#include <metal_stdlib>\nusing namespace metal;\n\n" + core + "\n" + emits.map(&:kernel).join("\n")
    { funcs: funcs, core: core, msl: msl }
  end

  # 変数ごとの幅と、検査の数の報告
  def report(f)
    fits = f.ranges.select { |_, r| r[0] >= -(2**31) && r[1] <= 2**31 - 1 }.keys
    "#{f.name}: ops #{f.nops}, checked #{f.checks.size}, vars #{f.ranges.size}, proven 32 bit: #{fits.join(' ')}; needs 64 bit: #{(f.ranges.keys - fits).join(' ')}"
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    r = Rb2Msl.convert(File.read(ARGV.fetch(0)))
    r[:funcs].each { |f| warn Rb2Msl.report(f) }
    puts r[:msl]
  rescue Rb2Msl::Error => e
    warn "refused: #{e.message}"
    exit 1
  end
end
