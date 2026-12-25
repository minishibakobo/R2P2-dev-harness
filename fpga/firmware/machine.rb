# firmware: picoruby-machine の C の所 (src/mruby/machine.c) のうち時間のもの と、FPGA の port (ports/rp2040/machine.c の形を
# 板のモデルのタイマーで、D102) と、SIGINT の trap の板の形。Machine の残りの C は後の段 (D110)
module Machine
  # 64bit の数 (mrb_uint64_value。mrb_int を超えれば Bignum だが、板のモデルの tick は 32bit で届かない)
  # C: picoruby-machine/src/mruby/machine.c mrb_s_uptime_us
  def self.uptime_us
    __fpga_machine_uptime_us
  end

  # C: picoruby-machine/src/mruby/machine.c mrb_s_board_millis
  def self.board_millis
    __fpga_machine_uptime_us / 1000
  end

  # 板に USB の bootloader は無い (C の PICORB_PLATFORM_RP2 でない道)
  # C: picoruby-machine/src/mruby/machine.c mrb_s__reboot_to_bootloader
  def self._reboot_to_bootloader
    __fpga_raise(NotImplementedError, "Machine.reboot(bootloader: true) is not supported on this platform")
  end
end

class Object
  # time_us_64: 板のモデルのタイマーは tick (MRB_TICK_UNIT ms) の数なので、µs は tick の数 × 4000 (D110)
  # C: picoruby-machine/ports/rp2040/machine.c Machine_uptime_us (D110)
  def __fpga_machine_uptime_us
    __fpga_ld32(67108896) * 4 * 1000 # L:MMIO_TIMER_TICKS L:TASK_TICK_UNIT
  end
end

module Machine
  # 板の上で SIGINT を trap に捕まえる物は無い (r2p2 の shell が配る)。mrblib が respond_to? 無しで呼べるよう、メソッドはある
  # C: picoruby-machine/src/mruby/machine.c mrb_s__trap_sigint
  def self.__trap_sigint(mode, runner = nil)
    false
  end

  # C: picoruby-machine/src/mruby/machine.c mrb_s__sigint_pending_p
  def self.__sigint_pending?
    false
  end
end

# Machine.sleep (mrblib) の C の半分。FPGA の板には低電力の待ちの装置が無いので、port は host の posix の形:
# timer は止まって待つ sleep (板のモデルの時計を進める。deep は受けて使わない)、GPIO の起床は対応しない (D110)
module Machine
  # C: picoruby-machine/src/mruby/machine.c mrb_s__sleep_timer
  def self._sleep_timer(deep, msv)
    ms = __fpga_as_int(msv) # mrb_as_int64 (MRB_INT64 では mrb_as_int と同じ)
    __fpga_raise(ArgumentError, "ms out of range") if ms < 1 || 4294967295 < ms
    __fpga_machine_sleep_raise_unless_ok(__fpga_machine_sleep_timer(deep ? true : false, ms))
    nil
  end

  # C: picoruby-machine/src/mruby/machine.c mrb_s__sleep_gpio
  def self._sleep_gpio(deep, pinv, edge, high)
    pin = __fpga_as_int(pinv)
    __fpga_raise(ArgumentError, "pin out of range") if pin < 0 || 2147483647 < pin
    __fpga_machine_sleep_raise_unless_ok(__fpga_machine_sleep_gpio(deep ? true : false, pin, edge ? true : false, high ? true : false))
    nil
  end
end

class Object
  # C: picoruby-machine/src/mruby/machine.c machine_sleep_raise_unless_ok
  def __fpga_machine_sleep_raise_unless_ok(res)
    if res == 1 # MACHINE_SLEEP_EINVAL
      __fpga_raise(ArgumentError, "invalid sleep argument")
    elsif res == 2 # MACHINE_SLEEP_EUNSUPPORTED
      __fpga_raise(NotImplementedError, "this sleep mode is not supported on this platform")
    elsif res == 3 # MACHINE_SLEEP_ERESOURCE
      __fpga_raise(RuntimeError, "sleep: hardware resource unavailable")
    elsif res == 4 # MACHINE_SLEEP_ESTATE
      __fpga_raise(RuntimeError, "sleep: machine state does not allow sleeping")
    end
    nil
  end

  # 止まって待つ sleep (posix の nanosleep の形)。板のモデルの時計で ms だけ待つ
  # C: picoruby-machine/ports/posix/machine.c Machine_sleep_timer (D110)
  def __fpga_machine_sleep_timer(deep, ms)
    return 1 if ms < 1 # MACHINE_SLEEP_EINVAL
    __fpga_hal_task_sleep_us(ms * 1000)
    0 # MACHINE_SLEEP_OK
  end

  # C: picoruby-machine/ports/posix/machine.c Machine_sleep_gpio (D110)
  def __fpga_machine_sleep_gpio(deep, pin, edge, high)
    2 # MACHINE_SLEEP_EUNSUPPORTED
  end
end
