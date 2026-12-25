require "minitest/autorun"
require_relative "update"

class PicorubyUpdateTest < Minitest::Test
  # 一部の検査だけ回した時、ほかの検査の行は消えない
  def test_steps_that_did_not_run_keep_their_rows
    rows = [%w[accept array 70 70], %w[gem_accept JSONTest 5 5]]
    assert_equal rows, PicorubyUpdate.result_rows({ "rite" => { ok: true, sec: 1 } }, rows)
  end

  def test_results_round_trip
    assert_equal [%w[accept array 70 70]], PicorubyUpdate.read_results("# head\naccept\tarray\t70\t70\n")
  end
end
