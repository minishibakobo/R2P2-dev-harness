# tools/esp32/qemu_vm の、QEMU を起こさない部分: 板へ置く file、起動の script、UART の読み取り。
require "digest"
require_relative "pins"
require_relative "qemu_verdict"

module QemuBoard
  class Error < StandardError; end

  BUILD = File.expand_path("../../vendor/esp32-qemu", __dir__) # build した時だけある

  # firmware の中身を決める物。どれかが変われば別の firmware になる
  INPUTS = Digest::SHA256.hexdigest([PicorubyLock::SHA, *[*PicorubyLock::PATCHES, *%w[pins.rb sdkconfig.rb idf_build.rb qemu_build.rb].map { |name| File.join(__dir__, name) }].map { |path| File.binread(path) }].join("\0"))
  # build 済みの firmware。INPUTS と名前が合わなければ、今の版の物は無い (build する)
  FIRMWARE = File.join(__dir__, "firmware", "#{INPUTS[0, 16]}.tar.xz")
  # 実行に要る物だけを置く。repo の外なので、clone し直しても残る
  RUNTIME = File.join(Dir.home, ".cache", "r2p2-esp32-qemu", INPUTS[0, 16])
  REVISION = File.join(RUNTIME, "picoruby-revision") # firmware に入れた PicoRuby の commit
  MRBC = File.join(RUNTIME, "mrbc")
  QEMU = File.join(RUNTIME, "qemu", "bin", "qemu-system-xtensa")
  LITTLEFS = { "PYTHONPATH" => File.join(RUNTIME, "littlefs") }.freeze

  # QEMU に渡す efuse の中身。0x26 は IDF の QEMU の既定 (chip の版 0.3)、0x40 は BLK_VERSION_MAJOR=1 (ADC の校正値がある)。
  # 後ろが無いと firmware が起動を断る。`idf.py qemu efuse-burn BLK_VERSION_MAJOR 1` と同じ物で、
  # あちらは TCP の 5555 番固定なので、並んで走る build とぶつかる
  EFUSE = ("\0" * 1024).b.tap { |bytes| bytes.setbyte(0x26, 0x0c); bytes.setbyte(0x40, 0x01) }.freeze

  module_function

  # stdin は開けたままにする (閉じていると、QEMU は UART の出力も捨てる)
  def qemu_argv(qemu, flash, efuse)
    [qemu, "-M", "esp32s3", "-m", "8M",
     "-drive", "file=#{flash},if=mtd,format=raw",
     "-drive", "file=#{efuse},if=none,format=raw,id=efuse",
     "-global", "driver=nvram.esp32s3.efuse,property=drive,value=efuse",
     "-global", "driver=timer.esp32s3.timg,property=wdt_disable,value=true",
     "-global", "driver=ssi_psram,property=is_octal,value=true",
     "-nographic", "-monitor", "none", "-serial", "stdio"]
  end

  def ready? = File.file?(File.join(RUNTIME, "ready"))

  def require_ready!
    raise Error, "ESP32 の QEMU がありません。rake esp32:qemu:setup を回してください" unless ready?
  end

  # 呼ぶ側 (pico) が PicoRuby の commit を指定していて、firmware と違う時の説明。合っていれば nil
  def mismatch(env, built)
    wanted = env["PICO_PICORUBY_REVISION"].to_s
    return if wanted.empty? || wanted == built

    "firmware の PicoRuby は #{built}、求められているのは #{wanted} です。" \
      "picoruby.lock を #{wanted} にして rake esp32:qemu:setup を回すか、呼ぶ側の版を合わせてください"
  end

  # 板へ写す host の file。板でも同じ絶対 path に置くので、load も require も path を書き換えずに動く
  def files(script, env)
    dirs = load_path(env) + [env["PICO_PICOTEST"]].compact
    inside = dirs.flat_map { |dir| Dir[File.join(File.expand_path(dir), "**", "*")] }
    ([script] + inside).select { |path| File.file?(path) }.uniq
  end

  def load_path(env)
    dirs = env["RUBYLIB"].to_s.split(":").reject(&:empty?).map { |dir| File.expand_path(dir) }.reject { |dir| File.file?(File.join(dir, "bundler", "setup.rb")) }
    # picotest が依存する gem で、板の firmware には入っていない (純 Ruby)
    dirs << File.join(RUNTIME, "json") if env["PICO_PICOTEST"]
    dirs
  end

  # 板の /home/app.rb。板の Kernel#exit は何もしないので、例外で抜けて状態を UART に書く
  def boot(script, args, env, mark:, now: Time.now)
    passed = env.select { |key, _| key == "RUBY" || key.start_with?("PICO_") }
    <<~RUBY
      class QemuVmExit < Exception
        attr_reader :status
        def initialize(status)
          @status = status
          super("exit")
        end
      end
      module Kernel
        def exit(status = true)
          raise QemuVmExit.new(status == true ? 0 : status == false ? 1 : status)
        end
        def self.exit(status = true) = Object.new.__send__(:exit, status)
      end
      Machine.set_hwclock(#{now.to_i})
      Dir.mkdir("/tmp") unless Dir.exist?("/tmp")
      #{passed.map { |key, value| "ENV[#{quote(key)}] = #{quote(value)}" }.join("\n")}
      ARGV.replace([#{args.map { |arg| quote(arg) }.join(", ")}])
      [#{load_path(env).map { |dir| quote(dir) }.join(", ")}].each { |dir| $LOAD_PATH << dir }
      print "#{mark}begin\\n"
      begin
        load #{quote(script)}
        print "#{mark}end 0\\n"
      rescue QemuVmExit => e
        print "#{mark}end \#{e.status}\\n"
      rescue Exception => e
        print "#{mark}raise \#{e.message} (\#{e.class})\\n"
        (e.backtrace || []).each { |line| puts "\\t\#{line}" }
        print "#{mark}end 1\\n"
      end
      sleep 1 while true
    RUBY
  end

  def quote(text) = "'#{text.gsub(/[\\']/) { |c| "\\#{c}" }}'"

  # UART の bytes から、script が書いた分だけを取り出す。
  # 目印の前は boot log、raise から end までは例外の表示、end の後は無い。
  class Console
    # 走り出した後にこれが出たら、板は落ちている
    CRASH = /^(?:Guru Meditation|abort\(\) was called|ESP-ROM:|\*\*\*ERROR\*\*\*)/

    attr_reader :status, :log

    def initialize(mark, out:, err:)
      @mark = mark.b
      @streams = { "begin" => out, "raise" => err }
      @log = +"".b
      @pending = +"".b
      @to = nil
    end

    def feed(bytes)
      @log << bytes.b
      @pending << bytes.b
      # \r と目印は、読んだ区切りをまたぐことがある
      whole = @pending.slice!(0, @pending.size - held(@pending))
      whole = whole.gsub("\r\n", "\n")
      until whole.empty? || @status
        text, found, whole = whole.partition(@mark)
        @to&.write(text)
        break if found.empty?

        kind, line_end, whole = whole.partition(/ |\n/)
        @to = @streams[kind]
        next unless kind == "end" && line_end == " "

        @status = Integer(whole[/\A-?\d+/]) & 0xff
      end
    end

    # 板が落ちた時の説明。生きていれば nil
    def crash
      return if @status

      started = @log.index("#{@mark}begin")
      watched = started ? @log[started..] : @log
      return unless watched.match?(started ? CRASH : QemuVerdict::PANIC)

      QemuVerdict.judge(@log.dup.force_encoding("UTF-8").scrub).message + "\n" + tail
    end

    def tail = @log.dup.force_encoding("UTF-8").scrub.lines.last(20).join

    private

    # 目印から行末までは、揃うまで渡さない
    def held(text)
      at = text.rindex(@mark)
      return text.size - at if at && !text.index("\n", at)

      size = [@mark.size - 1, text.size].min
      size -= 1 until size.zero? || @mark.start_with?(text[-size..])
      return size unless size.zero?

      text.end_with?("\r") ? 1 : 0
    end
  end
end
