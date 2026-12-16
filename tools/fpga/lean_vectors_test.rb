require "minitest/autorun"

# fpga/lean (Lean 4) が吐いたテストベクトルを、CRuby で独立に書いた mruby 4.1.1 の Integer
# (MRB_INT64、bigint 無し) の意味と突き合わせる。Lean の定義は C の写しで、こちらは CRuby の
# 多倍長の整数で数学の結果を出してから 64bit に入るかを見る。両者が同じ間違いをしにくいように、
# 書き方を変えてある。ベクトルの形は fpga/lean/Vectors.lean の先頭。
class FpgaLeanVectorsTest < Minitest::Test
  VECTORS = File.expand_path("../../fpga/lean/vectors/int64.txt", __dir__)
  INT_MIN = -(2**63)
  INT_MAX = 2**63 - 1
  OPS = %w[add sub mul div mod shl shr lt le].freeze

  module Model
    module_function

    def fit(n)
      n.between?(INT_MIN, INT_MAX) ? n : :RangeError
    end

    # Integer#<<。幅が負なら右 (floor)。0 は幅に関わらず 0。幅 MIN は値に関わらず RangeError (int_lshift の先頭の検査)
    def shl(a, w)
      return a if w.zero?
      return :RangeError if w == INT_MIN
      return 0 if a.zero?
      return (w <= -64 ? (a.negative? ? -1 : 0) : a >> -w) if w.negative?
      return :RangeError if w > 63

      fit(a << w)
    end

    def call(op, a, b)
      case op
      when "add" then fit(a + b)
      when "sub" then fit(a - b)
      when "mul" then fit(a * b)
      when "div" then b.zero? ? :ZeroDivisionError : fit(a.div(b)) # floor。MIN / -1 だけが入らない
      when "mod"
        # int_mod は被除数が 0 なら 0 除算の検査より先に 0 を返す (0 % 0 は 0)
        if a.zero? then 0
        elsif b.zero? then :ZeroDivisionError
        else a % b # floor。符号は除数に合う
        end
      when "shl" then shl(a, b)
      when "shr" then b == INT_MIN ? :RangeError : shl(a, -b)
      when "lt" then a < b ? 1 : 0
      when "le" then a <= b ? 1 : 0
      end
    end
  end

  def signed(hex)
    raise ArgumentError, "not 16 hex digits: #{hex.inspect}" unless hex.match?(/\A\h{16}\z/)

    n = hex.to_i(16)
    n >= 2**63 ? n - 2**64 : n
  end

  def vectors
    skip "#{VECTORS} is missing (rake fpga:lean:vectors)" unless File.exist?(VECTORS)
    File.readlines(VECTORS, chomp: true, encoding: "UTF-8").each_with_index.filter_map do |line, i|
      next if line.empty? || line.start_with?("#")

      op, a, b, result = line.split(" ")
      [i + 1, op, signed(a), signed(b), result.match?(/\A\h{16}\z/) ? signed(result) : result.to_sym]
    end
  end

  def test_every_vector_matches_cruby
    rows = vectors
    wrong = rows.reject { |_, op, a, b, result| Model.call(op, a, b) == result }
    report = wrong.first(10).map do |no, op, a, b, result|
      "line #{no}: #{op} #{a} #{b} -> lean #{result.inspect}, cruby #{Model.call(op, a, b).inspect}"
    end
    assert_empty report, "#{wrong.size} of #{rows.size} vectors differ"
  end

  # 抜けた op や、例外の行が 1 つも無いベクトルを合格にしない
  def test_vectors_cover_every_op_and_both_errors
    rows = vectors
    by_op = rows.group_by { |_, op,| op }
    assert_equal OPS.sort, by_op.keys.sort
    by_op.each { |op, list| assert_operator list.size, :>=, 100, op }
    results = rows.map(&:last)
    assert_includes results, :RangeError
    assert_includes results, :ZeroDivisionError
    %w[add sub mul div shl shr].each do |op|
      assert(by_op[op].any? { |row| row.last == :RangeError }, "#{op} has no RangeError vector")
      assert(by_op[op].any? { |row| row.last.is_a?(Integer) }, "#{op} has no value vector")
    end
  end

  def test_model_edges
    assert_equal :RangeError, Model.call("div", INT_MIN, -1)
    assert_equal 0, Model.call("mod", INT_MIN, -1)
    assert_equal 0, Model.call("mod", 0, 0)
    assert_equal :ZeroDivisionError, Model.call("mod", 1, 0)
    assert_equal(-4, Model.call("div", -7, 2))
    assert_equal 1, Model.call("mod", -7, 2)
    assert_equal(-1, Model.call("mod", 7, -2))
    assert_equal INT_MIN, Model.call("shl", -1, 63)
    assert_equal :RangeError, Model.call("shl", 1, 63)
    assert_equal 0, Model.call("shl", 0, INT_MAX)
    assert_equal :RangeError, Model.call("shl", 0, INT_MIN)
    assert_equal(-1, Model.call("shr", -1, INT_MAX))
    assert_equal :RangeError, Model.call("shr", 1, -63)
  end
end
