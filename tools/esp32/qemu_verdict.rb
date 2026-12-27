# QEMU で起動した firmware の UART を読み、shell の prompt が出るか、panic するかを判定する。
module QemuVerdict
  Result = Struct.new(:pass, :message, keyword_init: true)

  PANIC = /Guru Meditation|Rebooting\.\.\./
  BOOTED = "main_task: Returned from app_main()".freeze
  # "$>" は boot log の雑音にも偶然出るので、shell の banner より後ろだけを見る
  PROMPT = /Starting shell.*\$> /m

  module_function

  # command の出力を log に残しながら、結果が決まるまで読む。終わりは process group ごと止める
  def watch(command, log:, timeout:)
    text = +""
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    IO.popen([*command, { err: %i[child out], pgroup: true }], "r+b") do |io|
      File.open(log, "wb") do |file|
        until text.match?(PANIC) || text.match?(PROMPT) || (left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)) <= 0
          next unless io.wait_readable([left, 1].min)

          chunk = io.readpartial(65_536)
          file.write(chunk)
          text << chunk.force_encoding("UTF-8").scrub
        end
      rescue EOFError
        nil
      end
    ensure
      begin
        Process.kill(:KILL, -io.pid)
      rescue Errno::ESRCH
        nil
      end
    end
    judge(text)
  end

  def judge(log)
    panic_lines = log.lines.grep(PANIC).map(&:chomp)
    return Result.new(pass: false, message: "panic detected:\n#{panic_lines.join("\n")}") unless panic_lines.empty?
    return Result.new(pass: true, message: "no panic, shell prompt reached") if log.match?(PROMPT)

    Result.new(pass: false, message: log.include?(BOOTED) ? "app_main ran, but the shell prompt never came" : "boot not reached: no '#{BOOTED}' in log")
  end
end
