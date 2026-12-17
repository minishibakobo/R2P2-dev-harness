# firmware: GC モジュール (mruby の src/gc.c の gc_start / gc_enable / gc_disable / gc_*_ratio_* / gc_step_limit_* /
# gc_malloc_threshold_* / gc_generational_mode_* / gc_stat と mrb_init_gc)。GC の本体は gc.rb
module GC
  # C: src/gc.c gc_start
  def self.start
    __fpga_full_gc
    nil
  end

  # C: src/gc.c gc_enable
  def self.enable
    old = __fpga_image(1061) # L:IMG_gc_disabled
    __fpga_st32(1061 * 4, 0) # L:IMG_gc_disabled L:WORD
    old > 0
  end

  # C: src/gc.c gc_disable
  def self.disable
    old = __fpga_image(1061) # L:IMG_gc_disabled
    __fpga_st32(1061 * 4, 1) # L:IMG_gc_disabled L:WORD
    old > 0
  end

  # C: src/gc.c gc_interval_ratio_get
  def self.interval_ratio
    __fpga_image(1057) # L:IMG_gc_interval_ratio
  end

  # C: src/gc.c gc_interval_ratio_set
  def self.interval_ratio=(v)
    ratio = __fpga_as_int(v) # mrb_get_args の i
    __fpga_raise(ArgumentError, "interval_ratio out of range") if ratio < 0 || ratio > 2147483647 # INT_MAX
    __fpga_st32(1057 * 4, ratio) # L:IMG_gc_interval_ratio L:WORD
    nil
  end

  # C: src/gc.c gc_step_ratio_get
  def self.step_ratio
    __fpga_image(1058) # L:IMG_gc_step_ratio
  end

  # C: src/gc.c gc_step_ratio_set
  def self.step_ratio=(v)
    ratio = __fpga_as_int(v) # mrb_get_args の i
    __fpga_raise(ArgumentError, "step_ratio must be positive") if ratio <= 0 || ratio > 2147483647 # INT_MAX
    __fpga_st32(1058 * 4, ratio) # L:IMG_gc_step_ratio L:WORD
    nil
  end

  # C: src/gc.c gc_step_limit_get
  def self.step_limit
    __fpga_image(1067) # L:IMG_gc_step_limit
  end

  # C: src/gc.c gc_step_limit_set
  def self.step_limit=(v)
    limit = __fpga_as_int(v) # mrb_get_args の i
    __fpga_raise(ArgumentError, "step_limit must be non-negative") if limit < 0
    __fpga_st32(1067 * 4, limit) # L:IMG_gc_step_limit L:WORD
    limit
  end

  # C: src/gc.c gc_malloc_threshold_get
  def self.malloc_threshold
    __fpga_image(1069) # L:IMG_gc_malloc_threshold
  end

  # C: src/gc.c gc_malloc_threshold_set
  def self.malloc_threshold=(v)
    threshold = __fpga_as_int(v) # mrb_get_args の i
    __fpga_raise(ArgumentError, "malloc_threshold must be non-negative") if threshold < 0
    __fpga_st32(1069 * 4, threshold) # L:IMG_gc_malloc_threshold L:WORD
    threshold
  end

  # C: src/gc.c gc_generational_mode_get
  def self.generational_mode
    __fpga_image(1062) > 0 # L:IMG_gc_generational
  end

  # C: src/gc.c gc_generational_mode_set
  def self.generational_mode=(v)
    enable = __fpga_tag(v) > 1 # mrb_get_args の b
    __fpga_change_gen_gc_mode(enable) if ((__fpga_image(1062) > 0) == enable) == false # L:IMG_gc_generational
    enable
  end

  # C: src/gc.c gc_stat
  def self.stat
    h = __fpga_hash_new_capa(8)
    __fpga_hash_set(h, :live, __fpga_image(1051)) # L:IMG_gc_live
    __fpga_hash_set(h, :debt, __fpga_gc_debt)
    __fpga_hash_set(h, :state, __fpga_image(1056)) # L:IMG_gc_state
    __fpga_hash_set(h, :generational, __fpga_image(1062) > 0) # L:IMG_gc_generational
    __fpga_hash_set(h, :full, __fpga_image(1063) > 0) # L:IMG_gc_full
    __fpga_hash_set(h, :step_limit, __fpga_image(1067)) # L:IMG_gc_step_limit
    __fpga_hash_set(h, :malloc_increase, __fpga_image(1068)) # L:IMG_gc_malloc_increase
    __fpga_hash_set(h, :malloc_threshold, __fpga_image(1069)) # L:IMG_gc_malloc_threshold
    __fpga_hash_set(h, :symbol_count, __fpga_image(1075)) # L:IMG_symidx D07 の表なので presym の数は symidx に入っている
    __fpga_hash_set(h, :dynamic_symbol_count, 0) # D89
    h
  end
end

class Object
  # generational は S6g (D21)。mode の印だけ変え、minor GC は走らない
  # C: src/gc.c change_gen_gc_mode
  def __fpga_change_gen_gc_mode(enable)
    if __fpga_image(1061) > 0 || __fpga_image(1060) > 0 # L:IMG_gc_disabled L:IMG_gc_iterating
      __fpga_raise(RuntimeError, "generational mode changed when GC disabled")
    end
    if enable && __fpga_image(1066) > 0 # L:IMG_gc_sched_driven
      __fpga_raise(RuntimeError, "generational mode conflicts with scheduler-driven GC")
    end
    if __fpga_image(1062) > 0 && enable == false # L:IMG_gc_generational
      __fpga_st32(1063 * 4, 0) # L:IMG_gc_full L:WORD
    elsif __fpga_image(1062) == 0 && enable # L:IMG_gc_generational
      __fpga_incremental_gc_finish
      __fpga_st32(1055 * 4, __fpga_image(1052) / 100 * 120) # L:IMG_gc_oldgen_threshold L:IMG_gc_live_after_mark L:MAJOR_GC_INC_RATIO L:WORD
      __fpga_st32(1063 * 4, 0) # L:IMG_gc_full L:WORD
    end
    __fpga_st32(1062 * 4, enable ? 1 : 0) # L:IMG_gc_generational L:WORD
  end
end
