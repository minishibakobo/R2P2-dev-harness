require_relative "../test_helper"
require_relative "gem_accept"

# 板の gem の test の比べ方 (計画 S7-2、tools/fpga/v2/gem_accept.rb)
class FpgaV2GemAcceptTest < Minitest::Test
  GA = FpgaV2::GemAccept

  # 範囲外の行は理由が乖離表にあり、test の本文にその印がある
  def test_committed_scope_rows_are_justified
    skip_without_vendor!
    assert_equal [], GA.check_scope
  end

  def test_scope_row_without_its_sign_is_rejected
    skip_without_vendor!
    rows = [{ gem: "picoruby-picooptparse", name: "PicoOptionParserTest#test_integer_coercion", code: "D110" }]
    refute_nil GA.body("picoruby-picooptparse", "PicoOptionParserTest#test_integer_coercion")
    assert_equal ["picoruby-picooptparse PicoOptionParserTest#test_integer_coercion: body has no sign of D110"], GA.check_scope(rows)
  end

  # Klass#* はクラスの test の全部で、印はクラスの本文 (setup や teardown を含む) に探す
  def test_class_row_covers_the_class_and_looks_in_its_body
    skip_without_vendor!
    rows = [{ gem: "picoruby-yaml", name: "YAMLPsychAPITest#*", code: "D106" }]
    assert_equal [], GA.check_scope(rows)
    assert GA.out_of_scope?(rows, "picoruby-yaml", "YAMLPsychAPITest#test_freeze")
    refute GA.out_of_scope?(rows, "picoruby-yaml", "YAMLTest#test_freeze")
    assert_equal ["picoruby-yaml YAMLPsychAPITest#*: body has no sign of D110"], GA.check_scope([rows[0].merge(code: "D110")])
  end

  # D116 (参照 v2 の命令の数の上限に収まらない) の行の test は本文を走らせない。ほかの理由の行は走らせて範囲外に数える
  def test_d116_rows_are_not_run
    rows = [{ gem: "picoruby-regexp", name: "RegexpBackrefTest#test_backtracking_limit_raises", code: "D116" },
            { gem: "picoruby-time", name: "TimeTest#test_now_is_reasonably_recent", code: "D160" }]
    assert GA.not_run?(rows, "picoruby-regexp", "RegexpBackrefTest#test_backtracking_limit_raises")
    refute GA.not_run?(rows, "picoruby-regexp", "RegexpBackrefTest#test_recursive_call_nested_too_deep")
    refute GA.not_run?(rows, "picoruby-time", "TimeTest#test_now_is_reasonably_recent")
    key = "RegexpBackrefTest#test_backtracking_limit_raises"
    assert GA.not_run?(GA.active_scope(native: false), "picoruby-regexp", key)
    refute GA.not_run?(GA.active_scope(native: true), "picoruby-regexp", key) # native なら走らせて比べる
  end

  def test_classes_lists_tests_in_file_order
    src = "class ATest < Picotest::Test\n  def setup; end\n  def test_b; end\n  def test_a; end\nend\nclass BTest < Picotest::Test\n  def test_c; end\nend\n"
    assert_equal [["ATest", %w[test_b test_a]], ["BTest", %w[test_c]]], GA.classes(src)
  end

  # Runner と同じ並び: require、test の file、test ごとに current_test= / setup / 本体 / finish_test、最後に区切りと JSON
  def test_script_follows_the_runner
    Dir.mktmpdir do |dir|
      path = File.join(dir, "x_test.rb")
      File.write(path, "class XTest < Picotest::Test\n  def test_one; end\nend\n")
      s = GA.script("picoruby-json", path, "XTest", %w[test_one])
      assert_match(/\Arequire 'picotest'/, s)
      assert_includes s, "require 'json'"
      assert_includes s, "my_test.current_test = 'test_one'\nbegin\n  my_test.setup\n  my_test.test_one\n"
      assert_includes s, "ensure\n  my_test.finish_test\nend\n"
      assert s.end_with?("puts \"----\"\nputs JSON.generate(my_test.result)\n")
    end
  end

  def test_parse_takes_marks_and_the_method_details
    out = "\nFrom x:\n  XTest#test_a \e[32m.\e[0m\e[31mF\e[0m\n  XTest#test_b \e[32m.\e[0m\n----\n" \
          "{\"success_count\":2,\"failures\":[{\"method\":\"test_a\",\"error_message\":\"no\"}],\"exceptions\":[],\"crashes\":[],\"skipped_count\":0,\"skipped\":[]}\n"
    rows = GA.parse(out.b, "XTest")
    assert_equal ".F | failures: #{{ "method" => "test_a", "error_message" => "no" }.inspect}", rows["XTest#test_a"]
    assert_equal ".", rows["XTest#test_b"]
  end
end
