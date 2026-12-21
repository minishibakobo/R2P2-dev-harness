# firmware: mruby-kernel-ext の C (mrbgems/mruby-kernel-ext/src/kernel.c)。Kernel の fail、caller、caller_locations、__method__、
# __callee__、Integer、String、Array、Float、Hash は ROM の表 (D95) に、private のインスタンスの側と特異メソッドの側を両方置く
# (kernel_ext_rom_entries と kernel_ext_module_function_entries)。Thread、Thread::Backtrace、Thread::Backtrace::Location は
# 起動の像が作る。mrblib (thread.rb の Thread.each_caller_location) はそのまま像に入る
module Kernel
  # C: src/kernel.c mrb_f_raise
  def fail(*args, cause: __fpga_undef, **opts)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI mrb->c->ci
    __fpga_st32(ci + 4, 0) # L:CI_MID mrb->c->ci->mid = 0
    __fpga_f_raise(args, cause, opts)
  end

  # C: src/kernel.c mrb_f_raise
  def self.fail(*args, cause: __fpga_undef, **opts)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI mrb->c->ci
    __fpga_st32(ci + 4, 0) # L:CI_MID mrb->c->ci->mid = 0
    __fpga_f_raise(args, cause, opts)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_caller
  def caller(*args)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    __fpga_f_caller(args)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_caller
  def self.caller(*args)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    __fpga_f_caller(args)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_caller_locations
  def caller_locations(*args)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    __fpga_f_caller_locations(args)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_caller_locations
  def self.caller_locations(*args)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    __fpga_f_caller_locations(args)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_method
  def __method__
    __fpga_f_method(true)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_method
  def self.__method__
    __fpga_f_method(true)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_callee
  def __callee__
    __fpga_f_method(false)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_callee
  def self.__callee__
    __fpga_f_method(false)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_integer
  def Integer(val, base = 0, exception: __fpga_undef)
    __fpga_f_integer(val, __fpga_as_int(base), exception) # mrb_get_args の o|i:
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_integer
  def self.Integer(val, base = 0, exception: __fpga_undef)
    __fpga_f_integer(val, __fpga_as_int(base), exception) # mrb_get_args の o|i:
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_string
  def String(arg)
    __fpga_type_convert(arg, 18, "String", :to_s) # L:TT_STRING
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_string
  def self.String(arg)
    __fpga_type_convert(arg, 18, "String", :to_s) # L:TT_STRING
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_array
  def Array(arg)
    __fpga_f_array(arg)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_array
  def self.Array(arg)
    __fpga_f_array(arg)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_float
  def Float(arg, exception: __fpga_undef)
    __fpga_f_float(arg, exception)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_float
  def self.Float(arg, exception: __fpga_undef)
    __fpga_f_float(arg, exception)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_hash
  def Hash(arg)
    __fpga_f_hash(arg)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_hash
  def self.Hash(arg)
    __fpga_f_hash(arg)
  end
end

class Object
  # caller と caller_locations の引数から [lev, n] (範囲の外は nil)
  # C: mrbgems/mruby-kernel-ext/src/kernel.c caller_range
  def __fpga_caller_range(args, bt_len)
    argc = __fpga_alen(args)
    v = argc > 0 ? __fpga_aref(args, 0) : nil
    len = argc > 1 ? __fpga_aref(args, 1) : nil
    lev = 0
    n = 0
    if argc == 2
      if __fpga_tag(len) == 0 # L:TAG_NIL
        argc = 1
      else
        n = __fpga_as_int(len)
      end
    end
    if argc == 0
      lev = 1
      n = bt_len - 1
    elsif argc == 1
      if __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 19 # L:TAG_OBJ L:TT_RANGE mrb_range_p
        r = __fpga_range_beg_len(v, bt_len, true)
        return nil unless r # MRB_RANGE_OK でない
        lev = __fpga_aref(r, 0)
        n = __fpga_aref(r, 1)
      else
        lev = __fpga_as_int(v)
        __fpga_raisef(ArgumentError, "negative level (%v)", [v]) if lev < 0
        n = bt_len - lev
      end
    elsif argc == 2
      lev = __fpga_as_int(v)
    end
    return nil if lev >= bt_len
    __fpga_raisef(ArgumentError, "negative level (%v)", [v]) if lev < 0
    __fpga_raisef(ArgumentError, "negative size (%d)", [n]) if n < 0
    n = bt_len - lev - 1 if n >= bt_len - lev
    [lev, n]
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_caller
  def __fpga_f_caller(args)
    bt = __fpga_unpack_backtrace(__fpga_packed_backtrace) # mrb_get_backtrace
    r = __fpga_caller_range(args, __fpga_alen(bt))
    return nil unless r
    lev = __fpga_aref(r, 0)
    n = __fpga_aref(r, 1)
    ary = [] # mrb_ary_new_from_values(n, RARRAY_PTR(bt)+lev+1)
    i = 0
    while i < n
      ary.__fpga_push1(__fpga_aref(bt, lev + 1 + i))
      i += 1
    end
    ary
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_caller_locations
  def __fpga_f_caller_locations(args)
    bt = __fpga_packed_backtrace # mrb_get_packed_backtrace
    r = __fpga_caller_range(args, __fpga_ld32(bt + 8)) # L:BT_LEN mrb_backtrace_len
    return nil unless r
    __fpga_locations_new(__fpga_obj(bt), __fpga_aref(r, 0) + 1, __fpga_aref(r, 1))
  end

  # Thread::Backtrace::Location の物 (iv の __bt__ に packed の backtrace、__idx__ に番号)
  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_new
  def __fpga_location_new(location, bt, i)
    loc = __fpga_slot(__fpga_addr(location), 8) # L:TT_OBJECT MRB_OBJ_ALLOC(mrb, MRB_TT_OBJECT, location)
    t = __fpga_iv_tbl(loc)
    __fpga_tbl_set(t, __fpga_addr(:__bt__), bt) # mrb_obj_iv_set_force
    __fpga_field_write_barrier_value(loc, bt)
    __fpga_tbl_set(t, __fpga_addr(:__idx__), i)
    __fpga_obj(loc)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_class
  def __fpga_location_class
    Thread::Backtrace::Location
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c locations_new
  def __fpga_locations_new(bt, lev, n)
    location = __fpga_location_class
    ary = [] # mrb_ary_new_capa(n)
    ai = __fpga_gc_arena_save
    i = 0
    while i < n
      ary.__fpga_push1(__fpga_location_new(location, bt, lev + i))
      __fpga_gc_arena_restore(ai)
      i += 1
    end
    ary
  end

  # 呼んだ側のフレーム (ci - 1) のメソッドの名前。method_p は __method__ (Proc の env の mid を先に見る)
  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_method
  def __fpga_f_method(method_p)
    ci = __fpga_ld32(__fpga_image(0) + 12) - 64 # L:IMG_c L:CTX_CI L:CI_SIZE この helper の下の def (C の mrb->c->ci)
    ci -= 64 # L:CI_SIZE mrb->c->ci - 1
    if method_p
      pr = __fpga_ld32(ci + 8) # L:CI_PROC
      if pr > 0
        e = __fpga_ld32(pr + 16) # L:P_ENV ci->proc->e.env
        return __fpga_mkval(4, __fpga_ld32(e + 16)) if e > 0 && __fpga_tt(e) == 20 && __fpga_ld32(e + 16) > 0 # L:TAG_SYM L:TT_ENV L:E_MID
      end
    end
    mid = __fpga_ld32(ci + 4) # L:CI_MID
    return nil if mid == 0
    __fpga_mkval(4, mid) # L:TAG_SYM
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c arg_error
  def __fpga_kext_arg_error
    __fpga_raise(ArgumentError, "base specified for non string value")
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c integer_convert
  def __fpga_integer_convert(val, base)
    t = __fpga_tag(val)
    if t == 0 # L:TAG_NIL
      __fpga_kext_arg_error unless base == 0
      __fpga_raise(TypeError, "can't convert nil into Integer")
    end
    if t == 5 # L:TAG_FLOAT
      __fpga_kext_arg_error unless base == 0
      return __fpga_float_to_integer(val)
    end
    if t == 3 # L:TAG_INT
      __fpga_kext_arg_error unless base == 0
      return val
    end
    if t == 7 && __fpga_tt(__fpga_addr(val)) == 18 # L:TAG_OBJ L:TT_STRING
      return __fpga_str_len_to_integer(__fpga_ld32(__fpga_addr(val) + 16), __fpga_ld32(__fpga_addr(val) + 8), base, true) # L:S_PTR L:S_LEN mrb_str_to_integer
    end
    unless base == 0
      tmp = __fpga_obj_as_string(val)
      if __fpga_tag(tmp) == 7 && __fpga_tt(__fpga_addr(tmp)) == 18 # L:TAG_OBJ L:TT_STRING
        return __fpga_str_len_to_integer(__fpga_ld32(__fpga_addr(tmp) + 16), __fpga_ld32(__fpga_addr(tmp) + 8), base, true) # L:S_PTR L:S_LEN
      end
      __fpga_kext_arg_error
    end
    __fpga_as_int(val) # mrb_ensure_integer_type
  end

  # exception: が渡されて偽か
  # C: mrbgems/mruby-kernel-ext/src/kernel.c no_exception_p
  def __fpga_no_exception_p(kw)
    return false if __fpga_tag(kw) == 6 # L:TAG_UNDEF
    kw ? false : true
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c check_radix
  def __fpga_check_radix(base)
    b = base
    return if b == 0 || b == -1
    __fpga_raisef(ArgumentError, "illegal radix %i", [base]) if b < -9223372036854775807 # -MRB_INT_MAX
    b = 0 - b if b < 0
    __fpga_raisef(ArgumentError, "illegal radix %i", [b]) if b < 2 || 36 < b
  end

  # mrb_protect_error で包んだ時は、例外を捨てて nil
  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_integer
  def __fpga_f_integer(val, base, kw)
    if __fpga_no_exception_p(kw)
      __fpga_check_radix(base) if __fpga_tag(val) == 7 && __fpga_tt(__fpga_addr(val)) == 18 # L:TAG_OBJ L:TT_STRING
      begin
        return __fpga_integer_convert(val, base)
      rescue Exception
        return nil
      end
    end
    __fpga_integer_convert(val, base)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c float_body
  def __fpga_float_body(arg)
    if __fpga_tag(arg) == 7 && __fpga_tt(__fpga_addr(arg)) == 18 # L:TAG_OBJ L:TT_STRING
      a = __fpga_addr(arg)
      return __fpga_float_value(__fpga_str_len_to_dbl(__fpga_ld32(a + 16), __fpga_ld32(a + 8), true)) # L:S_PTR L:S_LEN mrb_str_to_dbl
    end
    return arg if __fpga_tag(arg) == 5 # L:TAG_FLOAT mrb_ensure_float_type
    return __fpga_float_value(__fpga_f64_from_int(arg)) if __fpga_tag(arg) == 3 # L:TAG_INT
    __fpga_numeric_to_f_val(arg) # to_f の Float をそのまま
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_float
  def __fpga_f_float(arg, kw)
    if __fpga_no_exception_p(kw)
      begin
        return __fpga_float_body(arg)
      rescue Exception
        return nil
      end
    end
    __fpga_float_body(arg)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_array
  def __fpga_f_array(arg)
    tmp = __fpga_type_convert_check(arg, 17, :to_a) # L:TT_ARRAY
    return [arg] if __fpga_tag(tmp) == 0 # L:TAG_NIL mrb_ary_new_from_values(1, &arg)
    tmp
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_f_hash
  def __fpga_f_hash(arg)
    if __fpga_tag(arg) == 0 || (__fpga_tag(arg) == 7 && __fpga_tt(__fpga_addr(arg)) == 17 && __fpga_alen(arg) == 0) # L:TAG_NIL L:TAG_OBJ L:TT_ARRAY
      return __fpga_hash_new
    end
    __fpga_ensure_hash_type(arg)
    arg
  end

  # 物の tt (即値は tag から mrb_type の値に)
  # C: include/mruby/value.h mrb_type
  def __fpga_vtype(v)
    t = __fpga_tag(v)
    return __fpga_tt(__fpga_addr(v)) if t == 7 # L:TAG_OBJ
    return 5 if t == 5 # L:TAG_FLOAT MRB_TT_FLOAT
    return 6 if t == 3 # L:TAG_INT MRB_TT_INTEGER
    return 2 if t == 4 # L:TAG_SYM MRB_TT_SYMBOL
    return 1 if t == 2 # L:TAG_TRUE MRB_TT_TRUE
    0 # nil と false は MRB_TT_FALSE
  end

  # C: src/object.c convert_type
  def __fpga_convert_type(val, tname, sym, raise_p)
    unless __fpga_search(__fpga_addr(__fpga_class_of(val)), __fpga_addr(sym)) > 0 # mrb_respond_to
      if raise_p
        __fpga_raisef(TypeError, "can't convert %Y into %s", [val, tname]) if tname
        __fpga_raisef(TypeError, "can't convert %Y", [val])
      end
      return nil
    end
    __fpga_sendv(val, sym, [], nil, true) # mrb_funcall_argv
  end

  # C: src/object.c mrb_type_convert
  def __fpga_type_convert(val, type, tname, sym)
    return val if __fpga_vtype(val) == type
    v = __fpga_convert_type(val, tname, sym, true)
    unless __fpga_vtype(v) == type
      return __fpga_any_to_s(val) if type == 18 # L:TT_STRING
      __fpga_raisef(TypeError, "%v cannot be converted to %s by #%n", [val, tname, __fpga_mkval(4, __fpga_addr(sym))]) # L:TAG_SYM
    end
    v
  end

  # C: src/object.c mrb_type_convert_check
  def __fpga_type_convert_check(val, type, sym)
    return val if __fpga_vtype(val) == type && (type == 13 || type == 23) == false # L:TT_CDATA L:TT_ISTRUCT
    v = __fpga_convert_type(val, nil, sym, false)
    return nil if __fpga_tag(v) == 0 || (__fpga_vtype(v) == type) == false # L:TAG_NIL
    v
  end

  # location_get: [file の名前 (無ければ nil), 行, mid, decode_location の文字列, mrb_debug_get_position が真か]
  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_get
  def __fpga_location_get(loc)
    bt = __fpga_addr(__fpga_iv_get(loc, __fpga_addr(:__bt__)))
    i = __fpga_iv_get(loc, __fpga_addr(:__idx__))
    entry = __fpga_ld32(bt + 12) + i * 12 # L:BT_LOCATIONS L:LOC_SIZE mrb_backtrace_location
    mid = __fpga_ld32(entry + 0) # L:LOC_MID
    str = __fpga_decode_location(entry)
    irep = __fpga_ld32(entry + 8) # L:LOC_IREP
    return [nil, 0, mid, str, false] if irep == 0
    pc = __fpga_ld32(entry + 4) # L:LOC_IDX
    debug = __fpga_ld32(irep + 44) # L:I_DEBUG
    return [nil, 0, mid, str, false] unless pc >= 0 && pc < __fpga_ld32(irep + 4) && debug > 0 # L:I_ILEN mrb_debug_get_position
    f = __fpga_debug_get_file(debug, pc)
    lineno = __fpga_debug_get_line(f, pc)
    return [nil, lineno, mid, str, false] unless lineno > 0
    [__fpga_sym_str(__fpga_ld32(f + 4)), lineno, mid, str, true] # L:DF_FILENAME
  end
end

class Thread
  # C: mrbgems/mruby-kernel-ext/src/kernel.c thread_s_caller_location_range
  def self.__caller_location_range(*args)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    bt = __fpga_packed_backtrace # mrb_get_packed_backtrace
    ci = __fpga_ld32(__fpga_image(0) + 12) - 64 # L:IMG_c L:CTX_CI L:CI_SIZE mrb->c->ci - 1
    skip = 1
    pr = ci >= __fpga_cibase ? __fpga_ld32(ci + 8) : 0 # L:CI_PROC
    if pr > 0 && __fpga_bt_cfunc_p(pr) == false && __fpga_ld32(__fpga_ld32(pr + 8) + 44) > 0 && __fpga_ld32(ci + 20) > 0 # L:P_BODY L:I_DEBUG L:CI_PC
      skip += 1 # 呼んだ側 (each_caller_location) が mruby ソースコードのメソッド
    end
    bt_len = __fpga_ld32(bt + 8) - (skip - 1) # L:BT_LEN
    bt_len = 0 if bt_len < 0
    r = __fpga_caller_range(args, bt_len)
    return nil if __fpga_tag(r) == 0 || __fpga_aref(r, 1) == 0 # L:TAG_NIL
    loc = __fpga_location_new(__fpga_location_class, __fpga_obj(bt), __fpga_aref(r, 0) + skip)
    [loc, __fpga_aref(r, 1)] # mrb_assoc_new
  end
end

class Thread::Backtrace::Location
  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_path
  def path
    g = __fpga_location_get(self)
    return "(unknown)" unless __fpga_aref(g, 4) && __fpga_aref(g, 0)
    __fpga_aref(g, 0)
  end

  alias absolute_path path # kernel.c は path と absolute_path に同じ関数 location_path を置く

  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_lineno
  def lineno
    g = __fpga_location_get(self)
    return 0 unless __fpga_aref(g, 4)
    __fpga_aref(g, 1)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_label
  def label
    mid = __fpga_aref(__fpga_location_get(self), 2)
    return nil if mid == 0
    __fpga_sym_str(mid)
  end

  alias base_label label # kernel.c は label と base_label に同じ関数 location_label を置く

  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_to_s
  def to_s
    __fpga_aref(__fpga_location_get(self), 3)
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_inspect
  def inspect
    __fpga_str_escape(__fpga_aref(__fpga_location_get(self), 3), true) # mrb_str_inspect
  end

  # C: mrbgems/mruby-kernel-ext/src/kernel.c location_succ
  def __succ
    bt = __fpga_iv_get(self, __fpga_addr(:__bt__))
    i = __fpga_iv_get(self, __fpga_addr(:__idx__)) + 1
    return nil if i >= __fpga_ld32(__fpga_addr(bt) + 8) # L:BT_LEN mrb_backtrace_len
    __fpga_location_new(__fpga_obj_class(self), bt, i)
  end
end

class Exception
  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_exc_backtrace_locations
  def backtrace_locations
    bt = __fpga_ld32(__fpga_addr(self) + 12) # L:EX_BACKTRACE mrb_exc_packed_backtrace
    return nil if bt == 0 || (__fpga_tt(bt) == 28) == false # L:TT_BACKTRACE
    __fpga_locations_new(__fpga_obj(bt), 0, __fpga_ld32(bt + 8)) # L:BT_LEN
  end
end

class Object
  # mrb_mruby_kernel_ext_gem_init の実行時の所 (Location.new の undef。ほかは像の ROM の表と CORE、D95)
  # C: mrbgems/mruby-kernel-ext/src/kernel.c mrb_mruby_kernel_ext_gem_init
  def __fpga_init_kernel_ext
    __fpga_undef_method(__fpga_singleton(Thread::Backtrace::Location), __fpga_addr(:new)) # mrb_undef_class_method_id
  end
end
