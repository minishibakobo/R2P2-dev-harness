# pgroup: true で起動した command を、子ごと止める。
module ProcessGroup
  module_function

  # block で先頭の process を待つ (待たないと zombie が残り、Linux では group が消えない)
  def kill(pid)
    signal(pid)
    yield
    # macOS では、fork の途中の子が 1 回の SIGKILL をすり抜ける
    100.times do
      break unless signal(pid)

      sleep 0.01
    end
  end

  # 送る相手が無ければ false。zombie しか居ない group は、macOS では EPERM になる
  def signal(pid)
    Process.kill(:KILL, -pid)
  rescue Errno::ESRCH, Errno::EPERM
    false
  end
end
