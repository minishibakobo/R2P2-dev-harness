require "minitest/autorun"
require "open3"
require "io/console"
require "pty"
require "rbconfig"
require "tmpdir"

# 板の代わりに pty を開かせる
class ShellOkTest < Minitest::Test
  def shell_ok(banner, prompt_after: nil)
    PTY.open do |master, slave|
      slave.raw!
      board = Thread.new do
        master.write(banner)
        seen = +""
        while prompt_after
          seen << master.readpartial(256)
          break master.write("$> ") if seen.include?(prompt_after)
        end
      end
      return probe(slave.path)
    ensure
      board&.kill
    end
  end

  def probe(port)
    Dir.mktmpdir do |dir|
      out, status = Open3.capture2e({ "R2P2_DEVICE_LOCK_DIR" => dir }, RbConfig.ruby, File.join(__dir__, "shell_ok.rb"), port)
      [out[/\A\w+/], status.exitstatus]
    end
  end

  # 行エディタは、端末の問い合わせに答えるまで prompt を出さない
  def test_ok_needs_the_prompt_that_follows_the_terminal_reply
    assert_equal ["OK", 0], shell_ok("\e[6n", prompt_after: "\e[1;1R")
  end

  def test_a_boot_banner_or_silence_is_dead
    assert_equal ["DEAD", 1], shell_ok("Loading /etc/init.d/r2p2...\r\n")
    assert_equal ["DEAD", 1], shell_ok("")
  end

  def test_a_port_that_does_not_open_is_dead
    assert_equal ["DEAD", 1], probe("/dev/nonexistent-board")
  end
end
