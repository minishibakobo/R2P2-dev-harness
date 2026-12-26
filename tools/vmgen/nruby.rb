# firmware のメソッド (fpga/firmware/*.rb の def、mruby ソースコード) を、C の関数にする (Ruby コード)。
#
# - **できる所だけ**を変える。変えられない所 (例外、確保、user の Ruby の呼び出し、整数でない演算、桁あふれ) に来たら 0 を返して降り、
#   VM がいつものバイトコードを初めから走らせる。だから降りる所より前に記憶へ書いてはいけない: 書いた後に降り得る関数は Unfit で断る
# - 意味は firmware のまま。値は {tag, 64 bit} の組で、整数の + - * < などは tag が整数の時だけ
# - 中で呼ぶ firmware の関数 (__fpga_*) も同じように C にする。回っている (自分を呼ぶ) 物は降りる
require "prism"
require_relative "../fpga/v2/layout"

module VmGen
  class Nruby
    class Unfit < StandardError; end
    L = FpgaV2::Layout
    FIRMWARE = File.expand_path("../../fpga/firmware/*.rb", __dir__)
    CLASS_AT = { "Array" => :array_class, "String" => :string_class, "Hash" => :hash_class, "Range" => :range_class, "Integer" => :integer_class, "NilClass" => :nil_class, "Object" => :object_class }.freeze # 像の見出しの欄
    # C にするメソッド。よく呼ばれる物から足す (答えは変わらないので、足し引きは速さだけの事)
    METHODS = %w[Array#[] Array#[]= Array#size Array#empty? Integer#>> Integer#<< Integer#& Integer#| Integer#^ Integer#== Integer#<=> Integer#~ Integer#%
                 String#size String#empty? Hash#size Hash#empty? NilClass#nil? Object#nil?].freeze
    BIN = { :+ => "add", :- => "sub", :* => "mul" }.freeze
    CMP = %i[< > <= >=].freeze
    BITS = { __fpga_and: "&", __fpga_or: "|", __fpga_xor: "^" }.freeze

    attr_reader :names

    def initialize
      @defs = {}
      Dir[FIRMWARE].sort.each { |f| scan(Prism.parse_file(f).value, nil) }
      @done = {}
      @busy = []
      @out = +""
      @skipped = {}
      @names = METHODS.select do |m|
        @defs.key?(m) && fn(m)
      rescue Unfit => e
        @skipped[m] = e.message
        false
      end
    end
    attr_reader :skipped

    # バイトコードの番地 → C の関数の番号。像の中の番地は、同じ firmware なら変わらない。user が再定義したメソッドは別の番地なので、当たらない
    def ireps(ref)
      @names.each_with_index.to_h do |m, i|
        klass, name = m.split("#")
        c = ref.r32(L::IMG.fetch(CLASS_AT.fetch(klass)) * L::WORD)
        v = ref.method_in(c, ref.sym_id(name))
        raise "#{m} is not a method" if v == L::MT_REMOVED || v.zero?
        [ref.r32((v & ~7) + L::P_BODY), i + 1]
      end
    end

    # C の関数の全部と、番号で呼ぶ表。番号 0 は無し
    def source
      table = @names.map do |m|
        req, opt = arity(m)
        [cname(m), req, req + opt]
      end
      <<~C
        typedef struct { uint64_t p; uint32_t t; } val_t;
        #define V(tag, x) ((val_t){(uint64_t)(x), (tag)})
        #define INT(v) ({ const val_t v_ = (v); if (UNLIKELY(v_.t != 3)) return 0; (int64_t)v_.p; })
        #define ARITH(op, a, b) ({ int64_t r_; if (UNLIKELY(__builtin_##op##_overflow((int64_t)(a), (int64_t)(b), &r_))) return 0; r_; })
        static inline uint64_t shift(uint64_t x, int64_t n) { return n >= 0 ? (n > 63 ? 0 : x << n) : (n < -63 ? 0 : x >> -n); }
        #{@out}
        typedef int (*native_t)(uint64_t *M, uint32_t v, uint32_t n, val_t *out);
        #{table.each_with_index.map { |(c, lo, hi), i| wrapper(c, lo, hi, i + 1) }.join}static const native_t NATIVE[] = {0, #{(1..table.size).map { |i| "native_#{i}" }.join(', ')}};
      C
    end

    private

    def scan(node, klass)
      case node
      when Prism::ClassNode, Prism::ModuleNode then klass = node.constant_path.slice
      when Prism::SingletonClassNode then return
      when Prism::DefNode
        return if node.receiver
        @defs["#{klass || 'Object'}##{node.name}"] = node
        @defs[node.name.to_s] = node if node.name.start_with?("__fpga_")
        return
      end
      node.compact_child_nodes.each { |c| scan(c, klass) }
    end

    def cname(m) = "n_#{m.gsub(/[^A-Za-z0-9_]/) { |c| format('_%02x', c.ord) }}"

    def arity(m)
      ps = @defs.fetch(m).parameters
      return [0, 0] unless ps
      raise Unfit, "parameters" if ps.rest || ps.posts.any? || ps.keywords.any? || ps.keyword_rest || ps.block
      [ps.requireds.size, ps.optionals.size]
    end

    # 引数は R[a+1] から。n は渡された数
    def wrapper(c, lo, hi, i)
      args = (0...hi).map { |k| k < lo ? "ARG(#{k + 1})" : "n > #{k} ? ARG(#{k + 1}) : V(15, 0)" }
      "static int native_#{i}(uint64_t *M, uint32_t v, uint32_t n, val_t *out) {\n" \
        "  if (n < #{lo} || n > #{hi}) return 0;\n#define ARG(k) V(GETT(v + 16 * (k)), GETP(v + 16 * (k)))\n  return #{c}(M, ARG(0)#{args.map { |a| ", #{a}" }.join}, out);\n#undef ARG\n}\n"
    end

    # 関数 1 つ。中で呼ぶ物を先に出す
    def fn(m)
      return @done.fetch(m) if @done.key?(m)
      raise Unfit, "#{m} calls itself" if @busy.include?(m)
      @busy << m
      saved = [@body, @vars, @tmp, @dirty, @stores, @depth]
      node = @defs.fetch(m)
      req, opt = arity(m)
      @body = []
      @vars = {}
      @tmp = 0
      @dirty = @stores = false
      params = (node.parameters&.requireds || []).map(&:name) + (node.parameters&.optionals || []).map(&:name)
      params.each { |p| @vars[p] = true }
      (node.parameters&.optionals || []).each { |o| put("if (l_#{o.name}.t == 15) {"); put("l_#{o.name} = #{val(o.value)}; }") }
      last = node.body ? val(node.body) : "V(0, 0)"
      put("*out = #{last}; return 1;")
      locals = (@vars.keys - params).map { |v| " val_t l_#{v} = V(0, 0);" }.join
      @out << "static #{'inline ' unless m.include?('#')}int #{cname(m)}(uint64_t *M, val_t self#{params.map { |p| ", val_t l_#{p}" }.join}, val_t *out) {#{locals}\n  #{@body.join("\n  ")}\n}\n"
      @done[m] = { stores: @stores, req: req, opt: opt }
    ensure
      @busy.delete(m)
      @body, @vars, @tmp, @dirty, @stores, @depth = saved if saved
    end

    def put(s) = @body << s
    def tmp = "t#{@tmp += 1}"

    # ここで降りる。もう書いていたら、やり直せないので断る
    def bail(why)
      raise Unfit, "may give up after a store (#{why})" if @dirty
      nil
    end

    def give_up(why) = (bail(why); put("return 0; /* #{why} */"); "V(0, 0)")

    def int(node)
      return "INT64_C(#{node.value})" if node.is_a?(Prism::IntegerNode)
      bail("not an Integer")
      "INT(#{val(node)})"
    end

    # primitive の引数は、tag を見ずに 64 bit をそのまま使う
    def raw(node) = "(#{val(node)}).p"

    # 真か (C の int)
    def truth(node)
      case node
      when Prism::ParenthesesNode then return truth(node.body.body[0]) if node.body&.body&.size == 1
      when Prism::AndNode, Prism::OrNode
        t = tmp
        put("int #{t} = #{truth(node.left)};")
        put("if (#{'!' if node.is_a?(Prism::OrNode)}#{t}) {")
        branch { put("#{t} = #{truth(node.right)}; }") }
        merge(1)
        return t
      when Prism::CallNode
        return "!(#{truth(node.receiver)})" if node.name == :! && node.receiver
        if CMP.include?(node.name)
          a = hold("int64_t", int(node.receiver))
          return "(#{a} #{node.name} #{int(node.arguments.arguments[0])})"
        end
        return same(node) if %i[== !=].include?(node.name) && node.receiver
      end
      t = hold("val_t", val(node))
      "(#{t}.t != 0 && #{t}.t != 1)"
    end

    # == と !=: 整数、nil、true、false、シンボル、undef どうしだけ (物と小数は降りる)
    def same(node)
      a = hold("val_t", val(node.receiver))
      b = hold("val_t", val(node.arguments.arguments[0]))
      bail("== of objects")
      put("if (#{a}.t == 5 || #{a}.t == 7 || #{b}.t == 5) return 0;")
      "(#{'!' if node.name == :!=}(#{a}.t == #{b}.t && #{a}.p == #{b}.p))"
    end

    def hold(type, e) = tmp.tap { |t| put("const #{type} #{t} = #{e};") }

    # 分かれ道の中。書いたかどうかは、どちらかの道で書いていれば書いた事にする
    def branch
      before = @dirty
      r = yield
      after = @dirty
      @dirty = before
      (@after ||= []) << after
      r
    end

    def merge(count) = @dirty |= @after.pop(count).any?

    def val(node)
      case node
      when nil, Prism::NilNode then "V(0, 0)"
      when Prism::TrueNode then "V(2, 0)"
      when Prism::FalseNode then "V(1, 0)"
      when Prism::SelfNode then "self"
      when Prism::IntegerNode then node.value.bit_length < 64 ? "V(3, INT64_C(#{node.value}))" : give_up("a big literal")
      when Prism::LocalVariableReadNode then "l_#{node.name}"
      when Prism::LocalVariableWriteNode then assign(node.name, val(node.value))
      when Prism::LocalVariableOperatorWriteNode then assign(node.name, "V(3, #{arith(node.binary_operator, "INT(l_#{node.name})", node.value)})")
      when Prism::ParenthesesNode then val(node.body)
      when Prism::StatementsNode
        *head, last = node.body
        head.each { |n| v = val(n); put("(void)(#{v});") }
        val(last)
      when Prism::ReturnNode
        put("*out = #{val(node.arguments&.arguments&.first)}; return 1;")
        "V(0, 0)"
      when Prism::IfNode, Prism::UnlessNode then choose(node)
      when Prism::ElseNode then val(node.statements)
      when Prism::WhileNode then loop_of(node)
      when Prism::AndNode, Prism::OrNode
        t = tmp
        put("val_t #{t} = #{val(node.left)};")
        put("if (#{t}.t #{node.is_a?(Prism::AndNode) ? '> 1' : '<= 1'}) {")
        branch { put("#{t} = #{val(node.right)}; }") }
        merge(1)
        t
      when Prism::CallNode then call(node)
      else give_up(node.class.name.split("::").last)
      end
    end

    def assign(name, e)
      @vars[name] = true
      put("l_#{name} = #{e};")
      "l_#{name}"
    end

    def choose(node)
      t = tmp
      c = truth(node.predicate)
      put("val_t #{t} = V(0, 0);")
      put("if (#{'!' if node.is_a?(Prism::UnlessNode)}(#{c})) {")
      branch { put("#{t} = #{val(node.statements)};") }
      put("} else {")
      branch { put("#{t} = #{val(node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause)}; }") }
      merge(2)
      t
    end

    def loop_of(node)
      raise Unfit, "begin ... end while" if node.begin_modifier?
      before = @stores
      put("for (;;) {")
      put("if (!(#{truth(node.predicate)})) break;")
      put("(void)(#{val(node.statements)}); }")
      raise Unfit, "a loop with a store" if @stores != before # 2 周目で降りると、書いた後になる
      "V(0, 0)"
    end

    def arith(op, a, node)
      return give_up("operator #{op}") && "0" unless BIN.key?(op)
      a = hold("int64_t", a)
      b = int(node)
      bail("overflow")
      "ARITH(#{BIN[op]}, #{a}, #{b})"
    end

    def call(node)
      args = node.arguments&.arguments || []
      name = node.name
      return give_up("a block") if node.block || args.any? { |a| a.is_a?(Prism::SplatNode) || a.is_a?(Prism::KeywordHashNode) }
      return prim(name, args) if node.receiver.nil? && name.start_with?("__fpga_")
      return give_up("a call of #{name}") unless node.receiver

      case name
      when :!, :<, :>, :<=, :>=, :==, :!= then "V((#{truth(node)}) ? 2 : 1, 0)"
      when :+, :-, :* then "V(3, #{arith(name, int(node.receiver), args[0])})"
      when :-@ then "V(3, #{arith(:-, '0', node.receiver)})"
      when :nil? then "V((#{val(node.receiver)}).t == 0 ? 2 : 1, 0)"
      else give_up("a call of #{name}")
      end
    end

    def prim(name, args)
      a = args.map { |x| hold("uint64_t", raw(x)) } if %i[__fpga_ld8 __fpga_ld32 __fpga_ldv __fpga_addr __fpga_int __fpga_obj __fpga_mkval __fpga_hi __fpga_lo __fpga_image __fpga_shl __fpga_shr
                                                          __fpga_st8 __fpga_st32 __fpga_clz].include?(name) || BITS.key?(name)
      case name
      when :__fpga_tag then "V(3, (#{val(args[0])}).t)"
      when :__fpga_addr, :__fpga_int then "V(3, #{a[0]})"
      when :__fpga_obj then "V(7, #{a[0]})"
      when :__fpga_mkval then "V((uint32_t)#{a[0]}, #{a[1]})"
      when :__fpga_ld8 then "V(3, LD8C(#{a[0]}))"
      when :__fpga_ld32 then "V(3, LD32C(NOT_DEVICE(#{a[0]})))"
      when :__fpga_ldv then "V(GETT((uint32_t)#{a[0]}), GETP((uint32_t)#{a[0]}))"
      when :__fpga_hi then "V(3, #{a[0]} >> 32)"
      when :__fpga_lo then "V(3, #{a[0]} & 0xFFFFFFFFu)"
      when :__fpga_image then "V(3, LD32C(#{a[0]} * 4))"
      when :__fpga_shl then "V(3, shift(#{a[0]}, (int64_t)#{a[1]}))"
      when :__fpga_shr then "V(3, shift(#{a[0]}, -(int64_t)#{a[1]}))"
      when :__fpga_clz then "V(3, (uint32_t)#{a[0]} ? __builtin_clz((uint32_t)#{a[0]}) : 32)"
      when *BITS.keys then "V(3, #{a[0]} #{BITS[name]} #{a[1]})"
      when :__fpga_st8 then store("ST8C(#{a[0]}, #{a[1]})")
      when :__fpga_st32 then store("ST32C(NOT_DEVICE(#{a[0]}), #{a[1]})")
      when :__fpga_stv
        at = hold("uint64_t", raw(args[0]))
        x = hold("val_t", val(args[1]))
        store("PUTV((uint32_t)#{at}, #{x}.t, #{x}.p)")
      else helper(name.to_s, args)
      end
    end

    def store(c)
      @dirty = @stores = true
      put("#{c};")
      "V(0, 0)"
    end

    def helper(name, args)
      return give_up(name) unless @defs.key?(name)
      f = begin
        fn(name)
      rescue Unfit => e
        return give_up("#{name}: #{e.message}")
      end
      return give_up("#{name} with #{args.size} arguments") unless args.size.between?(f[:req], f[:req] + f[:opt])
      vs = args.map { |x| hold("val_t", val(x)) } + ["V(15, 0)"] * (f[:req] + f[:opt] - args.size)
      bail(name)
      t = tmp
      put("val_t #{t}; if (!#{cname(name)}(M, self#{vs.map { |v| ", #{v}" }.join}, &#{t})) return 0;")
      @dirty = @stores = true if f[:stores]
      t
    end
  end
end
if $PROGRAM_NAME == __FILE__
  n = VmGen::Nruby.new
  puts "native: #{n.names.join(' ')}", "skipped: #{n.skipped}", n.source
end
