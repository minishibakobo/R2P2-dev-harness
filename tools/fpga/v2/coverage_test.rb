require "minitest/autorun"
require_relative "coverage"

class FpgaV2CoverageTest < Minitest::Test
  C = FpgaV2::Coverage

  def test_probe_source_numbers_rows_and_slices
    rows = Array.new(C::SLICE + 1) { |i| ["pub", "String", "m#{i}", ""] }
    src = C.probe_source(rows)
    assert_includes src, "def __probe0\n"
    assert_includes src, "def __probe1\n"
    assert_includes src, "puts(\"#{C::SLICE}\\t\""
  end

  def test_check_expr_per_kind
    assert_equal "m.method_defined?(:size)", C.check_expr("pub", "size")
    assert_equal "m.respond_to?(:new, true)", C.check_expr("spriv", "new")
    assert_equal "m.const_defined?(\"VERSION\")", C.check_expr("const", "VERSION")
    assert_raises(ArgumentError) { C.check_expr("weird", "x") }
  end

  def test_main_owner_uses_top_self
    src = C.probe_source([["sing", "main", "to_s", ""]])
    assert_includes src, "m = $main;"
  end

  def test_parse_and_summary
    res = C.parse("0\ty\n1\tnoowner\nnoise\n")
    assert_equal({ 0 => "y", 1 => "noowner" }, res)
    rows = [["pub", "String", "a", "-"], ["pub", "Math", "b", "mruby-math"], ["pub", "Math", "c", "mruby-math"]]
    s = C.summary(rows, res)
    assert_equal 1, s["(core)"]["y"]
    assert_equal 1, s["mruby-math"]["noowner"]
    assert_equal 1, s["mruby-math"]["absent"]
  end

  def test_probe_runs_on_host
    pr = FpgaConverter.default_picoruby
    skip "host picoruby is not built" unless File.executable?(pr.to_s)
    rows = [["pub", "String", "size", ""], ["const", "Object", "String", ""], ["pub", "String", "__no_such__", ""],
            ["pub", "NoSuchClass", "x", ""], ["sing", "main", "to_s", ""]]
    assert_equal({ 0 => "y", 1 => "y", 2 => "n", 3 => "noowner", 4 => "y" }, C.run_host(C.probe_source(rows), picoruby: pr))
  end
end
