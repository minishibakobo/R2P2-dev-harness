# R2P2 の shell が答えるかを、呼び出し元を固まらせずに確かめる。OK か DEAD を印字し、0 か 1 で終わる。
#   ruby shell_ok.rb [port]
# port は fork した子で開き、返ってこなければ SIGKILL する (wedge した板では open が返らない)。
#
# OK は "$>" が返ったことを指す。/etc/init.d/r2p2 の load で固まる板も、起動の banner は出すため。
require_relative "../common/device_lock"
DeviceLock.hold("rp2040")
require_relative "../common/board_port"
require_relative "../common/term"

dev = ARGV[0] || BoardPort.all("rp2040").first
unless dev
  puts "DEAD (not enumerated)"
  exit 1
end

r, w = IO.pipe
pid = fork do
  r.close
  begin
    fd = IO.sysopen(dev, File::RDWR | File::NONBLOCK | File::NOCTTY)
    io = IO.for_fd(fd)
    io.write_nonblock("\r\n") rescue nil
    replier = Object.new
    replier.define_singleton_method(:write) { |s| io.write_nonblock(s) rescue nil }
    got = +""
    pending = +""
    12.times do
      chunk = (io.read_nonblock(2048) rescue "")
      got << chunk
      pending << chunk
      Term.answer(replier, pending)
      break if got.include?(Term::SHELL_PROMPT)
      sleep 0.25
    end
    w.write(got)
  rescue => e
    w.write("ERR #{e.class}")
  end
  w.close
  exit! 0
end
w.close
alive = true
24.times { break if (alive = !Process.waitpid(pid, Process::WNOHANG)) == false; sleep 0.25 }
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
unless out.include?(Term::SHELL_PROMPT)
  puts "DEAD (#{dev}: no prompt, got #{out[0, 60].inspect})"
  exit 1
end
puts "OK (#{dev})"
