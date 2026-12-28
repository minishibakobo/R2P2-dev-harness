# 再列挙した直後の CDC0 の出力から、板が今どうなっているかを数秒で答える。
#   ruby boot_state.rb [device] [enumerate_wait] [read_budget]
# shell / app / hung / unknown のどれかを印字し、0 で終わる。
#
# 起動時に自動実行された app は "$>" を出さない。出ない prompt を待ち続けないために使う。
# non-blocking で開き、閉じない (wedge した板では close が返らないことがある)。
require_relative "../common/board_port"
require_relative "../common/term"

module BootState
  # 実機の出力: app は "Loading app.rb" / "Loading app.mrb" / "Loading <DFU が選んだ path>" で、
  # init の script 自身は "Loading /etc/init.d/r2p2..."。init の行でない Loading を app とみなす
  APP_LOADING = %r{^Loading (?!.*init\.d/r2p2).+$}.freeze
  INIT_LOADING = "init.d/r2p2"
  READ_BUDGET = 30.0

  # app が走って終わった後の shell も shell
  def self.classify(buf)
    return :shell if buf.include?(Term::SHELL_PROMPT)
    return :app if buf.match?(APP_LOADING)
    return :hung if buf.include?(INIT_LOADING)
    :unknown
  end

  # budget 秒まで問い合わせに答えながら読む。shell か app と分かれば、すぐ返す。
  # init の行は普通の起動でも出るので、その後に何も出ないまま budget を使い切った時だけ hung になる
  def self.read(sp, budget: READ_BUDGET, sleep_step: 0.1, now_fn: Time.method(:now), sleep_fn: method(:sleep))
    buf = +""
    pending = +""
    t0 = now_fn.call
    while now_fn.call - t0 < budget
      chunk = sp.read
      if chunk && !chunk.empty?
        buf << chunk
        pending << chunk
        Term.answer(sp, pending)
        state = classify(buf)
        return buf if state == :shell || state == :app
      end
      sleep_fn.call(sleep_step)
    end
    buf
  end
end

if $PROGRAM_NAME == __FILE__
  require_relative "../common/device_lock"
  DeviceLock.hold("rp2040")

  dev = ARGV[0]
  dev = nil if dev && dev.empty?
  enumerate_wait = (ARGV[1] || "15").to_f
  read_budget = (ARGV[2] || BootState::READ_BUDGET).to_f

  unless dev
    deadline = Time.now + enumerate_wait
    dev = BoardPort.all("rp2040").first
    until dev || Time.now > deadline
      sleep 0.1
      dev = BoardPort.all("rp2040").first
    end
  end

  unless dev
    puts "unknown"
    exit 0
  end

  fd = IO.sysopen(dev, File::RDWR | File::NONBLOCK | File::NOCTTY)
  io = IO.for_fd(fd, autoclose: false)
  adapter = Object.new
  adapter.define_singleton_method(:write) { |s| io.write_nonblock(s) rescue nil }
  adapter.define_singleton_method(:read) { (io.read_nonblock(2048) rescue nil) }

  buf = BootState.read(adapter, budget: read_budget)
  puts BootState.classify(buf)
end
