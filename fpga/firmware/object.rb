# firmware: Kernel と nil / true / false の C の所 (mruby の src/kernel.c、src/object.c、src/class.c の init_copy と mrb_obj_dup、
# src/etc.c の mrb_obj_id、src/string.c の mrb_ptr_to_str)。番地の数 (to_s、__id__) は板の番地なので host と違う (D02)
class Object
  # 16 進の番地 "0x..." (小文字、先頭の 0 無し)
  # C: src/string.c mrb_ptr_to_str
  def __fpga_ptr_to_str(n)
    digits = "0123456789abcdef"
    buf = __fpga_temp_alloc(16) # C の自動変数の char の並び (D84)
    len = 0
    while true # 下の桁から
      __fpga_st8(buf + len, __fpga_ld8(__fpga_ld32(__fpga_addr(digits) + 16) + __fpga_and(n, 15))) # L:S_PTR
      len += 1
      n = __fpga_shr(n, 4)
      break if n == 0
    end
    s = "0x"
    while len > 0
      len -= 1
      __fpga_str_cat(s, buf + len, 1)
    end
    s
  end

  # obj の sym のメソッドが、firmware の owner#sym (C の関数 func の写し) と同じか
  # C: src/class.c mrb_func_basic_p
  def __fpga_func_basic_p(obj, sym, owner)
    e = __fpga_search(__fpga_addr(__fpga_class_of(obj)), sym)
    e > 0 && __fpga_and(e, -4) == __fpga_and(__fpga_search(__fpga_addr(owner), sym), -4) # L:VIS_MASK (~3)
  end

  # main の to_s と inspect (class.c の mrb_init_class が top_self の特異メソッドにする)。起動が __fpga_init_main で main に付ける
  # C: src/class.c inspect_main
  def __fpga_inspect_main
    "main"
  end

  # main の public / private / protected / define_method: Object に掛ける。引数の無い形は呼んだ側 (ci[-1]) の scope に書く
  # C: src/class.c top_public
  def __fpga_top_public(*names)
    result = Object.__fpga_visibility_result(names) # mrb_mod_visibility
    __fpga_alen(names) == 0 ? __fpga_set_scope_vis(__fpga_ld32(__fpga_image(0) + 12) - 64, 0) : Object.__fpga_mod_visibility(names, 0) # L:IMG_c L:CTX_CI L:CI_SIZE L:VIS_PUBLIC
    result
  end

  # C: src/class.c top_private
  def __fpga_top_private(*names)
    result = Object.__fpga_visibility_result(names) # mrb_mod_visibility
    __fpga_alen(names) == 0 ? __fpga_set_scope_vis(__fpga_ld32(__fpga_image(0) + 12) - 64, 1) : Object.__fpga_mod_visibility(names, 1) # L:IMG_c L:CTX_CI L:CI_SIZE L:VIS_PRIVATE
    result
  end

  # C: src/class.c top_protected
  def __fpga_top_protected(*names)
    result = Object.__fpga_visibility_result(names) # mrb_mod_visibility
    __fpga_alen(names) == 0 ? __fpga_set_scope_vis(__fpga_ld32(__fpga_image(0) + 12) - 64, 2) : Object.__fpga_mod_visibility(names, 2) # L:IMG_c L:CTX_CI L:CI_SIZE L:VIS_PROTECTED
    result
  end

  # C: src/class.c top_define_method
  def __fpga_top_define_method(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    mid = __fpga_obj_to_sym(__fpga_aref(args, 0)) # mrb_get_args の n
    __fpga_mod_define_method_m(__fpga_addr(Object), mid, args, blk, 1) # L:VIS_PRIVATE define_method_proc
    __fpga_mkval(4, mid) # L:TAG_SYM
  end

  # C: src/class.c mrb_init_class
  def __fpga_init_main
    main = __fpga_obj(__fpga_image(4)) # L:IMG_top_self
    __fpga_tbl_set(__fpga_iv_tbl(__fpga_addr(BasicObject)), __fpga_addr(:BasicObject), BasicObject) # Object の側の定数は像が置く
    sc = __fpga_singleton(main)
    __fpga_top_method(sc, :inspect, :__fpga_inspect_main)
    __fpga_top_method(sc, :to_s, :__fpga_inspect_main)
    __fpga_top_method(sc, :define_method, :__fpga_top_define_method)
    __fpga_top_method(sc, :public, :__fpga_top_public)
    __fpga_top_method(sc, :private, :__fpga_top_private)
    __fpga_top_method(sc, :protected, :__fpga_top_protected)
  end

  # firmware の Object#impl を、特異クラス sc の public のメソッド name にする
  # C: src/class.c mrb_define_singleton_method_id
  def __fpga_top_method(sc, name, impl)
    m = __fpga_search(__fpga_addr(Object), __fpga_addr(impl))
    ai = __fpga_gc_arena_save # define_method_id
    __fpga_define(sc, __fpga_addr(name), __fpga_and(m, -4), 0) # L:VIS_MASK (~3) L:VIS_PUBLIC
    __fpga_gc_arena_restore(ai)
  end

  # C: src/object.c mrb_any_to_s
  def __fpga_any_to_s(obj)
    str = "#<"
    __fpga_str_cat_str(str, __fpga_mod_to_s(__fpga_obj_class(obj))) # mrb_obj_classname
    if __fpga_tag(obj) == 7 # L:TAG_OBJ mrb_immediate_p でない
      __fpga_str_cat_str(str, ":")
      __fpga_str_cat_str(str, __fpga_ptr_to_str(__fpga_addr(obj)))
    end
    __fpga_str_cat_str(str, ">")
  end

  # iv の表を行の順に辿る (mruby は symbol の番号の順に並べた表。順は D06 / D07)
  # 値の inspect は Ruby を走らせ、その中で iv が増減して表の行が移る (GHSA-j6fq-xj4w-877x)。
  # C は key を先に写し、表が変わっていれば key ごとに今の表から引き直す。ここは表が開番地法なので、いつも今の表から key で引く
  # C: src/kernel.c inspect_i (D06)
  def __fpga_inspect_ivs(ci, obj)
    t = __fpga_ld32(__fpga_addr(obj) + 60) # L:IV
    return nil if t == 0 || __fpga_ld32(t + 0) == 0 # L:MT_COUNT
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    rows = __fpga_ld32(t + 8) # L:MT_ROWS
    keys = []
    __fpga_st32(__fpga_addr(keys) + 0, 0) # L:H_CLASS 写した key も隠す (隠した物へは send しない)
    k = 0
    while k < capa
      sym = __fpga_ld32(rows + k * 24) # L:IV_ENTRY
      __fpga_ary_push(keys, sym) if sym < 4294967295 # L:MT_EMPTY
      k += 1
    end
    str = nil
    first = true
    n = __fpga_alen(keys)
    k = 0
    while k < n
      sym = __fpga_aref(keys, k)
      k += 1
      row = __fpga_tbl_find(__fpga_ld32(__fpga_addr(obj) + 60), sym) # L:IV 今の表から
      next if row == 0
      v = __fpga_ldv(row + 8) # L:IV_VAL
      v = __fpga_ldv(row + 8) # L:IV_VAL
      next unless __fpga_iv_name_sym_p(sym) # 名前が '@' で書けない iv は載せない
      if __fpga_tag(str) == 0 # L:TAG_NIL
        str = "#<" # C は "-<" で始めて最初の iv で '#' に書き換える
        __fpga_st32(__fpga_addr(str) + 0, 0) # L:H_CLASS hide from ObjectSpace.each_object (値の inspect が str に届かない)
        rec = __fpga_recursive_method_p(ci, __fpga_addr(:inspect), obj, nil) # MRB_RECURSIVE_UNARY_P。Ruby を呼ぶと ci が動く (D140) ので先に見る
        __fpga_str_cat_str(str, __fpga_mod_to_s(__fpga_obj_class(obj)))
        __fpga_str_cat_str(str, ":")
        __fpga_str_cat_str(str, __fpga_ptr_to_str(__fpga_addr(obj)))
        if rec
          __fpga_str_cat_str(str, " ...")
          break
        end
      end
      __fpga_str_cat_str(str, first ? " " : ", ")
      first = false
      __fpga_str_cat_str(str, __fpga_sym_str(sym))
      __fpga_str_cat_str(str, "=")
      __fpga_str_cat_str(str, __fpga_inspect(v))
    end
    return nil if __fpga_tag(str) == 0 # L:TAG_NIL
    __fpga_str_cat_str(str, ">")
    __fpga_st32(__fpga_addr(str) + 0, __fpga_image(9)) # L:H_CLASS L:IMG_string_class mrb_obj_inspect が戻す
    str
  end

  # iv の表を写す (dest の表を新しく作る)
  # C: src/variable.c mrb_iv_copy (D06)
  def __fpga_iv_copy(dest, obj)
    unless __fpga_iv_p(obj)
      # 枠の無い型は、dest が自分の entry を捨て、src の entry の写しを持つ
      if __fpga_image(1110) > 0 && __fpga_giv_obj_p(obj) # L:IMG_giv
        __fpga_gc_free_giv(__fpga_addr(dest)) if __fpga_gc_giv_p(__fpga_addr(dest))
        t = __fpga_giv_tbl(obj, false)
        if t > 0 && __fpga_ld32(t + 0) > 0 # L:MT_COUNT
          __fpga_giv_store(__fpga_addr(dest), t)
          __fpga_write_barrier(__fpga_addr(dest))
        end
      end
      return
    end
    t = __fpga_ld32(__fpga_addr(obj) + 60) # L:IV
    __fpga_st32(__fpga_addr(dest) + 60, 0) # L:IV
    return if t == 0
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    rows = __fpga_ld32(t + 8) # L:MT_ROWS
    k = 0
    while k < capa
      sym = __fpga_ld32(rows + k * 24) # L:IV_ENTRY
      __fpga_tbl_set(__fpga_iv_tbl(__fpga_addr(dest)), sym, __fpga_ldv(rows + k * 24 + 8)) if sym < 4294967295 # L:IV_VAL L:MT_EMPTY
      k += 1
    end
    __fpga_write_barrier(__fpga_addr(dest))
  end

  # dup の中身: iv を持つ型は iv を写し、hook (initialize_dup か initialize_clone) を送る。
  # hook が Kernel のもの (mrb_obj_init_dup) なら initialize_copy を、それも Kernel のもの (mrb_obj_init_copy) なら何も送らない
  # C: src/class.c init_copy
  def __fpga_init_copy(dest, obj, hook)
    t = __fpga_tt(__fpga_addr(obj))
    if t == 15 # L:TT_ICLASS
      __fpga_copy_class(dest, obj)
      return
    end
    if t == 9 || t == 10 # L:TT_CLASS L:TT_MODULE
      __fpga_copy_class(dest, obj)
      __fpga_iv_copy(dest, obj) # 名前 (__classname__) は C_NAME の欄なので写さない (D04)
      __fpga_const_flags_copy(__fpga_addr(dest), __fpga_addr(obj))
      __fpga_st32(__fpga_addr(dest) + 24, 0) # L:C_NAME
      __fpga_st32(__fpga_addr(dest) + 28, 0) # L:C_OUTER
    end
    __fpga_iv_copy(dest, obj) if t == 8 || t == 11 || t == 12 || t == 13 || t == 14 # L:TT_OBJECT L:TT_SCLASS L:TT_HASH L:TT_CDATA L:TT_EXCEPTION
    if t == 14 # L:TT_EXCEPTION the message and the backtrace live outside the instance variables
      d = __fpga_addr(dest)
      s = __fpga_addr(obj)
      __fpga_st32(d + 8, __fpga_ld32(s + 8)) # L:EX_MESG
      __fpga_st32(d + 12, __fpga_ld32(s + 12)) # L:EX_BACKTRACE
      __fpga_field_write_barrier(d, __fpga_ld32(d + 8)) # L:EX_MESG
      __fpga_field_write_barrier(d, __fpga_ld32(d + 12)) # L:EX_BACKTRACE
    end
    __fpga_copy(__fpga_addr(dest) + 8, __fpga_addr(obj) + 8, 12) if t == 23 # L:TT_ISTRUCT L:ISTRUCT_DATA mrb_istruct_copy (ISTRUCT_DATA_SIZE)
    __fpga_iv_copy(dest, obj) unless __fpga_iv_p(obj) # 枠の無い型は側の表の entry を写す (mrb_obj_iv_slot_p)
    if __fpga_func_basic_p(dest, __fpga_addr(hook), Kernel) == false # mrb_obj_init_dup
      __fpga_sendv(dest, hook, [obj], nil, true) # mrb_funcall_argv (private も呼ぶ)
    elsif __fpga_func_basic_p(dest, __fpga_addr(:initialize_copy), Kernel) == false # mrb_obj_init_copy
      __fpga_sendv(dest, :initialize_copy, [obj], nil, true) # mrb_funcall_argv
    end
  end

  # MakeID: 番地 (即値は値) と tt の xor
  # C: src/etc.c mrb_obj_id
  def __fpga_obj_id(obj)
    t = __fpga_tag(obj)
    return __fpga_xor(4, 0) if t == 0 # L:TAG_NIL MakeID(4, MRB_TT_FALSE)
    return __fpga_xor(0, 0) if t == 1 # L:TAG_FALSE MakeID(0, MRB_TT_FALSE)
    return __fpga_xor(2, 1) if t == 2 # L:TAG_TRUE MakeID(2, MRB_TT_TRUE)
    return __fpga_xor(__fpga_addr(obj), 2) if t == 4 # L:TAG_SYM MRB_TT_SYMBOL
    return __fpga_xor(obj, 6) if t == 3 # L:TAG_INT MRB_TT_INTEGER
    return __fpga_xor(__fpga_float_id(__fpga_int(obj)), 5) if t == 5 # L:TAG_FLOAT MakeID(mrb_float_id(f), MRB_TT_FLOAT)
    __fpga_xor(__fpga_addr(obj), __fpga_tt(__fpga_addr(obj)))
  end

  # 即値はそのまま。特異クラスがあればそれも凍らせる
  # C: src/kernel.c mrb_obj_freeze
  def __fpga_obj_freeze(obj)
    return obj unless __fpga_tag(obj) == 7 # L:TAG_OBJ mrb_immediate_p
    b = __fpga_addr(obj)
    unless __fpga_frozen_p(b)
      __fpga_st32(b + 4, __fpga_or(__fpga_ld32(b + 4), 2048)) # L:H_FLAGS L:H_FROZEN
      c = __fpga_ld32(b + 0) # L:H_CLASS
      __fpga_st32(c + 4, __fpga_or(__fpga_ld32(c + 4), 2048)) if __fpga_tt(c) == 11 # L:H_FLAGS L:H_FROZEN L:TT_SCLASS
    end
    obj
  end

  #: %a{place:microcode} (Integer o) -> bool
  # C: include/mruby/object.h mrb_frozen_p
  def __fpga_frozen_p(o)
    __fpga_and(__fpga_ld32(o + 4), 2048) > 0 # L:H_FLAGS L:H_FROZEN
  end

  # C: src/error.c mrb_check_frozen
  def __fpga_check_frozen(o)
    __fpga_raisef(FrozenError, "can't modify frozen %T", [__fpga_obj(o)]) if __fpga_frozen_p(o) # frozen_error
  end

  # 2 つのフレームが同じ本体のメソッドか: Ruby のメソッドは irep、C の関数 (像の中の Proc) は 0 どうしで、見つかったクラスも同じ
  # C: src/kernel.c same_method_p
  def __fpga_same_method_p(a, b)
    pa = __fpga_ld32(a + 8) # L:CI_PROC
    pb = __fpga_ld32(b + 8) # L:CI_PROC
    ia = pa >= __fpga_image(1085) ? __fpga_ld32(pa + 8) : 0 # L:IMG_heap_start L:P_BODY a->proc && !MRB_PROC_CFUNC_P(a->proc)
    ib = pb >= __fpga_image(1085) ? __fpga_ld32(pb + 8) : 0 # L:IMG_heap_start L:P_BODY
    ia == ib && __fpga_ci_tclass(a) == __fpga_ci_tclass(b)
  end

  # cur (メソッドのフレーム) の下に、同じメソッドが同じ受け手 (と引数。undef なら見ない) で積まれているか。名前は mid か cur の今の名前。
  # C の ci->n == 15 (引数を配列に詰めた C の関数) は、firmware の def では OP_ENTER がほどいた後なので見ない
  # C: src/kernel.c recursive_p
  def __fpga_recursive_p(cur, mid, obj1, obj2)
    base = __fpga_ld32(__fpga_image(0) + 16) # L:IMG_c L:CTX_CIBASE
    cmid = __fpga_ld32(cur + 4) # L:CI_MID
    c = cur - 64 # L:CI_SIZE
    while c >= base
      m = __fpga_ld32(c + 4) # L:CI_MID
      if m == mid || m == cmid
        st = __fpga_ld32(c + 16) # L:CI_STACK
        s0 = __fpga_ldv(st)
        if __fpga_tag(obj1) == __fpga_tag(s0) && __fpga_int(obj1) == __fpga_int(s0) && __fpga_same_method_p(c, cur) # mrb_obj_eq
          return true if __fpga_tag(obj2) == 6 # L:TAG_UNDEF
          s1 = __fpga_ldv(st + 16) # L:VALUE
          return true if __fpga_tag(obj2) == __fpga_tag(s1) && __fpga_int(obj2) == __fpga_int(s1)
        end
      end
      c -= 64 # L:CI_SIZE
    end
    false
  end

  # ci は C の関数の ci (firmware の def のフレーム)
  # C: src/kernel.c mrb_recursive_method_p
  def __fpga_recursive_method_p(ci, mid, obj1, obj2)
    __fpga_recursive_p(ci, mid, obj1, __fpga_tag(obj2) == 0 ? __fpga_undef : obj2) # L:TAG_NIL
  end

  # C: src/kernel.c mrb_recursive_func_p
  def __fpga_recursive_func_p(ci, mid, obj1, obj2)
    __fpga_recursive_p(ci, mid, obj1, __fpga_tag(obj2) == 0 ? __fpga_undef : obj2) # L:TAG_NIL
  end

  # 同じものか、Integer / Float / String は型と値、ほかは eql? (Kernel#eql? のままなら偽)
  # C: src/object.c mrb_eql
  def __fpga_eql(obj1, obj2)
    return true if __fpga_tag(obj1) == __fpga_tag(obj2) && __fpga_int(obj1) == __fpga_int(obj2) # mrb_obj_eq
    t = __fpga_tag(obj1)
    if t == 3 # L:TAG_INT
      return false unless __fpga_tag(obj2) == 3 # L:TAG_INT
      return __fpga_int(obj1) == __fpga_int(obj2)
    elsif t == 5 # L:TAG_FLOAT
      return false unless __fpga_tag(obj2) == 5 # L:TAG_FLOAT
      return __fpga_float_eq(obj1, obj2)
    elsif t == 7 && __fpga_tt(__fpga_addr(obj1)) == 18 # L:TAG_OBJ L:TT_STRING
      return false unless __fpga_tag(obj2) == 7 && __fpga_tt(__fpga_addr(obj2)) == 18 # L:TAG_OBJ L:TT_STRING
      return __fpga_str_equal(obj1, obj2)
    end
    return false if __fpga_func_basic_p(obj1, __fpga_addr(:eql?), Kernel) # mrb_obj_equal_m
    obj1.eql?(obj2) ? true : false
  end

  # double の == (soft-float の __eqdf2): ビットが同じ (NaN を除く) か、両方とも ±0
  # C: none (D17)
  def __fpga_float_eq(a, b)
    x = __fpga_int(a)
    y = __fpga_int(b)
    nan_x = __fpga_and(x, 9218868437227405312) == 9218868437227405312 && __fpga_and(x, 4503599627370495) > 0 # 指数が全部 1 で仮数が 0 でない
    return false if nan_x
    return true if x == y
    __fpga_and(x, 9223372036854775807) == 0 && __fpga_and(y, 9223372036854775807) == 0
  end

  # C の中で == が決まるか: 1 真、0 偽、-1 は == が Ruby (VM で送る)
  # C: src/object.c mrb_equal_in_c
  def __fpga_equal_in_c(obj1, obj2)
    return 1 if __fpga_tag(obj1) == __fpga_tag(obj2) && __fpga_int(obj1) == __fpga_int(obj2) # mrb_obj_eq
    t1 = __fpga_tag(obj1)
    t2 = __fpga_tag(obj2)
    return 0 if t1 == 3 && t2 == 3 && __fpga_and(__fpga_image(1095), 16) == 0 # L:TAG_INT L:IMG_bop_redefined MRB_BOP_INTEGER(MRB_BOP_EQ)
    return __fpga_int_float_cmp(obj1, __fpga_int(obj2)) == 0 ? 1 : 0 if t1 == 3 && t2 == 5 # L:TAG_INT L:TAG_FLOAT
    return __fpga_int_float_cmp(obj2, __fpga_int(obj1)) == 0 ? 1 : 0 if t1 == 5 && t2 == 3 # L:TAG_FLOAT L:TAG_INT
    return 0 if t1 == 4 && t2 == 4 && __fpga_and(__fpga_image(1095), 262144) == 0 # L:TAG_SYM L:IMG_bop_redefined MRB_BOP_SYMBOL_EQ
    m = __fpga_and(__fpga_search(__fpga_addr(__fpga_class_of(obj1)), __fpga_addr(:==)), -4) # L:VIS_MASK (~3)
    return -1 if m == 0 || m >= __fpga_image(1085) # L:IMG_heap_start 像の外の Proc は Ruby のメソッド (MRB_METHOD_CFUNC_P でない)
    return 0 if m == __fpga_and(__fpga_search(__fpga_addr(BasicObject), __fpga_addr(:==)), -4) # L:VIS_MASK (~3) mrb_obj_equal_m
    __fpga_sendv(obj1, :==, [obj2], nil, true) ? 1 : 0 # mrb_funcall_argv
  end
end

module Kernel
  # C: src/object.c mrb_any_to_s
  def to_s
    __fpga_any_to_s(self)
  end

  # iv のある普通のオブジェクトで to_s が Kernel のものなら "#<C:0x.. @a=1>"、ほかは to_s と同じ形
  # C: src/kernel.c mrb_obj_inspect
  def inspect
    if __fpga_tag(self) == 7 && __fpga_tt(__fpga_addr(self)) == 8 && __fpga_func_basic_p(self, __fpga_addr(:to_s), Kernel) # L:TAG_OBJ L:TT_OBJECT
      s = __fpga_inspect_ivs(__fpga_ld32(__fpga_image(0) + 12), self) # L:IMG_c L:CTX_CI mrb->c->ci
      return s unless __fpga_tag(s) == 0 # L:TAG_NIL
    end
    __fpga_any_to_s(self)
  end

  # Kernel#dup (kernel.c の MRB_MT_ENTRY は mrb_obj_dup そのもの)
  # C: src/class.c mrb_obj_dup
  def dup
    __fpga_obj_dup(self)
  end

  # C: src/class.c mrb_obj_dup
  def __fpga_obj_dup(obj)
    return obj unless __fpga_tag(obj) == 7 # L:TAG_OBJ copy_is_self_p (Integer と Float はいつも即値)
    __fpga_raise(TypeError, "can't dup singleton class") if __fpga_tt(__fpga_addr(obj)) == 11 # L:TT_SCLASS
    d = __fpga_obj(__fpga_slot(__fpga_addr(__fpga_obj_class(obj)), __fpga_tt(__fpga_addr(obj))))
    __fpga_init_copy(d, obj, :initialize_dup)
    d
  end

  # === は == (NaN の Float は偽)
  # C: src/kernel.c mrb_eqq_m
  def ===(arg)
    if __fpga_tag(self) == 5 # L:TAG_FLOAT
      x = __fpga_int(self)
      return false if __fpga_and(x, 9218868437227405312) == 9218868437227405312 && __fpga_and(x, 4503599627370495) > 0 # isnan
    end
    __fpga_equal(self, arg)
  end

  # rescue *list と when *list の中身: 自分 (配列か to_a) の要素のどれかが v と === か
  # C: src/kernel.c mrb_obj_ceqq
  def __case_eqq(v)
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI mrb->c->ci
    __fpga_st32(ci + 4, 0) # L:CI_MID mrb->c->ci->mid = 0
    if __fpga_tag(self) == 7 && __fpga_tt(__fpga_addr(self)) == 17 # L:TAG_OBJ L:TT_ARRAY
      ary = self
    elsif __fpga_tag(self) == 0 # L:TAG_NIL
      return false
    elsif __fpga_search(__fpga_addr(__fpga_class_of(self)), __fpga_addr(:to_a)) == 0 # mrb_respond_to
      return (self === v) ? true : false
    else
      ary = to_a
      return self === v if __fpga_tag(ary) == 0 # L:TAG_NIL
      __fpga_ensure_array_type(ary)
    end
    len = __fpga_alen(ary)
    i = 0
    while i < len && i < __fpga_alen(ary)
      return true if __fpga_aref(ary, i) === v
      i += 1
    end
    false
  end

  # C: src/kernel.c mrb_obj_hash
  def hash
    __fpga_obj_id(self)
  end

  # C: src/kernel.c mrb_obj_equal_m
  def eql?(obj)
    __fpga_tag(self) == __fpga_tag(obj) && __fpga_int(self) == __fpga_int(obj) # mrb_obj_equal
  end

  # C: src/kernel.c mrb_obj_freeze
  def freeze
    __fpga_obj_freeze(self)
  end

  # C: src/kernel.c mrb_obj_frozen
  def frozen?
    __fpga_tag(self) == 7 ? __fpga_frozen_p(__fpga_addr(self)) : true # L:TAG_OBJ mrb_immediate_p
  end

  # mrblib の Ruby のメソッド (gsub! など) が先頭で呼ぶ。MRB_MT_PRIVATE の印は付けない。error.c の mrb_check_frozen_value を含む
  # C: src/kernel.c obj_check_frozen
  def __check_frozen
    if __fpga_tag(self) == 7 # L:TAG_OBJ mrb_immediate_p
      __fpga_check_frozen(__fpga_addr(self))
    else
      __fpga_raisef(FrozenError, "can't modify frozen %T", [self]) # frozen_error
    end
    nil
  end

  # C: src/kernel.c mrb_obj_init_copy
  def initialize_copy(orig)
    __fpga_obj_init_copy(self, orig)
  end

  # C: src/kernel.c mrb_obj_init_copy
  def __fpga_obj_init_copy(obj, orig)
    return obj if __fpga_tag(orig) == __fpga_tag(obj) && __fpga_int(orig) == __fpga_int(obj) # mrb_obj_equal
    same = __fpga_tag(orig) == __fpga_tag(obj) && __fpga_addr(__fpga_obj_class(orig)) == __fpga_addr(__fpga_obj_class(obj))
    same = __fpga_tt(__fpga_addr(orig)) == __fpga_tt(__fpga_addr(obj)) if same && __fpga_tag(obj) == 7 # L:TAG_OBJ mrb_type
    __fpga_raise(TypeError, "initialize_copy should take same class object") unless same
    obj
  end

  # dup と clone が写しに送る。クラスが 2 つを見分けられるように別の名前で、どちらも initialize_copy を呼ぶ
  # C: src/kernel.c mrb_obj_init_dup
  def initialize_dup(orig)
    __fpga_sendv(self, :initialize_copy, [orig], nil, true) # mrb_funcall_argv
    self
  end

  alias initialize_clone initialize_dup # kernel.c は 2 つに同じ関数 mrb_obj_init_dup を置く
end

class BasicObject
  # C: src/class.c mrb_obj_id_m
  def __id__
    __fpga_obj_id(self)
  end
end

class NilClass
  # C: mrbgems/mruby-object-ext/src/object.c nil_to_a
  def to_a
    []
  end

  # C: mrbgems/mruby-object-ext/src/object.c nil_to_h
  def to_h
    __fpga_hash_new
  end

  # C: mrbgems/mruby-object-ext/src/object.c nil_to_i
  def to_i
    0
  end

  # C: mrbgems/mruby-object-ext/src/object.c nil_to_f
  def to_f
    0.0
  end

  # frozen の空文字列 (mrb_str_new_frozen)。MRB_STR_CODERANGE の印は持たない (string.rb の utf8 の検査は毎回歩く)
  # C: src/object.c mrb_nil_to_s
  def to_s
    __fpga_obj_freeze("")
  end

  # C: src/object.c false_and
  def &(obj2)
    false
  end

  # C: src/object.c false_xor
  def ^(obj2)
    obj2 ? true : false
  end

  # C: src/object.c nil_match
  def =~(obj2)
    nil
  end

  # C: src/object.c nil_inspect
  def inspect
    "nil"
  end

  # C: src/object.c mrb_true
  def nil?
    true
  end

  # C: src/object.c false_or
  def |(obj2)
    obj2 ? true : false
  end
end

class TrueClass
  # C: src/object.c true_and
  def &(obj2)
    obj2 ? true : false
  end

  # C: src/object.c true_xor
  def ^(obj2)
    obj2 ? false : true
  end

  # C: src/object.c mrb_true_to_s
  def to_s
    __fpga_obj_freeze("true") # mrb_str_new_lit_frozen
  end

  alias inspect to_s # object.c は to_s と inspect に同じ関数 mrb_true_to_s を置く

  # C: src/object.c true_or
  def |(obj2)
    true
  end
end

class FalseClass
  # C: src/object.c false_and
  def &(obj2)
    false
  end

  # C: src/object.c false_xor
  def ^(obj2)
    obj2 ? true : false
  end

  # C: src/object.c mrb_false_to_s
  def to_s
    __fpga_obj_freeze("false") # mrb_str_new_lit_frozen
  end

  alias inspect to_s # object.c は to_s と inspect に同じ関数 mrb_false_to_s を置く

  # C: src/object.c false_or
  def |(obj2)
    obj2 ? true : false
  end
end

class Module
  # C: src/class.c mrb_mod_to_s
  def inspect
    __fpga_mod_to_s(self)
  end

  # C: src/class.c mrb_mod_eqq
  def ===(obj)
    __fpga_kind_of(obj, self)
  end

  # C: src/class.c mrb_mod_include_p
  def include?(mod2)
    __fpga_raisef(TypeError, "%v is not class/module", [mod2]) unless __fpga_tag(mod2) == 7 && __fpga_class_p(__fpga_addr(mod2)) # L:TAG_OBJ mrb_get_args の C (ensure_class_type)
    __fpga_raisef(TypeError, "wrong argument type %v (expected Module)", [__fpga_obj_class(mod2)]) unless __fpga_tt(__fpga_addr(mod2)) == 10 # L:TT_MODULE mrb_check_type
    c = __fpga_addr(self)
    m = __fpga_addr(mod2)
    while c > 0
      return true if __fpga_tt(c) == 15 && __fpga_ld32(c + 0) == m # L:TT_ICLASS L:H_CLASS iclass の c は module
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    false
  end
end

class Object
  # --- データのオブジェクト (src/etc.c)。type は mrb_data_type の番号 (C は構造体の番地、D108)
  # C: src/etc.c mrb_data_object_alloc
  def __fpga_data_object_alloc(klass, ptr, type)
    data = __fpga_slot(klass, 13) # L:TT_CDATA MRB_OBJ_ALLOC(mrb, MRB_TT_CDATA, klass)
    __fpga_st32(data + 12, ptr) # L:D_DATA
    __fpga_st32(data + 8, type) # L:D_TYPE
    data
  end

  # C: src/etc.c mrb_data_check_type
  def __fpga_data_check_type(obj, type)
    __fpga_check_type_data(obj) unless __fpga_tag(obj) == 7 && __fpga_tt(__fpga_addr(obj)) == 13 # L:TAG_OBJ L:TT_CDATA mrb_data_p
    t2 = __fpga_ld32(__fpga_addr(obj) + 8) # L:D_TYPE
    return if t2 == type
    if t2 > 0
      __fpga_raisef(TypeError, "wrong argument type %s (expected %s)", [__fpga_data_struct_name(t2), __fpga_data_struct_name(type)])
    else
      __fpga_raisef(TypeError, "uninitialized %t (expected %s)", [obj, __fpga_data_struct_name(type)])
    end
  end

  # Task の物でない、data が別の型の時は 0 (NULL)
  # C: src/etc.c mrb_data_check_get_ptr
  def __fpga_data_check_get_ptr(obj, type)
    return 0 unless __fpga_tag(obj) == 7 && __fpga_tt(__fpga_addr(obj)) == 13 # L:TAG_OBJ L:TT_CDATA mrb_data_p
    return 0 unless __fpga_ld32(__fpga_addr(obj) + 8) == type # L:D_TYPE
    __fpga_ld32(__fpga_addr(obj) + 12) # L:D_DATA DATA_PTR
  end

  # C: src/etc.c mrb_data_get_ptr
  def __fpga_data_get_ptr(obj, type)
    __fpga_data_check_type(obj, type)
    __fpga_ld32(__fpga_addr(obj) + 12) # L:D_DATA DATA_PTR
  end

  # mrb_check_type(x, MRB_TT_CDATA)
  # C: src/object.c mrb_check_type
  def __fpga_check_type_data(x)
    t = __fpga_tag(x)
    if t == 0 # L:TAG_NIL
      ename = "nil"
    elsif t == 3 # L:TAG_INT
      ename = "Integer"
    elsif t == 4 # L:TAG_SYM
      ename = "Symbol"
    elsif t < 7 # L:TAG_OBJ mrb_immediate_p
      ename = __fpga_obj_as_string(x)
    else
      ename = __fpga_mod_to_s(__fpga_obj_class(x)) # mrb_obj_classname
    end
    __fpga_raisef(TypeError, "wrong argument type %S (expected C data)", [ename])
  end

  # mrb_data_type の struct_name を番号で (D108)
  # C: none (D108)
  def __fpga_data_struct_name(type)
    return "ENV" if type == 1 # L:DATA_TYPE_ENV mrb_env_type
    return "Task" if type == 2 # L:DATA_TYPE_TASK mrb_task_type
    return "Task::Queue" if type == 3 # L:DATA_TYPE_TASK_QUEUE mrb_task_queue_type
    return "Time" if type == 4 # L:DATA_TYPE_TIME mrb_time_type
    return "TimeMethods" if type == 5 # L:DATA_TYPE_TIME_METHODS mrb_time_methods_type
    return "picorb_regexp" if type == 6 # L:DATA_TYPE_REGEXP regexp_type
    return "picorb_match_data" if type == 7 # L:DATA_TYPE_MATCH_DATA match_data_type
    return "gv_virtual" if type == 8 # L:DATA_TYPE_GV_VIRTUAL gv_virtual_type
    ""
  end

  # mrb_data_type の dfree を番号で (D108)
  # C: none (D108)
  def __fpga_data_dfree(type, ptr)
    __fpga_env_free(ptr) if type == 1 # L:DATA_TYPE_ENV mrb_env_free
    __fpga_task_free(ptr) if type == 2 # L:DATA_TYPE_TASK mrb_task_free
    __fpga_free(ptr) if type == 3 # L:DATA_TYPE_TASK_QUEUE mrb_task_queue_free
    __fpga_time_free(ptr) if type == 4 || type == 5 # L:DATA_TYPE_TIME L:DATA_TYPE_TIME_METHODS mrb_time_free
    __fpga_regexp_free(ptr) if type == 6 # L:DATA_TYPE_REGEXP regexp_free
    __fpga_match_data_free(ptr) if type == 7 # L:DATA_TYPE_MATCH_DATA match_data_free
    __fpga_free(ptr) if type == 8 # L:DATA_TYPE_GV_VIRTUAL gv_virtual_free
  end
end
