require "minitest/autorun"
require "socket"
require "stringio"
require_relative "picomodem"

class PicomodemTest < Minitest::Test
  PM = Deploy::Picomodem

  def setup = (@host, @board = UNIXSocket.pair)
  def teardown = [@host, @board].each(&:close)

  # 板 (picoruby-picomodem) と合わせる約束なので、自分の関数で往復させず、決まった値と比べる
  def test_the_frame_on_the_wire
    assert_equal 0x29B1, PM.crc16("123456789") # CRC-16/CCITT-FALSE の検査値
    frame = PM.make_frame(PM::FILE_WRITE, "ab")
    assert_equal "\x02\x00\x03\x02ab".b, frame[0..-3]
    assert_equal PM.crc16("\x02ab"), frame[-2..].unpack1("n")
  end

  def test_recv_frame_rejects_a_corrupted_crc
    frame = PM.make_frame(PM::FILE_ACK, "payload")
    @board.write(frame)
    assert_equal [PM::FILE_ACK, "payload"], PM.recv_frame(@host, timeout: 1)
    frame.setbyte(-1, frame.getbyte(-1) ^ 0xFF)
    @board.write(frame)
    assert_nil PM.recv_frame(@host, timeout: 1)
  end

  # Ctrl-B に ACK し、送られた file を組み立てる板。done を渡さなければ、最後の返事をしない
  def board(done: true)
    Thread.new do
      @board.readpartial(1)
      @board.write([PM::ACK].pack("C"))
      _, header = PM.recv_frame(@board)
      size = header.unpack1("N")
      @board.write(PM.make_frame(PM::FILE_ACK))
      content = +"".b
      while content.bytesize < size
        content << PM.recv_frame(@board).last
        @board.write(PM.make_frame(PM::CHUNK_ACK))
      end
      @board.write(PM.make_frame(PM::DONE_ACK)) if done
      [header[4..], content]
    end
  end

  def send_file(content)
    payload = [content.bytesize].pack("N") + "/home/app.mrb"
    reason = PM.offer_file_write(@host, payload, StringIO.new, 1)
    PM.send_chunks(@host, content, StringIO.new) unless reason
    reason
  end

  def test_a_file_arrives_whole
    content = Random.new(1).bytes(PM::CHUNK_SIZE * 2 + 7)
    receiver = board
    assert_nil send_file(content)
    assert_equal ["/home/app.mrb", content], receiver.value
  end

  def test_a_transfer_without_the_last_ack_fails
    receiver = board(done: false)
    Thread.new { receiver.join; @board.close_write }
    assert_raises(RuntimeError) { send_file("x") }
  end

  def test_answer_queries_answers_cursor_and_dsr_queries
    assert_equal 2, PM.answer_queries(@host, +"\e[6n\e[5n")
    assert_equal PM::CURSOR_REPLY + PM::DSR_REPLY, @board.readpartial(100)
  end
end
