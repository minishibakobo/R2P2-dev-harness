# R2P2 の shell の port に Ctrl-C を送り、走っている app (自動起動した /home/app.rb など) を止めて "$>" を出す。
#   ruby interrupt.rb [port]
# non-blocking で開き、閉じない: CDC を読んでいない板では close が返らないことがある
require_relative "../common/device_lock"
DeviceLock.hold("rp2040")
require_relative "../common/board_port"

port = ARGV[0] || BoardPort.find!("rp2040")
io = IO.for_fd(IO.sysopen(port, File::RDWR | File::NONBLOCK | File::NOCTTY), autoclose: false)
io.write_nonblock("\x03")
puts "[interrupt] Ctrl-C sent to #{port}"
$stdout.flush
exit! 0
