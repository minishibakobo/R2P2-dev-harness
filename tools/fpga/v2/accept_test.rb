require_relative "../test_helper"
require "open3"
require "tmpdir"
require_relative "accept"

# 合否の物差し (計画 S1) の test: scope.tsv の守り、結果の読み方、shim の _str_match? (driver.c の写し) が CRuby の File.fnmatch と同じこと
class FpgaV2AcceptTest < Minitest::Test
  A = FpgaV2::Accept

  def picoruby = FpgaConverter.default_picoruby

  def test_committed_scope_rows_are_justified
    skip_without_vendor!
    assert_equal [], A.check_scope
  end

  def test_scope_row_without_its_sign_is_rejected
    skip_without_vendor!
    rows = [{ file: "array", name: "Array#push", code: "D31" }]
    assert_match(/no sign of D31/, A.check_scope(rows).first.to_s)
    rows = [{ file: "array", name: "Array#push", code: "D99" }]
    assert_match(/unknown reason/, A.check_scope(rows).first.to_s)
  end

  # tally.rb の大域変数 (文字列の配列) を Prism の木から読む
  def tally_names(gvar)
    w = Prism.parse_file(File.join(A::ACCEPT_DIR, "tally.rb")).value.statements.body
             .find { |n| n.is_a?(Prism::GlobalVariableWriteNode) && n.name == gvar }
    w.value.elements.map(&:unescaped)
  end

  # tally.rb の $t_budget (走らせない assert) は、scope.tsv の D116 の行と同じ名前
  def test_budget_names_match_scope_rows
    names = tally_names(:$t_budget)
    assert_equal A.scope.select { |r| r[:code] == "D116" }.map { |r| r[:name] }.sort, names.sort
  end

  # tally.rb の $t_norun (本文を走らせない assert) は、scope.tsv の D142 と D188 の行と同じ名前
  def test_norun_names_match_scope_rows
    names = tally_names(:$t_norun)
    assert_equal A.scope.select { |r| %w[D142 D188].include?(r[:code]) }.map { |r| r[:name] }.sort, names.sort
  end

  def verdict_results
    rows = [A::Row.new(key: "a", name: "a", host: "OK", ref: "OK", scope: false),
            A::Row.new(key: "b", name: "b", host: "OK", ref: "KO", scope: false),
            A::Row.new(key: "c", name: "c", host: "OK", ref: "OK", scope: true),
            A::Row.new(key: "d", name: "d", host: "Crash", ref: "Crash", scope: true)]
    [A::Result.new(file: "f", rows: rows)]
  end

  # 範囲内で host と違う assert は落とす。範囲外で両方 OK になったものは外せる印 (同じ Crash は印にしない)
  def test_verdict_lists_differences_and_passing_tags
    v = A.verdict(verdict_results)
    assert_equal [["f", "b", "OK", "KO"]], v[:differ]
    assert_equal [["f", "c"]], v[:fixed]
    assert_empty v[:stale]
  end

  # scope_small.tsv の行は、Image::SMALL_HEAP で範囲内の assert が host と違ってよい印。無い assert の行は stale
  def test_verdict_on_the_small_heap_reads_scope_small
    tags = [{ file: "f", key: "b", ref: "KO" }, { file: "f", key: "a", ref: "Crash" }, { file: "g", key: "x", ref: "Crash" }]
    v = A.verdict(verdict_results, tags: tags)
    assert_empty v[:differ]
    assert_equal [["f", "a"], ["f", "c"]], v[:fixed].sort
    assert_equal [["g", "x"]], v[:stale]
  end

  def test_scope_small_rows_name_files_that_exist
    A.scope_small.each { |t| assert_includes A.names, t[:file] }
  end

  def test_parse_numbers_repeated_names
    out = "..\n@@ OK \"a\"\n@@ KO \"a\"\n@@ Crash \"b \\\"q\\\"\"\n"
    assert_equal [["a", "a", "OK"], ["a #2", "a", "KO"], ["b \"q\"", "b \"q\"", "Crash"]], A.parse(out)
  end

  def test_body_finds_escaped_quote_names
    skip_without_vendor!
    body = A.body("module", "Module#method_defined? with inherit false reports only the module's own methods")
    assert_match(/TestNotImplement/, body)
  end

  # assert.rb は RUBY_ENGINE が mruby でない時、_str_match? を File.fnmatch?(pat, str, FNM_EXTGLOB | FNM_DOTMATCH) で定義する。
  # shim の写しが host の PicoRuby の上でそれと同じ答えを出すこと
  def test_shim_str_match_agrees_with_fnmatch
    skip "host の picoruby が無い (rake fpga:picoruby)" unless File.executable?(picoruby)
    cases = [
      ["*", "abc"], ["a*c", "abc"], ["a*c", "abd"], ["a?c", "abc"], ["a?c", "ac"], ["[a-c]x", "bx"], ["[!a-c]x", "bx"],
      ["[^a-c]x", "dx"], ["a\\*", "a*"], ["a\\*", "ab"], ["{foo,bar}", "bar"], ["x{a,b{c,d}}y", "xbdy"], ["x{a,b}y", "xcy"],
      ["*.rb", ".hidden.rb"], ["**", ""], ["", ""], ["a*", ""], ["{a,}", ""], ["[]]", "]"], ["a[", "a["],
      ["*error*", "undefined method 'foo' for nil (NoMethodError)"], ["*[0-9]*", "abc9"]
    ]
    Dir.mktmpdir do |dir|
      prog = File.join(dir, "m.rb")
      File.write(prog, cases.map { |p, s| "puts _str_match?(#{p.inspect}, #{s.inspect})\n" }.join)
      out, st = Open3.capture2e(picoruby, "-r", File.join(A::ACCEPT_DIR, "shim.rb"), prog)
      assert st.success?, out
      want = cases.map { |p, s| File.fnmatch?(p, s, File::FNM_EXTGLOB | File::FNM_DOTMATCH).to_s }
      assert_equal want, out.lines.map(&:chomp)
    end
  end

  # host の走らせ方は -r で順に読むので、何度走らせても同じ (「a,b,c」の形は並行の task で順が決まらなかった)
  def test_host_run_is_deterministic
    skip "host の picoruby が無い (rake fpga:picoruby)" unless File.executable?(picoruby)
    a = A.host("array", picoruby: picoruby)
    b = A.host("array", picoruby: picoruby)
    assert_equal a, b
    assert_operator A.parse(a).size, :>, 50
  end
end
