require "minitest/autorun"
require_relative "term"

class TermTest < Minitest::Test
  class FakeSerial
    attr_reader :written

    def initialize(*chunks)
      @written = []
      @chunks  = chunks
    end

    def write(text) = @written << text
    def read = @chunks.shift&.dup
  end

  def test_answer_replies_to_every_query_and_keeps_the_rest
    sp  = FakeSerial.new
    buf = +"noise\e[6nmore\e[5nend\e[6n"
    assert_equal 3, Term.answer(sp, buf)
    assert_equal ["\e[1;1R", "\e[1;1R", "\e[0n"], sp.written
    assert_equal "noisemoreend", buf
    assert_equal 0, Term.answer(sp, buf)
  end

  def settle(*chunks, **options)
    sp = FakeSerial.new(*chunks)
    started = Time.now
    Term.settle(sp, limit: 1.0, **options)
    [sp.written, Time.now - started]
  end

  def test_settle_nudges_after_the_banner_and_stops_at_the_prompt
    written, seconds = settle("Starting shell...\r\n", "$> ", quiet: 10)
    assert_equal ["\r\n"], written
    assert_operator seconds, :<, 0.5
  end

  def test_settle_does_not_take_boot_noise_for_the_prompt
    _, seconds = settle("noise $> noise\r\n", "Starting shell...\r\n", quiet: 10)
    assert_operator seconds, :>=, 1.0
  end

  def test_settle_nudges_a_silent_shell
    assert_equal [["\r\n"]], settle(nil, nil, quiet: 0.05).first(1)
  end

  def test_capture_answers_and_strips_escapes
    sp = FakeSerial.new("\e[6n\e[1mhi\e[0m", nil, "!")
    text = +""
    Term.capture(sp, 0.3) { |chunk| text << chunk }
    assert_equal "hi!", text
    assert_equal ["\e[1;1R"], sp.written
  end
end
