# R2P2-ESP32 の scripts/qemu_boot_check.sh が残す QEMU の起動の log を判定する。
module QemuVerdict
  Result = Struct.new(:pass, :message, keyword_init: true)

  PANIC = /Guru Meditation|Rebooting\.\.\./
  BOOTED = "main_task: Returned from app_main()".freeze
  # "$>" は boot log の雑音にも偶然出るので、shell の banner より後ろだけを見る
  PROMPT = /Starting shell.*\$> /m

  module_function

  def judge(log)
    panic_lines = log.lines.grep(PANIC).map(&:chomp)
    return Result.new(pass: false, message: "panic detected:\n#{panic_lines.join("\n")}") unless panic_lines.empty?
    return Result.new(pass: true, message: "no panic, shell prompt reached") if log.match?(PROMPT)

    Result.new(pass: false, message: log.include?(BOOTED) ? "app_main ran, but the shell prompt never came" : "boot not reached: no '#{BOOTED}' in log")
  end
end
