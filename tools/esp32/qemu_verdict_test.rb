require "minitest/autorun"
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

  def test_no_prompt_fails_and_says_how_far_it_got
    [[BOOTED, "never came"], ["#{BOOTED}noise $> noise\n", "never came"], ["ESP-ROM:esp32s3\n", "boot not reached"], ["", "boot not reached"]].each do |log, message|
      r = QemuVerdict.judge(log)
      refute r.pass
      assert_includes r.message, message
    end
  end
end
