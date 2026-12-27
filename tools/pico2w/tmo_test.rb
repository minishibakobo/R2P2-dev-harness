require "minitest/autorun"
require "open3"
require "rbconfig"

class TmoTest < Minitest::Test
  def tmo(seconds, *command)
    _out, err, status = Open3.capture3(RbConfig.ruby, File.join(__dir__, "tmo.rb"), seconds.to_s, *command)
    [status.exitstatus, err]
  end

  def test_passes_the_exit_status_on
    assert_equal [0, ""], tmo(5, "true")
    assert_equal [3, ""], tmo(5, "sh", "-c", "exit 3")
  end

  def test_a_command_killed_by_a_signal_is_not_a_success
    assert_equal [128 + 9, ""], tmo(5, "sh", "-c", "kill -KILL $$")
  end

  def test_a_timeout_kills_the_whole_group_even_if_it_ignores_sigterm
    marker = "32.#{Process.pid}"
    started = Time.now
    status, err = tmo(0.3, "sh", "-c", "trap '' TERM; sleep #{marker}; :")
    assert_equal 124, status
    assert_includes err, "killed after 0.3s"
    # 残った sleep は、出力の pipe を閉じるまで capture3 を待たせる
    assert_operator Time.now - started, :<, 10
  end
end
