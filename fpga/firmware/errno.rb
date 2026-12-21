# mruby-errno (src/errno.c) の C。errno の番号と strerror の文は板の C の library に依る。firmware は musl 1.2.5 の表を写す (D178):
# 番号は arch/generic/bits/errno.h、文は src/errno/__strerror.h (strerror)。known_errors.def の順に、名前、NUL、番号 (1 バイト。
# 0xff は板に無い errno (noe2c))、文、NUL を並べた文字列の literal。表は tmp の生成の道具ではなく、この file が正本

class Object
  # e2c と noe2c (known_errors_def.cstub) を 1 つの表に
  # C: none (D178)
  def __fpga_errno_tab
    "EPERM\x00\x01Operation not permitted\x00" \
    "ENOENT\x00\x02No such file or directory\x00" \
    "ESRCH\x00\x03No such process\x00" \
    "EINTR\x00\x04Interrupted system call\x00" \
    "EIO\x00\x05I/O error\x00" \
    "ENXIO\x00\x06No such device or address\x00" \
    "E2BIG\x00\x07Argument list too long\x00" \
    "ENOEXEC\x00\x08Exec format error\x00" \
    "EBADF\x00\x09Bad file descriptor\x00" \
    "ECHILD\x00\x0aNo child process\x00" \
    "EAGAIN\x00\x0bResource temporarily unavailable\x00" \
    "ENOMEM\x00\x0cOut of memory\x00" \
    "EACCES\x00\x0dPermission denied\x00" \
    "EFAULT\x00\x0eBad address\x00" \
    "ENOTBLK\x00\x0fBlock device required\x00" \
    "EBUSY\x00\x10Resource busy\x00" \
    "EEXIST\x00\x11File exists\x00" \
    "EXDEV\x00\x12Cross-device link\x00" \
    "ENODEV\x00\x13No such device\x00" \
    "ENOTDIR\x00\x14Not a directory\x00" \
    "EISDIR\x00\x15Is a directory\x00" \
    "EINVAL\x00\x16Invalid argument\x00" \
    "ENFILE\x00\x17Too many open files in system\x00" \
    "EMFILE\x00\x18No file descriptors available\x00" \
    "ENOTTY\x00\x19Not a tty\x00" \
    "ETXTBSY\x00\x1aText file busy\x00" \
    "EFBIG\x00\x1bFile too large\x00" \
    "ENOSPC\x00\x1cNo space left on device\x00" \
    "ESPIPE\x00\x1dInvalid seek\x00" \
    "EROFS\x00\x1eRead-only file system\x00" \
    "EMLINK\x00\x1fToo many links\x00" \
    "EPIPE\x00\x20Broken pipe\x00" \
    "EDOM\x00\x21Domain error\x00" \
    "ERANGE\x00\x22Result not representable\x00" \
    "EDEADLK\x00\x23Resource deadlock would occur\x00" \
    "ENAMETOOLONG\x00\x24Filename too long\x00" \
    "ENOLCK\x00\x25No locks available\x00" \
    "ENOSYS\x00\x26Function not implemented\x00" \
    "ENOTEMPTY\x00\x27Directory not empty\x00" \
    "ELOOP\x00\x28Symbolic link loop\x00" \
    "EWOULDBLOCK\x00\x0bResource temporarily unavailable\x00" \
    "ENOMSG\x00\x2aNo message of desired type\x00" \
    "EIDRM\x00\x2bIdentifier removed\x00" \
    "ECHRNG\x00\x2cNo error information\x00" \
    "EL2NSYNC\x00\x2dNo error information\x00" \
    "EL3HLT\x00\x2eNo error information\x00" \
    "EL3RST\x00\x2fNo error information\x00" \
    "ELNRNG\x00\x30No error information\x00" \
    "EUNATCH\x00\x31No error information\x00" \
    "ENOCSI\x00\x32No error information\x00" \
    "EL2HLT\x00\x33No error information\x00" \
    "EBADE\x00\x34No error information\x00" \
    "EBADR\x00\x35No error information\x00" \
    "EXFULL\x00\x36No error information\x00" \
    "ENOANO\x00\x37No error information\x00" \
    "EBADRQC\x00\x38No error information\x00" \
    "EBADSLT\x00\x39No error information\x00" \
    "EDEADLOCK\x00\x23Resource deadlock would occur\x00" \
    "EBFONT\x00\x3bNo error information\x00" \
    "ENOSTR\x00\x3cDevice not a stream\x00" \
    "ENODATA\x00\x3dNo data available\x00" \
    "ETIME\x00\x3eDevice timeout\x00" \
    "ENOSR\x00\x3fOut of streams resources\x00" \
    "ENONET\x00\x40No error information\x00" \
    "ENOPKG\x00\x41No error information\x00" \
    "EREMOTE\x00\x42No error information\x00" \
    "ENOLINK\x00\x43Link has been severed\x00" \
    "EADV\x00\x44No error information\x00" \
    "ESRMNT\x00\x45No error information\x00" \
    "ECOMM\x00\x46No error information\x00" \
    "EPROTO\x00\x47Protocol error\x00" \
    "ENOTCAPABLE\x00\xff\x00" \
    "ECAPMODE\x00\xff\x00" \
    "EMULTIHOP\x00\x48Multihop attempted\x00" \
    "EDOTDOT\x00\x49No error information\x00" \
    "EBADMSG\x00\x4aBad message\x00" \
    "EPWROFF\x00\xff\x00" \
    "EDEVERR\x00\xff\x00" \
    "EOVERFLOW\x00\x4bValue too large for data type\x00" \
    "EBADEXEC\x00\xff\x00" \
    "EBADARCH\x00\xff\x00" \
    "EBADMACHO\x00\xff\x00" \
    "ESHLIBVERS\x00\xff\x00" \
    "ENOTUNIQ\x00\x4cNo error information\x00" \
    "EBADFD\x00\x4dFile descriptor in bad state\x00" \
    "EREMCHG\x00\x4eNo error information\x00" \
    "ELIBACC\x00\x4fNo error information\x00" \
    "ELIBBAD\x00\x50No error information\x00" \
    "ELIBSCN\x00\x51No error information\x00" \
    "ELIBMAX\x00\x52No error information\x00" \
    "ELIBEXEC\x00\x53No error information\x00" \
    "EILSEQ\x00\x54Illegal byte sequence\x00" \
    "ERESTART\x00\x55No error information\x00" \
    "ESTRPIPE\x00\x56No error information\x00" \
    "EUSERS\x00\x57No error information\x00" \
    "ENOTSOCK\x00\x58Not a socket\x00" \
    "EDESTADDRREQ\x00\x59Destination address required\x00" \
    "EMSGSIZE\x00\x5aMessage too large\x00" \
    "EPROTOTYPE\x00\x5bProtocol wrong type for socket\x00" \
    "ENOPROTOOPT\x00\x5cProtocol not available\x00" \
    "EPROTONOSUPPORT\x00\x5dProtocol not supported\x00" \
    "ESOCKTNOSUPPORT\x00\x5eSocket type not supported\x00" \
    "EOPNOTSUPP\x00\x5fNot supported\x00" \
    "EPFNOSUPPORT\x00\x60Protocol family not supported\x00" \
    "EAFNOSUPPORT\x00\x61Address family not supported by protocol\x00" \
    "EADDRINUSE\x00\x62Address in use\x00" \
    "EADDRNOTAVAIL\x00\x63Address not available\x00" \
    "ENETDOWN\x00\x64Network is down\x00" \
    "ENETUNREACH\x00\x65Network unreachable\x00" \
    "ENETRESET\x00\x66Connection reset by network\x00" \
    "ECONNABORTED\x00\x67Connection aborted\x00" \
    "ECONNRESET\x00\x68Connection reset by peer\x00" \
    "ENOBUFS\x00\x69No buffer space available\x00" \
    "EISCONN\x00\x6aSocket is connected\x00" \
    "ENOTCONN\x00\x6bSocket not connected\x00" \
    "ESHUTDOWN\x00\x6cCannot send after socket shutdown\x00" \
    "ETOOMANYREFS\x00\x6dNo error information\x00" \
    "ETIMEDOUT\x00\x6eOperation timed out\x00" \
    "ECONNREFUSED\x00\x6fConnection refused\x00" \
    "EHOSTDOWN\x00\x70Host is down\x00" \
    "EHOSTUNREACH\x00\x71Host is unreachable\x00" \
    "EALREADY\x00\x72Operation already in progress\x00" \
    "EINPROGRESS\x00\x73Operation in progress\x00" \
    "ESTALE\x00\x74Stale file handle\x00" \
    "EUCLEAN\x00\x75No error information\x00" \
    "ENOTNAM\x00\x76No error information\x00" \
    "ENAVAIL\x00\x77No error information\x00" \
    "EISNAM\x00\x78No error information\x00" \
    "EREMOTEIO\x00\x79Remote I/O error\x00" \
    "EDQUOT\x00\x7aQuota exceeded\x00" \
    "ECANCELED\x00\x7dOperation canceled\x00" \
    "EKEYEXPIRED\x00\x7fKey has expired\x00" \
    "EKEYREJECTED\x00\x81Key was rejected by service\x00" \
    "EKEYREVOKED\x00\x80Key has been revoked\x00" \
    "EMEDIUMTYPE\x00\x7cWrong medium type\x00" \
    "ENOKEY\x00\x7eRequired key not available\x00" \
    "ENOMEDIUM\x00\x7bNo medium found\x00" \
    "ENOTRECOVERABLE\x00\x83State not recoverable\x00" \
    "EOWNERDEAD\x00\x82Previous owner died\x00" \
    "EINTEGRITY\x00\xff\x00" \
    "ERFKILL\x00\x84No error information\x00" \
    "EAUTH\x00\xff\x00" \
    "EBADRPC\x00\xff\x00" \
    "EDOOFUS\x00\xff\x00" \
    "EFTYPE\x00\xff\x00" \
    "ENEEDAUTH\x00\xff\x00" \
    "ENOATTR\x00\xff\x00" \
    "ENOTSUP\x00\x5fNot supported\x00" \
    "EPROCLIM\x00\xff\x00" \
    "EPROCUNAVAIL\x00\xff\x00" \
    "EPROGMISMATCH\x00\xff\x00" \
    "EPROGUNAVAIL\x00\xff\x00" \
    "ERPCMISMATCH\x00\xff\x00" \
    "EIPSEC\x00\xff\x00" \
    "ENOPOLICY\x00\xff\x00" \
    "EQFULL\x00\xff\x00"
  end

  # 表 (__fpga_errno_tab の文字列の literal) の irep の pool の値 (lo が番地、hi が長さ)。pool は像の中で動かないので、名前の番地を
  # そのまま intern してよい (C の MRB_SYM と同じく静的な名前)。String を作らない
  # C: none (D178)
  def __fpga_errno_pool
    pr = __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(:__fpga_errno_tab)), -4) # L:IMG_object_class 可視性の bit を除く
    __fpga_ldv(__fpga_ld32(__fpga_ld32(pr + 8) + 12)) # L:P_BODY L:I_POOL pool[0]
  end

  # 表の次の行。[名前の番地, 名前の長さ, 番号 (無ければ -1), 文の番地, 文の長さ, 次の行の番地]
  # C: none (D178)
  def __fpga_errno_row(p)
    n = p
    n += 1 until __fpga_ld8(n) == 0
    no = __fpga_ld8(n + 1)
    m = n + 2
    e = m
    e += 1 until __fpga_ld8(e) == 0
    [p, n - p, no == 255 ? -1 : no, m, e - m, e + 1]
  end

  # name の行の [番号 (無ければ -1)] か、表に無ければ nil。e2c を先に、次に noe2c を見る (同じ表に混ぜてあるので 1 回で)
  # C: none (D178)
  def __fpga_errno_lookup(name)
    v = __fpga_errno_pool
    p = __fpga_lo(v)
    e = p + __fpga_hi(v)
    while p < e
      r = __fpga_errno_row(p)
      return __fpga_aref(r, 2) if __fpga_intern(__fpga_aref(r, 0), __fpga_aref(r, 1)) == name
      p = __fpga_aref(r, 5)
    end
    nil
  end

  # C: mrbgems/mruby-errno/src/errno.c mrb_errno_define_exxx
  def __fpga_errno_define_exxx(name, eno)
    errno_module = __fpga_addr(Errno) # mrb_module_get_id
    if __fpga_const_defined(errno_module, name, true, false) # mrb_const_defined_at
      v = __fpga_const_get(Errno, name)
      return __fpga_addr(v) if __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 9 # L:TAG_OBJ L:TT_CLASS mrb_class_p
    end
    sce_class = __fpga_addr(SystemCallError) # mrb_exc_get_id
    e = __fpga_define_class_under(errno_module, name, sce_class)
    __fpga_const_set(e, __fpga_addr(:Errno), eno) # mrb_define_const_id
    e
  end

  # C: src/class.c mrb_define_class_under_id
  def __fpga_define_class_under(outer, name, sup)
    c = __fpga_define_class_body(name, sup, outer)
    __fpga_const_set(outer, name, __fpga_obj(c)) # setup_class (This sets the constant in outer)
    c
  end

  # C: src/class.c define_class
  def __fpga_define_class_body(name, sup, outer)
    if __fpga_const_defined(outer, name, true, false) # mrb_const_defined_at
      v = __fpga_const_get(__fpga_obj(outer), name) # class_from_sym
      __fpga_raisef(TypeError, "%v is not a class", [v]) unless __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 9 # L:TAG_OBJ L:TT_CLASS mrb_check_type
      c = __fpga_addr(v)
      if sup > 0 && (__fpga_real(__fpga_ld32(c + 8)) == sup) == false # L:C_SUPER
        __fpga_raisef(TypeError, "superclass mismatch for Class %n (%C not %C)", [__fpga_mkval(4, name), __fpga_obj(__fpga_ld32(c + 8)), __fpga_obj(sup)]) # L:TAG_SYM L:C_SUPER
      end
      return c
    end
    c = __fpga_class_new(sup, 0, 0) # mrb_class_new (super は SystemCallError で継げる)
    __fpga_const_set(outer, name, __fpga_obj(c)) # setup_class
    c
  end

  # self (SystemCallError か Errno::E*) の message と errno。no が e2c の番号なら self のクラスを Errno::E* にする
  # C: mrbgems/mruby-errno/src/errno.c mrb_sce_init
  def __fpga_sce_init(self_, m, no)
    if __fpga_tag(no) == 0 # L:TAG_NIL
      str = "unknown error" # mrb_str_new_cstr
    else
      no_n = __fpga_as_int(no)
      __fpga_raisef(RangeError, "errno out of range: %i", [no_n]) if no_n < -2147483648 || no_n > 2147483647 # INT_MIN INT_MAX
      str = nil
      v = __fpga_errno_pool
      p = __fpga_lo(v)
      e = p + __fpga_hi(v)
      while p < e
        r = __fpga_errno_row(p)
        if __fpga_aref(r, 2) == no_n
          __fpga_st32(__fpga_addr(self_) + 0, __fpga_errno_define_exxx(__fpga_intern(__fpga_aref(r, 0), __fpga_aref(r, 1)), no_n)) # L:H_CLASS
          str = __fpga_str_new(__fpga_aref(r, 3), __fpga_aref(r, 4)) # strerror(n)
          break
        end
        p = __fpga_aref(r, 5)
      end
      if __fpga_tag(str) == 0 # L:TAG_NIL i == E2C_LEN
        __fpga_iv_set(self_, __fpga_addr(:errno), no_n)
        str = "Unknown error: "
        __fpga_str_cat_str(str, __fpga_int_to_cstr(no_n, 10))
      end
    end
    unless __fpga_tag(m) == 0 # L:TAG_NIL
      __fpga_str_cat_str(str, " - ")
      __fpga_str_cat_str(str, m) # mrb_str_append (m は S)
    end
    __fpga_exc_mesg_set(self_, str)
  end
end

class SystemCallError
  # C: mrbgems/mruby-errno/src/errno.c mrb_sce_init_m
  def initialize(*args)
    __fpga_check_argc(args, 0, 2) # MRB_ARGS_OPT(2)
    unless __fpga_addr(__fpga_class_of(self)) == __fpga_addr(SystemCallError) # mrb_class(mrb, self) != mrb_exc_get_id(...)
      __fpga_check_argc(args, 0, 1) # mrb_exxx_init の mrb_get_args "|S"
      m = __fpga_alen(args) > 0 ? __fpga_ensure_string_type(__fpga_aref(args, 0)) : nil
      __fpga_sce_init(self, m, nil)
      return self
    end
    __fpga_check_argc(args, 1, 2) # mrb_get_args "o|o"
    m = __fpga_aref(args, 0)
    n = __fpga_alen(args) > 1 ? __fpga_aref(args, 1) : nil
    if __fpga_alen(args) == 1
      if __fpga_tag(m) == 3 # L:TAG_INT mrb_integer_p
        n = m
        m = nil
      else
        n = nil
      end
    end
    __fpga_sce_init(self, m, n)
    self
  end

  # C: mrbgems/mruby-errno/src/errno.c mrb_sce_errno
  def errno
    c = __fpga_addr(__fpga_class_of(self)) # mrb_class
    sym = __fpga_addr(:Errno)
    return __fpga_const_get(__fpga_obj(c), sym) if __fpga_const_defined(c, sym, true, false) # mrb_const_defined_at
    __fpga_iv_get(self, __fpga_addr(:errno)) # mrb_attr_get
  end

  # MRB_ARGS_REQ(1) なので引数は 1 つ (mrb_get_args の "o|S" の S は来ない、argc == 1 で msg は nil)
  # C: mrbgems/mruby-errno/src/errno.c mrb_sce_sys_fail
  def self._sys_fail(no)
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
    __fpga_st32(ci + 4, 0) # L:CI_MID mrb->c->ci->mid = 0
    msg = nil
    exc = __fpga_obj(__fpga_slot(__fpga_addr(self), 14)) # L:TT_EXCEPTION mrb_obj_alloc(mrb, MRB_TT_EXCEPTION, sce)
    __fpga_sce_init(exc, msg, no)
    __fpga_exc_raise(exc)
  end
end

module Errno
  # C: mrbgems/mruby-errno/src/errno.c mrb_errno_defined_p
  def self.__errno_defined?(name)
    __fpga_tag(__fpga_errno_lookup(__fpga_obj_to_sym(name))) > 0 # L:TAG_NIL mrb_get_args の n
  end

  # C: mrbgems/mruby-errno/src/errno.c mrb_errno_define
  def self.__errno_define(name)
    sym = __fpga_obj_to_sym(name) # mrb_get_args の n
    no = __fpga_errno_lookup(sym)
    return nil if __fpga_tag(no) == 0 # L:TAG_NIL
    return __fpga_const_get(Errno, __fpga_addr(:NOERROR)) if no < 0 # noe2c: mrb_class_get_under_id(errno_module, NOERROR)
    __fpga_obj(__fpga_errno_define_exxx(sym, no))
  end

  # C: mrbgems/mruby-errno/src/errno.c mrb_errno_list
  def self.__errno_list(list)
    __fpga_ensure_array_type(list) # mrb_get_args の A
    __fpga_check_frozen(__fpga_addr(list)) # mrb_ary_modify
    head = __fpga_alen(list)
    v = __fpga_errno_pool
    pass = 0
    while pass < 2 # e2c、次に noe2c
      p = __fpga_lo(v)
      e = p + __fpga_hi(v)
      while p < e
        r = __fpga_errno_row(p)
        if (__fpga_aref(r, 2) < 0) == (pass == 1)
          id = __fpga_mkval(4, __fpga_intern(__fpga_aref(r, 0), __fpga_aref(r, 1))) # L:TAG_SYM mrb_symbol_value
          __fpga_ary_push(list, id) unless __fpga_errno_included_in_head(list, id, head)
        end
        p = __fpga_aref(r, 5)
      end
      pass += 1
    end
    list
  end
end

class Object
  # C: mrbgems/mruby-errno/src/errno.c ary_included_in_head
  def __fpga_errno_included_in_head(ary, obj, head)
    k = 0
    while k < head && k < __fpga_alen(ary)
      v = __fpga_aref(ary, k)
      return true if __fpga_tag(v) == __fpga_tag(obj) && __fpga_addr(v) == __fpga_addr(obj) # mrb_obj_eq
      k += 1
    end
    false
  end

  # NOERROR (Errno は 0) と、前もって作る Errno::ENOMEM
  # C: mrbgems/mruby-errno/src/errno.c mrb_mruby_errno_gem_init
  def __fpga_init_errno
    e = __fpga_define_class_under(__fpga_addr(Errno), __fpga_addr(:NOERROR), __fpga_addr(SystemCallError))
    __fpga_const_set(e, __fpga_addr(:Errno), 0) # mrb_define_const_id
    __fpga_errno_define_exxx(__fpga_addr(:ENOMEM), 12) # Pre-allocation for Errno::ENOMEM only (musl の ENOMEM)
  end
end
