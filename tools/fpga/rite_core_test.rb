require "minitest/autorun"
require "tmpdir"
require_relative "rite_rtl"

# rite_core が範囲の外で黙って違う値を出さずに error で止まること。host と一致する道は rake fpga:rite:check が見る
class FpgaRiteCoreTest < Minitest::Test
  OP = { add: 69, addi: 70, sub: 71, subi: 72, addilv: 73, subilv: 74, mul: 75, div: 76, lt: 78, send: 50, loadl: 2 }.freeze
  MAX = "0x7FFFFFFFFFFFFFFF".freeze
  MIN = "-0x8000000000000000".freeze

  def setup
    skip "verilator が無い (rake fpga:setup)" unless system("which verilator > /dev/null 2>&1")
    skip "mrbc が無い (rake fpga:picoruby)" unless File.executable?(FpgaV2::Build.mrbc)
  end

  def run_core(src)
    Dir.mktmpdir do |dir|
      rb = File.join(dir, "a.rb")
      File.write(rb, src)
      hex = File.join(dir, "a.hex")
      File.write(hex, FpgaRite.rom_hex(rb))
      FpgaRite.sim(hex, until_ms: 5)
    end
  end

  # mruby なら RangeError か ZeroDivisionError。例外がまだ無いので、その命令で止まる
  def test_integer_exceptions_stop_the_core
    { "a = #{MAX}\nb = 1\nLCD.put(0, 0, a + b)" => %i[add], "a = #{MIN}\nb = 1\nLCD.put(0, 0, a - b)" => %i[sub],
      "a = #{MAX}\nLCD.put(0, 0, a + 1)" => %i[addi addilv], "a = #{MIN}\na -= 1\nLCD.put(0, 0, a)" => %i[subi subilv],
      "a = 0x100000000\nLCD.put(0, 0, a * a)" => %i[mul], "a = 1\nb = 0\nLCD.put(0, 0, a / b)" => %i[div],
      "a = #{MIN}\nb = -1\nLCD.put(0, 0, a / b)" => %i[div], "a = 1\nb = 0\nLCD.put(0, 0, a % b)" => %i[send],
      "a = 1\nLCD.put(0, 0, a << 63)" => %i[send] }.each do |src, ops|
      r = run_core(src)
      assert r.error, src
      assert_includes ops.map { |o| OP.fetch(o) }, r.op, src
      assert_empty r.events, src
    end
  end

  # Integer でない相手と、整数でない pool は範囲の外
  def test_other_operands_stop_the_core
    { "a = 1\nb = nil\nLCD.put(0, 0, (a < b) ? 1 : 0)" => :lt, "a = 1.5\nLCD.put(0, 0, 1)" => :loadl }.each do |src, op|
      r = run_core(src)
      assert r.error, src
      assert_equal OP.fetch(op), r.op, src
    end
  end

  # 64bit の端は、あふれなければ止まらない
  def test_the_edges_of_64_bits
    r = run_core("a = #{MAX}\nb = #{MIN}\nLCD.put(0, 0, (a + b) & 255)\nLCD.put(1, 0, (b / 1 == b) ? 1 : 2)\nLCD.put(2, 0, (b % -1) + 7)\n")
    refute r.error, r.to_h.inspect
    assert_equal ["lcd 0 0 0 255", "lcd 0 1 0 1", "lcd 0 2 0 7"], r.events
  end
end
