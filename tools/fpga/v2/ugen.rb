# firmware の関数 (fpga/firmware/*.rb の def、mruby ソースコード) を、マイクロ命令の手順へ変える生成器 (Ruby コード)。
#
# - どれを変えるかは、関数の上の注釈に書く (`# C:` の上。型も書く。RBS の annotation の書式で、コメントなのでバイトコードは変わらない):
#     #: %a{place:microcode} (Integer t, Integer sym) -> Integer
#   付けた関数は、名前で引く primitive になる (Image::PRIMS の後ろ)。firmware の中の呼び方も、写し元の注釈 (# C:) も変わらない。外せばバイトコードに戻る
# - 同じソースから、参照 (ref.rb) が使う Ruby の本体も作る (ref_gen.rb)。だから参照とコアの突き合わせが、この変換の検査になる
# - 変えられるのは: 必須の引数が 4 つまで、整数の局所変数、+ - と定数倍、比較、&& || !、if / unless / while / return、記憶の読み書き、__fpga_and などの計算。
#   ほかの物は Error (黙って別の意味にしない)。整数は 64 bit で回り、桁あふれは見ない (番地と小さい数だけを扱う関数に使う)
require "prism"
require_relative "layout"

module FpgaV2
  module Ugen
    # line は、間違いのある所の行 (分かる時)
    class Error < StandardError
      attr_reader :line
      def initialize(message, line = nil)
        super(message)
        @line = line
      end
    end
    class Full < Error; end # レジスタが足りない
    ROOT = File.expand_path("../../..", __dir__)
    PLACE = /\A#: %a\{place:microcode\} \((.*)\) -> (\S+)\z/
    TYPES = { int: "Integer", bool: "bool", nil: "void", opt: "Integer?" }.freeze
    # 手順の間だけ使ってよいレジスタ (w は結果の置き場なので使わない)
    POOL = %i[t0 t1 t2 t3 t4 t5 t6 t7 n ret_pc dst found fcall link sym].freeze
    LOADS = { __fpga_ld32: :ld32, __fpga_ld8: :ld8 }.freeze
    STORES = { __fpga_st32: :st32, __fpga_st8: :st8 }.freeze
    BIN = { __fpga_and: :and, __fpga_or: :or, __fpga_xor: :xor }.freeze
    SAME = %i[__fpga_addr __fpga_int].freeze # 整数の引数では、そのまま
    CMP = { :== => %i[z nz], :< => %i[lts ges], :>= => %i[ges lts] }.freeze # op sub の [真の条件, 偽の条件]。> と <= は左右を入れ替える
    # 参照の Ruby で使う名前
    REF = { __fpga_ld32: "gen_ld32", __fpga_ld8: "r8", __fpga_st32: "gen_st32", __fpga_st8: "w8", __fpga_image: "gen_image", __fpga_fill: "gen_fill" }.freeze

    # 生成器が自分で変えるか、変えられないと決まっている primitive (def があっても埋め込まない)
    Prims = (LOADS.keys + STORES.keys + BIN.keys + SAME + %i[__fpga_image __fpga_shl __fpga_shr __fpga_clz __fpga_hi __fpga_lo]).freeze

    module_function

    # 注釈の付いた関数の名前 (file と行の順)
    def names = placed.keys.map(&:to_s)

    # 名前 → [DefNode, "file:行"] (firmware の全部から)
    def defs = (scan; @defs)

    # 名前 → 注釈に書いた [引数, 返す物]
    def placed = (scan; @placed)

    # source に file => Prism の結果 を渡すと、その file だけは disk でなくそれを読む
    def scan(source = {})
      return if @defs
      @defs = {}
      @placed = {}
      Dir[File.join(ROOT, "fpga/firmware/*.rb")].sort.each { |f| scan_file(f, source[f] || Prism.parse_file(f)) }
    rescue Error
      reset # 途中までの一覧を残さない
      raise
    end

    def reset = @defs = @placed = @inline = nil

    # file (中身は parsed、まだ保存していない物でよい) の、注釈の付いた関数の間違い: [[行, 説明]]。RuboCop が使う
    def problems(file, parsed)
      reset
      begin
        scan(file => parsed)
      rescue Error => e
        return [[e.line || 1, e.message]]
      end
      names.map { |n| [n, *find(n)] }.select { |_, _, at| at.start_with?("#{File.basename(file)}:") }.filter_map do |n, node, at|
        f = Func.new(name: n, node: node)
        check(f, at)
        f.emit(Ucode.new)
        nil
      rescue Error => e
        [e.line || node.location.start_line, e.message]
      end
    ensure
      reset
    end

    # 注釈は def のすぐ上に続くコメントの中 (`# C:` の上)。書式が違う、def に付いていない、同じ名前の別の def が先にある物は、黙って捨てない
    def scan_file(file, parsed)
      lines = parsed.comments.reject(&:trailing?).map { |c| c.location.start_line }.to_set
      marks = parsed.comments.select { |c| c.slice.include?("%a{place:") }.to_h { |c| [c.location.start_line, c.slice] }
      todo = [parsed.value]
      while (n = todo.shift)
        if n.is_a?(Prism::DefNode)
          line = n.location.start_line
          first = !@defs.key?(n.name)
          @defs[n.name] = [n, "#{File.basename(file)}:#{line}"] if first
          at = line - 1
          at -= 1 while lines.include?(at) && !marks.key?(at)
          if (m = marks.delete(at))
            sig = PLACE.match(m) || raise(Error.new("#{file}:#{at}: not `#: %a{place:microcode} (Integer a, ...) -> Integer`: #{m}", at))
            raise Error.new("#{file}:#{line}: #{n.name} is defined twice", line) unless first
            @placed[n.name] = [sig[1], sig[2]]
          end
        end
        todo.concat(n.compact_child_nodes)
      end
      raise Error.new("#{file}:#{marks.keys[0]}: no def below: #{marks.values[0]}", marks.keys[0]) unless marks.empty?
    end

    def find(name) = defs[name.to_sym] || raise(Error, "no def #{name} in fpga/firmware")

    # 注釈の型が、def の引数と、本体から決まる返す物に合うか
    def check(func, at)
      got = placed.fetch(func.name.to_sym)
      want = [func.params.map { |p| "#{func.value?(p) ? 'untyped' : 'Integer'} #{p}" }.join(", "), TYPES.fetch(func.kind)]
      raise Error, "#{at}: #{func.name} is (#{want[0]}) -> #{want[1]}, the annotation says (#{got[0]}) -> #{got[1]}" unless got == want
    end

    # マイクロ命令の列を ucode (Ucode) に足す
    def emit(ucode)
      names.each do |n|
        node, at = find(n)
        f = Func.new(name: n, node: node)
        check(f, at)
        f.emit(ucode)
      end
    end

    # 呼ぶ所に埋め込む関数: firmware の def で、この生成器が扱える形の物。自分を (回って) 呼ぶ関数は埋め込まない
    def inline(name)
      @inline ||= {}
      return @inline[name] if @inline.key?(name)
      @inline[name] = nil
      node = defs[name]&.first
      return unless node && name.start_with?("__fpga_") && !Prims.include?(name)
      f = Func.new(name: name.to_s, node: node)
      f.reads_memory? # 中で呼ぶ関数も、ここで決まる
      @inline[name] = f
    rescue Error
      nil
    end

    # node が呼ぶ、埋め込む関数の名前
    def helpers(node)
      todo, out = [node], []
      while (n = todo.shift)
        out |= [n.name.to_s] if n.is_a?(Prism::CallNode) && inline(n.name)
        todo.concat(n.compact_child_nodes)
      end
      out
    end

    # 参照の側の Ruby (tools/fpga/v2/ref_gen.rb の中身)
    def ref_source
      o = +"# tools/fpga/v2/ugen.rb の生成物 (rake fpga:v2:ugen)。手で変えない。元は fpga/firmware の同じ名前の def で、コアの手順も同じ物から作る\nmodule FpgaV2\n  class Ref\n"
      o << "    # 生成した primitive か (そうなら走らせる)\n    #: (Integer, Integer, Integer) -> bool\n    def gen_call(k, a, n)\n"
      return o << "      false\n    end\n  end\nend\n" if names.empty?
      o << "      x = n > 0 ? rval(a + 1) : 0\n      y = n > 1 ? rval(a + 2) : 0\n      z = n > 2 ? rval(a + 3) : 0\n      v = n > 3 ? rval(a + 4) : 0\n      case k\n"
      names.each do |name|
        f = Func.new(name: name, node: find(name)[0])
        call = "#{f.ref_name}(#{%w[x y z v].zip(f.params).first(f.params.size).each_with_index.flat_map { |(r, p), i| f.tagged?(p) ? [r, "rtag(a + #{i + 1})"] : [r] }.join(', ')})"
        o << "      when Prim::#{name.delete_prefix('__fpga_').upcase} then " + { int: "set_int(a, #{call})", bool: "set_bool(a, #{call})", nil: "(#{call}; set_nil(a))", opt: "(o = #{call}).nil? ? set_nil(a) : set_int(a, o)" }.fetch(f.kind) + "\n"
      end
      o << "      else return false\n      end\n      true\n    end\n"
      all = names.dup
      all.each { |name| all.concat(helpers(find(name)[0]) - all) } # 埋め込んだ関数の、その中の関数も
      all.each { |name| o << "\n" << Func.new(name: name, node: find(name)[0]).ref_def }
      o << "  end\nend\n"
    end

    # 1 つの関数
    class Func
      attr_reader :params, :kind, :name, :bools

      def body = @node.body

      def initialize(name:, node:)
        @name = name
        @node = node
        pr = node.parameters
        bad(node, "optional, rest, keyword or block parameters") if pr && (pr.optionals.any? || pr.rest || pr.posts.any? || pr.keywords.any? || pr.keyword_rest || pr.block)
        @params = pr ? pr.requireds.map(&:name) : []
        bad(node, "more than 4 parameters") if @params.size > 4
        classify
        kinds = returns(@node.body).uniq
        bad(node, "returns of several kinds: #{kinds.join(', ')}") if kinds.size > 1 && kinds.sort != %i[int nil]
        @kind = kinds.size > 1 ? :opt : kinds.first || :nil
      end

      def ref_name = "gen_#{@name.delete_prefix('__fpga_')}"
      def bad(node, what) = raise(Error.new("#{@name} (line #{node.location.start_line}): #{what} cannot become microcode: #{node.slice.lines.first.strip}", node.location.start_line))

      # Ruby の値 (型の印つき) として使う引数か: 読むのが __fpga_tag、__fpga_addr、値を取る関数の引数だけの物。注釈では untyped
      def value?(param) = @values.include?(param)
      # そのうち、型の印も要る物
      def tagged?(param) = @tagged.include?(param)

      def classify
        all = nodes(@node.body)
        calls = all.grep(Prism::CallNode).select { |c| c.receiver.nil? }
        as_value, @tagged = Hash.new(0), []
        calls.each do |c|
          f = %i[__fpga_tag __fpga_addr].include?(c.name) || c.name == @name.to_sym ? nil : Ugen.inline(c.name)
          (c.arguments&.arguments || []).each_with_index do |a, i|
            next unless a.is_a?(Prism::LocalVariableReadNode) && @params.include?(a.name)
            as_value[a.name] += 1 if %i[__fpga_tag __fpga_addr].include?(c.name) || (f && f.params[i] && f.value?(f.params[i]))
            @tagged |= [a.name] if c.name == :__fpga_tag || (f && f.params[i] && f.tagged?(f.params[i]))
          end
        end
        reads = all.grep(Prism::LocalVariableReadNode).group_by(&:name)
        written = assigned_in(@node.body)
        @values = @params.select { |p| as_value[p].positive? && as_value[p] == reads.fetch(p, []).size && !written.include?(p) }
        (@tagged - @values).each { |p| bad(@node, "#{p}, used both as a value and as a number,") }
        # 真偽の変数: 書く物が全部、真偽
        writes = all.grep(Prism::LocalVariableWriteNode).group_by(&:name)
        @bools = []
        loop do # 真偽の変数を写した変数も
          more = writes.select { |n, ws| !@bools.include?(n) && !@params.include?(n) && ws.all? { |w| value_kind(w.value) == :bool } }.keys
          break if more.empty?
          @bools |= more
        end
      end

      # --- 返す物の種類 (:int / :bool / :nil)。最後の文と return から
      def returns(node, tail = true)
        case node
        when nil then tail ? [:nil] : []
        when Prism::StatementsNode
          node.body[..-2].flat_map { |s| returns(s, false) } + returns(node.body.last, tail)
        when Prism::ReturnNode then [value_kind(node.arguments&.arguments&.first)]
        when Prism::IfNode, Prism::UnlessNode
          els = node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause
          returns(node.statements, tail) + (els.is_a?(Prism::ElseNode) ? returns(els.statements, tail) : returns(els, tail))
        when Prism::WhileNode then returns(node.statements, false) + (tail ? [:nil] : [])
        when Prism::ParenthesesNode then returns(node.body, tail)
        else tail ? [value_kind(node)] : []
        end
      end

      def value_kind(n)
        case n
        when nil, Prism::NilNode then :nil
        when Prism::TrueNode, Prism::FalseNode, Prism::AndNode, Prism::OrNode then :bool
        when Prism::LocalVariableReadNode then @bools.include?(n.name) ? :bool : :int
        when Prism::ParenthesesNode then value_kind(n.body&.body&.last)
        when Prism::CallNode
          return :nil if n.name == :__fpga_fill
          return :bool if %i[== != < <= > >= !].include?(n.name)
          STORES.key?(n.name) ? :nil : (Ugen.inline(n.name)&.kind || :int).then { |k| k == :opt ? bad(n, "a value that may be nil") : k }
        else :int
        end
      end

      # --- 参照の Ruby
      def ref_def
        base = @node.location.start_offset
        edits = [[@node.name_loc, ref_name]]
        nodes(@node.body).grep(Prism::CallNode).each do |c|
          next unless c.name.start_with?("__fpga_")
          args = c.arguments&.arguments || []
          next edits << [c.location, "#{args[0].name}_tag"] if c.name == :__fpga_tag
          f = c.name == @name.to_sym ? self : Ugen.inline(c.name)
          plain = BIN.key?(c.name) || SAME.include?(c.name) || %i[__fpga_shl __fpga_shr __fpga_clz __fpga_hi __fpga_lo].include?(c.name)
          edits << [c.message_loc, REF[c.name] || (f || plain ? "gen_#{c.name.to_s.delete_prefix('__fpga_')}" : raise(Error, "#{@name}: no Ruby for #{c.name}"))]
          f&.params&.each_with_index { |p, i| edits << [args[i].location, "#{args[i].name}, #{args[i].name}_tag"] if f.tagged?(p) }
        end
        @node.parameters&.requireds&.each { |p| edits << [p.location, "#{p.name}, #{p.name}_tag"] if tagged?(p.name) }
        src = @node.slice.b
        edits.sort_by { |l, _| -l.start_offset }.each { |l, t| src[(l.start_offset - base)...(l.end_offset - base)] = t.b }
        src.force_encoding("UTF-8")
        "    # #{@name}\n    #: (#{(['Integer'] * (@params.size + @tagged.size)).join(', ')}) -> #{{ int: 'Integer', bool: 'bool', nil: 'void', opt: 'Integer?' }.fetch(@kind)}\n" +
          src.lines.map.with_index { |l, i| i.zero? ? "    #{l}" : l.sub(/\A {2}/, "    ") }.join + "\n"
      end

      # --- マイクロ命令。レジスタが足りなければ、輪の前に出す計算 (hoist) をやめてもう 1 度
      def emit(ucode)
        @hoisting = true
        begin
          generate(ucode)
        rescue Full
          raise unless @hoisting
          @hoisting = false
          retry
        end
        @out.each { |o| o[:label] ? ucode.label(o[:label]) : ucode.u(**o) }
      end

      def generate(ucode)
        @ucode = ucode
        @ucode_k = ->(v) { ucode.k(v) }
        @out = []
        @free = POOL.dup
        @regs = {}
        @nlabel = 0
        @hoist = {}
        @tag_y = nil
        @kept = []    # 埋め込みの外側で使っているレジスタ
        @back = nil   # 埋め込みの中なら、return の行き先
        @loops = []   # 輪の [次の周の label, 出口の label]
        @inside = [@name]
        assigned = assigned_in(@node.body)
        place(@name.to_sym)
        put(dst: @tag_y = take, a: :yt) if @params.size > 2 && tagged?(@params[1]) # 3 つ目を読むと y が替わる
        @kept = [@tag_y].compact
        put(dst: @regs[@params[1]] = take, a: :yp) if @params.size > 2 || assigned.include?(@params[1])
        put(dst: @regs[@params[0]] = take, a: :xp) if assigned.include?(@params[0])
        @regs[@params[0]] ||= :xp if @params[0]
        @regs[@params[1]] ||= :yp if @params[1]
        @params.drop(2).each_with_index do |p, i|
          put(a: :w, imm: 48 + 16 * i, val: %i[rdy alu])
          put(dst: @regs[p] = take, a: :yp)
        end
        @in_mem = mem_locals(@node.body)
        @tag_of = {}
        @params.each_with_index do |p, i|
          next unless tagged?(p)
          bad(@node, "the tag of the third value") if i > 1
          @tag_of[p] = i.zero? ? :xt : @params.size > 2 ? @tag_y : :yt
        end
        @live = @loop_live = []
        @fixed = [] # 分かれた枝の合流の後や、次の周で読む変数。置き場を変えられない
        tail(@node.body)
        tidy
      end

      def reads_memory? = reads?(@node.body)

      private

      def nodes(n, all = [])
        return all if n.nil?
        all << n
        n.compact_child_nodes.each { |c| nodes(c, all) }
        all
      end

      # 記憶を読むか (埋め込む関数の中も)
      def reads?(n) = nodes(n).any? { |x| load?(x) || (x.is_a?(Prism::CallNode) && (f = Ugen.inline(x.name)) && f.reads_memory?) }

      def load?(n) = n.is_a?(Prism::CallNode) && (LOADS.key?(n.name) || n.name == :__fpga_image)
      def put(**o) = @out << o
      def place(l) = @out << { label: l }
      def new_label = :"#{@name}.#{@nlabel += 1}"
      def take = @free.shift || raise(Full.new("#{@name}: too many live values"))
      def give(r) = POOL.include?(r) && !@regs.value?(r) && !@hoist.value?(r) && !@kept.include?(r) && !@free.include?(r) && @free.unshift(r)

      # すぐ後ろの label へ飛ぶだけの行き先を消し、何もしない物と、誰も来ない物を捨てる
      def tidy
        loop do
          before = @out.size
          @out.each_with_index do |o, i|
            next if o[:label] || !o[:jmp].is_a?(Symbol)
            after = @out[(i + 1)..].take_while { |x| x[:label] }.map { |x| x[:label] }
            o.delete(:jmp) if after.include?(o[:jmp])
          end
          @out.reject! { |o| o.empty? }
          dead = false
          @out.reject! do |o|
            dead = false if o[:label]
            gone = dead
            dead ||= o[:done] == true || o[:jmp].is_a?(Symbol)
            gone
          end
          used = @out.flat_map { |o| [o[:jmp]].flatten }.compact
          @out.reject! { |o| o[:label] && o[:label] != @name.to_sym && !used.include?(o[:label]) }
          break if @out.size == before
        end
      end

      # 前のマイクロ命令に行き先が無ければ、そこに付ける
      def goto(label)
        last = @out.last
        if last[:label] || (last.keys & %i[jmp done call]).any? then put(jmp: label)
        else last[:jmp] = label
        end
      end

      def assigned_in(node) = nodes(node).select { |n| n.is_a?(Prism::LocalVariableWriteNode) || n.is_a?(Prism::LocalVariableOperatorWriteNode) }.map(&:name)

      # 読みの結果 (:mem) のまま使ってよい局所変数: 書くのは読み 1 か所だけで、そこから最後の使用まで、ほかの読みが無く、同じ輪の中
      def mem_locals(body)
        order = nodes(body)
        loads = order.select { |n| load?(n) || (n.is_a?(Prism::CallNode) && Ugen.inline(n.name)&.reads_memory?) }
        writes = order.grep(Prism::LocalVariableWriteNode).group_by(&:name)
        writes.select do |name, ws|
          next if ws.size != 1 || !load?(ws[0].value) || order.grep(Prism::LocalVariableOperatorWriteNode).any? { |o| o.name == name }
          at = ws[0].location.end_offset
          uses = order.grep(Prism::LocalVariableReadNode).select { |r| r.name == name }.map { |r| r.location.start_offset }
          span = at..(uses.max || at)
          next if uses.any? { |x| x < at } || loads.any? { |l| span.cover?(l.location.start_offset) }
          order.grep(Prism::WhileNode).all? { |w| (inside = w.location.start_offset..w.location.end_offset) && uses.all? { |x| inside.cover?(x) == inside.cover?(at) } }
        end.keys
      end

      # --- 文
      def tail(node)
        case node
        when nil then ret(nil)
        when Prism::StatementsNode
          run(node.body[..-2], live_in(node.body.last, []))
          tail(node.body.last)
        when Prism::ParenthesesNode then tail(node.body)
        when Prism::IfNode, Prism::UnlessNode
          yes, no = arms(node)
          l = new_label
          branch(node.predicate, l, false)
          arm(yes, []) { tail(yes) }
          place(l)
          arm(no, []) { tail(no) }
        when Prism::WhileNode, Prism::LocalVariableWriteNode
          stmt(node)
          node.is_a?(Prism::WhileNode) ? ret(nil) : bad(node, "an assignment as the result")
        when Prism::ReturnNode then ret(node.arguments&.arguments&.first)
        else
          if node.is_a?(Prism::CallNode) && (STORES.key?(node.name) || node.name == :__fpga_fill || Ugen.inline(node.name)&.kind == :nil)
            stmt(node)
            ret(nil)
          else ret(node)
          end
        end
      end

      # 文の並び。文ごとに、この先で読まない局所変数のレジスタを返す。after は並びの後で読む名前
      def run(list, after)
        outer = @live
        list.each_with_index do |s, i|
          @live = live_in(list[(i + 1)..], after)
          stmt(s)
          release(@live | @fixed)
        end
        @live = outer
      end

      def release(live) = (@regs.keys - live).each { |n| give(@regs.delete(n)) }

      # 枝。中で返したり取ったりしたレジスタは、枝を出たら元の割り当てに戻す (もう片方の枝は、分かれた所の割り当てから始まる)
      def arm(body, after)
        regs, free, fixed = @regs.dup, @free.dup, @fixed
        @fixed |= after
        release(live_in(body, after) | @fixed)
        yield
        @regs, @free, @fixed = regs, free, fixed
      end

      # node (並びや枝) に入る所で、値が要る局所変数。after は出た後に要る物。書いてから読む物は要らない
      def live_in(node, after)
        case node
        when nil then after
        when Array then node.reverse.reduce(after) { |live, s| live_in(s, live) }
        when Prism::StatementsNode then live_in(node.body, after)
        when Prism::LocalVariableReadNode then after | [node.name]
        when Prism::LocalVariableWriteNode then live_in(node.value, after - [node.name])
        when Prism::LocalVariableOperatorWriteNode then live_in(node.value, after | [node.name])
        when Prism::IfNode, Prism::UnlessNode
          yes, no = arms(node)
          live_in(node.predicate, live_in(yes, after) | live_in(no, after))
        when Prism::AndNode, Prism::OrNode then live_in(node.left, after | live_in(node.right, after))
        when Prism::WhileNode then after | reads(node)
        when Prism::ReturnNode then reads(node)
        when Prism::BreakNode, Prism::NextNode then @loop_live
        else live_in(node.compact_child_nodes, after)
        end
      end

      def reads(node) = nodes(node).select { |n| n.is_a?(Prism::LocalVariableReadNode) || n.is_a?(Prism::LocalVariableOperatorWriteNode) }.map(&:name).uniq

      # if と unless の [真の枝, 偽の枝] (unless は、条件が偽の時の枝が先なので入れ替える)
      def arms(node)
        no = node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause
        no = no.statements if no.is_a?(Prism::ElseNode)
        node.is_a?(Prism::IfNode) ? [node.statements, no] : [no, node.statements]
      end

      def stmt(node)
        case node
        when nil, Prism::NilNode then nil
        when Prism::StatementsNode then run(node.body, @live)
        when Prism::ParenthesesNode then stmt(node.body)
        when Prism::ReturnNode then ret(node.arguments&.arguments&.first)
        when Prism::LocalVariableWriteNode
          if @in_mem.include?(node.name)
            value(node.value) == :mem or bad(node, "a load that is not one")
            @regs[node.name] = :mem
          else
            kind = value_kind(node.value)
            bad(node, "a variable that is a boolean at times") if (kind == :bool) != @bools.include?(node.name)
            kind == :bool ? assign_bool(node.name, node.value) : assign(node.name, node.value)
          end
        when Prism::LocalVariableOperatorWriteNode
          bad(node, "the operator #{node.binary_operator}") unless %i[+ -].include?(node.binary_operator)
          v = value(node.value)
          binary(node.binary_operator, @regs.fetch(node.name), v, @regs[node.name])
          give(v)
        when Prism::IfNode, Prism::UnlessNode then if_stmt(node)
        when Prism::WhileNode then loop_stmt(node)
        when Prism::BreakNode, Prism::NextNode
          bad(node, "a value") if node.arguments
          goto(@loops.last[node.is_a?(Prism::BreakNode) ? 1 : 0])
        when Prism::CallNode
          if STORES.key?(node.name) then store(node)
          elsif node.name == :__fpga_fill then fill(node)
          elsif (f = Ugen.inline(node.name)) then fin = new_label
            @whole = node
            enter(f, node, [:void, fin])
            place(fin)
          else bad(node, "a call for its effect")
          end
        else bad(node, node.class.name.split("::").last)
        end
      end

      def assign(name, v)
        reg = @regs[name] ||= take
        @whole = v
        r = value(v, reg)
        put(dst: reg, **source(r)) unless r == reg
        give(r)
      end

      # 真偽の変数は 1 か 0
      def assign_bool(name, v)
        reg = @regs[name] ||= take
        return put(dst: reg, imm: v.is_a?(Prism::TrueNode) ? 1 : 0) if v.is_a?(Prism::TrueNode) || v.is_a?(Prism::FalseNode)
        no, fin = new_label, new_label
        branch(v, no, false)
        put(dst: reg, imm: 1)
        goto(fin)
        place(no)
        put(dst: reg, imm: 0)
        place(fin)
      end

      def if_stmt(node)
        yes, no = arms(node)
        # 枝の中で初めて書いて、後で読む物は、分かれる前に置き場を決める (どちらの枝で書いても同じ所に)
        ((assigned_in(yes) + assigned_in(no)).uniq & @live).each { |n| @regs[n] ||= take }
        return branch_over(node.predicate, no, true) if yes.nil?
        return branch_over(node.predicate, yes, false) if no.nil?
        other, fin = new_label, new_label
        branch(node.predicate, other, false)
        arm(yes, @live) { stmt(yes) }
        goto(fin) unless ended?
        place(other)
        arm(no, @live) { stmt(no) }
        place(fin)
      end

      def branch_over(cond, body, skip_if)
        l = new_label
        branch(cond, l, skip_if)
        arm(body, @live) { stmt(body) }
        place(l)
      end

      def ended? = @out.last[:done] || (@out.last[:jmp].is_a?(Symbol))

      # while: 頭で 1 度確かめ、後は輪の終わりで確かめて戻る。輪の中で変わらない計算は、輪の前に出す
      def loop_stmt(node)
        changed = assigned_in(node)
        mine = invariant(node.statements, changed) + invariant(node.predicate, changed)
        mine = mine.uniq(&:slice).reject { |n| @hoist.key?(n.slice) }.first(@hoisting ? [@free.size - 3, 0].max : 0)
        top, fin, again = new_label, new_label, new_label
        branch(node.predicate, fin, false)
        mine.each do |n|
          r = value(n)
          @hoist[n.slice] = POOL.include?(r) && !@regs.value?(r) ? r : take.tap { |t| put(dst: t, **source(r)) }
        end
        place(top)
        @loops.push([again, fin])
        outer = [@live, @loop_live, @fixed]
        @live = @loop_live = @live | reads(node) # 次の周で読む物も
        @fixed |= @live
        stmt(node.statements)
        @live, @loop_live, @fixed = outer
        @loops.pop
        place(again)
        branch(node.predicate, top, true)
        place(fin)
        mine.each { |n| r = @hoist.delete(n.slice) and give(r) }
      end

      # 変わらない変数と定数だけの、読みの無い計算 (一番大きい物)
      def invariant(node, changed)
        return [] if node.nil?
        if node.is_a?(Prism::CallNode) && arith?(node) && const(node).nil?
          inner = nodes(node)
          vars = inner.grep(Prism::LocalVariableReadNode).map(&:name)
          return [node] if vars.any? && (vars & (changed + @in_mem)).empty? && inner.grep(Prism::CallNode).all? { |c| arith?(c) }
        end
        node.compact_child_nodes.flat_map { |c| invariant(c, changed) }
      end

      def arith?(c) = %i[+ - * __fpga_shl __fpga_shr].include?(c.name) || BIN.key?(c.name)

      def ret(v)
        return hand_back(v) if @back
        kind = v.nil? || v.is_a?(Prism::NilNode) ? :nil : value_kind(v)
        case kind
        when :nil then put(a: :w, val: %i[wrt alu nil], done: true)
        when :bool
          return put(a: :w, val: [:wrt, :alu, v.is_a?(Prism::TrueNode) ? true : false].then { |x| [x[0], x[1], x[2] ? :true : :false] }, done: true) if v.is_a?(Prism::TrueNode) || v.is_a?(Prism::FalseNode)
          l = new_label
          branch(v, l, false)
          put(a: :w, val: %i[wrt alu true], done: true)
          place(l)
          put(a: :w, val: %i[wrt alu false], done: true)
        else
          r = value(v)
          r = take.tap { |t| put(dst: t, **source(r)) } if r.is_a?(Integer) && r != 0
          put(a: :w, b: r == 0 ? :z : r, val: %i[wrt alu int], done: true)
          give(r)
        end
      end

      def hand_back(v)
        how, *to = @back
        case how
        when :void then goto_end(to[0])
        when :branch # [真の行き先, 偽の行き先]
          return goto_end(v.is_a?(Prism::TrueNode) ? to[0] : to[1]) if v.is_a?(Prism::TrueNode) || v.is_a?(Prism::FalseNode)
          branch(v, to[0], true)
          goto_end(to[1])
        when :value
          r = value(v, to[0])
          put(dst: to[0], **source(r)) unless r == to[0]
          give(r) unless r == to[0]
          goto_end(to[1])
        end
      end

      # 出口が次に来るなら飛ばない (置いた後の label を見て、終わりに消す)
      def goto_end(l) = goto(l)

      # --- 条件: want と同じなら label へ、違えば下へ
      def branch(node, label, want)
        case node
        when Prism::ParenthesesNode then return branch(node.body.body.last, label, want)
        when Prism::TrueNode, Prism::FalseNode then return node.is_a?(Prism::TrueNode) == want ? goto(label) : nil
        when Prism::AndNode, Prism::OrNode
          both = node.is_a?(Prism::AndNode)
          if both == want # and が真なら / or が偽なら: 1 つ目が外れたら下へ
            skip = new_label
            branch(node.left, skip, !want)
            branch(node.right, label, want)
            return place(skip)
          end
          branch(node.left, label, want)
          return branch(node.right, label, want)
        when Prism::LocalVariableReadNode
          return put(a: @regs.fetch(node.name), jmp: [want ? :nz : :z, label]) if @bools.include?(node.name)
        when Prism::CallNode
          return branch(node.receiver, label, !want) if node.name == :!
          if (f = Ugen.inline(node.name)) && f.kind == :bool
            skip = new_label
            enter(f, node, want ? [:branch, label, skip] : [:branch, skip, label])
            return place(skip)
          end
          a, b, op = node.receiver, node.arguments&.arguments&.first, node.name
          want, op = !want, :== if op == :!=
          if op == :== && a && (b.is_a?(Prism::TrueNode) || b.is_a?(Prism::FalseNode))
            bad(node, "a comparison of a number with a boolean") unless value_kind(a) == :bool
            return branch(a, label, b.is_a?(Prism::TrueNode) == want)
          end
          bad(node, "a comparison of booleans") if a && [a, b].any? { |n| value_kind(n) == :bool }
          a, b, op = b, a, { :> => :<, :<= => :>= }[op] if %i[> <=].include?(op)
          if CMP.key?(op)
            l, r = pair(a, b)
            compare(l, r, CMP[op][want ? 0 : 1], label)
            give(l)
            return give(r)
          end
        end
        bad(node, "a condition that is not a comparison")
      end

      def compare(l, r, cond, label)
        l, r = r, l if l.is_a?(Integer) && %i[z nz].include?(cond)
        l = :z if l == 0
        mine = l = take.tap { |t| put(dst: t, **source(l)) } if l.is_a?(Integer)
        if r == 0 && %i[z nz].include?(cond) then put(a: l, jmp: [cond, label])
        elsif r == 0 then put(a: l, jmp: [cond == :lts ? :neg : :nneg, label])
        elsif r.is_a?(Integer) && r.between?(-2047, 2047) then put(op: :sub, a: l, imm: r, jmp: [cond, label])
        elsif r.is_a?(Integer) then put(op: :sub, a: l, **@ucode_k.(r), jmp: [cond, label])
        else put(op: :sub, a: l, b: r, jmp: [cond, label])
        end
        give(mine)
      end

      # --- 値。答えは、レジスタか読み元の名前か Integer。into は、できれば置いてほしいレジスタ
      def value(node, into = nil)
        c = const(node) and return c
        h = @hoist[node.slice] and return h
        case node
        when Prism::ParenthesesNode then value(node.body.body.last, into)
        when Prism::LocalVariableReadNode then @regs[node.name] || bad(node, "a variable read before it is set")
        when Prism::CallNode then call(node, into)
        when Prism::IfNode then choose(node, into)
        else bad(node, node.class.name.split("::").last)
        end
      end

      # 値としての if: 両方の枝が同じレジスタへ
      def choose(node, into)
        yes, no = arms(node)
        bad(node, "an if without both values") unless [yes, no].all? { |a| a.is_a?(Prism::StatementsNode) && a.body.size == 1 }
        d = into || take
        other, fin = new_label, new_label
        branch(node.predicate, other, false)
        [[yes, other], [no, fin]].each do |arm, after|
          r = value(arm.body[0], d)
          put(dst: d, **source(r)) unless r == d
          give(r) unless r == d
          goto(fin) if after == other
          place(after)
        end
        d
      end

      def const(node)
        case node
        when Prism::IntegerNode then node.value
        when Prism::LocalVariableReadNode then @regs&.[](node.name).then { |r| r if r.is_a?(Integer) } # 埋め込みで、定数を渡された引数
        when Prism::ParenthesesNode then node.body&.body&.size == 1 ? const(node.body.body[0]) : nil
        when Prism::CallNode
          return node.name == :-@ && (v = const(node.receiver)) ? -v : nil if node.arguments.nil?
          if BIN.key?(node.name) || %i[__fpga_shl __fpga_shr].include?(node.name)
            a, b = node.arguments.arguments.map { |x| const(x) }
            return unless a && b && a >= 0 && b >= 0
            return { __fpga_and: a & b, __fpga_or: a | b, __fpga_xor: a ^ b, __fpga_shl: b < 32 ? a << b : nil, __fpga_shr: a >> b }[node.name]
          end
          return unless %i[+ - *].include?(node.name) && node.receiver
          a, b = const(node.receiver), const(node.arguments.arguments[0])
          a && b && a.public_send(node.name, b)
        end
      end

      def source(r) = r.is_a?(Integer) ? big(r) : { a: r }
      def big(v) = v.between?(-2048, 2047) ? { imm: v } : @ucode_k.(v)

      # 2 つの値。1 つ目が読みの結果のままで 2 つ目も読むなら、先に退ける。2 つ目が定数なら、1 つ目の途中の計算も into でしてよい
      def pair(a, b, into = nil)
        l = value(a, const(b) && into)
        l = take.tap { |t| put(dst: t, a: :mem) } if l == :mem && reads?(b) && !(a.is_a?(Prism::LocalVariableReadNode))
        [l, value(b)]
      end

      def call(node, into)
        args = node.arguments&.arguments || []
        return value(args[0], into) if SAME.include?(node.name)
        return @tag_of[args[0].name] || bad(node, "the tag of a value that is not an argument") if node.name == :__fpga_tag && args[0].is_a?(Prism::LocalVariableReadNode)
        return load(node, args) if load?(node)
        if %i[+ -].include?(node.name) && node.receiver
          l, r = pair(node.receiver, args[0], into)
          return binary(node.name, l, r, into).tap { |d| [l, r].each { |x| give(x) unless x == d } }
        elsif node.name == :* then return times(node, args[0], into)
        elsif BIN.key?(node.name)
          f = field(node, args, into) and return f
          l, r = pair(*args, into)
          l, r = r, l if l.is_a?(Integer)
          d = target(into, l, r)
          put(op: BIN[node.name], dst: d, a: l, **operand(r))
          return d.tap { [l, r].each { |x| give(x) unless x == d } }
        elsif %i[__fpga_shl __fpga_shr].include?(node.name)
          n = const(args[1])
          if n.nil? # 回数は 0 以上の時だけ (負なら参照が Error)
            l, r = pair(*args)
            l = take.tap { |t| put(dst: t, **source(l)) } if l.is_a?(Integer)
            r = take.tap { |t| put(dst: t, a: :mem) } if r == :mem
            d = target(into, l, r)
            put(op: node.name == :__fpga_shl ? :shl : :sar, dst: d, a: l, b: r)
            return d.tap { [l, r].each { |x| give(x) unless x == d } }
          end
          l = value(args[0], into)
          d = target(into, l)
          put(op: (node.name == :__fpga_shl) == (n >= 0) ? :shl : :sar, dst: d, a: l, imm: n.abs)
          return d.tap { give(l) unless l == d }
        end
        if %i[__fpga_clz __fpga_hi __fpga_lo].include?(node.name)
          l = value(args[0], into)
          l = take.tap { |t| put(dst: t, **source(l)) } if l.is_a?(Integer)
          d = target(into, l)
          put(op: node.name == :__fpga_clz ? :clz : :bfx, dst: d, a: l, imm: { __fpga_clz: 0, __fpga_hi: 32 << 6 | 32, __fpga_lo: 32 << 6 }[node.name])
          return d.tap { give(l) unless l == d }
        end
        if (f = Ugen.inline(node.name)) && f.kind == :int
          d = into && !args.any? { |a| nodes(a).any? { |x| x.is_a?(Prism::LocalVariableReadNode) && @regs[x.name] == into } } ? into : take
          fin = new_label
          enter(f, node, [:value, d, fin])
          place(fin)
          return d
        end
        bad(node, "the call #{node.name}")
      end

      # 埋め込み: 引数を先に計算し、変数の名前を関数の物に替えて、本体をここに出す。return は back へ
      def enter(f, node, back)
        args = node.arguments&.arguments || []
        bad(node, "a call with #{args.size} arguments") unless args.size == f.params.size
        bad(node, "a recursive call") if @inside.include?(f.name) || @inside.size > 6
        written = assigned_in(f.body)
        tags = f.params.zip(args).select { |p, _| f.tagged?(p) }.to_h { |p, a| [p, (a.is_a?(Prism::LocalVariableReadNode) && @tag_of[a.name]) || bad(node, "the tag of a value that is not an argument")] }
        vals = args.each_with_index.map do |a, i|
          v = value(a)
          own = POOL.include?(v) && !@regs.value?(v) && !@hoist.value?(v) && !@kept.include?(v)
          move = v == :mem || (written.include?(f.params[i]) && !own)
          move ? take.tap { |t| put(dst: t, **source(v)) } : v
        end
        # 文の全部がこの呼び出しなら、文の後で読まない変数は、引数を計算した今、もう要らない
        gone = @whole.equal?(node) ? @regs.reject { |n, _| @live.include?(n) || @fixed.include?(n) }.map(&:last) - (back[0] == :value ? [back[1]] : []) : []
        @regs = @regs.reject { |_, r| gone.include?(r) }
        @whole = nil
        saved = [@regs, @hoist, @in_mem, @kept, @back, @loops, @live, @loop_live, @fixed, @tag_of, @bools]
        @kept = @kept + @regs.values + @hoist.values + (back[0] == :value ? [back[1]] : [])
        @regs, @hoist, @loops, @back = f.params.zip(vals).to_h, {}, [], back
        @in_mem = mem_locals(f.body)
        @live = @loop_live = @fixed = []
        @tag_of, @bools = tags, f.bools
        gone.each { |r| give(r) } # 引数に渡した物は、中の @regs にあるので返らない
        @inside.push(f.name)
        tail(f.body)
        @inside.pop
        mine = @regs.values.uniq
        @regs, @hoist, @in_mem, @kept, @back, @loops, @live, @loop_live, @fixed, @tag_of, @bools = saved
        mine.each { |r| give(r) }
      end

      # and(shr(x, 定数), 2 の累乗 - 1) は bfx 1 つ
      def field(node, args, into)
        return unless node.name == :__fpga_and
        m, s = const(args[1]), args[0]
        return unless m&.positive? && (m & (m + 1)).zero? && s.is_a?(Prism::CallNode) && s.name == :__fpga_shr && (n = const(s.arguments.arguments[1]))&.positive?
        l = value(s.arguments.arguments[0])
        d = target(into, l)
        put(op: :bfx, dst: d, a: l, imm: m.bit_length << 6 | n)
        d.tap { give(l) unless l == d }
      end

      # 置き場: 頼まれた所か、使い終わる一時の物か、新しい物
      def target(into, *used) = into || used.find { |r| temp?(r) } || take
      def temp?(r) = POOL.include?(r) && !@regs.value?(r) && !@hoist.value?(r) && !@kept.include?(r)
      def operand(r) = r.is_a?(Integer) ? (r.between?(-2048, 2047) ? { imm: r } : @ucode_k.(r)) : { b: r }

      def binary(op, l, r, into)
        op, r = :+, -r if op == :- && r.is_a?(Integer)
        l, r = r, l if op == :+ && l.is_a?(Integer)
        mine = l = take.tap { |t| put(dst: t, **source(l)) } if l.is_a?(Integer)
        d = target(into, l, r)
        put(op: op == :+ ? :add : :sub, dst: d, a: l, **operand(r))
        give(mine) unless mine == d
        d
      end

      # 定数倍: 立っている bit が 2 つまで
      def times(node, arg, into)
        k, v = const(arg), node.receiver
        k, v = const(node.receiver), arg unless k
        bad(node, "a product of variables") unless k
        bits = (0..62).select { |i| k[i] == 1 }
        bad(node, "a product by #{k}") if k <= 0 || bits.size > 2
        l = value(v)
        return l if k == 1
        t = bits.size == 1 ? target(into, l) : take
        if bits[0].zero? then t2 = l
        else put(op: :shl, dst: t, a: l, imm: bits[0])
          return t.tap { give(l) unless l == t } if bits.size == 1
          t2 = t
        end
        t3 = take
        put(op: :shl, dst: t3, a: l, imm: bits[1])
        d = into || t3
        put(dst: d, a: t3, b: t2)
        [l, t, t3].each { |x| give(x) unless x == d }
        d
      end

      # 番地を a + b か a + 定数の形に分ける
      def address(node)
        node = node.body.body.last while node.is_a?(Prism::ParenthesesNode)
        if node.is_a?(Prism::CallNode) && node.name == :+ && !@hoist.key?(node.slice) && const(node).nil?
          return pair(node.receiver, node.arguments.arguments[0])
        end
        [value(node), 0]
      end

      def load(node, args)
        l, r = node.name == :__fpga_image ? [(const(args[0]) or bad(node, "an image field by a variable")) * Layout::WORD, 0] : address(args[0])
        l, r = r, l if l.is_a?(Integer)
        at = l == 0 ? source(r) : { a: l, **(r == 0 ? {} : operand(r)) }
        put(mem: LOADS[node.name] || :ld32, **at)
        give(l)
        give(r)
        :mem
      end

      # 手書きの fill (40_prim.rb の :fill。t0 先頭、t1 バイト、t2 長さ、t3 と t4 も壊す) を副手順として呼ぶ。壊れる所にいる値は、先に退ける
      def fill(node)
        args = node.arguments.arguments.map { |a| value(a).then { |v| v == :mem ? take.tap { |t| put(dst: t, a: :mem) } : v } }
        used = %i[t0 t1 t2 t3 t4]
        moved = {}
        safe = lambda do |r|
          next r unless used.include?(r)
          moved[r] ||= (@free.find { |x| !used.include?(x) } || bad(node, "too many values across a fill")).tap { |t| @free.delete(t); put(dst: t, a: r) }
        end
        (@kept + @regs.values + @hoist.values).uniq.each(&safe)
        args.map(&safe).each_with_index { |v, i| put(dst: used[i], **source(v)) }
        put(call: :fill)
        live = @kept + @regs.values + @hoist.values
        moved.each do |from, to|
          put(dst: from, a: to) if live.include?(from)
          @free.unshift(to)
        end
        args.each { |v| give(v) }
      end

      # 書き: 番地は a + 定数、書く物は b
      def store(node)
        at, data = node.arguments.arguments
        d = value(data)
        d = take.tap { |t| put(dst: t, **source(d)) } if d == :mem || (d.is_a?(Integer) && d != 0)
        l, r = address(at)
        l, r = r, l if l.is_a?(Integer)
        l, r = l + r, 0 if l.is_a?(Integer) # 決まった番地
        l, r = :z, l if l.is_a?(Integer) && l.between?(0, 2047)
        l = take.tap { |t| put(dst: t, **source(l)) } if l.is_a?(Integer)
        unless r.is_a?(Integer) && r.between?(-2048, 2047)
          t = target(nil, l, r)
          put(dst: t, a: l, **operand(r))
          l, r = t, 0
        end
        put(mem: STORES[node.name], a: l, imm: r, b: d == 0 ? :z : d)
        [d, l].each { |x| give(x) }
      end
    end
  end
end
