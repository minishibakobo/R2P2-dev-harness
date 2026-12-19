# firmware: picoruby-env の C の所 (src/mruby/env.c) と、FPGA の port (ports/rp2040/env.c の形: 板に環境は無く、TZ だけ持つ)。
# mrblib (picoruby-env/mrblib/env.rb) はそのまま像に入る (tools/fpga/v2/build.rb)。ENVClass は起動の像が作る (Image::CORE)
class ENVClass
  # C の struct ENV は mrb_value の hash 1 つ (VALUE の 16 バイト)
  # C: picoruby-env/src/mruby/env.c mrb_env_s_new
  def self.new
    env = __fpga_malloc(16) # L:VALUE mrb_malloc(mrb, sizeof(ENV))
    obj = __fpga_obj(__fpga_data_object_alloc(__fpga_addr(self), env, 1)) # L:DATA_TYPE_ENV Data_Wrap_Struct
    __fpga_stv(env, __fpga_hash_new_capa(5))
    __fpga_gc_register(__fpga_ldv(env))
    kv = __fpga_temp_alloc(16) # key、key_len、value、value_len (C の局所変数、D84)
    ai = __fpga_gc_arena_save
    while true
      __fpga_env_get_key_value(kv)
      break if __fpga_ld32(kv) == 0
      key_value = __fpga_str_new(__fpga_ld32(kv), __fpga_ld32(kv + 4))
      value_value = __fpga_str_new(__fpga_ld32(kv + 8), __fpga_ld32(kv + 12))
      __fpga_hash_set(__fpga_ldv(env), key_value, value_value)
    end
    __fpga_gc_arena_restore(ai)
    obj
  end

  # ENV[key] = value。nil の value は変数を消す (CRuby と同じ)
  # C: picoruby-env/src/mruby/env.c mrb_env_aset
  def []=(key, value)
    __fpga_ensure_string_type(key) # mrb_get_args の So
    env = __fpga_data_get_ptr(self, 1) # L:DATA_TYPE_ENV
    if __fpga_tag(value) == 0 # L:TAG_NIL
      __fpga_hash_delete_key(__fpga_ldv(env), key)
      __fpga_env_unsetenv(key)
      return nil
    end
    unless __fpga_tag(value) == 7 && __fpga_tt(__fpga_addr(value)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
      __fpga_raisef(TypeError, "no implicit conversion of %C into String", [__fpga_obj_class(value)])
    end
    __fpga_hash_set(__fpga_ldv(env), key, value)
    __fpga_env_setenv(key, value, 1)
    __fpga_tzset if __fpga_str_equal(key, "TZ") # strcmp
    value
  end

  # C: picoruby-env/src/mruby/env.c mrb_env_aref
  def [](key)
    __fpga_ensure_string_type(key) # mrb_get_args の S
    env = __fpga_data_get_ptr(self, 1) # L:DATA_TYPE_ENV
    __fpga_hash_fetch(__fpga_ldv(env), key, nil)
  end

  # C: picoruby-env/src/mruby/env.c mrb_env_delete
  def delete(key)
    __fpga_ensure_string_type(key) # mrb_get_args の S
    env = __fpga_data_get_ptr(self, 1) # L:DATA_TYPE_ENV
    value = __fpga_hash_delete_key(__fpga_ldv(env), key)
    __fpga_env_unsetenv(key)
    value
  end

  # C: picoruby-env/src/mruby/env.c mrb_env__hash
  def _hash
    __fpga_ldv(__fpga_data_get_ptr(self, 1)) # L:DATA_TYPE_ENV
  end
end

class Object
  # hash の中身には触らない (mrb_close の中では hash が先に返っていることがある)。GC の登録を外すだけ
  # C: picoruby-env/src/mruby/env.c mrb_env_free
  def __fpga_env_free(ptr)
    __fpga_gc_unregister(__fpga_ldv(ptr))
    __fpga_free(ptr)
  end

  # --- port (FPGA の板。rp2040 と同じく環境は無い)
  # 板に process の環境は無い: key は NULL
  # C: picoruby-env/ports/rp2040/env.c ENV_get_key_value
  def __fpga_env_get_key_value(kv)
    __fpga_st32(kv, 0)
    __fpga_st32(kv + 4, 0)
    __fpga_st32(kv + 8, 0)
    __fpga_st32(kv + 12, 0)
  end

  # C: picoruby-env/ports/rp2040/env.c ENV_unsetenv
  def __fpga_env_unsetenv(name)
    __fpga_st32(1115 * 4, 0) if __fpga_str_equal(name, "TZ") # L:IMG_env_timezone_offset L:WORD strcmp
    0
  end

  # C: picoruby-env/ports/rp2040/env.c ENV_setenv
  def __fpga_env_setenv(name, value, override)
    if __fpga_str_equal(name, "TZ") # strcmp
      offset = __fpga_env_parse_timezone_offset(value)
      __fpga_st32(1115 * 4, offset) if offset # L:IMG_env_timezone_offset L:WORD
    end
    0
  end

  # C: picoruby-env/ports/rp2040/env.c ENV_get_timezone_offset
  def __fpga_env_get_timezone_offset
    __fpga_int32(__fpga_image(1115)) # L:IMG_env_timezone_offset long
  end

  # "JST-9" や "UTC+05:30" の形。秒の西への差 (Time の決まり)。読めなければ nil (C は -1 を返し offset を書かない)
  # C: picoruby-env/ports/rp2040/env.c parse_timezone_offset
  def __fpga_env_parse_timezone_offset(value)
    p = __fpga_ld32(__fpga_addr(value) + 16) # L:S_PTR
    sign = 1
    hours = 0
    minutes = 0
    p += 1 while __fpga_isalpha(__fpga_ld8(p)) # ctype の isalpha (C の locale の英字)
    c = __fpga_ld8(p)
    if c == 43 || c == 45 # '+' '-'
      sign = c == 45 ? -1 : 1
      p += 1
    end
    return nil unless __fpga_isdigit(__fpga_ld8(p))
    while __fpga_isdigit(__fpga_ld8(p))
      hours = hours * 10 + (__fpga_ld8(p) - 48)
      p += 1
    end
    if __fpga_ld8(p) == 58 # ':'
      p += 1
      return nil unless __fpga_isdigit(__fpga_ld8(p)) && __fpga_isdigit(__fpga_ld8(p + 1))
      minutes = (__fpga_ld8(p) - 48) * 10 + __fpga_ld8(p + 1) - 48
      p += 2
    end
    return nil if __fpga_ld8(p) > 0 || minutes >= 60
    sign * (hours * 3600 + minutes * 60)
  end


  # libc の tzset。板の libc に時間帯は無い (rp2040 の port は ENV_setenv で offset を持つ)
  # C: none (D109)
  def __fpga_tzset
  end
end
