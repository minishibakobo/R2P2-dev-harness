# Run a command with a hard wall-clock limit.
#   ruby tmo.rb <seconds> <command> [args...]
# Exits 124 on timeout, and 128 + the signal when the command died of one. The child runs in its own
# process group and the whole group is SIGKILLed, because a serial open that blocks in the kernel
# ignores SIGTERM and would otherwise hold the port forever.
require_relative "../common/process_group"

secs = ARGV.shift.to_f
pid = Process.spawn(*ARGV, pgroup: true)
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + secs
until Process.waitpid(pid, Process::WNOHANG)
  if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    ProcessGroup.kill(pid) { Process.waitpid(pid) }
    warn "tmo: killed after #{secs}s: #{ARGV.join(' ')}"
    exit 124
  end
  sleep 0.05
end
exit($?.exitstatus || (128 + $?.termsig))
