# firmware: picoruby-machine の C の所 (src/mruby/machine.c) のうち時間のもの と、FPGA の port (ports/rp2040/machine.c の形を
# 板のモデルのタイマーで、D102) と、SIGINT の trap の板の形。Machine の残りの C と mrblib の kernel.rb (puts / p は $stdout と IO が要る) は後の段 (D110)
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
  def self.__trap_sigint(on, runner = nil)
    false
  end

  # C: picoruby-machine/src/mruby/machine.c mrb_s__sigint_pending_p
  def self.__sigint_pending?
    false
  end
end
