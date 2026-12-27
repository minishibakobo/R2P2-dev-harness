# R2P2 の shell が答えるかを、呼び出し元を固まらせずに確かめる。OK か DEAD を印字し、0 か 1 で終わる。
#   ruby shell_ok.rb [port]
#
# Pico 2 W の物と違い、板を reset してから起動を待つ。走っている app は止まる。
# - shell は、banner の後に改行を送るまで "$>" を出さない
# - "$>" は ESP-IDF の boot log の雑音にも出るので、改行を送った後の分だけを見る
# - banner まで 20〜25 秒かかる (起動の途中で WiFi の設定を探す)
# - macOS では、起動の出力の読み取りが途中で止まることがある (原因は不明、およそ 2 回に 1 回)。開き直せば最後まで届くので 3 回試す
require_relative "../common/device_lock"
DeviceLock.hold("esp32")
require "serialport"
require_relative "../common/board_port"
require_relative "../common/term"
require_relative "reset"

dev = ARGV[0] || BoardPort.all("esp32").first
unless dev
  puts "DEAD (not enumerated)"
  exit 1
end

r, w = IO.pipe
pid = fork do
  r.close
  begin
    got = +""
    post = +""
    3.times do |attempt|
      sleep 2 if attempt.positive?
      sp = SerialPort.new(dev, 115_200, 8, 1, SerialPort::NONE)
      sp.read_timeout = 100
      Reset.pulse(sp)
      got = +""
      post = +""
      pending = +""
      nudged = false
      350.times do
        chunk = (sp.read rescue nil)
        if chunk && !chunk.empty?
          got << chunk
          pending << chunk
          post << chunk if nudged
          Term.answer(sp, pending)
        end
        if !nudged && got.include?(Term::SHELL_BANNER)
          sp.write("\r\n")
          nudged = true
        end
        break if post.include?(Term::SHELL_PROMPT)
      end
      sp.close
      break if post.include?(Term::SHELL_PROMPT)
    end
    w.write(post.include?(Term::SHELL_PROMPT) ? "OK#{got}" : "NOPROMPT#{post}")
  rescue => e
    w.write("ERR #{e.class}")
  end
  w.close
  exit! 0
end
w.close
alive = true
700.times { break if (alive = !Process.waitpid(pid, Process::WNOHANG)) == false; sleep 0.25 }
if alive
  Process.kill("KILL", pid) rescue nil
  Process.waitpid(pid) rescue nil
  puts "DEAD (#{dev}: open wedged)"
  exit 1
end
out = r.read.to_s
r.close
if out.empty? || out.start_with?("ERR")
  puts "DEAD (#{dev}: #{out.empty? ? 'silent' : out})"
  exit 1
end
if out.start_with?("NOPROMPT")
  post = out[8..]
  puts "DEAD (#{dev}: banner seen and nudged, but no \"$>\" reply — " \
       "post-nudge bytes (#{post.bytesize}): #{post[0, 200].inspect})"
  exit 1
end
puts "OK (#{dev})"
