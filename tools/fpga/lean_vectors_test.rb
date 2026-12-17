require "minitest/autorun"
require "open3"
require "tmpdir"

# fpga/lean (Lean 4) が吐いたテストベクトル (fpga/lean/vectors/int64.txt) を、2 つの相手と突き合わせる。
#
# 1. host の oracle (build/picoruby-fpga/bin/picoruby、picoruby 222e523 / mruby 375c30b)。こちらが正。
#    全行を 1 本の mruby ソースコードにして 1 回だけ走らせ、結果か例外の class を行ごとに比べる。
#    Lean の定義は C を人が読んで写したものなので、同じ C から build した VM と比べて写し間違いを見つける。
#    oracle が無ければ skip (`rake fpga:picoruby`)。
# 2. CRuby の多倍長の整数で書いたモデル。oracle が無い環境でも回る。mruby に固有の端 (0 % 0、幅が MIN のシフト、
#    指数が負の ** が Float になること) は oracle で確かめた値を写してあるだけなので、独立な検査は 1. のほう。
#
# ベクトルの形は fpga/lean/Vectors.lean の先頭。
class FpgaLeanVectorsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  VECTORS = File.join(ROOT, "fpga", "lean", "vectors", "int64.txt")
  ORACLE = File.join(ROOT, "build", "picoruby-fpga", "bin", "picoruby")
  INT_MIN = -(2**63)
  INT_MAX = 2**63 - 1
  MASK = 2**64 - 1

  # ベクトルの op => mruby の演算子 (oracle に評価させる式)
  BINARY = {
    "add" => "+", "sub" => "-", "mul" => "*", "div" => "/", "mod" => "%", "shl" => "<<", "shr" => ">>",
    "lt" => "<", "le" => "<=", "gt" => ">", "ge" => ">=", "eq" => "==", "and" => "&", "or" => "|", "xor" => "^",
    "pow" => "**"
  }.freeze
  IMMEDIATE = { "addi" => "+", "subi" => "-" }.freeze
  # 回路のベクトル (32bit × 2 回、部分積の乗算、半分ずつのシフト、引き戻し法の除算) => 同じ意味の op
  HALVES = {
    "add64h" => "add", "sub64h" => "sub", "mul64h" => "mul", "lth" => "lt", "leh" => "le", "eqh" => "eq",
    "shl64h" => "shl", "shr64h" => "shr", "divc" => "div", "modc" => "mod"
  }.freeze
  # 結果が 切り詰めた 64bit と 桁あふれの旗 の 2 欄のもの => CRuby での (切り詰める前の) 値
  WRAPPED = {
    "add64h" => ->(a, b) { a + b }, "sub64h" => ->(a, b) { a - b }, "mul64h" => ->(a, b) { a * b }
  }.freeze
  OPS = (BINARY.keys + IMMEDIATE.keys + HALVES.keys + ["not"]).freeze
  RAISING = %w[add sub mul div shl shr addi subi pow shl64h shr64h divc].freeze

  Row = Struct.new(:line_no, :op, :a, :b, :result, :overflow)

  module Model
    module_function

    def fit(n)
      n.between?(INT_MIN, INT_MAX) ? n : :RangeError
    end

    def bool(value)
      value ? 1 : 0
    end

    # Integer#<<。幅が負なら右 (floor。CRuby の >> は幅がいくら大きくても 0 か -1 に落ちる)。
    # 左は、0 なら幅に関わらず 0、そうでなければ 64bit に入るかで決まる
    def shl(a, w)
      return a >> -w if w.negative?
      return 0 if a.zero?
      return :RangeError if w > 63

      fit(a << w)
    end

    # Integer#**。指数が負なら Float (値は見ない)。CRuby は大きすぎる指数を計算しないので、底が 0 / ±1 のときと
    # 指数が 64 以上のとき (それ以外の底は必ず 64bit に入らない) を先に片付ける
    def pow(a, b)
      return :Float if b.negative?
      return 1 if b.zero?
      return a.zero? || a == 1 || b.even? ? a.abs : a if a.abs <= 1
      return :RangeError if b >= 64

      fit(a**b)
    end

    def call(op, a, b)
      case op
      when "add", "addi" then fit(a + b)
      when "sub", "subi" then fit(a - b)
      when "mul" then fit(a * b)
      when "pow" then pow(a, b)
      when "div" then b.zero? ? :ZeroDivisionError : fit(a.div(b)) # floor。MIN / -1 だけが入らない
      when "mod" then b.zero? ? :ZeroDivisionError : a % b # floor。符号は除数に合う。0 % 0 も ZeroDivisionError
      when "shl" then shl(a, b)
      when "shr" then b == INT_MIN ? :RangeError : shl(a, -b) # 幅が MIN の >> は値に関わらず RangeError
      when "lt" then bool(a < b)
      when "le" then bool(a <= b)
      when "gt" then bool(a > b)
      when "ge" then bool(a >= b)
      when "eq" then bool(a == b)
      when "and" then a & b
      when "or" then a | b
      when "xor" then a ^ b
      when "not" then ~a
      end
    end
  end

  def self.signed(hex)
    raise ArgumentError, "not 16 hex digits: #{hex.inspect}" unless hex.match?(/\A\h{16}\z/)

    n = hex.to_i(16)
    n >= 2**63 ? n - 2**64 : n
  end

  # 結果の欄: 16 桁の 16 進 (値)、0 か 1 (比較)、例外の class、Float (指数が負の **)
  def self.result(text)
    case text
    when /\A\h{16}\z/ then signed(text)
    when "0", "1" then Integer(text)
    when "RangeError", "ZeroDivisionError", "Float" then text.to_sym
    else raise ArgumentError, "bad result: #{text.inspect}"
    end
  end

  def self.rows
    @rows ||= File.readlines(VECTORS, chomp: true, encoding: "UTF-8").each_with_index.filter_map do |line, i|
      next if line.empty? || line.start_with?("#")

      op, a, b, result, overflow = line.split(" ")
      Row.new(i + 1, op, signed(a), signed(b), result(result), overflow && Integer(overflow))
    end
  end

  # 行ごとに oracle に評価させる mruby の式。演算は引数で受けた値に掛ける (literal どうしだと compiler が畳み込み得る)。
  # 即値の加減は、OP_ADDI / OP_SUBI になる形と OP_ADDILV / OP_SUBILV になる形の 2 つ
  def self.oracle_calls(row)
    if BINARY.key?(row.op) then ["t(:#{row.op}, #{row.a}, #{row.b})"]
    elsif HALVES.key?(row.op) then ["t(:#{HALVES.fetch(row.op)}, #{row.a}, #{row.b})"]
    elsif IMMEDIATE.key?(row.op) then ["u { #{row.op}_#{row.b}(#{row.a}) }", "u { #{row.op}lv_#{row.b}(#{row.a}) }"]
    elsif row.op == "not" then ["t(:not, #{row.a}, 0)"]
    else raise "unknown op #{row.op.inspect} at line #{row.line_no}"
    end
  end

  def self.oracle_program(rows)
    whens = BINARY.map { |op, operator| "      when :#{op} then a #{operator} b" }
    immediates = rows.select { |row| IMMEDIATE.key?(row.op) }.map { |row| [row.op, row.b] }.uniq
    methods = immediates.flat_map do |op, n|
      operator = IMMEDIATE.fetch(op)
      ["def #{op}_#{n}(a) a #{operator} #{n} end", "def #{op}lv_#{n}(a) a #{operator}= #{n}; a end"]
    end
    <<~MRUBY
      def u
        p yield
      rescue => e
        p e.class
      end
      def t(op, a, b)
        u do
          case op
      #{whens.join("\n")}
          when :not then ~a
          end
        end
      end
      #{methods.join("\n")}
      #{rows.flat_map { |row| oracle_calls(row) }.join("\n")}
    MRUBY
  end

  def self.parse_oracle(text)
    case text
    when /\A-?\d+\z/ then text.to_i
    when "true" then 1
    when "false" then 0
    when /\A-?(\d+\.\d+(e[-+]?\d+)?|Infinity)\z/, "NaN" then :Float
    else text.to_sym
    end
  end

  # 行ごとの oracle の答え (即値の加減は 2 つ、他は 1 つ)。1 回だけ走らせる
  def self.oracle_answers
    @oracle_answers ||= Dir.mktmpdir("lean-vectors") do |dir|
      source = File.join(dir, "vectors.rb")
      File.write(source, oracle_program(rows))
      out, status = Open3.capture2e(ORACLE, source)
      raise "#{ORACLE} failed (#{status}):\n#{out.lines.last(10).join}" unless status.success?

      answers = out.lines(chomp: true).map { |text| parse_oracle(text) }
      counts = rows.map { |row| oracle_calls(row).size }
      raise "oracle printed #{answers.size} lines, expected #{counts.sum}" unless answers.size == counts.sum

      counts.map { |n| answers.shift(n) }
    end
  end

  # 意味の側の答え (oracle か CRuby のモデル) から、その行が正しいか。回路のベクトルは意味の答えから読み替える:
  # 桁あふれの旗は RangeError かどうか、結果は切り詰めた 64bit (あふれたときの値は意味の側に無いので CRuby で作る)
  def agrees?(row, answer)
    if WRAPPED.key?(row.op)
      wrapped = self.class.signed(format("%016x", WRAPPED.fetch(row.op).call(row.a, row.b) & MASK))
      row.overflow == (answer == :RangeError ? 1 : 0) && row.result == (answer == :RangeError ? wrapped : answer)
    else
      row.overflow.nil? && row.result == answer
    end
  end

  def rows
    skip "#{VECTORS} is missing (rake fpga:lean:vectors)" unless File.exist?(VECTORS)
    self.class.rows
  end

  def report(wrong, total, who)
    lines = wrong.first(10).map do |row, answer|
      "line #{row.line_no}: #{row.op} #{row.a} #{row.b} -> lean #{[row.result, row.overflow].compact.inspect}, " \
        "#{who} #{answer.inspect}"
    end
    assert_empty lines, "#{wrong.size} of #{total} vectors differ from #{who}"
  end

  def test_every_vector_matches_the_picoruby_oracle
    all = rows
    skip "#{ORACLE} is missing (rake fpga:picoruby)" unless File.executable?(ORACLE)
    wrong = all.zip(self.class.oracle_answers).flat_map do |row, answers|
      answers.reject { |answer| agrees?(row, answer) }.map { |answer| [row, answer] }
    end
    report(wrong, all.size, "picoruby")
    puts "\n#{all.size} vectors agree with #{ORACLE.sub("#{ROOT}/", '')} (0 mismatches)"
  end

  def test_every_vector_matches_cruby
    all = rows
    wrong = all.filter_map do |row|
      answer = Model.call(HALVES.fetch(row.op, row.op), row.a, row.b)
      [row, answer] unless agrees?(row, answer)
    end
    report(wrong, all.size, "cruby")
  end

  # 抜けた op や、例外の行が 1 つも無いベクトルを合格にしない
  def test_vectors_cover_every_op_and_both_errors
    by_op = rows.group_by(&:op)
    assert_equal OPS.sort, by_op.keys.sort
    by_op.each { |op, list| assert_operator list.size, :>=, 100, op }
    results = rows.map(&:result)
    assert_includes results, :ZeroDivisionError
    RAISING.each do |op|
      assert(by_op[op].any? { |row| row.result == :RangeError }, "#{op} has no RangeError vector")
      assert(by_op[op].any? { |row| row.result.is_a?(Integer) }, "#{op} has no value vector")
    end
    WRAPPED.each_key do |op|
      assert_equal [0, 1], by_op[op].map(&:overflow).uniq.sort, "#{op} needs both overflow flags"
    end
    assert_includes by_op["pow"].map(&:result), :Float
    assert_equal 1, by_op["pow"].find { |row| row.a.zero? && row.b.zero? }&.result
    %w[divc modc].each { |op| assert_includes by_op[op].map(&:result), :ZeroDivisionError }
    assert_equal :ZeroDivisionError, by_op["mod"].find { |row| row.a.zero? && row.b.zero? }&.result
    assert_equal 0, by_op["shl"].find { |row| row.a == 1 && row.b == INT_MIN }&.result
  end

  def test_model_edges
    assert_equal :RangeError, Model.call("div", INT_MIN, -1)
    assert_equal 0, Model.call("mod", INT_MIN, -1)
    assert_equal :ZeroDivisionError, Model.call("mod", 0, 0)
    assert_equal :ZeroDivisionError, Model.call("mod", 1, 0)
    assert_equal(-4, Model.call("div", -7, 2))
    assert_equal 1, Model.call("mod", -7, 2)
    assert_equal(-1, Model.call("mod", 7, -2))
    assert_equal INT_MIN, Model.call("shl", -1, 63)
    assert_equal :RangeError, Model.call("shl", 1, 63)
    assert_equal 0, Model.call("shl", 0, INT_MAX)
    assert_equal 0, Model.call("shl", 0, INT_MIN)
    assert_equal 0, Model.call("shl", 5, INT_MIN)
    assert_equal(-1, Model.call("shl", -5, INT_MIN))
    assert_equal :RangeError, Model.call("shr", 0, INT_MIN)
    assert_equal(-1, Model.call("shr", -1, INT_MAX))
    assert_equal :RangeError, Model.call("shr", 1, -63)
    assert_equal 1, Model.call("pow", 0, 0)
    assert_equal 0, Model.call("pow", 0, INT_MAX)
    assert_equal(-1, Model.call("pow", -1, INT_MAX))
    assert_equal 1, Model.call("pow", -1, INT_MAX - 1)
    assert_equal INT_MIN, Model.call("pow", -2, 63)
    assert_equal :RangeError, Model.call("pow", 2, 63)
    assert_equal :RangeError, Model.call("pow", 2, INT_MAX)
    assert_equal :Float, Model.call("pow", 2, -1)
    assert_equal :Float, Model.call("pow", 0, INT_MIN)
  end
end
