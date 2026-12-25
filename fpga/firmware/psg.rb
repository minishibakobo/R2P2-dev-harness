# firmware: picoruby-psg の C の所 (src/mruby/psg.c と ports/common/psg.c の producer)。音を作るのは板の音源の回路で、firmware は番地
# (docs/spec.md の「Chromatic の装置の番地」) に命令を書く。列 (rb) は持たず、押した命令はすぐ音源へ (D191)。
# mrblib (Driver#initialize、Synth、MIDIController ほか) はそのまま像に入る (tools/fpga/v2/build.rb)
module PSG
  # C: picoruby-psg/src/mruby/psg.c mrb_psg_s_set_tuning
  def self.set_tuning(tuning = :equal, pitch: __fpga_undef)
    __fpga_psg_set_tuning(tuning, pitch)
  end

  # mrb_define_module_function_id のインスタンスメソッドの側 (private、可視性は像が棚卸しから付ける)
  # C: picoruby-psg/src/mruby/psg.c mrb_psg_s_set_tuning
  def set_tuning(tuning = :equal, pitch: __fpga_undef)
    __fpga_psg_set_tuning(tuning, pitch)
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_psg_s_note_to_period
  def self.note_to_period(note, round: __fpga_undef)
    __fpga_psg_note_to_period(note, round)
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_psg_s_note_to_period
  def note_to_period(note, round: __fpga_undef)
    __fpga_psg_note_to_period(note, round)
  end
end

class PSG::Driver
  # C: picoruby-psg/src/mruby/psg.c mrb_driver_s_select_pwm
  def self.select_pwm(left, right)
    left = __fpga_as_int(left)
    __fpga_psg_select(left, __fpga_as_int(right))
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_s_select_mcp4922
  def self.select_mcp4922(ldac)
    __fpga_psg_select(__fpga_as_int(ldac), 0)
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_send_reg
  def send_reg(reg, val, tick_delay = 0)
    reg = __fpga_as_int(reg)
    val = __fpga_as_int(val)
    __fpga_as_int(tick_delay) # 遅れは host の板のモデルと同じく使わない (D191)
    __fpga_psg_push(0, __fpga_and(reg, 255), __fpga_and(val, 255))
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_voice_write
  def voice_write(voice, tone_period, noise_period, volume, mixer_flags)
    voice = __fpga_as_int(voice)
    tone_period = __fpga_as_int(tone_period)
    noise_period = __fpga_as_int(noise_period)
    volume = __fpga_as_int(volume)
    mixer_flags = __fpga_as_int(mixer_flags)
    if voice < 0 || 2 < voice || tone_period < 0 || 4095 < tone_period || noise_period < 0 || 31 < noise_period ||
       volume < 0 || 31 < volume || mixer_flags < 0 || 3 < mixer_flags
      __fpga_raise(ArgumentError, "Invalid PSG voice write")
    end
    __fpga_psg_push(6, voice, volume) # PSG_PKT_VOICE_WRITE
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_buffer_empty_p
  def buffer_empty?
    true # rb.head == rb.tail
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_buffer_flush
  def buffer_flush
    nil
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_deinit
  def deinit
    __fpga_st32(1153 * 4, 0) # L:IMG_psg_open L:WORD mrb_free(mrb, rb.buf)
    nil
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_set_lfo
  def set_lfo(tr, depth, rate, tick_delay = 0)
    tr = __fpga_as_int(tr)
    depth = __fpga_as_int(depth)
    rate = __fpga_as_int(rate)
    __fpga_as_int(tick_delay) # 遅れは host の板のモデルと同じく使わない (D191)
    __fpga_psg_push(1, __fpga_and(tr, 255), __fpga_and(depth, 255))
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_set_pan
  def set_pan(tr, pan, tick_delay = 0)
    tr = __fpga_as_int(tr)
    pan = __fpga_as_int(pan)
    __fpga_as_int(tick_delay) # 遅れは host の板のモデルと同じく使わない (D191)
    __fpga_raisef(ArgumentError, "Invalid track or pan value: %d, %d", [__fpga_int32(tr), __fpga_int32(pan)]) if tr < 0 || tr > 2 || pan < 0 || pan > 15
    __fpga_psg_push(3, __fpga_and(tr, 255), __fpga_and(pan, 255))
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_set_timbre
  def set_timbre(tr, timbre, tick_delay = 0)
    tr = __fpga_as_int(tr)
    timbre = __fpga_as_int(timbre)
    __fpga_as_int(tick_delay) # 遅れは host の板のモデルと同じく使わない (D191)
    __fpga_raisef(ArgumentError, "Invalid track: %d (0-2 expected)", [__fpga_int32(tr)]) if tr < 0 || 2 < tr
    __fpga_psg_push(4, __fpga_and(tr, 255), __fpga_and(timbre, 255))
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_set_legato
  def set_legato(tr, legato, tick_delay = 0)
    tr = __fpga_as_int(tr)
    legato = __fpga_as_int(legato)
    __fpga_as_int(tick_delay) # 遅れは host の板のモデルと同じく使わない (D191)
    __fpga_raisef(ArgumentError, "Invalid track: %d (0-2 expected)", [__fpga_int32(tr)]) if tr < 0 || 2 < tr
    __fpga_psg_push(5, __fpga_and(tr, 255), __fpga_and(legato, 255))
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_mute
  def mute(tr, flag, tick_delay = 0)
    tr = __fpga_as_int(tr)
    flag = __fpga_as_int(flag)
    __fpga_as_int(tick_delay) # 遅れは host の板のモデルと同じく使わない (D191)
    __fpga_psg_push(2, __fpga_and(tr, 255), __fpga_and(flag, 255))
  end

  # 列を通さずに書く
  # C: picoruby-psg/src/mruby/psg.c mrb_driver_write_reg_direct
  def write_reg_direct(reg, val)
    reg = __fpga_and(__fpga_as_int(reg), 255)
    __fpga_st32(67109380, reg + __fpga_and(__fpga_as_int(val), 255) * 256) # L:MMIO_PSG_REG PSG_write_reg
    nil
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_driver_mute_direct
  def mute_direct(tr, flag)
    tr = __fpga_and(__fpga_as_int(tr), 255)
    __fpga_st32(67109384, tr + (__fpga_as_int(flag) == 0 ? 0 : 256)) # L:MMIO_PSG_MUTE
    nil
  end
end

class Object
  # reset_psg と PSG_tick_start_core1: 音源を初めの状態に
  # C: picoruby-psg/src/mruby/psg.c reset_psg (D191)
  def __fpga_psg_select(p1, p2)
    __fpga_st32(1153 * 4, 1) # L:IMG_psg_open L:WORD rb.buf = mrb_malloc(...)
    __fpga_st32(67109376, __fpga_and(p1, 255) + __fpga_and(p2, 255) * 256) # L:MMIO_PSG_SELECT
    nil
  end

  # 命令を音源へ。番地のあるのはレジスタと mute だけで、ほかの命令は受けて何もしない (D191)。deinit の後は false
  # C: picoruby-psg/ports/common/psg.c PSG_rb_push (D191)
  def __fpga_psg_push(op, reg, val)
    return false if __fpga_image(1153) == 0 # L:IMG_psg_open
    if op == 0 # PSG_PKT_REG_WRITE
      __fpga_st32(67109380, reg + val * 256) # L:MMIO_PSG_REG
    elsif op == 2 # PSG_PKT_CH_MUTE
      __fpga_st32(67109384, reg + val * 256) # L:MMIO_PSG_MUTE
    end
    true
  end

  # a4 × 2 ** ((note - 69) / 12)。引数と値は double のビット
  # C: picoruby-psg/src/mruby/psg.c psg_equal_frequency
  def __fpga_psg_equal_frequency(note, a4)
    x = __fpga_f64_div(__fpga_f64_sub(note, 4634555860285128704), 4622945017495814144) # 69.0 12.0
    __fpga_f64_mul(a4, __fpga_libm_pow(4611686018427387904, x)) # 2.0
  end

  # C: picoruby-psg/src/mruby/psg.c psg_period_q8_from_frequency
  def __fpga_psg_period_q8_from_frequency(frequency)
    x = __fpga_f64_mul(__fpga_f64_div(4678822748175204352, frequency), 4643211215818981376) # PSG_TONE_K (CHIP_CLOCK / 32) PSG_PERIOD_Q8_SCALE
    __fpga_uint32(__fpga_f64_to_int(__fpga_f64_add(x, 4602678819172646912))) # 0.5
  end

  # C: picoruby-psg/src/mruby/psg.c psg_build_equal_tuning
  def __fpga_psg_build_equal_tuning(a4)
    note = 0
    while note < 128
      q = __fpga_psg_period_q8_from_frequency(__fpga_psg_equal_frequency(__fpga_f64_from_int(note), a4))
      __fpga_st32((1156 + note) * 4, q) # L:IMG_psg_period_q8 L:WORD
      note += 1
    end
  end

  # C: picoruby-psg/src/mruby/psg.c psg_build_just_tuning
  def __fpga_psg_build_just_tuning(tonic, minor, a4)
    num = minor ? [1, 16, 10, 6, 5, 4, 64, 3, 8, 5, 9, 15] : [1, 16, 9, 6, 5, 4, 45, 3, 8, 5, 9, 15]
    den = minor ? [1, 15, 9, 5, 4, 3, 45, 2, 5, 3, 5, 8] : [1, 15, 8, 5, 4, 3, 32, 2, 5, 3, 5, 8]
    tonic_note = 60 + tonic
    tonic_frequency = __fpga_psg_equal_frequency(__fpga_f64_from_int(tonic_note), a4)
    note = 0
    while note < 128
      diff = note - tonic_note
      degree = __fpga_rem(diff, 12)
      degree += 12 if degree < 0
      octave = (diff - degree) / 12
      ratio = __fpga_f64_div(__fpga_f64_from_int(__fpga_aref(num, degree)), __fpga_f64_from_int(__fpga_aref(den, degree)))
      f = __fpga_f64_mul(__fpga_f64_mul(tonic_frequency, ratio), __fpga_libm_pow(4611686018427387904, __fpga_f64_from_int(octave))) # 2.0
      __fpga_st32((1156 + note) * 4, __fpga_psg_period_q8_from_frequency(f)) # L:IMG_psg_period_q8 L:WORD
      note += 1
    end
  end

  # 純正律の名前 → 主音 (0〜11)、短調なら 12 を足す。違う名前は -1 (C は bool と *tonic、*minor)
  # C: picoruby-psg/src/mruby/psg.c psg_parse_just_tuning
  def __fpga_psg_parse_just_tuning(sym)
    return 0 if sym == __fpga_addr(:just_c_major)
    return 1 if sym == __fpga_addr(:just_c_sharp_major)
    return 1 if sym == __fpga_addr(:just_d_flat_major)
    return 2 if sym == __fpga_addr(:just_d_major)
    return 3 if sym == __fpga_addr(:just_d_sharp_major)
    return 3 if sym == __fpga_addr(:just_e_flat_major)
    return 4 if sym == __fpga_addr(:just_e_major)
    return 5 if sym == __fpga_addr(:just_f_major)
    return 6 if sym == __fpga_addr(:just_f_sharp_major)
    return 6 if sym == __fpga_addr(:just_g_flat_major)
    return 7 if sym == __fpga_addr(:just_g_major)
    return 8 if sym == __fpga_addr(:just_g_sharp_major)
    return 8 if sym == __fpga_addr(:just_a_flat_major)
    return 9 if sym == __fpga_addr(:just_a_major)
    return 10 if sym == __fpga_addr(:just_a_sharp_major)
    return 10 if sym == __fpga_addr(:just_b_flat_major)
    return 11 if sym == __fpga_addr(:just_b_major)
    return 12 if sym == __fpga_addr(:just_c_minor)
    return 13 if sym == __fpga_addr(:just_c_sharp_minor)
    return 13 if sym == __fpga_addr(:just_d_flat_minor)
    return 14 if sym == __fpga_addr(:just_d_minor)
    return 15 if sym == __fpga_addr(:just_d_sharp_minor)
    return 15 if sym == __fpga_addr(:just_e_flat_minor)
    return 16 if sym == __fpga_addr(:just_e_minor)
    return 17 if sym == __fpga_addr(:just_f_minor)
    return 18 if sym == __fpga_addr(:just_f_sharp_minor)
    return 18 if sym == __fpga_addr(:just_g_flat_minor)
    return 19 if sym == __fpga_addr(:just_g_minor)
    return 20 if sym == __fpga_addr(:just_g_sharp_minor)
    return 20 if sym == __fpga_addr(:just_a_flat_minor)
    return 21 if sym == __fpga_addr(:just_a_minor)
    return 22 if sym == __fpga_addr(:just_a_sharp_minor)
    return 22 if sym == __fpga_addr(:just_b_flat_minor)
    return 23 if sym == __fpga_addr(:just_b_minor)
    -1
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_psg_s_set_tuning
  def __fpga_psg_set_tuning(tuning, pitch)
    sym = __fpga_obj_to_sym(tuning) # mrb_get_args の "|n:"
    a4 = 4646448178051153920 # 440.0
    a4 = __fpga_as_float(pitch) unless __fpga_tag(pitch) == 6 # L:TAG_UNDEF
    __fpga_raisef(ArgumentError, "Invalid PSG tuning pitch: %f", [__fpga_float_value(a4)]) if __fpga_f64_cmp(a4, 0) <= 0
    __fpga_st32(1154 * 4, __fpga_and(__fpga_u64_shr(a4, 32), 4294967295)) # L:IMG_psg_a4 L:WORD
    __fpga_st32(1155 * 4, __fpga_and(a4, 4294967295)) # L:IMG_psg_a4_lo L:WORD
    if sym == __fpga_addr(:equal)
      __fpga_psg_build_equal_tuning(a4)
    else
      t = __fpga_psg_parse_just_tuning(sym)
      __fpga_raisef(ArgumentError, "Unsupported PSG tuning: %S", [__fpga_mkval(4, sym)]) if t < 0 # L:TAG_SYM
      __fpga_psg_build_just_tuning(t >= 12 ? t - 12 : t, t >= 12, a4)
    end
    __fpga_mkval(4, sym) # L:TAG_SYM
  end

  # C: picoruby-psg/src/mruby/psg.c mrb_psg_s_note_to_period
  def __fpga_psg_note_to_period(note, round)
    note = __fpga_as_float(note) # mrb_get_args の "f:"
    round = __fpga_tag(round) == 6 || round ? true : false # L:TAG_UNDEF
    if __fpga_f64_cmp(0, note) <= 0 && __fpga_f64_cmp(note, 4638637247447433216) <= 0 # 127.0
      index = __fpga_f64_to_int(note)
      q = __fpga_image(1156 + index) # L:IMG_psg_period_q8
      frac = __fpga_f64_sub(note, __fpga_f64_from_int(index))
      if (frac == 0) == false && index < 127
        q += __fpga_f64_to_int(__fpga_f64_mul(__fpga_f64_from_int(__fpga_image(1156 + index + 1) - q), frac)) # L:IMG_psg_period_q8
      end
      return __fpga_shr(round ? q + 128 : q, 8)
    end
    a4 = __fpga_s64(__fpga_image(1154), __fpga_image(1155)) # L:IMG_psg_a4 L:IMG_psg_a4_lo
    period = __fpga_f64_div(4678822748175204352, __fpga_psg_equal_frequency(note, a4)) # PSG_TONE_K
    period = __fpga_f64_add(period, 4602678819172646912) if round # 0.5
    __fpga_f64_to_int(period)
  end

  # 定数と音程の表 (モジュールとクラスは起動の像が作る、Image::CORE)
  # C: picoruby-psg/src/mruby/psg.c mrb_picoruby_psg_gem_init
  def __fpga_init_psg
    __fpga_psg_set_tuning(:equal, __fpga_undef) # psg_build_equal_tuning(psg_a4_frequency)
    m = __fpga_addr(PSG)
    __fpga_obj_iv_set(m, __fpga_addr(:DRUM_CHANNEL), 9) # PSG_DRUM_CHANNEL
    c = __fpga_addr(PSG::Driver)
    __fpga_obj_iv_set(c, __fpga_addr(:CHIP_CLOCK), 2000000)
    __fpga_obj_iv_set(c, __fpga_addr(:SAMPLE_RATE), 22050)
    timbres = __fpga_hash_new_capa(4)
    __fpga_hash_set(timbres, :square, 0)
    __fpga_hash_set(timbres, :triangle, 1)
    __fpga_hash_set(timbres, :sawtooth, 2)
    __fpga_hash_set(timbres, :invsawtooth, 3)
    __fpga_obj_iv_set(c, __fpga_addr(:TIMBRES), timbres)
  end
end
