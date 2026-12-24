# mruby-metaprog (src/metaprog.c) の C のうち、class.rb と kernel.rb に無い物: メソッドの一覧、included_modules、
# define_singleton_method、可視性ごとの method_defined?、undefined_instance_methods、クラス変数、定数、Module.nesting、大域変数と iv の一覧。
# C の khash の集合 (st) は firmware の Hash (鍵は Symbol、値は数えるか) にする。並びは khash の順でなく、見た順 (D180)

class Object
  # 実行時の表 (C_MT) と ROM の表 (C_ROM) を、上の層 (C_MT) にある名前は ROM で辿らずに見る。fn の代わりに [名前, 値] を
  # keys と vals に足す (値はメソッド表の値: Proc の番地と可視性の bit、0 は undef)
  # C: src/class.c mrb_mt_foreach
  def __fpga_mt_each(c, keys, vals)
    t = __fpga_ld32(c + 12) # L:C_MT
    __fpga_mt_rows(t, 0, keys, vals)
    __fpga_mt_rows(__fpga_ld32(c + 16), t, keys, vals) # L:C_ROM 下の層 (上の層に同じ名前があれば隠される)
  end

  # C: src/class.c mrb_mt_foreach
  def __fpga_mt_rows(t, upper, keys, vals)
    return if t == 0
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    rows = __fpga_ld32(t + 8) # L:MT_ROWS
    k = 0
    while k < capa
      sym = __fpga_ld32(rows + k * 8) # L:MT_ENTRY
      unless sym == 4294967295 || __fpga_ld32(rows + k * 8 + 4) == 4 || (upper > 0 && __fpga_mt_get(upper, sym) >= 0) # L:MT_EMPTY L:MT_REMOVED MRB_MT_REMOVED_P、shadowed by a higher layer
        __fpga_ary_push(keys, sym)
        __fpga_ary_push(vals, __fpga_ld32(rows + k * 8 + 4))
      end
      k += 1
    end
  end

  # visibility: -1 は private でない物 (MT_NOPRIV)、ほかは VIS_PUBLIC / VIS_PRIVATE / VIS_PROTECTED。一番近い定義が決める
  # C: mrbgems/mruby-metaprog/src/metaprog.c method_entry_loop
  def __fpga_method_entry_loop(klass, set, visibility)
    keys = []
    vals = []
    __fpga_mt_each(klass, keys, vals)
    i = 0
    while i < __fpga_alen(keys)
      mid = __fpga_mkval(4, __fpga_aref(keys, i)) # L:TAG_SYM
      unless __fpga_hash_key_p(set, mid) # method_entry_i
        v = __fpga_aref(vals, i)
        vis = __fpga_and(v, 3) # L:VIS_MASK
        ok = visibility < 0 ? (vis == 1) == false : vis == visibility # L:VIS_PRIVATE vicheck
        __fpga_hash_set(set, mid, ok && v > 0) # !MRB_METHOD_UNDEF_P(m)
      end
      i += 1
    end
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_class_instance_method_list
  def __fpga_class_instance_method_list(recur, klass, flags)
    set = __fpga_hash_new # kh_init(st, mrb)
    if recur
      oldklass = 0
      while klass > 0 && (klass == oldklass) == false
        __fpga_method_entry_loop(klass, set, flags)
        oldklass = klass
        klass = __fpga_ld32(klass + 8) # L:C_SUPER
      end
    else
      klass = __fpga_class_origin(klass) # MRB_CLASS_ORIGIN (prepend された時)
      __fpga_method_entry_loop(klass, set, flags)
    end
    __fpga_set_true_keys(set)
  end

  # 集合 (Hash) の値が真の鍵の配列 (KHASH_FOREACH で kh_val が真の物)
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_class_instance_method_list
  def __fpga_set_true_keys(set)
    ary = []
    h = __fpga_addr(set)
    n = __fpga_h_size(h)
    e = __fpga_h_ea(h)
    en = e + __fpga_h_ea_capa(h) * 32 # L:HASH_ENTRY H_EACH
    while n > 0 && (e = __fpga_entry_skip_deleted_bounded(e, en)) < en
      __fpga_ary_push(ary, __fpga_ldv(e + 0)) if __fpga_ldv(e + 16) # L:HE_KEY L:HE_VAL
      e += 32 # L:HASH_ENTRY
      n -= 1
    end
    ary
  end

  # mrb_get_args の "|b" (無ければ真)
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_methods
  def __fpga_obj_methods(obj, args, flags)
    regular = __fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1 # L:TAG_FALSE
    __fpga_class_instance_method_list(regular, __fpga_addr(__fpga_class_of(obj)), flags) # mrb_class(mrb, obj)
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_singleton_methods
  def __fpga_obj_singleton_methods(recur, obj)
    set = __fpga_hash_new
    klass = __fpga_addr(__fpga_class_of(obj)) # mrb_class
    if klass > 0 && __fpga_tt(klass) == 11 # L:TT_SCLASS
      __fpga_method_entry_loop(klass, set, 0) # L:VIS_PUBLIC
      klass = __fpga_ld32(klass + 8) # L:C_SUPER
    end
    if recur
      while klass > 0 && (__fpga_tt(klass) == 11 || __fpga_tt(klass) == 15) # L:TT_SCLASS L:TT_ICLASS
        __fpga_method_entry_loop(klass, set, 0) # L:VIS_PUBLIC
        klass = __fpga_ld32(klass + 8) # L:C_SUPER
      end
    end
    __fpga_set_true_keys(set)
  end

  # n|b: 見つかったメソッドの可視性 (VIS_*)。無いか undef なら -1。inherit が偽なら mod (origin) で見つかった物だけ
  # C: src/class.c mrb_mod_method_visibility
  def __fpga_mod_method_visibility(mod, args)
    id = __fpga_obj_to_sym(__fpga_aref(args, 0))
    inherit = __fpga_alen(args) < 2 || __fpga_tag(__fpga_aref(args, 1)) > 1 # L:TAG_FALSE
    c = __fpga_addr(mod)
    c = __fpga_class_origin(c) unless inherit
    found = __fpga_search_class(c, id)
    return -1 if found == 0 # MRB_METHOD_UNDEF_P
    return -1 if inherit == false && (found == c) == false
    e = __fpga_search(c, id)
    return -1 if __fpga_method_notimpl_p(e)
    __fpga_and(e, 3) # L:VIS_MASK MRB_METHOD_VISIBILITY
  end
end

module Kernel
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_methods_m
  def methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_obj_methods(self, args, -1) # MT_NOPRIV
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_private_methods
  def private_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_obj_methods(self, args, 1) # L:VIS_PRIVATE
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_protected_methods
  def protected_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_obj_methods(self, args, 2) # L:VIS_PROTECTED
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_public_methods
  def public_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_obj_methods(self, args, 0) # L:VIS_PUBLIC
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_obj_singleton_methods_m
  def singleton_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    recur = __fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1 # L:TAG_FALSE mrb_get_args の |b
    __fpga_obj_singleton_methods(recur, self)
  end

  # Module#define_method (Module が持つ物) を特異クラスで呼ぶ。引数はこのフレームの物
  # C: mrbgems/mruby-metaprog/src/metaprog.c mod_define_singleton_method
  def define_singleton_method(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    sclass = __fpga_obj(__fpga_singleton(self)) # mrb_singleton_class (即値の数は TypeError)
    m = __fpga_search(__fpga_addr(Module), __fpga_addr(:define_method)) # mrb_method_search_vm(mrb, &c, MRB_SYM(define_method))
    __fpga_invoke(sclass, __fpga_and(m, -4), args, blk, :define_method, nil, nil, nil) # L:VIS_MASK (~3)
  end
end

class Module
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_included_modules
  def included_modules
    c = __fpga_addr(self)
    origin = __fpga_class_origin(c) # MRB_CLASS_ORIGIN
    result = []
    while c > 0
      if (c == origin) == false && __fpga_tt(c) == 15 # L:TT_ICLASS
        m = __fpga_ld32(c + 0) # L:H_CLASS c->c
        __fpga_ary_push(result, __fpga_obj(m)) if __fpga_tt(m) == 10 # L:TT_MODULE
      end
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    result
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_instance_methods
  def instance_methods(*args)
    __fpga_check_argc(args, 0, 1) # mrb_get_args の |b
    __fpga_class_instance_method_list(__fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1, __fpga_addr(self), -1) # L:TAG_FALSE MT_NOPRIV
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_public_instance_methods
  def public_instance_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_class_instance_method_list(__fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1, __fpga_addr(self), 0) # L:TAG_FALSE L:VIS_PUBLIC
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_private_instance_methods
  def private_instance_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_class_instance_method_list(__fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1, __fpga_addr(self), 1) # L:TAG_FALSE L:VIS_PRIVATE
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_protected_instance_methods
  def protected_instance_methods(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_class_instance_method_list(__fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1, __fpga_addr(self), 2) # L:TAG_FALSE L:VIS_PROTECTED
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_public_method_defined
  def public_method_defined?(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    __fpga_mod_method_visibility(self, args) == 0 # L:VIS_PUBLIC
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_private_method_defined
  def private_method_defined?(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    __fpga_mod_method_visibility(self, args) == 1 # L:VIS_PRIVATE
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_protected_method_defined
  def protected_method_defined?(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    __fpga_mod_method_visibility(self, args) == 2 # L:VIS_PROTECTED
  end

  # undef した名前 (表の値が 0)。prepend されていれば origin の表
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_undefined_methods
  def undefined_instance_methods
    m = __fpga_class_origin(__fpga_addr(self)) # MRB_CLASS_ORIGIN
    keys = []
    vals = []
    __fpga_mt_each(m, keys, vals)
    ary = []
    i = 0
    while i < __fpga_alen(keys)
      __fpga_ary_push(ary, __fpga_mkval(4, __fpga_aref(keys, i))) if __fpga_aref(vals, i) == 0 # L:TAG_SYM undefined_method_i
      i += 1
    end
    ary
  end
end

class Object
  # iv の表 (D06 の開番地法) の名前を、行の順に keys に足す (iv_foreach の fn の代わり)
  # C: src/variable.c iv_foreach (D06)
  def __fpga_iv_keys(t, keys)
    return if t == 0
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    rows = __fpga_ld32(t + 8) # L:MT_ROWS
    k = 0
    while k < capa
      sym = __fpga_ld32(rows + k * 20) # L:IV_ENTRY
      __fpga_ary_push(keys, sym) if sym < 4294967295 # L:MT_EMPTY
      k += 1
    end
  end

  # シンボルの名前が "@@" と、数字でない文字と、識別子の文字だけ (cv_name_p)。違えば NameError
  # C: mrbgems/mruby-metaprog/src/metaprog.c check_cv_name_sym
  def __fpga_check_cv_name_sym(id)
    tab = __fpga_image(1076) # L:IMG_symtbl
    p = __fpga_ld32(tab + id * 8)
    len = __fpga_ld32(tab + id * 8 + 4)
    ok = len > 2 && __fpga_ld8(p) == 64 && __fpga_ld8(p + 1) == 64 && (__fpga_ld8(p + 2) >= 48 && __fpga_ld8(p + 2) <= 57) == false # '@' '@' ISDIGIT
    k = 2
    while ok && k < len # mrb_ident_p(name+2, len-2)
      ch = __fpga_ld8(p + k)
      ok = (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95 || ch >= 128 # identchar
      k += 1
    end
    __fpga_name_error(id, "'%n' is not allowed as a class variable name", [__fpga_mkval(4, id)]) unless ok # L:TAG_SYM
  end

  # C: src/variable.c mrb_mod_cv_defined
  def __fpga_mod_cv_defined(c, sym)
    while c > 0
      return true if __fpga_const_row(c, sym) > 0
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    false
  end

  # c の定数の名前 (大文字で始まり、private でない物) を ary に足す (同じ名前は足さない)
  # C: src/variable.c mrb_mod_const_at
  def __fpga_mod_const_at(c, ary)
    keys = []
    __fpga_iv_keys(__fpga_ld32(c + 60), keys) # L:C_IV class_iv_ptr(c)
    tab = __fpga_image(1076) # L:IMG_symtbl
    i = 0
    while i < __fpga_alen(keys)
      sym = __fpga_aref(keys, i)
      ch = __fpga_ld32(tab + sym * 8 + 4) >= 1 ? __fpga_ld8(__fpga_ld32(tab + sym * 8)) : 0
      if ch >= 65 && ch <= 90 && __fpga_and(__fpga_const_flags(c, sym), 1) == 0 # ISUPPER L:CONST_PRIVATE const_i
        v = __fpga_mkval(4, sym) # L:TAG_SYM
        __fpga_ary_push(ary, v) unless __fpga_errno_included_in_head(ary, v, __fpga_alen(ary))
      end
      i += 1
    end
    ary
  end

  # C: src/variable.c mrb_mod_constants
  def __fpga_mod_constants(mod, args)
    inherit = __fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1 # L:TAG_FALSE mrb_get_args の |b
    c = __fpga_addr(mod)
    ary = []
    while c > 0
      __fpga_mod_const_at(c, ary)
      break unless inherit
      c = __fpga_ld32(c + 8) # L:C_SUPER
      break if c == __fpga_image(5) # L:IMG_object_class
    end
    ary
  end
end

module Kernel
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_local_variables
  def local_variables
    ci = __fpga_ld32(__fpga_image(0) + 12) - 64 # L:IMG_c L:CTX_CI L:CI_SIZE ci[-1]
    __fpga_proc_local_variables(ci >= __fpga_cibase ? __fpga_ld32(ci + 8) : 0) # L:CI_PROC
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_local_variables
  def self.local_variables
    ci = __fpga_ld32(__fpga_image(0) + 12) - 64 # L:IMG_c L:CTX_CI L:CI_SIZE ci[-1]
    __fpga_proc_local_variables(ci >= __fpga_cibase ? __fpga_ld32(ci + 8) : 0) # L:CI_PROC
  end

  # 字句の scope の外側の Proc まで、irep の lv の名前を集める。'*' と '&' で始まる名前 (無名の残りの引数とブロック) は除く。
  # 像の Proc (firmware と mrblib) は C の関数として扱う (D41、D80)
  # C: src/proc.c mrb_proc_local_variables
  def __fpga_proc_local_variables(pr)
    return [] if pr == 0 || __fpga_bt_cfunc_p(pr)
    vars = __fpga_hash_new
    tab = __fpga_image(1076) # L:IMG_symtbl
    while pr > 0
      break if __fpga_bt_cfunc_p(pr)
      irep = __fpga_ld32(pr + 8) # L:P_BODY
      lv = __fpga_ld32(irep + 52) # L:I_LV
      if lv > 0
        nlocals = __fpga_u16(irep + 0) # L:I_NLOCALS
        i = 0
        while i + 1 < nlocals
          sym = __fpga_ld32(lv + i * 4)
          if (sym == 4294967295) == false # L:NULL_SYM
            c = __fpga_ld8(__fpga_ld32(tab + sym * 8)) # mrb_sym_name の name[0]
            __fpga_hash_set(vars, __fpga_mkval(4, sym), true) unless c == 42 || c == 38 # L:TAG_SYM '*' '&'
          end
          i += 1
        end
      end
      break if __fpga_svar_own_scope_p(pr) # MRB_PROC_LVAR_BOUNDARY_P
      pr = __fpga_ld32(pr + 24) # L:P_UPPER
    end
    __fpga_hash_keys(vars)
  end

  # C: src/variable.c mrb_f_global_variables
  def global_variables
    __fpga_global_variables
  end

  # C: src/variable.c mrb_f_global_variables
  def self.global_variables
    __fpga_global_variables
  end

  # C: src/variable.c mrb_f_global_variables
  def __fpga_global_variables
    keys = []
    __fpga_iv_keys(__fpga_image(2), keys) # L:IMG_globals mrb->globals
    ary = []
    i = 0
    while i < __fpga_alen(keys)
      __fpga_ary_push(ary, __fpga_mkval(4, __fpga_aref(keys, i))) # L:TAG_SYM gv_i
      i += 1
    end
    ary
  end
end

class Module
  # C: src/variable.c mrb_mod_class_variables
  def class_variables(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    inherit = __fpga_alen(args) == 0 || __fpga_tag(__fpga_aref(args, 0)) > 1 # L:TAG_FALSE mrb_get_args の |b
    ary = []
    tab = __fpga_image(1076) # L:IMG_symtbl
    c = __fpga_addr(self)
    while c > 0
      keys = []
      __fpga_iv_keys(__fpga_ld32(c + 60), keys) # L:C_IV class_iv_ptr(c)
      i = 0
      while i < __fpga_alen(keys)
        sym = __fpga_aref(keys, i)
        p = __fpga_ld32(tab + sym * 8)
        if __fpga_ld32(tab + sym * 8 + 4) > 2 && __fpga_ld8(p) == 64 && __fpga_ld8(p + 1) == 64 # cv_i の "@@"
          __fpga_ary_push(ary, __fpga_mkval(4, sym)) # L:TAG_SYM
        end
        i += 1
      end
      break unless inherit
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    ary
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_remove_cvar
  def remove_class_variable(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    __fpga_check_cv_name_sym(id)
    val = __fpga_iv_remove(self, id)
    return val unless __fpga_tag(val) == 6 # L:TAG_UNDEF
    if __fpga_mod_cv_defined(__fpga_addr(self), id) # mrb_cv_defined
      __fpga_name_error(id, "cannot remove %n for %v", [__fpga_mkval(4, id), self]) # L:TAG_SYM
    end
    __fpga_name_error(id, "class variable %n not defined for %v", [__fpga_mkval(4, id), self]) # L:TAG_SYM
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_cvar_defined
  def class_variable_defined?(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    __fpga_check_cv_name_sym(id)
    __fpga_mod_cv_defined(__fpga_addr(self), id)
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_cvar_get
  def class_variable_get(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    __fpga_check_cv_name_sym(id)
    __fpga_cv_get(__fpga_addr(self), id) # mrb_cv_get
  end

  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_cvar_set
  def class_variable_set(name, value)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    __fpga_check_cv_name_sym(id)
    __fpga_cv_set(__fpga_addr(self), id, value) # mrb_cv_set
    value
  end

  # C: src/variable.c mrb_mod_constants
  def constants(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_mod_constants(self, args)
  end

  # const_defined? が真なら空の配列 (場所は持たない)、偽なら nil
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_const_source_location
  def const_source_location(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    m = __fpga_search(__fpga_addr(Module), __fpga_addr(:const_defined?)) # mrb_mod_const_defined (このフレームの引数で)
    defined = __fpga_invoke(self, __fpga_and(m, -4), args, nil, :const_defined?, nil, nil, nil) # L:VIS_MASK (~3)
    __fpga_tag(defined) > 1 ? [] : nil # L:TAG_FALSE mrb_test
  end

  # 引数があるか Module でない受け手は Module#constants。無ければ呼んだ所の scope の鎖の定数と、一番近い scope のクラスの親の定数
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_s_constants
  def self.constants(*args)
    return __fpga_mod_constants(self, args) if __fpga_alen(args) > 0 || (__fpga_addr(self) == __fpga_addr(Module)) == false
    proc = __fpga_ld32(__fpga_ld32(__fpga_image(0) + 12) - 64 + 8) # L:IMG_c L:CTX_CI L:CI_SIZE L:CI_PROC mrb->c->ci[-1].proc
    c = 0
    ary = []
    while proc > 0
      unless __fpga_and(__fpga_ld32(proc + 12), 32768) > 0 # L:P_FLAGS MRB_PROC_GIVEN_P
        c2 = __fpga_proc_target_class(proc)
        c2 = __fpga_image(5) if c2 == 0 # L:IMG_object_class
        c = c2 if c == 0
        __fpga_mod_const_at(c2, ary)
      end
      proc = __fpga_ld32(proc + 24) # L:P_UPPER
    end
    c = __fpga_image(5) if c == 0 # L:IMG_object_class
    while c > 0
      __fpga_mod_const_at(c, ary)
      c = __fpga_ld32(c + 8) # L:C_SUPER
      break if c == __fpga_image(5) # L:IMG_object_class
    end
    ary
  end

  # 呼んだ所の Proc の upper の鎖の scope (MRB_PROC_SCOPE で GIVEN でない物) のクラス
  # C: mrbgems/mruby-metaprog/src/metaprog.c mrb_mod_s_nesting
  def self.nesting
    proc = __fpga_ld32(__fpga_ld32(__fpga_image(0) + 12) - 64 + 8) # L:IMG_c L:CTX_CI L:CI_SIZE L:CI_PROC callee proc (mrb->c->ci[-1].proc)
    c = 0
    ary = []
    while proc > 0 && __fpga_and(__fpga_ld32(proc + 12), 3) == 0 # L:P_FLAGS !MRB_PROC_CFUNC_P
      f = __fpga_ld32(proc + 12) # L:P_FLAGS
      if __fpga_and(f, 2048) > 0 && __fpga_and(f, 32768) == 0 # L:PROC_SCOPE MRB_PROC_GIVEN_P
        c2 = __fpga_proc_target_class(proc)
        unless c2 == c
          c = c2
          __fpga_ary_push(ary, __fpga_obj(c))
        end
      end
      proc = __fpga_ld32(proc + 24) # L:P_UPPER
    end
    ary
  end
end
