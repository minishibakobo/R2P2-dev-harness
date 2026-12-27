require "minitest/autorun"
require "stringio"
require "tmpdir"
require_relative "parallel"

class ParallelTest < Minitest::Test
  def test_reports_every_failure_with_its_log
    Dir.mktmpdir do |dir|
      out = StringIO.new
      jobs = { "good" => %w[echo fine], "bad" => ["sh", "-c", "echo why >&2; exit 3"], "missing" => ["#{dir}/no-such-command"] }
      assert_equal %w[bad missing], Parallel.run(jobs, log_dir: dir, limit: 2, out: out).sort
      assert_includes out.string, "why"
      refute_includes out.string, "fine\n"
      assert_equal "fine\n", File.read("#{dir}/good.log")
    end
  end

  def test_nothing_to_run_is_an_error
    assert_raises(ArgumentError) { Parallel.run({}, log_dir: "unused") }
  end
end
