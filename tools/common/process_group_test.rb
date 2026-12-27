require "minitest/autorun"
require_relative "process_group"

class ProcessGroupTest < Minitest::Test
  # sh が sleep を fork している最中に止める
  def test_a_child_that_is_being_forked_does_not_escape
    marker = "33.#{Process.pid}"
    30.times do |i|
      io = IO.popen(["sh", "-c", "printf x; sleep #{marker}#{i}; :", { pgroup: true }])
      io.readpartial(1)
      ProcessGroup.kill(io.pid) { io.close }
    end
    sleep 0.1
    escaped = IO.popen(["pgrep", "-f", "sleep #{marker}"], &:readlines)
    escaped.each { |pid| Process.kill(:KILL, pid.to_i) }
    assert_empty escaped
  end

  def test_a_command_that_has_ended_is_fine
    io = IO.popen(["true", { pgroup: true }])
    io.read
    ProcessGroup.kill(io.pid) { io.close }
    assert_equal 0, $?.exitstatus
  end
end
