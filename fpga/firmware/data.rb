# mruby-data (src/data.c) の C。Data の値は MRB_TT_STRUCT の物で、欄は RArray と同じ (A_LEN、A_CAPA、A_PTR)。
# Data.define が作るクラスの new、members、読み出しのメソッドは、C の関数の値として firmware の def を写して置く (D10)。
# 5 番目からの読み出し (C は添字を env に持つ cfunc の Proc) は、呼ばれた名前から添字を引く (D179)

class Object
  # C: mrbgems/mruby-data/src/data.c data_corrupted
  def __fpga_data_corrupted
    __fpga_raise(TypeError, "corrupted data")
  end

  # c (番地) か親の __members__ (Symbol の配列)
  # C: mrbgems/mruby-data/src/data.c data_s_members
  def __fpga_data_s_members(c)
    sclass = __fpga_addr(Data) # data_class
    while true
      mem = __fpga_iv_get(__fpga_obj(c), __fpga_addr(:__members__))
      unless __fpga_tag(mem) == 0 # L:TAG_NIL
        __fpga_data_corrupted unless __fpga_tag(mem) == 7 && __fpga_tt(__fpga_addr(mem)) == 17 # L:TAG_OBJ L:TT_ARRAY
        return mem
      end
      c = __fpga_ld32(c + 8) # L:C_SUPER
      __fpga_raise(TypeError, "uninitialized data") if c == sclass || c == 0
    end
  end

  # C: mrbgems/mruby-data/src/data.c data_members
  def __fpga_data_members(obj)
    __fpga_data_corrupted unless __fpga_tag(obj) == 7 && __fpga_tt(__fpga_addr(obj)) == 22 # L:TAG_OBJ L:TT_STRUCT data_p
    members = __fpga_data_s_members(__fpga_addr(__fpga_obj_class(obj)))
    unless __fpga_alen(obj) == __fpga_alen(members)
      __fpga_raisef(TypeError, "data size differs (%i required %i given)", [__fpga_alen(members), __fpga_alen(obj)])
    end
    members
  end

  # C: mrbgems/mruby-data/src/data.c data_ref
  def __fpga_data_ref(obj, i)
    a = __fpga_addr(obj)
    ptr = __fpga_ld32(a + 16) # L:A_PTR
    return nil if ptr == 0 || __fpga_ld32(a + 8) <= i # L:A_LEN
    __fpga_ldv(ptr + i * 16) # L:VALUE
  end

  # C: mrbgems/mruby-data/src/data.c data_ref_0
  def __fpga_data_ref_0
    __fpga_data_ref(self, 0)
  end

  # C: mrbgems/mruby-data/src/data.c data_ref_1
  def __fpga_data_ref_1
    __fpga_data_ref(self, 1)
  end

  # C: mrbgems/mruby-data/src/data.c data_ref_2
  def __fpga_data_ref_2
    __fpga_data_ref(self, 2)
  end

  # C: mrbgems/mruby-data/src/data.c data_ref_3
  def __fpga_data_ref_3
    __fpga_data_ref(self, 3)
  end

  # 5 番目からの読み出し。C は添字を Proc の env に持つ (mrb_proc_new_cfunc_with_env)。firmware は Proc の env を持つ C の関数を
  # 作れないので、呼ばれた名前 (ci->mid) を members から探して添字にする (D179)。見つからなければ nil
  # C: mrbgems/mruby-data/src/data.c mrb_data_ref (D179)
  def __fpga_data_ref_mid
    mid = __fpga_ld32(__fpga_ld32(__fpga_image(0) + 12) + 4) # L:IMG_c L:CTX_CI L:CI_MID mrb->c->ci->mid
    members = __fpga_data_s_members(__fpga_addr(__fpga_obj_class(self)))
    i = 0
    while i < __fpga_alen(members)
      return __fpga_data_ref(self, i) if __fpga_addr(__fpga_aref(members, i)) == mid
      i += 1
    end
    nil
  end

  # C: mrbgems/mruby-data/src/data.c make_data_define_accessors
  def __fpga_data_define_accessors(members, c)
    len = __fpga_alen(members)
    ai = __fpga_gc_arena_save
    i = 0
    while i < len
      id = __fpga_addr(__fpga_aref(members, i)) # mrb_symbol
      name = i == 0 ? :__fpga_data_ref_0 : (i == 1 ? :__fpga_data_ref_1 : (i == 2 ? :__fpga_data_ref_2 : (i == 3 ? :__fpga_data_ref_3 : :__fpga_data_ref_mid))) # aref[i] か mrb_data_ref
      m = __fpga_search(__fpga_image(5), __fpga_addr(name)) # L:IMG_object_class
      __fpga_define(c, id, __fpga_and(m, -4), 0) # L:VIS_MASK (~3) L:VIS_PUBLIC mrb_define_method_id / mrb_define_method_raw
      __fpga_gc_arena_restore(ai) if i >= 4 # DATA_DIRECT_REF_MAX
      i += 1
    end
  end

  # C: mrbgems/mruby-data/src/data.c data_store
  def __fpga_data_store(data, n, vals)
    __fpga_ary_resize(data, n)
    i = 0
    while i < n
      __fpga_ary_set(data, i, __fpga_aref(vals, i))
      i += 1
    end
    __fpga_obj_freeze(data)
  end

  # C: mrbgems/mruby-data/src/data.c data_alloc
  def __fpga_data_alloc(c, n, vals)
    data = __fpga_obj(__fpga_slot(c, 22)) # L:TT_STRUCT MRB_OBJ_ALLOC(mrb, MRB_TT_STRUCT, c)
    __fpga_data_store(data, n, vals)
    data
  end

  # mrb_get_args の ":" (mrb_kwargs の table は members、required 個は無ければ "missing keyword")。値の配列を返す (無い任意の鍵は undef)。
  # rest は無いので、残った鍵は "unknown keyword"
  # C: src/class.c mrb_get_args
  def __fpga_data_get_kwargs(kw, members, required)
    ksrc = __fpga_tag(kw) == 0 ? __fpga_hash_new : kw # mrb_hash_p(kdict) ? kdict : mrb_hash_new(mrb)
    n = __fpga_alen(members)
    vals = []
    i = 0
    while i < n
      k = __fpga_aref(members, i)
      if __fpga_hash_key_p(ksrc, k)
        __fpga_ary_push(vals, __fpga_hash_delete_key(ksrc, k))
      else
        __fpga_raisef(ArgumentError, "missing keyword: %n", [k]) if i < required
        __fpga_ary_push(vals, __fpga_undef)
      end
      i += 1
    end
    __fpga_raisef(ArgumentError, "unknown keyword: %v", [__fpga_hash_first_key(ksrc)]) unless __fpga_h_size(__fpga_addr(ksrc)) == 0
    vals
  end

  # Data.define のクラスの new。initialize が上書きされていれば、引数を members の順の鍵の Hash にして __init_with_kw へ。
  # ci->kw (キーワードを渡された) は、受けた **kw が空でないことで見る
  # C: mrbgems/mruby-data/src/data.c mrb_data_new
  def __fpga_data_s_new(*args, **kw)
    c = __fpga_addr(self)
    members = __fpga_data_s_members(c)
    n = __fpga_alen(members)
    data = __fpga_obj(__fpga_slot(c, 22)) # L:TT_STRUCT MRB_OBJ_ALLOC(mrb, MRB_TT_STRUCT, c)
    unless __fpga_func_basic_p(data, __fpga_addr(:initialize), Data) # mrb_func_basic_p(..., mrb_data_initialize)
      argc = __fpga_alen(args) # mrb_get_args "*:"
      __fpga_raisef(ArgumentError, "wrong number of arguments (given %i, expected 0..%i)", [argc, n]) if argc > n
      hash = __fpga_hash_new_capa(n)
      i = 0
      while i < argc
        __fpga_hash_set(hash, __fpga_aref(members, i), __fpga_aref(args, i))
        i += 1
      end
      __fpga_hash_merge(hash, kw) unless __fpga_h_size(__fpga_addr(kw)) == 0
      __fpga_sendv(data, :__init_with_kw, [hash], nil, true) # mrb_funcall_argv
      return data
    end
    if __fpga_h_size(__fpga_addr(kw)) > 0 # mrb->c->ci->kw
      __fpga_raise_argnum(__fpga_alen(args), 0, 0) if __fpga_alen(args) > 0 # mrb_get_args の ":" に位置の引数
      vals = __fpga_data_get_kwargs(kw, members, n)
    else
      __fpga_raise(ArgumentError, "wrong number of arguments") unless n == __fpga_alen(args)
      vals = args
    end
    __fpga_data_store(data, n, vals)
    data
  end

  # Data.define のクラスの members
  # C: mrbgems/mruby-data/src/data.c mrb_data_s_members
  def __fpga_data_s_members_m
    members = __fpga_data_s_members(__fpga_addr(self))
    __fpga_ary_subseq(members, 0, __fpga_alen(members)) # mrb_ary_dup
  end

  # C: mrbgems/mruby-data/src/data.c make_data_class
  def __fpga_make_data_class(members, klass)
    c = __fpga_class_new(klass, 0, 0) # mrb_class_new (Data の子は継げる)
    __fpga_st32(c + 4, __fpga_or(__fpga_and(__fpga_ld32(c + 4), -126977), __fpga_shl(22, 12))) # L:H_FLAGS L:TT_STRUCT L:H_FLAGS_SHIFT MRB_SET_INSTANCE_TT と MRB_DEFINE_ALLOCATOR (~(31 << 12))
    meta = __fpga_ld32(c + 0) # L:H_CLASS
    __fpga_undef_method(meta, __fpga_addr(:define)) # mrb_undef_class_method(mrb, c, "define")
    __fpga_define(meta, __fpga_addr(:new), __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(:__fpga_data_s_new)), -4), 0) # L:IMG_object_class L:VIS_MASK (~3) L:VIS_PUBLIC
    __fpga_define(meta, __fpga_addr(:members), __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(:__fpga_data_s_members_m)), -4), 0) # L:IMG_object_class L:VIS_MASK (~3) L:VIS_PUBLIC
    __fpga_data_define_accessors(members, c)
    data = __fpga_obj(c)
    __fpga_iv_set(data, __fpga_addr(:__members__), members)
    data
  end

  # 鍵 (Symbol か String) の members の中の位置。無い名前は -1
  # C: mrbgems/mruby-data/src/data.c data_pos
  def __fpga_data_pos(obj, key)
    if __fpga_tag(key) == 4 # L:TAG_SYM
      id = __fpga_addr(key)
    elsif __fpga_tag(key) == 7 && __fpga_tt(__fpga_addr(key)) == 18 # L:TAG_OBJ L:TT_STRING
      id = __fpga_intern_copy(__fpga_ld32(__fpga_addr(key) + 16), __fpga_ld32(__fpga_addr(key) + 8)) # L:S_PTR L:S_LEN mrb_intern_check_str (D162 と同じく無い名前も作る)
    else
      __fpga_raisef(TypeError, "%!v is not a symbol nor a string", [key])
    end
    members = __fpga_data_members(obj)
    i = 0
    while i < __fpga_alen(members)
      m = __fpga_aref(members, i)
      return i if __fpga_tag(m) == 4 && __fpga_addr(m) == id # L:TAG_SYM
      i += 1
    end
    -1
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_to_h
  def __fpga_data_to_h(obj)
    members = __fpga_data_members(obj)
    len = __fpga_alen(members)
    ret = __fpga_hash_new_capa(len)
    i = 0
    while i < len
      __fpga_hash_set(ret, __fpga_aref(members, i), __fpga_aref(obj, i))
      i += 1
    end
    ret
  end
end

class Data
  # members (Symbol か String) の配列を __members__ に持つクラスを作る。配列は ObjectSpace から隠す
  # C: mrbgems/mruby-data/src/data.c mrb_data_s_def
  def self.define(*args, &b)
    argc = __fpga_alen(args)
    rest = __fpga_ary_subseq(args, 0, argc) # mrb_ary_new_from_values
    __fpga_st32(__fpga_addr(rest) + 0, 0) # L:H_CLASS hide from ObjectSpace.each_object
    i = 0
    while i < argc
      __fpga_ary_set(rest, i, __fpga_mkval(4, __fpga_obj_to_sym(__fpga_aref(rest, i)))) # L:TAG_SYM
      i += 1
    end
    len = __fpga_alen(rest)
    i = 0
    while i < len # check member duplication
      sym = __fpga_addr(__fpga_aref(rest, i))
      j = i + 1
      while j < len
        __fpga_raisef(ArgumentError, "duplicate member: %n", [__fpga_mkval(4, sym)]) if sym == __fpga_addr(__fpga_aref(rest, j)) # L:TAG_SYM
        j += 1
      end
      i += 1
    end
    data = __fpga_make_data_class(rest, __fpga_addr(self))
    __fpga_yield_with_class(b, [data], data, __fpga_addr(data)) unless __fpga_tag(b) == 0 # L:TAG_NIL mrb_yield_with_class
    data
  end

  # members を全部、必ずのキーワードで受ける (CRuby と同じ)
  # C: mrbgems/mruby-data/src/data.c mrb_data_initialize
  def initialize(*args, **kw)
    members = __fpga_data_s_members(__fpga_addr(__fpga_obj_class(self))) # self は大きさがまだ無いので、クラスから (長さを見ない)
    n = __fpga_alen(members)
    __fpga_raise_argnum(__fpga_alen(args), 0, 0) if __fpga_alen(args) > 0 # mrb_get_args の ":" に位置の引数
    vals = __fpga_data_get_kwargs(kw, members, n)
    __fpga_ary_resize(self, n)
    i = 0
    while i < n
      __fpga_ary_set(self, i, __fpga_aref(vals, i))
      i += 1
    end
    __fpga_obj_freeze(self)
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_init_copy
  def initialize_copy(*args)
    __fpga_check_argc(args, 1, 1) # mrb_get_arg1
    s = __fpga_aref(args, 0)
    return self if __fpga_tag(s) == 7 && __fpga_addr(s) == __fpga_addr(self) # L:TAG_OBJ mrb_obj_equal
    __fpga_raise(TypeError, "wrong argument class") unless __fpga_tag(s) == 7 && __fpga_addr(__fpga_obj_class(s)) == __fpga_addr(__fpga_obj_class(self)) # L:TAG_OBJ mrb_obj_is_instance_of
    __fpga_data_corrupted unless __fpga_tt(__fpga_addr(s)) == 22 # L:TT_STRUCT data_p
    __fpga_ary_replace(self, s)
    __fpga_obj_freeze(self)
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_equal
  def ==(s2)
    return true if __fpga_tag(s2) == 7 && __fpga_addr(s2) == __fpga_addr(self) # L:TAG_OBJ mrb_obj_equal
    return false unless __fpga_addr(__fpga_obj_class(self)) == __fpga_addr(__fpga_obj_class(s2))
    return false unless __fpga_alen(self) == __fpga_alen(s2)
    len = __fpga_alen(self)
    ai = __fpga_gc_arena_save
    i = 0
    while i < len
      return false unless __fpga_equal(__fpga_aref(self, i), __fpga_aref(s2, i))
      __fpga_gc_arena_restore(ai)
      i += 1
    end
    true
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_eql
  def eql?(s2)
    return true if __fpga_tag(s2) == 7 && __fpga_addr(s2) == __fpga_addr(self) # L:TAG_OBJ mrb_obj_equal
    return false unless __fpga_addr(__fpga_obj_class(self)) == __fpga_addr(__fpga_obj_class(s2))
    return false unless __fpga_alen(self) == __fpga_alen(s2)
    len = __fpga_alen(self)
    i = 0
    while i < len
      return false unless __fpga_eql(__fpga_aref(self, i), __fpga_aref(s2, i))
      i += 1
    end
    true
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_members
  def members
    members = __fpga_data_s_members(__fpga_addr(__fpga_obj_class(self)))
    __fpga_ary_subseq(members, 0, __fpga_alen(members)) # mrb_data_s_members の mrb_ary_dup
  end

  # 位置の引数は受けない。キーワードが無ければ self (CRuby と同じ)。渡されない members は今の値
  # C: mrbgems/mruby-data/src/data.c mrb_data_with
  def with(*args, **kw)
    c = __fpga_addr(__fpga_obj_class(self))
    members = __fpga_data_members(self)
    n = __fpga_alen(members)
    __fpga_raise_argnum(__fpga_alen(args), 0, 0) if __fpga_alen(args) > 0 # mrb_argnum_error
    return self if __fpga_h_size(__fpga_addr(kw)) == 0 # !mrb->c->ci->kw
    vals = __fpga_data_get_kwargs(kw, members, 0) # required=0
    i = 0
    while i < n
      __fpga_ary_set(vals, i, __fpga_aref(self, i)) if __fpga_tag(__fpga_aref(vals, i)) == 6 # L:TAG_UNDEF
      i += 1
    end
    __fpga_data_alloc(c, n, vals)
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_to_h
  def __to_h
    __fpga_data_to_h(self)
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_deconstruct
  def deconstruct
    __fpga_ary_subseq(self, 0, __fpga_alen(self)) # mrb_ary_new_from_values
  end

  # C: mrbgems/mruby-data/src/data.c mrb_data_deconstruct_keys
  def deconstruct_keys(keys)
    return __fpga_data_to_h(self) if __fpga_tag(keys) == 0 # L:TAG_NIL
    __fpga_raisef(TypeError, "wrong argument type %T (expected Array or nil)", [keys]) unless __fpga_tag(keys) == 7 && __fpga_tt(__fpga_addr(keys)) == 17 # L:TAG_OBJ L:TT_ARRAY
    klen = __fpga_alen(keys)
    return __fpga_hash_new if __fpga_alen(__fpga_data_members(self)) < klen
    ret = __fpga_hash_new_capa(klen)
    i = 0
    while i < klen
      key = __fpga_aref(keys, i)
      pos = __fpga_data_pos(self, key)
      break if pos < 0
      __fpga_hash_set(ret, key, __fpga_aref(self, pos))
      i += 1
    end
    ret
  end

  # "#<data クラスの名前 a=1, b=2>"。作りかけの文字列は ObjectSpace から隠す
  # C: mrbgems/mruby-data/src/data.c mrb_data_to_s
  def to_s
    members = __fpga_data_members(self)
    mlen = __fpga_alen(members)
    ret = "#<data "
    ai = __fpga_gc_arena_save
    __fpga_st32(__fpga_addr(ret) + 0, 0) # L:H_CLASS a member's inspect must not reach the string under construction
    cname = __fpga_class_path(__fpga_real(__fpga_addr(__fpga_class_of(self)))) # mrb_class_path(mrb_class_real(mrb_class(self)))
    unless __fpga_tag(cname) == 0 # L:TAG_NIL
      __fpga_str_cat_str(ret, cname)
      __fpga_str_cat_str(ret, " ") if mlen > 0
    end
    i = 0
    while i < mlen
      __fpga_str_cat_str(ret, ", ") if i > 0
      __fpga_str_cat_str(ret, __fpga_sym_str(__fpga_addr(__fpga_aref(members, i)))) # mrb_sym_name_len
      __fpga_str_cat_str(ret, "=")
      __fpga_str_cat_str(ret, __fpga_inspect(__fpga_aref(self, i)))
      __fpga_gc_arena_restore(ai)
      i += 1
    end
    __fpga_str_cat_str(ret, ">")
    __fpga_st32(__fpga_addr(ret) + 0, __fpga_image(9)) # L:H_CLASS L:IMG_string_class
    ret
  end

  alias inspect to_s # data.c は to_s と inspect に同じ関数 mrb_data_to_s を置く
end

class Object
  # Data.new は無い (mrb_undef_class_method_id(mrb, d, MRB_SYM(new)))
  # C: mrbgems/mruby-data/src/data.c mrb_mruby_data_gem_init
  def __fpga_init_data
    __fpga_undef_method(__fpga_ld32(__fpga_addr(Data) + 0), __fpga_addr(:new)) # L:H_CLASS
  end
end
