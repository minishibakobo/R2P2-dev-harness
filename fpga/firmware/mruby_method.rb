# mruby-method (src/method.c) の C: Method と UnboundMethod、Kernel#method / singleton_method、Module#instance_method /
# public_instance_method、Method を受ける Module#define_method。中身は C と同じく @ の無い名前の iv (_owner、_recv、_name、_proc、_klass)。
# C のメソッドの Proc (mrb_proc_new_cfunc) は像の中の firmware の Proc そのもの (D80)。引数の形は D186

class Object
  # Method か UnboundMethod を作る (allocator は無いので、method_object_alloc と同じく直に)
  # C: mrbgems/mruby-method/src/method.c method_object_alloc
  def __fpga_method_object_new(mclass, owner, recv, name, proc, klass)
    me = __fpga_obj(__fpga_slot(__fpga_addr(mclass), 8)) # L:TT_OBJECT
    __fpga_iv_set(me, __fpga_addr(:_owner), owner)
    __fpga_iv_set(me, __fpga_addr(:_recv), recv)
    __fpga_iv_set(me, __fpga_addr(:_name), name)
    __fpga_iv_set(me, __fpga_addr(:_proc), proc)
    __fpga_iv_set(me, __fpga_addr(:_klass), klass)
    me
  end

  # C: mrbgems/mruby-method/src/method.c bind_check
  def __fpga_bind_check(recv, owner)
    o = __fpga_addr(owner)
    return if __fpga_tt(o) == 10 || o == __fpga_addr(__fpga_obj_class(recv)) || __fpga_kind_of(recv, owner) # L:TT_MODULE
    __fpga_raise(TypeError, "singleton method called for a different object") if __fpga_tt(o) == 11 # L:TT_SCLASS
    __fpga_raisef(TypeError, "bind argument must be an instance of %v", [owner])
  end

  # C: mrbgems/mruby-method/src/method.c method_p
  def __fpga_method_p(c, m)
    return false unless __fpga_tag(m) == 7 && __fpga_tt(__fpga_addr(m)) == 8 # L:TAG_OBJ L:TT_OBJECT
    return false unless __fpga_addr(__fpga_obj_class(m)) == c # mrb_obj_is_instance_of
    __fpga_iv_defined(m, __fpga_addr(:_owner)) && __fpga_iv_defined(m, __fpga_addr(:_recv)) && __fpga_iv_defined(m, __fpga_addr(:_name)) &&
      __fpga_iv_defined(m, __fpga_addr(:_proc)) && __fpga_iv_defined(m, __fpga_addr(:_klass))
  end

  # C: mrbgems/mruby-method/src/method.c method_eql
  def __fpga_method_eql(m, other)
    return false unless __fpga_method_p(__fpga_addr(__fpga_class_of(m)), other)
    return false unless __fpga_addr(__fpga_iv_get(m, __fpga_addr(:_owner))) == __fpga_addr(__fpga_iv_get(other, __fpga_addr(:_owner)))
    r1 = __fpga_iv_get(m, __fpga_addr(:_recv))
    r2 = __fpga_iv_get(other, __fpga_addr(:_recv))
    return false unless __fpga_tag(r1) == __fpga_tag(r2) && __fpga_int(r1) == __fpga_int(r2) # mrb_obj_equal
    p1 = __fpga_iv_get(m, __fpga_addr(:_proc))
    p2 = __fpga_iv_get(other, __fpga_addr(:_proc))
    n1 = __fpga_tag(p1) == 0 # L:TAG_NIL
    n2 = __fpga_tag(p2) == 0 # L:TAG_NIL
    return true if n1 && n2 && __fpga_addr(__fpga_iv_get(m, __fpga_addr(:_name))) == __fpga_addr(__fpga_iv_get(other, __fpga_addr(:_name)))
    return false if n1 || n2
    __fpga_proc_eql(p1, p2)
  end

  # the first ICLASS of module `m` among `c` and its ancestors
  # C: mrbgems/mruby-method/src/method.c module_iclass
  def __fpga_module_iclass(c, m)
    while c > 0
      return c if __fpga_tt(c) == 15 && __fpga_ld32(c + 0) == m # L:TT_ICLASS L:H_CLASS
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    0
  end

  # C は ci を置き換えて mrb_exec_irep へ。firmware は呼ばれたメソッドのフレームを積む (send と同じ形、D184)
  # C: mrbgems/mruby-method/src/method.c mcall
  def __fpga_mcall(m, recv, args, kw, blk)
    proc = __fpga_iv_get(m, __fpga_addr(:_proc)) # method_extract_proc
    mid = __fpga_iv_get(m, __fpga_addr(:_name)) # method_extract_mid
    tc = __fpga_addr(__fpga_iv_get(m, __fpga_addr(:_owner))) # method_extract_owner
    if __fpga_tag(proc) == 0 # L:TAG_NIL
      return __fpga_mcall_missing(mid, recv, args, kw, blk)
    elsif __fpga_tt(tc) == 10 # L:TT_MODULE
      # a `super` in a module method goes on from where the module was found: the class the method was taken from, else the receiver's
      klass = __fpga_addr(__fpga_iv_get(m, __fpga_addr(:_klass)))
      ic = __fpga_tt(klass) == 9 || __fpga_tt(klass) == 11 ? __fpga_module_iclass(klass, tc) : 0 # L:TT_CLASS L:TT_SCLASS
      ic = __fpga_module_iclass(__fpga_addr(__fpga_class_of(recv)), tc) if ic == 0 || __fpga_kind_of(recv, __fpga_obj(ic)) == false
      tc = ic if ic > 0
    end
    __fpga_invoke(recv, __fpga_addr(proc), args, blk, mid, __fpga_obj(tc), kw) # mrb_exec_irep
  end

  # respond_to_missing? が答えたメソッド: 名前を先頭に足して method_missing を呼ぶ
  # C: mrbgems/mruby-method/src/method.c method_missing_prepare
  def __fpga_mcall_missing(mid, recv, args, kw, blk)
    mm = __fpga_addr(:method_missing)
    c = __fpga_search_class(__fpga_addr(__fpga_class_of(recv)), mm)
    if __fpga_addr(mid) == mm || c == 0 # MRB_METHOD_UNDEF_P
      __fpga_no_method_error_recv(mm, recv, args, "undefined method '%n' for %T", [:method_missing, recv]) # mrb_method_missing
    end
    args = __fpga_ary_subseq(args, 0, __fpga_alen(args)) # args_unshift
    __fpga_ary_unshift1(args, mid)
    __fpga_invoke(recv, __fpga_and(__fpga_search(c, mm), -4), args, blk, :method_missing, __fpga_obj(c), kw) # L:VIS_MASK (~3)
  end

  # C: mrbgems/mruby-method/src/method.c method_super_method
  def __fpga_method_super_method(m)
    recv = __fpga_iv_get(m, __fpga_addr(:_recv))
    owner = __fpga_addr(__fpga_iv_get(m, __fpga_addr(:_owner)))
    name = __fpga_iv_get(m, __fpga_addr(:_name))
    if __fpga_tt(owner) == 10 # L:TT_MODULE
      k = __fpga_ld32(__fpga_addr(__fpga_iv_get(m, __fpga_addr(:_klass))) + 8) # L:C_SUPER
      while k > 0 && (__fpga_ld32(k + 0) == owner) == false # L:H_CLASS rklass->c
        k = __fpga_ld32(k + 8) # L:C_SUPER
      end
      return nil if k == 0
      sup = __fpga_ld32(k + 8) # L:C_SUPER
    else
      sup = __fpga_ld32(owner + 8) # L:C_SUPER
    end
    sup = __fpga_search_class(sup, __fpga_addr(name)) # method_search_vm
    return nil if sup == 0
    proc = __fpga_obj(__fpga_and(__fpga_search(sup, __fpga_addr(name)), -4)) # L:VIS_MASK (~3)
    sup = __fpga_real(sup) # mrb_class_real
    __fpga_method_object_new(__fpga_obj_class(m), __fpga_obj(sup), recv, name, proc, __fpga_obj(sup))
  end

  # C: mrbgems/mruby-method/src/method.c method_arity
  def __fpga_method_arity(m)
    proc = __fpga_iv_get(m, __fpga_addr(:_proc))
    __fpga_tag(proc) == 0 ? -1 : __fpga_proc_arity(__fpga_addr(proc)) # L:TAG_NIL
  end

  # C: mrbgems/mruby-method/src/method.c method_source_location
  def __fpga_method_source_location(m)
    proc = __fpga_iv_get(m, __fpga_addr(:_proc))
    __fpga_tag(proc) == 0 ? nil : __fpga_proc_source_location(__fpga_addr(proc)) # L:TAG_NIL
  end

  # C: mrbgems/mruby-method/src/method.c method_parameters
  def __fpga_method_parameters(m)
    proc = __fpga_iv_get(m, __fpga_addr(:_proc))
    __fpga_tag(proc) == 0 ? [[:rest]] : __fpga_proc_parameters(__fpga_addr(proc)) # L:TAG_NIL
  end

  # mrb_str_concat (作りかけの str へ、obj の to_s を足す)
  # C: src/string.c mrb_str_concat
  def __fpga_method_str_concat(str, obj)
    __fpga_str_cat_str(str, __fpga_obj_as_string(obj))
  end

  # C: mrbgems/mruby-method/src/method.c method_to_s
  def __fpga_method_to_s(m)
    owner = __fpga_iv_get(m, __fpga_addr(:_owner))
    klass = __fpga_iv_get(m, __fpga_addr(:_klass))
    name = __fpga_iv_get(m, __fpga_addr(:_name))
    proc = __fpga_iv_get(m, __fpga_addr(:_proc))
    recv = __fpga_iv_get(m, __fpga_addr(:_recv))
    str = "#<"
    c = __fpga_ld32(__fpga_addr(str) + 0) # L:H_CLASS
    __fpga_st32(__fpga_addr(str) + 0, 0) # L:H_CLASS hide from ObjectSpace.each_object
    __fpga_str_cat_str(str, __fpga_mod_to_s(__fpga_obj_class(m))) # mrb_obj_classname
    __fpga_str_cat_str(str, ": ")
    if __fpga_tt(__fpga_addr(owner)) == 11 && __fpga_tag(recv) > 0 # L:TT_SCLASS L:TAG_NIL
      __fpga_method_str_concat(str, recv)
      __fpga_str_cat_str(str, ".")
    else
      rk = __fpga_addr(klass)
      rklass = __fpga_real(rk) # skip internal class
      if __fpga_addr(owner) == rk || __fpga_addr(owner) == rklass
        __fpga_method_str_concat(str, owner)
        __fpga_str_cat_str(str, "#")
      else
        __fpga_method_str_concat(str, __fpga_obj(rklass))
        __fpga_str_cat_str(str, "(")
        __fpga_method_str_concat(str, owner)
        __fpga_str_cat_str(str, ")#")
      end
    end
    __fpga_method_str_concat(str, name)
    if __fpga_tag(proc) > 0 && __fpga_and(__fpga_ld32(__fpga_addr(proc) + 12), 8192) > 0 # L:TAG_NIL L:P_FLAGS L:PROC_ALIAS
      p = __fpga_addr(proc)
      mid = 0
      while __fpga_and(__fpga_ld32(p + 12), 8192) > 0 # L:P_FLAGS L:PROC_ALIAS
        mid = __fpga_ld32(p + 8) # L:P_BODY body.mid
        p = __fpga_ld32(p + 24) # L:P_UPPER
      end
      __fpga_str_cat_str(str, "(")
      __fpga_str_cat_str(str, __fpga_sym_str(mid))
      __fpga_str_cat_str(str, ")")
    end
    loc = __fpga_method_source_location(m)
    if __fpga_tag(loc) > 0 # L:TAG_NIL
      __fpga_str_cat_str(str, " ")
      __fpga_str_cat_str(str, __fpga_aref(loc, 0))
      __fpga_str_cat_str(str, ":")
      __fpga_str_cat_str(str, __fpga_int_to_cstr(__fpga_aref(loc, 1), 10))
    end
    __fpga_str_cat_str(str, ">")
    __fpga_st32(__fpga_addr(str) + 0, c) # L:H_CLASS mrb->string_class
    str
  end

  # 見つかったクラスの番地。無いメソッドは、respond_to_missing? が真なら c (Proc は無し)、ほかは 0
  # C: mrbgems/mruby-method/src/method.c search_method_owner
  def __fpga_search_method_owner(c, obj, name, unbound, include_private)
    owner = __fpga_search_class(c, __fpga_addr(name))
    return owner if owner > 0
    return 0 if unbound || __fpga_search(__fpga_addr(__fpga_class_of(obj)), __fpga_addr(:respond_to_missing?)) == 0 # mrb_respond_to
    __fpga_tag(__fpga_sendv(obj, :respond_to_missing?, [name, include_private], nil, true)) > 1 ? c : 0 # L:TAG_FALSE mrb_funcall_argv2、mrb_test
  end

  # C: mrbgems/mruby-method/src/method.c singleton_method_error
  def __fpga_singleton_method_error(name, obj)
    __fpga_name_error_plain("undefined singleton method '%n' for '%!v'", [name, obj])
  end

  # mrb_raisef(mrb, E_NAME_ERROR, ...) (mrb_name_error と違い、名前は記録しない)
  # C: src/error.c mrb_raisef
  def __fpga_name_error_plain(fmt, args)
    __fpga_raisef(NameError, fmt, args)
  end

  # C: mrbgems/mruby-method/src/method.c method_alloc
  def __fpga_method_alloc(c, obj, name, unbound, singleton)
    __fpga_method_alloc_with(c, obj, name, unbound, singleton, true)
  end

  # C: mrbgems/mruby-method/src/method.c method_alloc_with
  def __fpga_method_alloc_with(c, obj, name, unbound, singleton, include_private)
    owner = __fpga_search_method_owner(c, obj, name, unbound, include_private)
    if owner == 0
      return __fpga_singleton_method_error(name, obj) if singleton
      return __fpga_name_error(__fpga_addr(name), "undefined method '%n' for class '%C'", [name, __fpga_obj(c)])
    end
    e = __fpga_search(owner, __fpga_addr(name))
    proc = e > 0 ? __fpga_obj(__fpga_and(e, -4)) : nil # L:VIS_MASK (~3)
    __fpga_singleton_method_error(name, obj) if singleton && (__fpga_tt(owner) == 11 || __fpga_tt(owner) == 15) == false # L:TT_SCLASS L:TT_ICLASS
    owner = __fpga_ld32(owner + 0) while __fpga_tt(owner) == 15 # L:H_CLASS L:TT_ICLASS
    __fpga_method_object_new(unbound ? UnboundMethod : Method, __fpga_obj(owner), unbound ? nil : obj, name, proc, __fpga_obj(c))
  end

  # C: mrbgems/mruby-method/src/method.c class_inherits_p
  def __fpga_class_inherits_p(c, owner)
    while c > 0
      return true if c == owner
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    false
  end

  # Method / UnboundMethod の本体を c に mid で置く。vis は呼んだ所の scope の可視性
  # C: mrbgems/mruby-method/src/method.c mrb_module_define_method
  def __fpga_define_method_from(c, mid, body, vis)
    owner = __fpga_addr(__fpga_iv_get(body, __fpga_addr(:_owner))) # method_extract_owner
    unless owner == c || __fpga_tt(owner) == 10 || __fpga_class_inherits_p(c, owner) # L:TT_MODULE
      __fpga_raise(TypeError, "can't bind singleton method to a different class") if __fpga_tt(owner) == 11 # L:TT_SCLASS
      __fpga_raisef(TypeError, "bind argument must be a subclass of %C", [__fpga_obj(owner)])
    end
    proc = __fpga_iv_get(body, __fpga_addr(:_proc)) # method_extract_proc
    if __fpga_tag(proc) == 0 # L:TAG_NIL
      # a Method that stands for a respond_to_missing? answer has no body to define
      __fpga_raisef(TypeError, "can't define a method from method_missing: %n", [__fpga_iv_get(body, __fpga_addr(:_name))])
    end
    p = __fpga_addr(proc)
    unless __fpga_bt_cfunc_p(p) # C の関数は像の Proc をそのまま置く (D80)
      # the copy is what the core method makes of a Proc body: the method keeps the body it was taken with
      p = __fpga_slot(__fpga_image(8), 16) # L:IMG_proc_class L:TT_PROC
      __fpga_proc_copy(p, __fpga_addr(proc))
      # a method made from an alias runs under the class it is defined in
      __fpga_st32(p + 20, 0) if __fpga_and(__fpga_ld32(p + 12), 8192) > 0 # L:P_TCLASS L:P_FLAGS L:PROC_ALIAS
      __fpga_st32(p + 12, __fpga_or(__fpga_ld32(p + 12), 256)) # L:P_FLAGS L:PROC_STRICT
    end
    __fpga_mod_define_method_scoped(c, mid, p, vis)
  end

  # mrb_mruby_method_gem_init の実行時の所 (new の undef。ほかは像の ROM の表と CORE、D95)
  # C: mrbgems/mruby-method/src/method.c mrb_mruby_method_gem_init
  def __fpga_init_method
    __fpga_undef_method(__fpga_singleton(UnboundMethod), __fpga_addr(:new)) # mrb_undef_class_method_id
    __fpga_undef_method(__fpga_singleton(Method), __fpga_addr(:new)) # mrb_undef_class_method_id
  end
end

class UnboundMethod
  # C: mrbgems/mruby-method/src/method.c unbound_method_bind
  def bind(recv)
    owner = __fpga_iv_get(self, __fpga_addr(:_owner))
    __fpga_bind_check(recv, owner)
    __fpga_method_object_new(Method, owner, recv, __fpga_iv_get(self, __fpga_addr(:_name)), __fpga_iv_get(self, __fpga_addr(:_proc)),
                             __fpga_iv_get(self, __fpga_addr(:_klass)))
  end

  # C: mrbgems/mruby-method/src/method.c method_bcall
  def bind_call(*args, **kw, &blk)
    __fpga_check_argc(args, 1, -1) # args_shift
    recv = __fpga_aref(args, 0)
    __fpga_bind_check(recv, __fpga_iv_get(self, __fpga_addr(:_owner)))
    __fpga_mcall(self, recv, __fpga_ary_subseq(args, 1, __fpga_alen(args) - 1), __fpga_h_size(__fpga_addr(kw)) > 0 ? kw : nil, blk)
  end

  # C: mrbgems/mruby-method/src/method.c method_eql
  def ==(other)
    __fpga_method_eql(self, other)
  end

  alias eql? == # method.c は == と eql? に同じ関数 method_eql を置く

  # C: mrbgems/mruby-method/src/method.c method_super_method
  def super_method
    __fpga_method_super_method(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_arity
  def arity
    __fpga_method_arity(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_source_location
  def source_location
    __fpga_method_source_location(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_parameters
  def parameters
    __fpga_method_parameters(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_to_s
  def to_s
    __fpga_method_to_s(self)
  end

  alias inspect to_s # method.c は to_s と inspect に同じ関数 method_to_s を置く

  # C: mrbgems/mruby-method/src/method.c method_owner
  def owner
    __fpga_iv_get(self, __fpga_addr(:_owner))
  end

  # C: mrbgems/mruby-method/src/method.c method_name
  def name
    __fpga_iv_get(self, __fpga_addr(:_name))
  end
end

class Method
  # C: mrbgems/mruby-method/src/method.c method_call
  def call(*args, **kw, &blk)
    __fpga_mcall(self, __fpga_iv_get(self, __fpga_addr(:_recv)), args, __fpga_h_size(__fpga_addr(kw)) > 0 ? kw : nil, blk)
  end

  alias [] call # method.c は call と [] に同じ関数 method_call を置く

  # C: mrbgems/mruby-method/src/method.c method_unbind
  def unbind
    __fpga_method_object_new(UnboundMethod, __fpga_iv_get(self, __fpga_addr(:_owner)), nil, __fpga_iv_get(self, __fpga_addr(:_name)),
                             __fpga_iv_get(self, __fpga_addr(:_proc)), __fpga_iv_get(self, __fpga_addr(:_klass)))
  end

  # C: mrbgems/mruby-method/src/method.c method_receiver
  def receiver
    __fpga_iv_get(self, __fpga_addr(:_recv))
  end

  # C: mrbgems/mruby-method/src/method.c method_eql
  def ==(other)
    __fpga_method_eql(self, other)
  end

  alias eql? == # method.c は == と eql? に同じ関数 method_eql を置く

  # C: mrbgems/mruby-method/src/method.c method_super_method
  def super_method
    __fpga_method_super_method(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_arity
  def arity
    __fpga_method_arity(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_source_location
  def source_location
    __fpga_method_source_location(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_parameters
  def parameters
    __fpga_method_parameters(self)
  end

  # C: mrbgems/mruby-method/src/method.c method_to_s
  def to_s
    __fpga_method_to_s(self)
  end

  alias inspect to_s # method.c は to_s と inspect に同じ関数 method_to_s を置く

  # C: mrbgems/mruby-method/src/method.c method_owner
  def owner
    __fpga_iv_get(self, __fpga_addr(:_owner))
  end

  # C: mrbgems/mruby-method/src/method.c method_name
  def name
    __fpga_iv_get(self, __fpga_addr(:_name))
  end
end

module Kernel
  # C: mrbgems/mruby-method/src/method.c mrb_kernel_method
  def method(name)
    __fpga_method_alloc(__fpga_addr(__fpga_class_of(self)), self, __fpga_mkval(4, __fpga_obj_to_sym(name)), false, false) # L:TAG_SYM mrb_get_args の n
  end

  # C: mrbgems/mruby-method/src/method.c mrb_kernel_singleton_method
  def singleton_method(name)
    __fpga_method_alloc(__fpga_addr(__fpga_class_of(self)), self, __fpga_mkval(4, __fpga_obj_to_sym(name)), false, true) # L:TAG_SYM mrb_get_args の n
  end

  # C: mrbgems/mruby-method/src/method.c mrb_kernel_public_method
  def public_method(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    c = __fpga_addr(__fpga_class_of(self))
    vis = __fpga_and(__fpga_search(c, id), 3) # L:VIS_MASK (無いメソッドは 0)
    if vis > 0 # L:VIS_PUBLIC
      __fpga_name_error(id, "method '%n' for class '%C' is %s", [__fpga_mkval(4, id), __fpga_obj(c), vis == 1 ? "private" : "protected"]) # L:TAG_SYM L:VIS_PRIVATE
    end
    __fpga_method_alloc_with(c, self, __fpga_mkval(4, id), false, false, false) # L:TAG_SYM
  end
end

class Module
  # C: mrbgems/mruby-method/src/method.c mrb_module_instance_method
  def instance_method(name)
    __fpga_method_alloc(__fpga_addr(self), self, __fpga_mkval(4, __fpga_obj_to_sym(name)), true, false) # L:TAG_SYM mrb_get_args の n
  end

  # C: mrbgems/mruby-method/src/method.c mrb_module_public_instance_method
  def public_instance_method(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    vis = __fpga_and(__fpga_search(__fpga_addr(self), id), 3) # L:VIS_MASK (無いメソッドは 0)
    if vis > 0 # L:VIS_PUBLIC
      __fpga_name_error_plain("method '%n' for %C is %s", [__fpga_mkval(4, id), self, vis == 1 ? "private" : "protected"]) # L:TAG_SYM L:VIS_PRIVATE
    end
    __fpga_method_alloc(__fpga_addr(self), self, __fpga_mkval(4, id), true, false) # L:TAG_SYM
  end

  # Proc とブロックは core の define_method (class.c の mod_define_method と同じ mrb_mod_define_method_m)
  # C: mrbgems/mruby-method/src/method.c mrb_module_define_method
  def define_method(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    c = __fpga_addr(self)
    vis = __fpga_caller_scope_vis(c)
    mid = __fpga_obj_to_sym(__fpga_aref(args, 0)) # mrb_get_args の n|o&
    body = __fpga_alen(args) == 2 ? __fpga_aref(args, 1) : nil
    if __fpga_tag(body) == 7 && __fpga_tt(__fpga_addr(body)) == 8 && (__fpga_kind_of(body, Method) || __fpga_kind_of(body, UnboundMethod)) # L:TAG_OBJ L:TT_OBJECT
      __fpga_define_method_from(c, mid, body, vis)
    else
      __fpga_mod_define_method_m(c, mid, args, blk, vis)
    end
    __fpga_mkval(4, mid) # L:TAG_SYM
  end
end
