# firmware: picoruby-time の C (src/time.c の VM に依らない所と src/mruby/time.c)。Time と Time::TimeMethods は起動の像が作る
# (Image::CORE、MRB_TT_CDATA)。mrblib (picoruby-time/mrblib/time.rb、strftime ほか) はそのまま像に入る。
# PICORB_TIME (data の構造体) は {struct tm (9 つの int)、unixtime_us (int64_t)、timezone (long、秒の西への差)、utc、fixed}
# で 56 バイト (layout.rb の TM_* と TIME_*)。板は POSIX でない枝: 地方時は ENV の TZ の差 (picoruby-env の rp2040 の port) で
# gmtime_r、時刻は板のモデルの時計 (D160)、libc の gmtime_r と mktime は firmware の helper (D17、板の libc の時間帯は UTC)
class Time
  # C: picoruby-time/src/mruby/time.c mrb_s_unixtime_offset
  def self.unixtime_offset
    0 # static time_t unixtime_offset (書く所は無い)
  end

  # 1〜6 つの欄か、Time#to_a の並びの 10 個。7 つ目は µs
  # C: picoruby-time/src/mruby/time.c mrb_s_local
  def self.mktime(*args)
    __fpga_check_argc(args, 1, 10) # MRB_ARGS_ARG(1, 9)
    __fpga_time_from_fields(self, args, false, false)
  end

  # C: picoruby-time/src/mruby/time.c mrb_s_local
  def self.local(*args)
    __fpga_check_argc(args, 1, 10) # MRB_ARGS_ARG(1, 9)
    __fpga_time_from_fields(self, args, false, false)
  end

  # C: picoruby-time/src/mruby/time.c mrb_s_utc
  def self.utc(*args)
    __fpga_check_argc(args, 1, 10) # MRB_ARGS_ARG(1, 9)
    __fpga_time_from_fields(self, args, true, false)
  end

  # C: picoruby-time/src/mruby/time.c mrb_s_utc
  def self.gm(*args)
    __fpga_check_argc(args, 1, 10) # MRB_ARGS_ARG(1, 9)
    __fpga_time_from_fields(self, args, true, false)
  end

  # Time.at(seconds)、Time.at(seconds, usec)、Time.at(seconds, sub, unit)
  # C: picoruby-time/src/mruby/time.c mrb_s_at
  def self.at(arg, sub = nil, unit = nil)
    usec = __fpga_int(1000000.0) # USEC (double)
    if __fpga_tag(arg) == 5 # L:TAG_FLOAT
      f = __fpga_int(arg)
      us = __fpga_f64_to_int(__fpga_f64_add(__fpga_f64_mul(f, usec), __fpga_f64_cmp(f, 0) < 0 ? __fpga_int(-0.5) : __fpga_int(0.5)))
    elsif __fpga_tag(arg) == 3 || __fpga_search(__fpga_addr(__fpga_class_of(arg)), __fpga_addr(:denominator)) == 0 # L:TAG_INT mrb_respond_to
      us = __fpga_as_int(arg) * 1000000 # mrb_as_int64(mrb, arg) * USEC
    else
      num = __fpga_as_int(arg.numerator) # mrb_as_int64(mrb_funcall_id(numerator))
      den = __fpga_as_int(arg.denominator)
      __fpga_raise(ZeroDivisionError, "divided by 0") if den <= 0
      sec = __fpga_div_trunc(num, den)
      rem = __fpga_rem(num, den)
      if rem < 0
        rem += den
        sec -= 1
      end
      if den <= 9223372036854 # INT64_MAX / USEC
        us = sec * 1000000 + __fpga_div_trunc(rem * 1000000, den)
      else
        us = sec * 1000000 + __fpga_f64_to_int(__fpga_f64_div(__fpga_f64_mul(__fpga_f64_from_int(rem), usec), __fpga_f64_from_int(den)))
      end
    end
    unless __fpga_tag(sub) == 0 # L:TAG_NIL
      s = __fpga_tag(sub) == 5 ? __fpga_int(sub) : __fpga_f64_from_int(__fpga_as_int(sub)) # L:TAG_FLOAT
      scale = __fpga_int(1.0) # microseconds
      unless __fpga_tag(unit) == 0 # L:TAG_NIL
        u = __fpga_tag(unit) == 4 ? __fpga_addr(unit) : __fpga_intern_str(__fpga_ensure_string_type(unit)) # L:TAG_SYM mrb_intern_str
        if u == __fpga_addr(:millisecond)
          scale = __fpga_int(1000.0)
        elsif u == __fpga_addr(:usec) || u == __fpga_addr(:microsecond)
          scale = __fpga_int(1.0)
        elsif u == __fpga_addr(:nsec) || u == __fpga_addr(:nanosecond)
          scale = __fpga_int(0.001)
        else
          __fpga_raisef(ArgumentError, "unexpected unit: %v", [unit])
        end
      end
      us += __fpga_f64_to_int(__fpga_f64_mul(s, scale))
    end
    __fpga_time_new_us(self, us, 0)
  end

  # C: picoruby-time/src/mruby/time.c mrb_s_now
  def self.now
    __fpga_time_now(self)
  end

  # Time.new、Time.new(year, ..., sec, zone = nil, in: nil)、Time.new(string, in: nil)
  # C: picoruby-time/src/mruby/time.c mrb_s_new
  def self.new(*args, **kw)
    in_zone = nil
    unless __fpga_h_size(__fpga_addr(kw)) == 0 # mrb_get_args の *: (kwargs は in だけ)
      in_zone = __fpga_hash_delete_key(kw, :in) if __fpga_hash_key_p(kw, :in)
      __fpga_raisef(ArgumentError, "unknown keyword: %v", [__fpga_hash_first_key(kw)]) unless __fpga_h_size(__fpga_addr(kw)) == 0
    end
    argc = __fpga_alen(args)
    if argc == 0
      now = __fpga_time_now(self)
      __fpga_time_set_zone(now, in_zone) unless __fpga_tag(in_zone) == 0 # L:TAG_NIL
      return now
    end
    a0 = __fpga_aref(args, 0)
    if argc == 1 && __fpga_tag(a0) == 7 && __fpga_tt(__fpga_addr(a0)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
      return __fpga_time_from_string(self, a0, in_zone)
    end
    __fpga_raisef(ArgumentError, "wrong number of arguments (given %d, expected 0..7)", [argc]) if 7 < argc
    return __fpga_time_from_fields(self, args, false, true) if __fpga_tag(in_zone) == 0 # L:TAG_NIL
    __fpga_raise(ArgumentError, "timezone argument given as positional and keyword arguments") if argc == 7
    with_in = []
    i = 0
    while i < 6
      with_in.__fpga_push1(i < argc ? __fpga_aref(args, i) : (i == 1 || i == 2 ? 1 : 0))
      i += 1
    end
    with_in.__fpga_push1(in_zone)
    __fpga_time_from_fields(self, with_in, false, true)
  end

  # C: picoruby-time/src/mruby/time.c mrb_to_i
  def to_i
    us = __fpga_time_us(__fpga_time_data(self))
    sec = __fpga_div_trunc(us, 1000000)
    sec -= 1 if __fpga_rem(us, 1000000) < 0 # floored
    sec
  end

  # C: picoruby-time/src/mruby/time.c mrb_to_f
  def to_f
    __fpga_float_value(__fpga_f64_div(__fpga_f64_from_int(__fpga_time_us(__fpga_time_data(self))), __fpga_int(1000000.0)))
  end

  # C: picoruby-time/src/mruby/time.c mrb_to_s
  def to_s
    d = __fpga_time_data(self)
    str = __fpga_time_ymd_hms(d)
    __fpga_time_cat_zone(str, d)
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_inspect
  def inspect
    return "Time" if __fpga_class_p(__fpga_addr(self))
    d = __fpga_time_data(self)
    str = __fpga_time_ymd_hms(d)
    frac = __fpga_rem(__fpga_time_us(d), 1000000)
    frac += 1000000 if frac < 0
    if frac > 0
      fs = __fpga_time_num(frac, 6) # sprintf(fs, "%06ld", frac)
      n = 6
      n -= 1 while n > 0 && __fpga_ld8(__fpga_ld32(__fpga_addr(fs) + 16) + n - 1) == 48 # L:S_PTR '0'
      __fpga_str_cat_str(str, ".")
      __fpga_str_cat(str, __fpga_ld32(__fpga_addr(fs) + 16), n) # L:S_PTR
    end
    __fpga_time_cat_zone(str, d)
  end

  # C: picoruby-time/src/mruby/time.c mrb_year
  def year
    __fpga_time_tm(__fpga_time_data(self), 20) + 1900 # L:TM_YEAR
  end

  # C: picoruby-time/src/mruby/time.c mrb_mon
  def mon
    __fpga_time_tm(__fpga_time_data(self), 16) + 1 # L:TM_MON
  end

  # C: picoruby-time/src/mruby/time.c mrb_mday
  def mday
    __fpga_time_tm(__fpga_time_data(self), 12) # L:TM_MDAY
  end

  # C: picoruby-time/src/mruby/time.c mrb_hour
  def hour
    __fpga_time_tm(__fpga_time_data(self), 8) # L:TM_HOUR
  end

  # C: picoruby-time/src/mruby/time.c mrb_min
  def min
    __fpga_time_tm(__fpga_time_data(self), 4) # L:TM_MIN
  end

  # C: picoruby-time/src/mruby/time.c mrb_sec
  def sec
    __fpga_time_tm(__fpga_time_data(self), 0) # L:TM_SEC
  end

  # C: picoruby-time/src/mruby/time.c mrb_usec
  def usec
    usec = __fpga_rem(__fpga_time_us(__fpga_time_data(self)), 1000000)
    usec += 1000000 if usec < 0 # floored, as to_i
    usec
  end

  # C: picoruby-time/src/mruby/time.c mrb_wday
  def wday
    __fpga_time_tm(__fpga_time_data(self), 24) # L:TM_WDAY
  end

  # C: picoruby-time/src/mruby/time.c mrb_yday
  def yday
    __fpga_time_tm(__fpga_time_data(self), 28) + 1 # L:TM_YDAY
  end

  # C: picoruby-time/src/mruby/time.c mrb_isdst
  def isdst
    __fpga_time_tm(__fpga_time_data(self), 32) > 0 # L:TM_ISDST
  end

  # C: picoruby-time/src/mruby/time.c mrb_isdst
  def dst?
    __fpga_time_tm(__fpga_time_data(self), 32) > 0 # L:TM_ISDST
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc
  def utc
    __fpga_time_to_utc(self)
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc
  def gmtime
    __fpga_time_to_utc(self)
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_getutc
  def getutc
    __fpga_time_getutc(self)
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_getutc
  def getgm
    __fpga_time_getutc(self)
  end

  # dup と clone の写しは data を持たずに来る (initialize が走らない) ので、自分の PICORB_TIME を持たせる
  # C: picoruby-time/src/mruby/time.c mrb_time_init_copy
  def initialize_copy(src)
    return self if __fpga_tag(src) == 7 && __fpga_addr(src) == __fpga_addr(self) # L:TAG_OBJ mrb_obj_equal
    unless __fpga_tag(src) == 7 && __fpga_addr(__fpga_obj_class(src)) == __fpga_addr(__fpga_obj_class(self)) # L:TAG_OBJ mrb_obj_is_instance_of
      __fpga_raise(TypeError, "initialize_copy should take same class object")
    end
    from = __fpga_data_get_ptr(src, 4) # L:DATA_TYPE_TIME
    __fpga_raise(ArgumentError, "uninitialized Time") if from == 0
    to = __fpga_ld32(__fpga_addr(self) + 12) # L:D_DATA DATA_PTR
    if to == 0
      to = __fpga_malloc(56) # L:TIME_SIZE mrb_malloc(mrb, sizeof(PICORB_TIME))
      __fpga_st32(__fpga_addr(self) + 12, to) # L:D_DATA mrb_data_init
      __fpga_st32(__fpga_addr(self) + 8, 4) # L:D_TYPE L:DATA_TYPE_TIME
    end
    __fpga_copy(to, from, 56) # L:TIME_SIZE *to = *from
    self
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_localtime
  def localtime(zone = nil)
    d = __fpga_time_data(self)
    z = __fpga_time_zone_arg(zone)
    __fpga_time_set_flags(d, __fpga_aref(z, 0), __fpga_aref(z, 1), __fpga_aref(z, 2))
    __fpga_time_refresh(d)
    self
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_getlocal
  def getlocal(zone = nil)
    d = __fpga_time_data(self)
    proto = __fpga_temp_alloc(56) # L:TIME_SIZE PICORB_TIME proto = *data (D84)
    __fpga_copy(proto, d, 56) # L:TIME_SIZE
    z = __fpga_time_zone_arg(zone)
    __fpga_time_set_flags(proto, __fpga_aref(z, 0), __fpga_aref(z, 1), __fpga_aref(z, 2))
    __fpga_time_new_us(self, __fpga_time_us(d), proto) # data->unixtime_us - unixtime_offset * USEC
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc_p
  def utc?
    __fpga_ld8(__fpga_time_data(self) + 52) > 0 # L:TIME_UTC
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc_p
  def gmt?
    __fpga_ld8(__fpga_time_data(self) + 52) > 0 # L:TIME_UTC
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc_offset
  def utc_offset
    __fpga_time_utc_offset(__fpga_time_data(self))
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc_offset
  def gmt_offset
    __fpga_time_utc_offset(__fpga_time_data(self))
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc_offset
  def gmtoff
    __fpga_time_utc_offset(__fpga_time_data(self))
  end

  # "UTC"、地方時の略称 (板の platform は知らないので nil)、決まった差は nil
  # C: picoruby-time/src/mruby/time.c mrb_time_zone
  def zone
    d = __fpga_time_data(self)
    return "UTC" if __fpga_ld8(d + 52) > 0 # L:TIME_UTC
    nil # data->fixed、picorb_local_zone (POSIX でない板は NULL)
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_eql
  def eql?(other)
    __fpga_time_compare(self, other) == 0
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_hash
  def hash
    us = __fpga_time_us(__fpga_time_data(self))
    __fpga_xor(us, us >= 0 ? __fpga_shr(us, 32) : -1 - __fpga_shr(-1 - us, 32)) # us >> 32 (算術 shift)
  end

  # C: picoruby-time/src/mruby/time.c mrb_compare
  def <=>(other)
    __fpga_time_compare(self, other)
  end

  # C: picoruby-time/src/mruby/time.c mrb_eq
  def ==(other)
    __fpga_time_compare(self, other) == 0
  end

  # C: picoruby-time/src/mruby/time.c mrb_lt
  def <(other)
    c = __fpga_time_compare(self, other)
    __fpga_raise(ArgumentError, "comparison of Time failed") if c == -2 # mrb_time_comparison_failed
    c == -1
  end

  # C: picoruby-time/src/mruby/time.c mrb_lte
  def <=(other)
    c = __fpga_time_compare(self, other)
    __fpga_raise(ArgumentError, "comparison of Time failed") if c == -2 # mrb_time_comparison_failed
    c < 1
  end

  # C: picoruby-time/src/mruby/time.c mrb_gt
  def >(other)
    c = __fpga_time_compare(self, other)
    __fpga_raise(ArgumentError, "comparison of Time failed") if c == -2 # mrb_time_comparison_failed
    c == 1
  end

  # C: picoruby-time/src/mruby/time.c mrb_gte
  def >=(other)
    c = __fpga_time_compare(self, other)
    __fpga_raise(ArgumentError, "comparison of Time failed") if c == -2 # mrb_time_comparison_failed
    c > -1
  end

  # Integer と Float は差を引いた同じ型の時刻、Time は秒の差の Float
  # C: picoruby-time/src/mruby/time.c mrb_sub
  def -(other)
    d = __fpga_time_data(self)
    base = __fpga_time_us(d) # self_unixtime_us - unixtime_offset * USEC
    return __fpga_time_new_us(self, base - __fpga_as_int(other) * 1000000, d) if __fpga_tag(other) == 3 # L:TAG_INT
    return __fpga_time_new_us(self, base - __fpga_time_float_usec(__fpga_int(other)), d) if __fpga_tag(other) == 5 # L:TAG_FLOAT
    if __fpga_tag(other) == 7 && __fpga_addr(__fpga_obj_class(other)) == __fpga_addr(__fpga_obj_class(self)) # L:TAG_OBJ mrb_obj_is_instance_of
      diff = __fpga_time_us(d) - __fpga_time_us(__fpga_time_data(other))
      return __fpga_float_value(__fpga_f64_div(__fpga_f64_from_int(diff), __fpga_int(1000000.0)))
    end
    __fpga_raise(ArgumentError, "wrong argument type")
  end

  # C: picoruby-time/src/mruby/time.c mrb_add
  def +(other)
    d = __fpga_time_data(self)
    base = __fpga_time_us(d)
    return __fpga_time_new_us(self, base + __fpga_as_int(other) * 1000000, d) if __fpga_tag(other) == 3 # L:TAG_INT
    return __fpga_time_new_us(self, base + __fpga_time_float_usec(__fpga_int(other)), d) if __fpga_tag(other) == 5 # L:TAG_FLOAT
    __fpga_raise(ArgumentError, "wrong argument type")
  end

  # C の関数の表 (time_now だけ) を持つ Time::TimeMethods の物
  # C: picoruby-time/src/mruby/time.c mrb_time_methods
  def self.time_methods
    m = __fpga_malloc(4) # mrb_malloc(mrb, sizeof(prb_time_methods))
    __fpga_st32(m, 1) # m->time_now = mrb_s_now (C の関数の番地の代わりの印)
    __fpga_obj(__fpga_data_object_alloc(__fpga_addr(Time::TimeMethods), m, 5)) # L:DATA_TYPE_TIME_METHODS Data_Wrap_Struct
  end
end

class Time::TimeMethods
  # C の関数の表は写せない: dup と clone は TypeError
  # C: picoruby-time/src/mruby/time.c picorb_define_nocopy
  def initialize_copy(other)
    __fpga_raisef(TypeError, "can't copy %C", [__fpga_obj_class(self)])
  end
end

class Object
  # C: picoruby-time/src/mruby/time.c mrb_time_free
  def __fpga_time_free(ptr)
    __fpga_free(ptr)
  end

  # DATA_PTR (型は見ない、C と同じ)
  # C: picoruby-time/src/mruby/time.c DATA_PTR
  def __fpga_time_data(t)
    __fpga_ld32(__fpga_addr(t) + 12) # L:D_DATA
  end

  # struct tm の int の欄
  # C: picoruby-time/src/mruby/time.c PICORB_TIME
  def __fpga_time_tm(d, off)
    __fpga_int32(__fpga_ld32(d + off))
  end

  # unixtime_us (int64_t、上の語と下の語)
  # C: picoruby-time/src/mruby/time.c PICORB_TIME
  def __fpga_time_us(d)
    __fpga_or(__fpga_shl(__fpga_ld32(d + 40), 32), __fpga_ld32(d + 44)) # L:TIME_US (上の語と下の語)
  end

  # C: picoruby-time/src/mruby/time.c PICORB_TIME
  def __fpga_time_set_us(d, us)
    __fpga_st32(d + 40, __fpga_u64_shr(us, 32)) # L:TIME_US
    __fpga_st32(d + 44, __fpga_and(us, 4294967295)) # TIME_US の下の語
  end

  # utc、fixed と timezone (fixed なら -offset_east、ほかは 0)
  # C: picoruby-time/src/mruby/time.c time_set_zone
  def __fpga_time_set_flags(d, utc, fixed, offset_east)
    __fpga_st8(d + 52, utc ? 1 : 0) # L:TIME_UTC
    __fpga_st8(d + 53, fixed ? 1 : 0) # L:TIME_FIXED
    __fpga_st32(d + 48, fixed ? __fpga_and(0 - offset_east, 4294967295) : 0) # L:TIME_TZ
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc_offset
  def __fpga_time_utc_offset(d)
    return 0 if __fpga_ld8(d + 52) > 0 # L:TIME_UTC
    0 - __fpga_int32(__fpga_ld32(d + 48)) # L:TIME_TZ
  end

  # 板の時計の今 (clock_gettime(CLOCK_REALTIME) の µs、D160)
  # C: picoruby-time/src/mruby/time.c mrb_s_now (D160)
  def __fpga_time_now(klass)
    __fpga_time_new_us(klass, __fpga_machine_uptime_us, 0)
  end

  # libc の time(NULL): 板の時計の秒 (D160)
  # C: none (D160)
  def __fpga_time
    __fpga_machine_uptime_us / 1000000
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_utc
  def __fpga_time_to_utc(t)
    d = __fpga_time_data(t)
    __fpga_time_set_flags(d, true, false, 0)
    __fpga_time_refresh(d)
    t
  end

  # C: picoruby-time/src/mruby/time.c mrb_time_getutc
  def __fpga_time_getutc(t)
    d = __fpga_time_data(t)
    proto = __fpga_temp_alloc(56) # L:TIME_SIZE PICORB_TIME proto = *data (D84)
    __fpga_copy(proto, d, 56) # L:TIME_SIZE
    __fpga_time_set_flags(proto, true, false, 0)
    __fpga_time_new_us(t, __fpga_time_us(d), proto)
  end

  # 同じクラスの物でなければ -2
  # C: picoruby-time/src/mruby/time.c mrb_time_compare
  def __fpga_time_compare(t, other)
    return -2 unless __fpga_tag(other) == 7 && __fpga_addr(__fpga_obj_class(other)) == __fpga_addr(__fpga_obj_class(t)) # L:TAG_OBJ mrb_obj_is_instance_of
    o = __fpga_time_us(__fpga_time_data(other))
    s = __fpga_time_us(__fpga_time_data(t))
    return -1 if s < o
    return 1 if o < s
    0
  end

  # "YYYY-MM-DD HH:MM:SS" (年は負なら %05d、10000 より前は %04d、ほかは %d)
  # C: picoruby-time/src/mruby/time.c mrb_to_s
  def __fpga_time_ymd_hms(d)
    year = __fpga_time_tm(d, 20) + 1900 # L:TM_YEAR
    str = __fpga_time_num(year, year < 0 ? 5 : (year < 10000 ? 4 : 0))
    __fpga_str_cat_str(str, "-")
    __fpga_str_cat_str(str, __fpga_time_num(__fpga_time_tm(d, 16) + 1, 2)) # L:TM_MON
    __fpga_str_cat_str(str, "-")
    __fpga_str_cat_str(str, __fpga_time_num(__fpga_time_tm(d, 12), 2)) # L:TM_MDAY
    __fpga_str_cat_str(str, " ")
    __fpga_str_cat_str(str, __fpga_time_num(__fpga_time_tm(d, 8), 2)) # L:TM_HOUR
    __fpga_str_cat_str(str, ":")
    __fpga_str_cat_str(str, __fpga_time_num(__fpga_time_tm(d, 4), 2)) # L:TM_MIN
    __fpga_str_cat_str(str, ":")
    __fpga_str_cat_str(str, __fpga_time_num(__fpga_time_tm(d, 0), 2)) # L:TM_SEC
    str
  end

  # " UTC" か " +HHMM" (timezone が正なら -)
  # C: picoruby-time/src/mruby/time.c mrb_to_s
  def __fpga_time_cat_zone(str, d)
    if __fpga_ld8(d + 52) > 0 # L:TIME_UTC
      __fpga_str_cat_str(str, " UTC")
    else
      tz = __fpga_int32(__fpga_ld32(d + 48)) # L:TIME_TZ
      a = (tz < 0 ? 0 - tz : tz) / 60 # labs(data->timezone) / 60
      __fpga_str_cat_str(str, 0 < tz ? " -" : " +")
      __fpga_str_cat_str(str, __fpga_time_num(a / 60, 2))
      __fpga_str_cat_str(str, __fpga_time_num(__fpga_rem(a, 60), 2))
    end
    str
  end

  # sprintf の "%0*d" (width 0 は "%d")。負の数の符号は幅に数える
  # C: none (D17)
  def __fpga_time_num(n, width)
    digits = (n < 0 ? 0 - n : n).to_s
    str = n < 0 ? "-" : ""
    k = __fpga_ld32(__fpga_addr(digits) + 8) + (n < 0 ? 1 : 0) # L:S_LEN
    while k < width
      __fpga_str_cat_str(str, "0")
      k += 1
    end
    __fpga_str_cat_str(str, digits)
  end

  # klass のクラス (物ならそのクラス) の Time を µs から。proto (0 は地方時) の utc、fixed、timezone を持つ
  # C: picoruby-time/src/mruby/time.c new_from_unixtime_us_like
  def __fpga_time_new_us(klass, us, proto)
    cls = __fpga_class_p(__fpga_addr(klass)) ? __fpga_addr(klass) : __fpga_addr(__fpga_obj_class(klass)) # mrb_class_p
    data = __fpga_malloc(56) # L:TIME_SIZE mrb_malloc(mrb, sizeof(PICORB_TIME))
    self_ = __fpga_obj(__fpga_data_object_alloc(cls, data, 4)) # L:DATA_TYPE_TIME Data_Wrap_Struct
    __fpga_time_set_us(data, us) # + unixtime_offset * USEC (0)
    __fpga_st8(data + 52, proto == 0 ? 0 : __fpga_ld8(proto + 52)) # L:TIME_UTC
    __fpga_st8(data + 53, proto == 0 ? 0 : __fpga_ld8(proto + 53)) # L:TIME_FIXED
    __fpga_st32(data + 48, proto == 0 ? 0 : __fpga_ld32(proto + 48)) # L:TIME_TZ
    __fpga_time_refresh(data)
    self_
  end

  # 欄から (zone は地方時、UTC、決まった差)。tm は unixtime から作り直すので wday と yday も正しい
  # C: picoruby-time/src/mruby/time.c new_from_tm
  def __fpga_time_new_from_tm(klass, tm, utc, fixed, offset_east)
    data = __fpga_malloc(56) # L:TIME_SIZE mrb_malloc(mrb, sizeof(PICORB_TIME))
    self_ = __fpga_obj(__fpga_data_object_alloc(__fpga_addr(klass), data, 4)) # L:DATA_TYPE_TIME Data_Wrap_Struct
    if utc || fixed
      unixtime = __fpga_time_timegm(tm) - (utc ? 0 : offset_east)
    else
      __fpga_st32(tm + 32, 4294967295) # L:TM_ISDST tm->tm_isdst = -1
      unixtime = __fpga_time_mktime(tm) + __fpga_env_get_timezone_offset() # !PICORB_PLATFORM_POSIX
    end
    __fpga_time_set_us(data, unixtime * 1000000)
    __fpga_time_set_flags(data, utc, fixed, offset_east)
    __fpga_time_refresh(data)
    self_
  end

  # data の unixtime から欄を (UTC、決まった差、地方時)
  # C: picoruby-time/src/mruby/time.c time_refresh
  def __fpga_time_refresh(d)
    us = __fpga_time_us(d)
    unixtime = __fpga_div_trunc(us, 1000000)
    unixtime -= 1 if us < 0 && (__fpga_rem(us, 1000000) == 0) == false
    utc = __fpga_ld8(d + 52) > 0 # L:TIME_UTC
    fixed = __fpga_ld8(d + 53) > 0 # L:TIME_FIXED
    offset_east = 0 - __fpga_int32(__fpga_ld32(d + 48)) # L:TIME_TZ
    if utc || fixed
      __fpga_time_gmtime_r(unixtime + (utc ? 0 : offset_east), d)
      tz = utc ? 0 : 0 - offset_east
    else
      tz = __fpga_env_get_timezone_offset() # ENV_get_timezone_offset (POSIX でない板)
      __fpga_time_gmtime_r(unixtime - tz, d)
    end
    __fpga_st32(d + 48, __fpga_and(tz, 4294967295)) # L:TIME_TZ
  end

  # tm の欄を UTC として 1970 からの秒 (Howard Hinnant の days from civil。C の / は 0 に向けて切る)
  # C: picoruby-time/src/time.c picorb_timegm
  def __fpga_time_timegm(tm)
    y = __fpga_time_tm(tm, 20) + 1900 # L:TM_YEAR
    m = __fpga_time_tm(tm, 16) + 1 # L:TM_MON
    d = __fpga_time_tm(tm, 12) # L:TM_MDAY
    y -= 1 if m <= 2
    era = __fpga_div_trunc(y >= 0 ? y : y - 399, 400)
    yoe = y - era * 400
    doy = __fpga_div_trunc(153 * (m + (m > 2 ? -3 : 9)) + 2, 5) + d - 1
    doe = yoe * 365 + __fpga_div_trunc(yoe, 4) - __fpga_div_trunc(yoe, 100) + doy
    days = era * 146097 + doe - 719468
    days * 86400 + __fpga_time_tm(tm, 8) * 3600 + __fpga_time_tm(tm, 4) * 60 + __fpga_time_tm(tm, 0) # L:TM_HOUR L:TM_MIN L:TM_SEC
  end

  # libc の mktime: 板の libc は TZ を持たない (picoruby-env の rp2040 の port は libc の setenv を呼ばない) ので UTC。
  # 欄の桁あふれ (60 秒、31 日の 2 月) は timegm の足し算がそのまま次へ送る
  # C: none (D17)
  def __fpga_time_mktime(tm)
    __fpga_time_timegm(tm)
  end

  # libc の gmtime_r: 1970 からの秒 (time_t、64bit) を tm の欄に。days from civil の逆 (civil from days)
  # C: none (D17)
  def __fpga_time_gmtime_r(t, tm)
    days = t / 86400 # floor (Ruby の /)
    secs = t - days * 86400
    __fpga_st32(tm + 8, secs / 3600) # L:TM_HOUR
    __fpga_st32(tm + 4, (secs - (secs / 3600) * 3600) / 60) # L:TM_MIN
    __fpga_st32(tm + 0, secs - (secs / 60) * 60) # L:TM_SEC
    w = days + 4 # 1970-01-01 は木曜
    __fpga_st32(tm + 24, w - (w / 7) * 7) # L:TM_WDAY
    z = days + 719468
    era = z / 146097
    doe = z - era * 146097
    yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    mp = (5 * doy + 2) / 153
    d = doy - (153 * mp + 2) / 5 + 1
    m = mp < 10 ? mp + 3 : mp - 9
    y += 1 if m <= 2
    __fpga_st32(tm + 12, d) # L:TM_MDAY
    __fpga_st32(tm + 16, m - 1) # L:TM_MON
    __fpga_st32(tm + 20, __fpga_and(y - 1900, 4294967295)) # L:TM_YEAR
    leap = (y - (y / 4) * 4 == 0 && (y - (y / 100) * 100 == 0) == false) || y - (y / 400) * 400 == 0
    cum = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
    yday = __fpga_aref(cum, m - 1) + d - 1
    yday += 1 if leap && m > 2
    __fpga_st32(tm + 28, yday) # L:TM_YDAY
    __fpga_st32(tm + 32, 0) # L:TM_ISDST
  end

  # Time.new の zone の引数の文字列: "+09:00"、"-0500"、"UTC"、"Z"。[offset_east, utc] か、読めなければ nil
  # C: picoruby-time/src/time.c picorb_parse_offset
  def __fpga_time_parse_offset(s, len)
    if (len == 3 && __fpga_ld8(s) == 85 && __fpga_ld8(s + 1) == 84 && __fpga_ld8(s + 2) == 67) || (len == 1 && __fpga_ld8(s) == 90) # "UTC" 'Z'
      return [0, true]
    end
    return nil if len < 3 || (__fpga_ld8(s) == 43 || __fpga_ld8(s) == 45) == false # '+' '-'
    sign = __fpga_ld8(s) == 45 ? -1 : 1
    m = 0
    sec = 0
    i = 1
    return nil if i + 2 > len
    h = (__fpga_ld8(s + i) - 48) * 10 + (__fpga_ld8(s + i + 1) - 48)
    i += 2
    i += 1 if i < len && __fpga_ld8(s + i) == 58 # ':'
    if i + 2 <= len
      m = (__fpga_ld8(s + i) - 48) * 10 + (__fpga_ld8(s + i + 1) - 48)
      i += 2
      i += 1 if i < len && __fpga_ld8(s + i) == 58 # ':'
      if i + 2 <= len
        sec = (__fpga_ld8(s + i) - 48) * 10 + (__fpga_ld8(s + i + 1) - 48)
        i += 2
      end
    end
    return nil if (i == len) == false || h > 23 || m > 59 || sec > 59
    [sign * (h * 3600 + m * 60 + sec), false]
  end

  # 2 桁の数か nil。位置は pos[0] を進める
  # C: picoruby-time/src/time.c picorb_two_digits
  def __fpga_time_two_digits(s, len, pos)
    i = __fpga_aref(pos, 0)
    return nil if i + 2 > len || __fpga_isdigit(__fpga_ld8(s + i)) == false || __fpga_isdigit(__fpga_ld8(s + i + 1)) == false
    __fpga_ary_set(pos, 0, i + 2)
    (__fpga_ld8(s + i) - 48) * 10 + (__fpga_ld8(s + i + 1) - 48)
  end

  # Time.new の文字列: tm の欄 (wday と yday は無し) と [usec, has_zone, utc, offset_east] か、ArgumentError の文 (String)
  # C: picoruby-time/src/time.c picorb_parse_time_string
  def __fpga_time_parse_string(s, len, tm, out)
    __fpga_fill(tm, 0, 36) # memset(tm, 0, sizeof(*tm))
    __fpga_st32(tm + 12, 1) # L:TM_MDAY
    pos = [0]
    i = 0
    year = 0
    neg = false
    if i < len && (__fpga_ld8(s + i) == 45 || __fpga_ld8(s + i) == 43) # '-' '+'
      neg = __fpga_ld8(s + i) == 45
      i += 1
    end
    start = i
    while i < len && __fpga_isdigit(__fpga_ld8(s + i))
      year = __fpga_int32(year * 10 + (__fpga_ld8(s + i) - 48)) # long
      i += 1
    end
    return "can't parse" if i == start
    year = 0 - year if neg
    __fpga_st32(tm + 20, __fpga_and(year - 1900, 4294967295)) # L:TM_YEAR
    return nil if i == len # a year alone
    return "can't parse" unless __fpga_ld8(s + i) == 45 # '-'
    __fpga_ary_set(pos, 0, i + 1)
    n = __fpga_time_two_digits(s, len, pos)
    return "two digits mon is expected after '-'" if __fpga_tag(n) == 0 # L:TAG_NIL
    return "mon out of range" if n < 1 || 12 < n
    __fpga_st32(tm + 16, n - 1) # L:TM_MON
    i = __fpga_aref(pos, 0)
    return "can't parse" if i == len || (__fpga_ld8(s + i) == 45) == false # '-'
    __fpga_ary_set(pos, 0, i + 1)
    n = __fpga_time_two_digits(s, len, pos)
    return "two digits mday is expected after '-'" if __fpga_tag(n) == 0 # L:TAG_NIL
    return "mday out of range" if n < 1 || 31 < n
    __fpga_st32(tm + 12, n) # L:TM_MDAY
    i = __fpga_aref(pos, 0)
    return "no time information" if i == len
    return "can't parse" unless __fpga_ld8(s + i) == 32 || __fpga_ld8(s + i) == 84 # ' ' 'T'
    __fpga_ary_set(pos, 0, i + 1)
    n = __fpga_time_two_digits(s, len, pos)
    return "two digits hour is expected" if __fpga_tag(n) == 0 # L:TAG_NIL
    return "hour out of range" if 23 < n
    __fpga_st32(tm + 8, n) # L:TM_HOUR
    i = __fpga_aref(pos, 0)
    return "missing min part" if i == len || (__fpga_ld8(s + i) == 58) == false # ':'
    __fpga_ary_set(pos, 0, i + 1)
    n = __fpga_time_two_digits(s, len, pos)
    return "two digits min is expected after ':'" if __fpga_tag(n) == 0 # L:TAG_NIL
    return "min out of range" if 59 < n
    __fpga_st32(tm + 4, n) # L:TM_MIN
    i = __fpga_aref(pos, 0)
    return "missing sec part" if i == len || (__fpga_ld8(s + i) == 58) == false # ':'
    __fpga_ary_set(pos, 0, i + 1)
    n = __fpga_time_two_digits(s, len, pos)
    return "two digits sec is expected after ':'" if __fpga_tag(n) == 0 # L:TAG_NIL
    return "sec out of range" if 60 < n
    __fpga_st32(tm + 0, n) # L:TM_SEC
    i = __fpga_aref(pos, 0)
    if i < len && __fpga_ld8(s + i) == 46 # '.'
      i += 1
      start = i
      frac = 0
      digits = 0
      while i < len && __fpga_isdigit(__fpga_ld8(s + i))
        if digits < 6
          frac = frac * 10 + (__fpga_ld8(s + i) - 48)
          digits += 1
        end
        i += 1
      end
      return "can't parse" if i == start
      while digits < 6
        frac *= 10
        digits += 1
      end
      __fpga_ary_set(out, 0, frac)
    end
    return nil if i == len
    i += 1 if __fpga_ld8(s + i) == 32 # ' '
    return "can't parse" if i == len
    z = __fpga_time_parse_offset(s + i, len - i)
    return "\"+HH:MM\", \"-HH:MM\", \"UTC\" or \"A\"..\"I\",\"K\"..\"Z\" expected for utc_offset" if __fpga_tag(z) == 0 # L:TAG_NIL
    __fpga_ary_set(out, 1, true)
    __fpga_ary_set(out, 2, __fpga_aref(z, 1))
    __fpga_ary_set(out, 3, __fpga_aref(z, 0))
    nil
  end

  # µs の Float の秒を一番近い µs に (Time.at と同じく丸める)
  # C: picoruby-time/src/time.c picorb_float_usec
  def __fpga_time_float_usec(sec)
    __fpga_f64_to_int(__fpga_f64_add(__fpga_f64_mul(sec, __fpga_int(1000000.0)), __fpga_f64_cmp(sec, 0) < 0 ? __fpga_int(-0.5) : __fpga_int(0.5)))
  end

  # Integer か、数字 (と _) だけの文字列を atoi で。ほかは ArgumentError
  # C: picoruby-time/src/mruby/time.c mrb_Integer
  def __fpga_time_integer(value)
    return value if __fpga_tag(value) == 3 # L:TAG_INT
    if __fpga_tag(value) == 7 && __fpga_tt(__fpga_addr(value)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
      len = __fpga_ld32(__fpga_addr(value) + 8) # L:S_LEN
      data = __fpga_ld32(__fpga_addr(value) + 16) # L:S_PTR
      c0 = __fpga_ld8(data)
      sign = c0 == 45 ? -1 : (c0 == 43 ? 1 : 0) # '-' '+'
      ok = (c0 == 95 || __fpga_ld8(data + len - 1) == 95) == false # '_'
      n = 0
      j = 0
      i = sign == 0 ? 0 : 1
      while ok && i < len
        c = __fpga_ld8(data + i)
        if c == 95 # '_'
          i += 1
          next
        end
        if 47 < c && c < 58
          n = n * 10 + (c - 48) if n < 2147483647 # atoi (strtol は LONG_MAX で止まる)
          j += 1
        else
          ok = false
        end
        i += 1
      end
      if ok && j > 0
        n = 2147483647 if n > 2147483647
        return sign < 0 ? 0 - n : n
      end
    end
    __fpga_raise(ArgumentError, "invalid value for Integer()")
  end

  # Time.new の zone の引数: nil、String (と Symbol)、Integer の差。[utc, fixed, offset_east]
  # C: picoruby-time/src/mruby/time.c zone_arg
  def __fpga_time_zone_arg(zone)
    return [false, false, 0] if __fpga_tag(zone) == 0 # L:TAG_NIL
    return [false, true, __fpga_int32(zone)] if __fpga_tag(zone) == 3 # L:TAG_INT (long)mrb_integer(zone)
    zone = __fpga_sym_str(__fpga_addr(zone)) if __fpga_tag(zone) == 4 # L:TAG_SYM mrb_sym_str
    if __fpga_tag(zone) == 7 && __fpga_tt(__fpga_addr(zone)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
      z = __fpga_time_parse_offset(__fpga_ld32(__fpga_addr(zone) + 16), __fpga_ld32(__fpga_addr(zone) + 8)) # L:S_PTR L:S_LEN
      return (__fpga_aref(z, 1) ? [true, false, __fpga_aref(z, 0)] : [false, true, __fpga_aref(z, 0)]) unless __fpga_tag(z) == 0 # L:TAG_NIL
    end
    __fpga_raisef(ArgumentError, "\"+HH:MM\", \"-HH:MM\", \"UTC\" or \"A\"..\"I\",\"K\"..\"Z\" expected for utc_offset: %v", [zone])
  end

  # Time.new(in: zone): 作った後で zone を
  # C: picoruby-time/src/mruby/time.c time_set_zone
  def __fpga_time_set_zone(time, zone)
    z = __fpga_time_zone_arg(zone)
    d = __fpga_time_data(time)
    __fpga_time_set_flags(d, __fpga_aref(z, 0), __fpga_aref(z, 1), __fpga_aref(z, 2))
    __fpga_time_refresh(d)
  end

  # Time.local と Time.utc の 7 つ目の µs: Integer か小数のある数。切り捨て
  # C: picoruby-time/src/mruby/time.c usec_arg
  def __fpga_time_usec_arg(v)
    if __fpga_tag(v) == 3 # L:TAG_INT
      d = __fpga_f64_from_int(v)
    elsif __fpga_tag(v) == 5 # L:TAG_FLOAT
      d = __fpga_int(v)
    elsif (__fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 18) == false && __fpga_search(__fpga_addr(__fpga_class_of(v)), __fpga_addr(:to_f)) > 0 # L:TAG_OBJ L:TT_STRING mrb_respond_to
      d = __fpga_as_float(v.to_f) # mrb_as_float(mrb_funcall_id(to_f))
    else
      d = __fpga_f64_from_int(__fpga_time_integer(v))
    end
    unless __fpga_f64_cmp(0, d) < 1 && __fpga_f64_cmp(d, __fpga_int(1000000.0)) == -1 # 0 <= d && d < USEC
      __fpga_raise(ArgumentError, "subsecx out of range")
    end
    __fpga_f64_to_int(d)
  end

  # 3 文字の月の名前 ("Nov"、"nov") か、Integer() で
  # C: picoruby-time/src/mruby/time.c month_arg
  def __fpga_time_month_arg(v)
    if __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 18 && __fpga_ld32(__fpga_addr(v) + 8) == 3 # L:TAG_OBJ L:TT_STRING L:S_LEN
      names = "janfebmaraprmayjunjulaugsepoctnovdec"
      np = __fpga_ld32(__fpga_addr(names) + 16) # L:S_PTR
      s = __fpga_ld32(__fpga_addr(v) + 16) # L:S_PTR
      i = 0
      while i < 12
        n = np + i * 3
        if __fpga_tolower(__fpga_ld8(s)) == __fpga_ld8(n) && __fpga_tolower(__fpga_ld8(s + 1)) == __fpga_ld8(n + 1) && __fpga_tolower(__fpga_ld8(s + 2)) == __fpga_ld8(n + 2)
          return i + 1
        end
        i += 1
      end
    end
    __fpga_int32(__fpga_time_integer(v))
  end

  # Time.local、Time.utc、Time.new の欄。Time.new の 7 つ目は zone、Time.local と Time.utc の 7 つ目は µs
  # C: picoruby-time/src/mruby/time.c time_from_fields
  def __fpga_time_from_fields(klass, argv, utc, with_zone)
    argc = __fpga_alen(argv)
    if with_zone == false && argc == 10 # sec, min, hour, mday, mon, year, wday, yday, isdst, zone
      reordered = []
      i = 0
      while i < 6
        reordered.__fpga_push1(__fpga_aref(argv, 5 - i))
        i += 1
      end
      argv = reordered
      argc = 6
    end
    nfields = argc == 7 ? 6 : argc
    __fpga_raisef(ArgumentError, "wrong number of arguments (given %d, expected 1..7)", [argc]) if argc < 1 || 7 < argc
    fixed = false
    offset_east = 0
    usec_extra = 0
    if argc == 7
      if with_zone
        z = __fpga_time_zone_arg(__fpga_aref(argv, 6))
        utc = __fpga_aref(z, 0)
        fixed = __fpga_aref(z, 1)
        offset_east = __fpga_aref(z, 2)
      else
        usec_extra = __fpga_time_usec_arg(__fpga_aref(argv, 6))
      end
    end
    argc = nfields
    tm = __fpga_temp_alloc(36) # struct tm tm = {0} (D84)
    __fpga_fill(tm, 0, 36)
    __fpga_st32(tm + 20, __fpga_and(__fpga_int32(__fpga_time_integer(__fpga_aref(argv, 0))) - 1900, 4294967295)) # L:TM_YEAR
    if 1 < argc
      mon = __fpga_time_month_arg(__fpga_aref(argv, 1))
      __fpga_raise(ArgumentError, "mon out of range") if mon < 1 || 12 < mon
      __fpga_st32(tm + 16, mon - 1) # L:TM_MON
    end
    mday = 1
    mday = __fpga_int32(__fpga_time_integer(__fpga_aref(argv, 2))) if 2 < argc
    __fpga_raise(ArgumentError, "mday out of range") if mday < 1 || 31 < mday
    __fpga_st32(tm + 12, mday) # L:TM_MDAY
    if 3 < argc
      hour = __fpga_int32(__fpga_time_integer(__fpga_aref(argv, 3)))
      __fpga_raise(ArgumentError, "hour out of range") if hour < 0 || 23 < hour
      __fpga_st32(tm + 8, hour) # L:TM_HOUR
    end
    if 4 < argc
      min = __fpga_int32(__fpga_time_integer(__fpga_aref(argv, 4)))
      __fpga_raise(ArgumentError, "min out of range") if min < 0 || 59 < min
      __fpga_st32(tm + 4, min) # L:TM_MIN
    end
    usec = 0
    if 5 < argc
      v = __fpga_aref(argv, 5)
      if __fpga_tag(v) == 5 # L:TAG_FLOAT
        sec = __fpga_int(v)
        __fpga_raise(FloatDomainError, "NaN") if __fpga_f64_nan_p(sec)
      elsif __fpga_tag(v) == 3 || (__fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 18) || __fpga_search(__fpga_addr(__fpga_class_of(v)), __fpga_addr(:to_f)) == 0 # L:TAG_INT L:TAG_OBJ L:TT_STRING mrb_respond_to
        sec = __fpga_f64_from_int(__fpga_time_integer(v))
      else
        sec = __fpga_as_float(v.to_f) # a Rational or another numeric with a fraction
      end
      if __fpga_f64_cmp(sec, 0) == -1 || __fpga_f64_cmp(__fpga_int(60.0), sec) == -1 # sec < 0 || 60 < sec
        __fpga_raise(ArgumentError, "sec out of range")
      end
      isec = __fpga_f64_to_int(sec) # (int)sec
      usec = __fpga_f64_to_int(__fpga_f64_mul(__fpga_f64_sub(sec, __fpga_f64_from_int(isec)), __fpga_int(1000000.0))) # truncated, as CRuby does
      __fpga_st32(tm + 0, isec) # L:TM_SEC
    end
    time = __fpga_time_new_from_tm(klass, tm, utc, fixed, offset_east)
    d = __fpga_time_data(time)
    __fpga_time_set_us(d, __fpga_time_us(d) + usec + usec_extra)
    time
  end

  # Time.new("2026-11-05 12:00:00[.frac][ zone]")、Time.new("2026")。文字列の zone が in: に勝つ
  # C: picoruby-time/src/mruby/time.c time_from_string
  def __fpga_time_from_string(klass, str, in_zone)
    tm = __fpga_temp_alloc(36) # struct tm (D84)
    out = [0, false, false, 0] # usec, has_zone, utc, offset_east
    err = __fpga_time_parse_string(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8), tm, out) # L:S_PTR L:S_LEN
    unless __fpga_tag(err) == 0 # L:TAG_NIL
      __fpga_raisef(ArgumentError, "can't parse: %v", [str]) if __fpga_str_equal(err, "can't parse") # strcmp
      __fpga_raise(ArgumentError, err)
    end
    has_zone = __fpga_aref(out, 1)
    utc = __fpga_aref(out, 2)
    offset_east = __fpga_aref(out, 3)
    fixed = has_zone && utc == false
    if has_zone == false && (__fpga_tag(in_zone) == 0) == false # L:TAG_NIL
      z = __fpga_time_zone_arg(in_zone)
      utc = __fpga_aref(z, 0)
      fixed = __fpga_aref(z, 1)
      offset_east = __fpga_aref(z, 2)
    end
    time = __fpga_time_new_from_tm(klass, tm, utc, fixed, offset_east)
    d = __fpga_time_data(time)
    __fpga_time_set_us(d, __fpga_time_us(d) + __fpga_aref(out, 0))
    time
  end
end
