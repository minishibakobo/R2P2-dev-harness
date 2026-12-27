require "minitest/autorun"
require "tmpdir"
require_relative "qemu_verdict"

class QemuVerdictTest < Minitest::Test
  BOOTED = "I (258) main_task: Returned from app_main()\n"
  SHELL = "Starting shell...\n\n$> \n"

  def test_the_prompt_after_the_banner_passes
    assert QemuVerdict.judge(BOOTED + SHELL).pass
  end

  def test_a_panic_fails_even_with_a_prompt
    ["Guru Meditation Error: Core  1 panic'ed (LoadProhibited).", "Rebooting..."].each do |line|
      r = QemuVerdict.judge("#{BOOTED}#{SHELL}#{line}\n")
      refute r.pass
      assert_includes r.message, line
    end
  end

  def watch(script, timeout: 5)
    Dir.mktmpdir do |dir|
      result = QemuVerdict.watch(["sh", "-c", script], log: "#{dir}/log", timeout: timeout)
      [result.pass, File.read("#{dir}/log")]
    end
  end

  def test_watch_stops_as_soon_as_the_answer_is_known_and_kills_the_children
    marker = "31.#{Process.pid}"
    started = Time.now
    assert_equal [true, SHELL], watch("printf 'Starting shell...\\n\\n$> \\n'; sleep #{marker}; echo late")
    refute watch("echo Rebooting...; sleep #{marker}").first
    assert_operator Time.now - started, :<, 4
    refute system("pgrep", "-f", "sleep #{marker}", out: File::NULL)
  end

  def test_watch_fails_on_a_timeout_and_on_an_early_exit
    refute watch("echo booting; sleep 30", timeout: 0.3).first
    refute watch("echo booting").first
  end

  def test_no_prompt_fails_and_says_how_far_it_got
    [[BOOTED, "never came"], ["#{BOOTED}noise $> noise\n", "never came"], ["ESP-ROM:esp32s3\n", "boot not reached"], ["", "boot not reached"]].each do |log, message|
      r = QemuVerdict.judge(log)
      refute r.pass
      assert_includes r.message, message
    end
  end
end
