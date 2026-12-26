# firmware: picoruby-picotest の C の所 (src/mruby/picotest.c、Picotest::Double の stub と mock)。Picotest と Picotest::Double は
# 起動の像が作る (Image::CORE、gem_init の mrb_define_module_id と mrb_define_class_under_id)。mrblib (picotest.rb、test.rb、double.rb) は
# そのまま像に入る (tools/fpga/v2/build.rb)
class Picotest::Double
  # C: picoruby-picotest/src/mruby/picotest.c picotest_double_s__alloc
  def self._alloc(doubed_obj)
    o = __fpga_instance_alloc(self) # mrb_obj_new(mrb, klass_ptr, 0, NULL)
    __fpga_sendv(o, :initialize, [], nil, true)
    o
  end

  # 物の stub は "S_<番地>_<シンボルの番号>" の名前のクラスを Object の下に作って物の class にする。クラスとモジュールは
  # 名前の無い特異クラスを metaclass の前に挟む。返すのは、後で remove_singleton が外す物の名前か番地
  # C: picoruby-picotest/src/mruby/picotest.c picotest_double_define_method
  def define_method(method_name_val, doubled_obj)
    method_name = __fpga_addr(method_name_val) # mrb_symbol
    tt = __fpga_tag(doubled_obj) == 7 ? __fpga_tt(__fpga_addr(doubled_obj)) : __fpga_double_imm_tt(doubled_obj) # L:TAG_OBJ mrb_type
    if tt == 9 || tt == 10 || tt == 11 # L:TT_CLASS L:TT_MODULE L:TT_SCLASS
      o = __fpga_addr(doubled_obj)
      metaclass = __fpga_ld32(o + 0) # L:H_CLASS
      singleton_class = __fpga_slot(__fpga_image(6), 11) # L:IMG_class_class L:TT_SCLASS MRB_OBJ_ALLOC(mrb, MRB_TT_SCLASS, mrb->class_class)
      __fpga_st32(singleton_class + 8, metaclass) # L:C_SUPER
      __fpga_st32(singleton_class + 12, 0) # L:C_MT
      __fpga_st32(singleton_class + 60, 0) # L:C_IV
      __fpga_st32(o + 0, singleton_class) # L:H_CLASS
      __fpga_field_write_barrier(o, singleton_class)
      __fpga_double_define(singleton_class, method_name)
      return singleton_class # mrb_int_value((mrb_int)(uintptr_t)singleton_class)
    end
    unless tt == 8 || tt == 16 || tt == 17 || tt == 18 || tt == 19 || tt == 12 || tt == 13 || tt == 14 # L:TT_OBJECT L:TT_PROC L:TT_ARRAY L:TT_STRING L:TT_RANGE L:TT_HASH L:TT_CDATA L:TT_EXCEPTION
      __fpga_raisef(::TypeError, "Invalid target object: %d", [tt])
    end
    super_class = __fpga_ld32(__fpga_addr(doubled_obj) + 0) # L:H_CLASS mrb_class
    buf = "S_" # snprintf(buf, sizeof(buf), "S_%p_%d", mrb_ptr(doubled_obj), method_name)
    __fpga_str_cat_str(buf, __fpga_ptr_to_str(__fpga_addr(doubled_obj)))
    __fpga_str_cat_str(buf, "_")
    __fpga_str_cat_str(buf, method_name.to_s)
    singleton_class = __fpga_double_define_class(__fpga_intern_str(buf), super_class) # mrb_define_class
    o = __fpga_addr(doubled_obj)
    __fpga_st32(o + 0, singleton_class) # L:H_CLASS
    __fpga_field_write_barrier(o, singleton_class)
    __fpga_double_define(singleton_class, method_name)
    buf
  end

  # C: picoruby-picotest/src/mruby/picotest.c picotest_double_define_method_any_instance_of
  def define_method_any_instance_of(method_name_val, klass_val)
    __fpga_double_define(__fpga_addr(klass_val), __fpga_addr(method_name_val))
    nil
  end

  # 挟んだクラスを物の class の鎖から外す
  # C: picoruby-picotest/src/mruby/picotest.c picotest_double_remove_singleton
  def remove_singleton
    doubled_obj = __fpga_iv_get(self, __fpga_addr(:@doubled_obj))
    tt = __fpga_tag(doubled_obj) == 7 ? __fpga_tt(__fpga_addr(doubled_obj)) : __fpga_double_imm_tt(doubled_obj) # L:TAG_OBJ mrb_type
    singleton_class = 0
    if tt == 8 || tt == 16 || tt == 17 || tt == 18 || tt == 19 || tt == 12 || tt == 13 || tt == 14 # L:TT_OBJECT L:TT_PROC L:TT_ARRAY L:TT_STRING L:TT_RANGE L:TT_HASH L:TT_CDATA L:TT_EXCEPTION
      name = __fpga_iv_get(self, __fpga_addr(:@singleton_class_name))
      if __fpga_tag(name) == 7 && __fpga_tt(__fpga_addr(name)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
        singleton_class = __fpga_addr(__fpga_const_get(::Object, __fpga_intern_str(name))) # mrb_class_get
      end
    elsif tt == 9 || tt == 10 || tt == 11 # L:TT_CLASS L:TT_MODULE L:TT_SCLASS
      ref = __fpga_iv_get(self, __fpga_addr(:@singleton_class_name))
      singleton_class = ref if __fpga_tag(ref) == 3 # L:TAG_INT mrb_integer_p
    end
    return nil if singleton_class == 0
    cls = __fpga_addr(doubled_obj) # struct RClass **cls = &mrb_basic_ptr(doubled_obj)->c (語の番地、H_CLASS は 0)
    while __fpga_ld32(cls) > 0 && (__fpga_ld32(cls) == singleton_class) == false
      cls = __fpga_ld32(cls) + 8 # L:C_SUPER &(*cls)->super
    end
    __fpga_st32(cls, __fpga_ld32(singleton_class + 8)) if __fpga_ld32(cls) == singleton_class # L:C_SUPER
    nil
  end
end

class Object
  # 即値の mrb_type (nil と false は MRB_TT_FALSE)
  # C: include/mruby/value.h mrb_type
  def __fpga_double_imm_tt(v)
    t = __fpga_tag(v)
    return 0 if t == 0 || t == 1 # L:TAG_NIL L:TAG_FALSE L:TT_FALSE
    return 1 if t == 2 # L:TAG_TRUE L:TT_TRUE
    return 6 if t == 3 # L:TAG_INT L:TT_INTEGER
    return 2 if t == 4 # L:TAG_SYM L:TT_SYMBOL
    5 # L:TT_FLOAT
  end

  # mrb_define_method_id(mrb, c, method_name, mruby_method_missing_for_double, MRB_ARGS_ANY())。C の関数の値は firmware の
  # __fpga_double_method の def (D10)
  # C: src/class.c mrb_define_method_id
  def __fpga_double_define(c, mid)
    m = __fpga_search(__fpga_addr(Object), __fpga_addr(:__fpga_double_method))
    ai = __fpga_gc_arena_save
    __fpga_define(c, mid, __fpga_and(m, -4), 0) # L:VIS_MASK (~3) L:VIS_PUBLIC
    __fpga_gc_arena_restore(ai)
  end

  # Object の下にクラスを作る。もうあれば、親が同じか調べてそれを返す
  # C: src/class.c mrb_define_class
  def __fpga_double_define_class(id, sup)
    outer = __fpga_image(5) # L:IMG_object_class
    row = __fpga_const_lookup(outer, id, true)
    if row > 0
      v = __fpga_ldv(row + 8) # L:IV_VAL
      __fpga_raisef(TypeError, "%n is not a class", [__fpga_mkval(4, id)]) unless __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 9 # L:TAG_SYM L:TAG_OBJ L:TT_CLASS
      if (__fpga_real(__fpga_ld32(__fpga_addr(v) + 8)) == sup) == false # L:C_SUPER
        __fpga_raisef(TypeError, "superclass mismatch for Class %n (%C not %C)", [__fpga_mkval(4, id), __fpga_obj(sup), __fpga_obj(__fpga_real(__fpga_ld32(__fpga_addr(v) + 8)))]) # L:TAG_SYM L:C_SUPER
      end
      return __fpga_addr(v)
    end
    cls = __fpga_obj(__fpga_class_new(sup, id, 0))
    __fpga_tbl_set(__fpga_iv_tbl(outer), id, cls)
    __fpga_field_write_barrier_value(outer, cls) # mrb_obj_iv_set
    __fpga_const_cache_clear
    __fpga_sendv(__fpga_obj(sup), :inherited, [cls], nil, true) # mrb_class_inherited
    __fpga_addr(cls)
  end

  # stub と mock の全部のメソッドの本体。呼ばれた名前 (ci->mid) と self で $picotest_doubles を新しい方から探し、return_value を
  # 返す。mock なら actual_count を 1 増やす
  # C: picoruby-picotest/src/mruby/picotest.c mruby_method_missing_for_double
  def __fpga_double_method(*args, &blk)
    mid = __fpga_ld32(__fpga_ld32(__fpga_image(0) + 12) + 4) # L:IMG_c L:CTX_CI L:CI_MID mrb->c->ci->mid
    row = __fpga_tbl_find(__fpga_image(2), __fpga_addr(:$picotest_doubles)) # L:IMG_globals mrb_gv_get
    doubles = row == 0 ? nil : __fpga_ldv(row + 8) # L:IV_VAL
    return nil if __fpga_tag(doubles) == 0 # L:TAG_NIL
    self_class = __fpga_addr(__fpga_class_of(self))
    i = __fpga_alen(doubles) - 1
    while i >= 0
      d = __fpga_aref(doubles, i)
      if __fpga_tag(d) == 7 && __fpga_tt(__fpga_addr(d)) == 12 # L:TAG_OBJ L:TT_HASH mrb_hash_p
        id = __fpga_hash_get(d, :doubled_obj_id)
        method_id = __fpga_hash_get(d, :method_id)
        any = __fpga_hash_get(d, :any_instance_of)
        unless __fpga_tag(id) == 0 || __fpga_tag(method_id) == 0 # L:TAG_NIL
          match = false
          if any
            match = self_class == id && __fpga_addr(method_id) == mid # (mrb_int)self_class == mrb_integer(doubled_obj_id_val)
          else
            match = __fpga_obj_id(self) == id && __fpga_addr(method_id) == mid
          end
          if match
            ret = __fpga_hash_get(d, :return_value)
            if __fpga_addr(__fpga_hash_get(d, :type)) == __fpga_addr(:mock)
              __fpga_hash_set(d, :actual_count, __fpga_hash_get(d, :actual_count) + 1)
            end
            return ret
          end
        end
      end
      i -= 1
    end
    nil
  end
end
