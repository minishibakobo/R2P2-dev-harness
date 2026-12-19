# firmware: mruby-random の C (mrbgems/mruby-random/src/random.c、PCG-XSH-RR) と mruby-random-urandom の C (src/urandom.c)、
# picoruby-random の板の HAL (src/mruby/random.c の mrb_hal_urandom) と FPGA の port (ports/rp2040/random.c の形を板のモデルの乱数の
# mmio で、D161)。板は 32bit (MRB_32BIT、D02) なので PCG の乗数は 32bit の 0xf13283ad、状態は lo と hi の 2 語。
# Random のインスタンスは ISTRUCT で、状態は枠の中 (layout.rb の ISTRUCT_DATA: state_lo、state_hi、seed_value)。
# Random は起動の像が作る (Image::CORE)。mrblib (picoruby-random/mrblib/formatter.rb) はそのまま像に入る
class Random
  # C: mrbgems/mruby-random/src/random.c random_m_init
  def initialize(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    t = __fpga_addr(self) + 8 # L:ISTRUCT_DATA random_ptr
    if __fpga_alen(args) == 0
      __fpga_rand_init(t)
    else
      __fpga_rand_seed(t, __fpga_and(__fpga_as_int(__fpga_aref(args, 0)), 4294967295)) # mrb_get_args の i、(uint32_t)seed
    end
    self
  end

  # C: mrbgems/mruby-random/src/random.c random_m_rand
  def rand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_rand_impl(__fpga_addr(self) + 8, args, false) # L:ISTRUCT_DATA
  end

  # C: mrbgems/mruby-random/src/random.c random_m_srand
  def srand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_srand(__fpga_addr(self) + 8, args) # L:ISTRUCT_DATA
  end

  # C: mrbgems/mruby-random/src/random.c random_m_bytes
  def bytes(i)
    __fpga_random_bytes(__fpga_addr(self) + 8, i) # L:ISTRUCT_DATA
  end

  # C: mrbgems/mruby-random/src/random.c random_f_rand
  def self.rand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_rand_impl(__fpga_random_default_state, args, false)
  end

  # C: mrbgems/mruby-random/src/random.c random_f_srand
  def self.srand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_srand(__fpga_random_default_state, args)
  end

  # C: mrbgems/mruby-random/src/random.c random_f_bytes
  def self.bytes(i)
    __fpga_random_bytes(__fpga_random_default_state, i)
  end

  # 板の乱数の源 (mrb_hal_urandom) の size バイトの BINARY の文字列
  # C: mrbgems/mruby-random-urandom/src/urandom.c random_s_urandom
  def self.urandom(n)
    len = __fpga_as_int(n)
    __fpga_raise(ArgumentError, "negative string size") if len < 0
    str = __fpga_str_new(0, 0) # mrb_str_new(mrb, NULL, len)
    __fpga_str_resize(str, len)
    __fpga_str_encoding_set(str, true) # RSTR_ENCODING_SET(MRB_STR_ENCODING_BINARY)
    __fpga_raise(RuntimeError, "failed to get urandom") if len > 0 && (__fpga_hal_urandom(__fpga_ld32(__fpga_addr(str) + 16), len) == 0) == false # L:S_PTR
    str
  end
end

module Kernel
  # Kernel#rand は負の上限の絶対値を使う
  # C: mrbgems/mruby-random/src/random.c random_k_rand
  def rand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_rand_impl(__fpga_random_default_state, args, true)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-random/src/random.c random_k_rand
  def self.rand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_rand_impl(__fpga_random_default_state, args, true)
  end

  # C: mrbgems/mruby-random/src/random.c random_f_srand
  def srand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_srand(__fpga_random_default_state, args)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-random/src/random.c random_f_srand
  def self.srand(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_random_srand(__fpga_random_default_state, args)
  end
end

class Array
  # C: mrbgems/mruby-random/src/random.c mrb_ary_shuffle_bang
  def shuffle!(*args, random: __fpga_undef)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_ary_shuffle_bang(self, args, random)
  end

  # C: mrbgems/mruby-random/src/random.c mrb_ary_shuffle
  def shuffle(*args, random: __fpga_undef)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    new_ary = __fpga_ary_subseq(self, 0, __fpga_alen(self)) # mrb_ary_dup
    __fpga_ary_shuffle_bang(new_ary, args, random)
  end

  # C: mrbgems/mruby-random/src/random.c mrb_ary_sample
  def sample(*args, random: __fpga_undef)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    __fpga_check_argc(args, 0, 1) # mrb_get_args の |i?:
    given = __fpga_alen(args) > 0
    n = given ? __fpga_as_int(__fpga_aref(args, 0)) : 0
    t = __fpga_random_check_arg(random)
    len = __fpga_alen(self)
    unless given # pick one element
      return nil if len == 0
      return __fpga_aref(self, 0) if len == 1
      return __fpga_aref(self, __fpga_rand_i(t, len))
    end
    __fpga_raise(ArgumentError, "negative sample number") if n < 0
    n = len if n > len
    idx = __fpga_temp_alloc(n > 0 ? n * 4 : 4) # mrb_alloca (D84)
    i = 0
    while i < n
      v = 0
      while true
        v = __fpga_rand_i(t, len)
        j = 0
        dup = false
        while j < i
          if __fpga_ld32(idx + j * 4) == v
            dup = true # goto retry
            break
          end
          j += 1
        end
        break unless dup
      end
      __fpga_st32(idx + i * 4, v)
      i += 1
    end
    result = __fpga_obj(__fpga_ary_new_capa(n))
    i = 0
    while i < n
      result.__fpga_push1(__fpga_aref(self, __fpga_ld32(idx + i * 4)))
      i += 1
    end
    result
  end
end

class Object
  # 状態は {state_lo, state_hi, seed_value} の 3 語 (MRB_32BIT の rand_state)
  # C: mrbgems/mruby-random/src/random.c GET_STATE
  def __fpga_rand_get_state(t)
    __fpga_or(__fpga_shl(__fpga_ld32(t + 4), 32), __fpga_ld32(t))
  end

  # C: mrbgems/mruby-random/src/random.c SET_STATE
  def __fpga_rand_set_state(t, v)
    __fpga_st32(t, __fpga_and(v, 4294967295))
    __fpga_st32(t + 4, __fpga_u64_shr(v, 32))
  end

  # C: mrbgems/mruby-random/src/random.c rand_init
  def __fpga_rand_init(t)
    __fpga_rand_set_state(t, -8846114313915602277) # 0x853c49e6748fea9b
    __fpga_st32(t + 8, 521288629)
  end

  # PCG の初め: state=0、1 歩、seed を足し、10 歩。前の seed を返す
  # C: mrbgems/mruby-random/src/random.c rand_seed
  def __fpga_rand_seed(t, seed)
    old_seed = __fpga_ld32(t + 8)
    __fpga_rand_set_state(t, 0)
    __fpga_rand_uint32(t)
    __fpga_rand_set_state(t, __fpga_u64_add(__fpga_rand_get_state(t), seed))
    i = 0
    while i < 10
      __fpga_rand_uint32(t)
      i += 1
    end
    __fpga_st32(t + 8, seed)
    old_seed
  end

  # PCG-XSH-RR: LCG の 1 歩 (乗数は MRB_32BIT の 0xf13283ad) と、xorshift して回す
  # C: mrbgems/mruby-random/src/random.c rand_uint32
  def __fpga_rand_uint32(t)
    oldstate = __fpga_rand_get_state(t)
    __fpga_rand_set_state(t, __fpga_u64_add(__fpga_mul64(oldstate, 4046619565, false), 1442695040888963407)) # PCG_MULTIPLIER PCG_INCREMENT
    xorshifted = __fpga_and(__fpga_u64_shr(__fpga_xor(__fpga_u64_shr(oldstate, 18), oldstate), 27), 4294967295)
    rot = __fpga_u64_shr(oldstate, 59)
    __fpga_and(__fpga_or(__fpga_shr(xorshifted, rot), __fpga_shl(xorshifted, __fpga_and(32 - rot, 31))), 4294967295)
  end

  # [0, 1) の double (x * (1.0/4294967296.0)) のビット
  # C: mrbgems/mruby-random/src/random.c rand_real
  def __fpga_rand_real(t)
    __fpga_f64_mul(__fpga_f64_from_int(__fpga_rand_uint32(t)), __fpga_int(2.3283064365386963e-10))
  end

  # C: mrbgems/mruby-random/src/random.c random_rand
  def __fpga_random_rand(t, max)
    return __fpga_float_value(__fpga_rand_real(t)) if max == 0
    lim = max < 0 ? __fpga_u64_sub(0, max) : max # 0 - (uint64_t)max (MRB_INT_MIN は 2^63 のまま、符号無しで読む)
    if __fpga_u64_lt(4294967295, lim) # lim > UINT32_MAX
      return __fpga_rand_u(t, lim)
    end
    __fpga_rem(__fpga_rand_uint32(t), lim)
  end

  # [0, max) の偏りの無い数
  # C: mrbgems/mruby-random/src/random.c rand_i
  def __fpga_rand_i(t, max)
    return 0 if max <= 0
    if max > 4294967295 # MRB_INT64: 32bit を超える幅
      threshold = __fpga_u64_rem(0 - max, max)
      r = 0
      while true
        r = __fpga_or(__fpga_shl(__fpga_rand_uint32(t), 32), __fpga_rand_uint32(t))
        break unless __fpga_u64_lt(r, threshold)
      end
      return __fpga_u64_rem(r, max)
    end
    threshold = __fpga_rem(__fpga_and(0 - max, 4294967295), max) # (uint32_t)(-max) % (uint32_t)max
    r = 0
    while true
      r = __fpga_rand_uint32(t)
      break unless r < threshold
    end
    __fpga_rem(r, max)
  end

  # C: mrbgems/mruby-random/src/random.c rand_uint
  def __fpga_rand_uint(t)
    __fpga_or(__fpga_shl(__fpga_rand_uint32(t), 32), __fpga_rand_uint32(t))
  end

  # [0, span) (span が 0 なら 64bit の全部)
  # C: mrbgems/mruby-random/src/random.c rand_u
  def __fpga_rand_u(t, span)
    return __fpga_rand_uint(t) if span == 0
    threshold = __fpga_u64_rem(0 - span, span)
    r = 0
    while true
      r = __fpga_rand_uint(t)
      break unless __fpga_u64_lt(r, threshold)
    end
    __fpga_u64_rem(r, span)
  end

  # 逆向きと空の範囲は nil
  # C: mrbgems/mruby-random/src/random.c rand_range_int
  def __fpga_rand_range_int(t, b, e, excl)
    return nil if b > e || (excl && b == e)
    span = __fpga_u64_add(__fpga_u64_sub(e, b), excl ? 0 : 1)
    __fpga_u64_add(b, __fpga_rand_u(t, span))
  end

  # C: mrbgems/mruby-random/src/random.c rand_range_float
  def __fpga_rand_range_float(t, b, e, excl)
    span = __fpga_f64_sub(e, b)
    return nil if __fpga_f64_cmp(span, 0) <= 0 # span <= 0.0 (NaN は 2)
    __fpga_float_value(__fpga_f64_add(__fpga_f64_mul(__fpga_rand_real(t), span), b))
  end

  # C: mrbgems/mruby-random/src/random.c random_range
  def __fpga_random_range(t, rv)
    b = __fpga_range_beg(rv)
    e = __fpga_range_end(rv)
    return __fpga_rand_range_int(t, b, e, __fpga_range_excl(rv)) if __fpga_tag(b) == 3 && __fpga_tag(e) == 3 # L:TAG_INT L:TAG_INT
    __fpga_rand_range_float(t, __fpga_random_cast_to_float(b), __fpga_random_cast_to_float(e), __fpga_range_excl(rv))
  end

  # C: mrbgems/mruby-random/src/random.c random_range
  def __fpga_random_cast_to_float(v)
    return __fpga_int(v) if __fpga_tag(v) == 5 # L:TAG_FLOAT
    return __fpga_f64_from_int(v) if __fpga_tag(v) == 3 # L:TAG_INT
    __fpga_raisef(TypeError, "no implicit conversion of %Y into Integer", [v]) # range_error
  end

  # Random.rand と Random#rand は負の上限で ArgumentError、Kernel#rand (kernel) は絶対値
  # C: mrbgems/mruby-random/src/random.c random_rand_impl
  def __fpga_random_rand_impl(t, args, kernel)
    return __fpga_random_rand(t, 0) if __fpga_alen(args) == 0
    arg = __fpga_aref(args, 0)
    orig = arg
    if __fpga_tag(arg) == 5 # L:TAG_FLOAT
      __fpga_raisef(ArgumentError, "invalid argument - %v", [orig]) if kernel == false && __fpga_f64_cmp(__fpga_int(arg), 0) < 0
      arg = __fpga_as_int(arg) # mrb_ensure_integer_type
    end
    if __fpga_tag(arg) == 3 # L:TAG_INT
      __fpga_raisef(ArgumentError, "invalid argument - %v", [orig]) if arg < 0 && kernel == false
      return __fpga_random_rand(t, arg)
    end
    return __fpga_random_range(t, arg) if __fpga_tag(arg) == 7 && __fpga_tt(__fpga_addr(arg)) == 19 # L:TAG_OBJ L:TT_RANGE mrb_range_p
    __fpga_raisef(TypeError, "no implicit conversion of %Y into Integer", [arg]) # range_error
  end

  # Random の iv (mruby_Random) の既定の物
  # C: mrbgems/mruby-random/src/random.c random_default
  def __fpga_random_default
    c = __fpga_const_get(Object, __fpga_addr(:Random)) # mrb_class_get_id
    d = __fpga_iv_get(c, __fpga_addr(:mruby_Random))
    __fpga_raise(RuntimeError, "[BUG] default Random replaced") unless __fpga_kind_of(d, c)
    d
  end

  # C: mrbgems/mruby-random/src/random.c random_default_state
  def __fpga_random_default_state
    __fpga_addr(__fpga_random_default) + 8 # L:ISTRUCT_DATA random_ptr
  end

  # 種が無ければ時刻と状態と番地から。前の種を返す
  # C: mrbgems/mruby-random/src/random.c random_m_srand
  def __fpga_random_srand(t, args)
    if __fpga_alen(args) == 0
      seed = __fpga_xor(__fpga_xor(__fpga_and(__fpga_time(), 4294967295), __fpga_rand_uint32(t)), t) # (uint32_t)time(NULL) ^ rand_uint32(t) ^ (uint32_t)(uintptr_t)t
    else
      seed = __fpga_and(__fpga_as_int(__fpga_aref(args, 0)), 4294967295)
    end
    __fpga_rand_seed(t, seed)
  end

  # 4 バイトずつ下の桁から
  # C: mrbgems/mruby-random/src/random.c random_m_bytes
  def __fpga_random_bytes(t, n)
    i = __fpga_as_int(n)
    __fpga_raise(ArgumentError, "negative string size") if i < 0
    bytes = __fpga_str_new(0, 0) # mrb_str_new(mrb, NULL, i)
    __fpga_str_resize(bytes, i)
    p = __fpga_ld32(__fpga_addr(bytes) + 16) # L:S_PTR
    while i >= 4
      x = __fpga_rand_uint32(t)
      __fpga_st8(p, __fpga_and(x, 255))
      __fpga_st8(p + 1, __fpga_and(__fpga_shr(x, 8), 255))
      __fpga_st8(p + 2, __fpga_and(__fpga_shr(x, 16), 255))
      __fpga_st8(p + 3, __fpga_shr(x, 24))
      p += 4
      i -= 4
    end
    if i > 0
      x = __fpga_rand_uint32(t)
      while i > 0
        __fpga_st8(p, __fpga_and(x, 255))
        p += 1
        x = __fpga_shr(x, 8)
        i -= 1
      end
    end
    bytes
  end

  # undef は既定の物、Random の ISTRUCT はその状態、ほかは TypeError
  # C: mrbgems/mruby-random/src/random.c check_random_arg
  def __fpga_random_check_arg(r)
    return __fpga_random_default_state if __fpga_tag(r) == 6 # L:TAG_UNDEF
    c = __fpga_const_get(Object, __fpga_addr(:Random)) # mrb_class_get_id
    if __fpga_tag(r) == 7 && __fpga_tt(__fpga_addr(r)) == 23 && __fpga_kind_of(r, c) # L:TAG_OBJ L:TT_ISTRUCT mrb_istruct_p
      return __fpga_addr(r) + 8 # L:ISTRUCT_DATA mrb_istruct_ptr
    end
    __fpga_raise(TypeError, "Random object required")
  end

  # Fisher-Yates
  # C: mrbgems/mruby-random/src/random.c mrb_ary_shuffle_bang
  def __fpga_ary_shuffle_bang(ary, args, r)
    if __fpga_alen(ary) > 1
      __fpga_check_argc(args, 0, 0) # mrb_get_args の :
      t = __fpga_random_check_arg(r)
      __fpga_check_frozen(__fpga_addr(ary)) # mrb_ary_modify
      len = __fpga_alen(ary)
      ptr = __fpga_ld32(__fpga_addr(ary) + 16) # L:A_PTR
      i = len - 1
      while i > 0
        j = __fpga_rand_i(t, i + 1)
        tmp = __fpga_ldv(ptr + i * 16) # L:VALUE
        __fpga_stv(ptr + i * 16, __fpga_ldv(ptr + j * 16)) # L:VALUE
        __fpga_stv(ptr + j * 16, tmp) # L:VALUE
        i -= 1
      end
    end
    ary
  end

  # x % y (符号無しの 64bit)。y は 0 でない
  # C: none (D51)
  def __fpga_u64_rem(x, y)
    return __fpga_rem(x, y) if x >= 0 && y > 0
    return (__fpga_u64_lt(x, y) ? x : __fpga_u64_sub(x, y)) if y < 0 # y >= 2^63: 商は 0 か 1
    r = 0
    k = 63
    while k >= 0 # 1 bit ずつの割り算
      r = __fpga_or(__fpga_shl(r, 1), __fpga_and(__fpga_u64_shr(x, k), 1))
      r = __fpga_u64_sub(r, y) if __fpga_u64_lt(r, y) == false
      k -= 1
    end
    r
  end

  # 起動の gem の C の init: Random (像が作る) を Object の mruby_Random にも置き、既定の物を作って Random の iv に置き、時刻と番地で
  # 種を蒔く
  # C: mrbgems/mruby-random/src/random.c mrb_mruby_random_gem_init
  def __fpga_init_random
    random = Random
    __fpga_obj_iv_set(__fpga_image(5), __fpga_addr(:mruby_Random), random) # L:IMG_object_class mrb_const_set
    d = __fpga_instance_alloc(random) # mrb_obj_new(mrb, random, 0, NULL)
    __fpga_sendv(d, :initialize, [], nil, true)
    t = __fpga_addr(d) + 8 # L:ISTRUCT_DATA random_ptr
    __fpga_obj_iv_set(__fpga_addr(random), __fpga_addr(:mruby_Random), d)
    __fpga_rand_seed(t, __fpga_xor(__fpga_and(__fpga_time(), 4294967295), t)) # (uint32_t)time(NULL) ^ (uint32_t)(uintptr_t)t
  end

  # 板の乱数の源: 1 バイトずつ get_rand_32 (板のモデルの乱数の mmio、D161) の下の 8bit
  # C: picoruby-random/ports/rp2040/random.c picorb_random_bytes (D161)
  def __fpga_hal_urandom(buf, len)
    i = 0
    while i < len
      __fpga_st8(buf + i, __fpga_and(__fpga_ld32(67108908), 255)) # L:MMIO_RNG get_rand_32
      i += 1
    end
    0
  end
end
