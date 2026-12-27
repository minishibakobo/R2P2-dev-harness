require "minitest/autorun"
require_relative "picoruby_lock"

class PicorubyLockTest < Minitest::Test
  def test_a_lock_without_a_whole_commit_is_refused
    assert_equal "a" * 40, PicorubyLock.parse("# note\npicoruby #{'a' * 40} 2026-12-25\n")
    assert_raises(RuntimeError) { PicorubyLock.parse("picoruby master\n") }
    assert_raises(RuntimeError) { PicorubyLock.parse("picoruby #{'a' * 39}\n") }
  end
end
