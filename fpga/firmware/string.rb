# firmware: String と Symbol の C の所 (mruby の src/string.c、src/array.c、src/object.c)
class String
  # C: src/string.c mrb_str_to_s
  def to_s
    return __fpga_str_dup(self) unless __fpga_addr(__fpga_obj_class(self)) == __fpga_addr(String) # mrb->string_class
    self
  end

  alias to_str to_s # string.c は to_s と to_str に同じ関数 mrb_str_to_s を置く

  # C: src/string.c mrb_str_bytesize
  def bytesize
    __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
  end

  # size / length (MRB_UTF8_STRING): 文字の数 (mrb_utf8len が文字と読まないバイトは 1 バイトで 1 文字)
  # C: src/string.c mrb_str_size
  def size
    __fpga_str_char_len(self)
  end

  alias length size # string.c は size と length に同じ関数 mrb_str_size を置く

  # + (string.c の mrb_str_plus)
  # C: src/string.c mrb_str_plus_m
  def +(other)
    __fpga_ensure_string_type(other) # mrb_get_args の S
    a = __fpga_addr(self)
    b = __fpga_addr(other)
    la = __fpga_ld32(a + 8) # L:S_LEN
    lb = __fpga_ld32(b + 8)
    t = __fpga_str_new_capa(la + lb) # str_new(mrb, 0, len) の後に写す
    buf = __fpga_ld32(__fpga_addr(t) + 16) # L:S_PTR
    __fpga_copy(buf, __fpga_ld32(a + 16), la) # L:S_PTR
    __fpga_copy(buf + la, __fpga_ld32(b + 16), lb)
    __fpga_st32(__fpga_addr(t) + 8, la + lb) # L:S_LEN
    __fpga_st8(buf + la + lb, 0)
    # どちらも BINARY か、ASCII の外のバイトを持つ BINARY が片方にあれば BINARY (mrb_str_plus)
    if (__fpga_str_binary_p(self) && __fpga_str_binary_p(other)) || (__fpga_str_binary_p(self) && __fpga_str_ascii_p(self) == false) ||
       (__fpga_str_binary_p(other) && __fpga_str_ascii_p(other) == false)
      __fpga_str_encoding_set(t, true)
    end
    t
  end

  # C: src/string.c mrb_str_equal_m
  def ==(str2)
    __fpga_str_equal(self, str2)
  end

  # C: src/string.c mrb_str_eql
  def eql?(str2)
    __fpga_tag(str2) == 7 && __fpga_tt(__fpga_addr(str2)) == 18 && __fpga_str_eql(self, str2) # L:TAG_OBJ L:TT_STRING
  end

  # C: src/string.c mrb_str_hash_m
  def hash
    __fpga_str_hash(self)
  end

  # C: src/string.c mrb_str_cmp_m
  def <=>(str2)
    return nil unless __fpga_tag(str2) == 7 && __fpga_tt(__fpga_addr(str2)) == 18 # L:TAG_OBJ L:TT_STRING
    __fpga_str_cmp(self, str2)
  end

  # C: src/string.c mrb_str_empty_p
  def empty?
    __fpga_ld32(__fpga_addr(self) + 8) == 0 # L:S_LEN
  end

  # [] / slice: 整数、(位置, 長さ)、Range、String (文字の位置、MRB_UTF8_STRING)
  # C: src/string.c mrb_str_aref_m
  def [](*args)
    __fpga_check_argc(args, 1, 2) # mrb_get_args の o|o
    __fpga_str_aref(self, __fpga_aref(args, 0), __fpga_alen(args) == 2 ? __fpga_aref(args, 1) : __fpga_undef)
  end

  alias slice [] # string.c は [] と slice に同じ関数 mrb_str_aref_m を置く

  # C: src/string.c mrb_str_byteslice
  def byteslice(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    empty = true
    str_len = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    if __fpga_alen(args) == 2
      beg = __fpga_as_int(__fpga_aref(args, 0))
      len = __fpga_as_int(__fpga_aref(args, 1))
    else
      a1 = __fpga_aref(args, 0)
      if __fpga_tag(a1) == 7 && __fpga_tt(__fpga_addr(a1)) == 19 # L:TAG_OBJ L:TT_RANGE
        bl = __fpga_range_beg_len(a1, str_len, true)
        return nil unless bl
        beg = __fpga_aref(bl, 0)
        len = __fpga_aref(bl, 1)
      else
        beg = __fpga_as_int(a1)
        len = 1
        empty = false
      end
    end
    bl = __fpga_str_beg_len(str_len, beg, len)
    return nil unless bl && (empty || (__fpga_aref(bl, 1) == 0) == false)
    __fpga_str_byte_subseq(self, __fpga_aref(bl, 0), __fpga_aref(bl, 1))
  end

  # C: src/string.c mrb_str_include
  def include?(str2)
    __fpga_ensure_string_type(str2) # mrb_get_args の S
    __fpga_str_index_str(self, str2, 0) >= 0
  end

  # C: src/string.c mrb_str_index_m
  def index(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    sub = __fpga_ensure_string_type(__fpga_aref(args, 0)) # S|i
    pos = __fpga_alen(args) == 2 ? __fpga_as_int(__fpga_aref(args, 1)) : 0
    if __fpga_str_single_byte_p(self) # mrb_str_byteindex_m
      len = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
      if pos < 0
        pos += len
        return nil if pos < 0
      end
      return nil if pos > len
      return nil unless __fpga_str_valid_encoding_p(sub)
      pos = __fpga_str_index_str(self, sub, pos)
      return pos == -1 ? nil : pos
    end
    if pos < 0
      pos += __fpga_str_char_len(self)
      return nil if pos < 0
    end
    pos = __fpga_str_index_str_by_char(self, sub, pos)
    pos == -1 ? nil : pos
  end

  # C: src/string.c mrb_str_replace
  def replace(str2)
    __fpga_ensure_string_type(str2) # mrb_get_args の S
    __fpga_str_replace(self, str2)
  end

  alias initialize_copy replace # string.c は initialize_copy と replace に同じ関数 mrb_str_replace を置く

  # << / concat (mruby-string-ext の str_concat_m): Integer は符号位置の文字 (UTF-8)
  # C: mrbgems/mruby-string-ext/src/string.c str_concat_m
  def <<(obj)
    __fpga_str_concat(self, obj)
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_concat_m
  def concat(obj)
    __fpga_str_concat(self, obj)
    self
  end

  # 最初の文字の符号位置 (1 文字 1 バイトの文字列は最初のバイト)
  # C: mrbgems/mruby-string-ext/src/string.c str_ord
  def ord
    p = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
    e = p + __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    __fpga_raise(ArgumentError, "empty string") if p == e
    return __fpga_ld8(p) if __fpga_str_single_byte_p(self) # RSTR_SINGLE_BYTE_P
    d = __fpga_utf8_decode(p, e) # utf8code
    __fpga_raise(ArgumentError, "invalid UTF-8 byte sequence") if __fpga_aref(d, 1) == 1 && __fpga_ld8(p) >= 128 # 0x80
    __fpga_aref(d, 0)
  end

  # BINARY の写し
# C: mrbgems/mruby-string-ext/src/string.c mrb_str_slice_bang
def slice!(arg1, arg2 = __fpga_undef)
  __fpga_check_frozen(__fpga_addr(self))
  str_len = __fpga_str_char_len(self)
  if __fpga_tag(arg2) == 6 # L:TAG_UNDEF argc == 1
    if __fpga_tag(arg1) == 7 && __fpga_tt(__fpga_addr(arg1)) == 18 # L:TAG_OBJ L:TT_STRING
      return nil unless __fpga_str_valid_encoding_p(arg1) # see String#index: a needle that spells no character is found nowhere
      pos = __fpga_str_index(self, __fpga_ld32(__fpga_addr(arg1) + 16), __fpga_ld32(__fpga_addr(arg1) + 8), 0) # L:S_PTR L:S_LEN
      return nil if pos == -1
      beg = __fpga_str_byte_to_char(self, pos)
      return nil if beg < 0
      len = __fpga_str_char_len(arg1)
    elsif __fpga_tag(arg1) == 7 && __fpga_tt(__fpga_addr(arg1)) == 19 # L:TAG_OBJ L:TT_RANGE mrb_range_p
      bl = __fpga_range_beg_len(arg1, str_len, true)
      return nil unless bl # MRB_RANGE_OK でない
      beg, len = bl
    else
      beg = __fpga_as_int(arg1)
      beg += str_len if beg < 0
      return nil if beg < 0 || beg >= str_len
      len = 1
    end
  else
    beg = __fpga_as_int(arg1)
    len = __fpga_as_int(arg2)
    beg += str_len if beg < 0
    return nil if len < 0
    return nil if beg < 0 || beg > str_len
  end
  return nil if beg > str_len
  len = str_len - beg if __fpga_int_add_overflow(beg, len) || beg + len > str_len
  len = 0 if len < 0
  byte_beg = __fpga_str_char_to_byte(self, 0, beg)
  byte_len = __fpga_str_char_to_byte(self, byte_beg, len)
  slen = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
  return nil if byte_beg < 0 || byte_beg > slen || __fpga_int_add_overflow(byte_beg, byte_len) || byte_beg + byte_len > slen
  ptr = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
  result = __fpga_str_new(ptr + byte_beg, byte_len)
  __fpga_str_enc_copy(result, self) # RSTR_ENC_COPY
  __fpga_str_modify(__fpga_addr(self))
  ptr = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
  __fpga_move(ptr + byte_beg, ptr + byte_beg + byte_len, slen - byte_beg - byte_len)
  __fpga_st32(__fpga_addr(self) + 8, slen - byte_len) # L:S_LEN RSTR_SET_LEN
  result
end

  # C: mrbgems/mruby-string-ext/src/string.c str_ascii_only_p
  def ascii_only?
    __fpga_str_ascii_p(self)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_b
  def b
    str = __fpga_str_dup(self)
    __fpga_str_encoding_set(str, true)
    str
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_uplus
  def +@
    __fpga_frozen_p(__fpga_addr(self)) ? __fpga_str_copy_with_class(self) : self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_uminus
  def -@
    return self if __fpga_frozen_p(__fpga_addr(self))
    __fpga_obj_freeze(__fpga_str_copy_with_class(self))
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_uminus
  def dedup
    return self if __fpga_frozen_p(__fpga_addr(self))
    __fpga_obj_freeze(__fpga_str_copy_with_class(self))
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_start_with
  def start_with?(*argv)
    s = __fpga_addr(self)
    i = 0
    while i < __fpga_alen(argv)
      ai = __fpga_gc_arena_save
      sub = __fpga_aref(argv, i)
      __fpga_ensure_string_type(sub)
      __fpga_gc_arena_restore(ai)
      len_l = __fpga_ld32(s + 8) # L:S_LEN
      len_r = __fpga_ld32(__fpga_addr(sub) + 8) # L:S_LEN
      if len_l >= len_r
        return true if __fpga_memcmp(__fpga_ld32(s + 16), __fpga_ld32(__fpga_addr(sub) + 16), len_r) == 0 # L:S_PTR
      end
      i += 1
    end
    false
  end

  # 文字にならない suffix は何も終えない (String#index で見つからないのと同じ)
  # C: mrbgems/mruby-string-ext/src/string.c str_end_with
  def end_with?(*argv)
    s = __fpga_addr(self)
    i = 0
    while i < __fpga_alen(argv)
      ai = __fpga_gc_arena_save
      sub = __fpga_aref(argv, i)
      __fpga_ensure_string_type(sub)
      __fpga_gc_arena_restore(ai)
      if __fpga_str_valid_encoding_p(sub)
        len_l = __fpga_ld32(s + 8) # L:S_LEN
        len_r = __fpga_ld32(__fpga_addr(sub) + 8) # L:S_LEN
        if len_l >= len_r
          return true if __fpga_memcmp(__fpga_ld32(s + 16) + (len_l - len_r), __fpga_ld32(__fpga_addr(sub) + 16), len_r) == 0 # L:S_PTR
        end
      end
      i += 1
    end
    false
  end

  # C: src/string.c mrb_str_inspect
  def inspect
    __fpga_str_escape(self, true)
  end

  # C: src/string.c mrb_str_intern
  def to_sym
    __fpga_mkval(4, __fpga_intern_str(self)) # L:TAG_SYM
  end

  alias intern to_sym # string.c は intern と to_sym に同じ関数 mrb_str_intern を置く

  # C: src/string.c mrb_str_getbyte
  def getbyte(pos)
    pos = __fpga_as_int(pos) # mrb_get_args の i
    len = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    pos += len if pos < 0
    return nil if pos < 0 || len <= pos
    __fpga_ld8(__fpga_ld32(__fpga_addr(self) + 16) + pos) # L:S_PTR
  end

  # C: src/string.c mrb_str_setbyte
  def setbyte(pos, byte)
    pos = __fpga_as_int(pos) # mrb_get_args の ii
    byte = __fpga_as_int(byte)
    s = __fpga_addr(self)
    len = __fpga_ld32(s + 8) # L:S_LEN
    __fpga_raisef(IndexError, "index %i out of string", [pos]) if pos < 0 - len || len <= pos
    pos += len if pos < 0
    __fpga_str_modify(s)
    byte = __fpga_and(byte, 255)
    __fpga_st8(__fpga_ld32(s + 16) + pos, byte) # L:S_PTR
    byte
  end

  # C: src/string.c mrb_str_bytes
  def bytes
    a = []
    p = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
    pend = p + __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    while p < pend
      a.__fpga_push1(__fpga_ld8(p))
      p += 1
    end
    a
  end

  # C: src/string.c mrb_str_times
  def *(times)
    times = __fpga_as_int(times) # mrb_get_args の i
    __fpga_raise(ArgumentError, "negative argument") if times < 0
    n = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    __fpga_raise(ArgumentError, "argument too big") if __fpga_int_mul_overflow(n, times)
    len = n * times
    str2 = __fpga_str_new_capa(len) # str_new(mrb, 0, len)
    p = __fpga_ld32(__fpga_addr(str2) + 16) # L:S_PTR
    if len > 0
      __fpga_copy(p, __fpga_ld32(__fpga_addr(self) + 16), n) # L:S_PTR
      while n <= __fpga_shr(len, 1)
        __fpga_copy(p + n, p, n)
        n *= 2
      end
      __fpga_copy(p + n, p, len - n)
    end
    __fpga_st8(p + len, 0)
    __fpga_st32(__fpga_addr(str2) + 8, len) # L:S_LEN
    __fpga_str_enc_copy(str2, self) # RSTR_ENC_CR_COPY
    str2
  end

  # C: src/string.c mrb_str_aset_m
  def []=(*args)
    __fpga_check_argc(args, 2, 3) # mrb_get_args の oo|S!
    idx = __fpga_aref(args, 0)
    if __fpga_alen(args) == 2
      replace = __fpga_aref(args, 1)
      alen = __fpga_undef
    else
      alen = __fpga_aref(args, 1)
      replace = __fpga_aref(args, 2)
      __fpga_ensure_string_type(replace) unless __fpga_tag(replace) == 0 # L:TAG_NIL S!
    end
    __fpga_str_aset(self, idx, alen, replace)
    replace
  end

  # C: src/string.c mrb_str_capitalize_bang
  def capitalize!
    __fpga_str_capitalize_bang(self)
  end

  # C: src/string.c mrb_str_capitalize
  def capitalize
    str = __fpga_str_dup(self)
    __fpga_str_capitalize_bang(str)
    str
  end

  # C: src/string.c mrb_str_downcase_bang
  def downcase!
    __fpga_str_downcase_bang(self)
  end

  # C: src/string.c mrb_str_downcase
  def downcase
    str = __fpga_str_dup(self)
    __fpga_str_downcase_bang(str)
    str
  end

  # C: src/string.c mrb_str_upcase_bang
  def upcase!
    __fpga_str_upcase_bang(self)
  end

  # C: src/string.c mrb_str_upcase
  def upcase
    str = __fpga_str_dup(self)
    __fpga_str_upcase_bang(str)
    str
  end

  # C: src/string.c mrb_str_chomp_bang
  def chomp!(*args)
    __fpga_str_chomp_bang(self, args)
  end

  # C: src/string.c mrb_str_chomp
  def chomp(*args)
    str = __fpga_str_dup(self)
    __fpga_str_chomp_bang(str, args)
    str
  end

  # C: src/string.c mrb_str_chop_bang
  def chop!
    __fpga_str_chop_bang(self)
  end

  # C: src/string.c mrb_str_chop
  def chop
    str = __fpga_str_dup(self)
    __fpga_str_chop_bang(str)
    str
  end

  # C: src/string.c mrb_str_reverse_bang
  def reverse!
    __fpga_str_reverse_bang(self)
  end

  # C: src/string.c mrb_str_reverse
  def reverse
    str2 = __fpga_str_dup(self)
    __fpga_str_reverse_bang(str2)
    str2
  end

  # C: src/string.c mrb_str_byteindex_m
  def byteindex(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    __fpga_str_byteindex(self, args, true)
  end

  # split と each_line の mrblib が呼ぶ: 位置が文字の途中でもよい (IndexError にしない)
  # C: src/string.c mrb_str_byteindex_unchecked_m
  def __byteindex_unchecked(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    __fpga_str_byteindex(self, args, false)
  end

  # C: src/string.c mrb_str_byterindex_m
  def byterindex(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1,1)
    __fpga_str_byterindex_m(self, args)
  end

  # C: src/string.c mrb_str_rindex_m
  def rindex(*args)
    __fpga_check_argc(args, 1, 2) # mrb_get_args の S|i
    return __fpga_str_byterindex_m(self, args) if __fpga_str_single_byte_p(self)
    sub = __fpga_ensure_string_type(__fpga_aref(args, 0))
    if __fpga_alen(args) == 1
      pos = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    else
      pos = __fpga_as_int(__fpga_aref(args, 1))
      if pos >= 0
        pos = __fpga_str_char_to_byte(self, 0, pos)
      else
        p = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
        send = p + __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
        e = send
        while pos < 0 # 負の pos は終わりから文字を数えて戻る。最初の文字に着くのが中に留まる最後の一歩
          return nil if e == p
          e = __fpga_utf8_char_head(p, e - 1, send)
          pos += 1
        end
        pos = e - p
      end
    end
    return nil unless __fpga_str_valid_encoding_p(sub) # str_index_str を見よ
    pos = __fpga_str_char_rindex(self, sub, pos)
    if pos >= 0
      pos = __fpga_str_byte_to_char(self, pos)
      return nil if pos < 0
      return pos
    end
    nil
  end

  # C: src/string.c mrb_str_split_m
  def split(*args)
    __fpga_check_argc(args, 0, 2) # mrb_get_args の |oi
    argc = __fpga_alen(args)
    spat = argc >= 1 ? __fpga_aref(args, 0) : nil
    lim = argc == 2 ? __fpga_as_int(__fpga_aref(args, 1)) : 0
    i = 0
    lim_p = lim > 0 && argc == 2
    str_len = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    if argc == 2
      if lim == 1
        return [] if str_len == 0
        return [self]
      end
      i = 1
    end
    awk = false
    if argc == 0 || __fpga_tag(spat) == 0 # L:TAG_NIL
      awk = true
    elsif (__fpga_tag(spat) == 7 && __fpga_tt(__fpga_addr(spat)) == 18) == false # L:TAG_OBJ L:TT_STRING
      __fpga_raise(TypeError, "expected String")
    elsif __fpga_ld32(__fpga_addr(spat) + 8) == 1 && __fpga_ld8(__fpga_ld32(__fpga_addr(spat) + 16)) == 32 # L:S_LEN L:S_PTR ' '
      awk = true
    end
    result = []
    beg = 0
    sp = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
    if awk
      skip = true
      idx = beg
      en = beg
      ai = __fpga_gc_arena_save
      while idx < str_len
        c = __fpga_ld8(sp + idx)
        idx += 1
        if skip
          if __fpga_isspace(c)
            beg = idx
          else
            en = idx
            skip = false
            break if lim_p && lim <= i
          end
        elsif __fpga_isspace(c)
          result.__fpga_push1(__fpga_str_byte_subseq(self, beg, en - beg))
          __fpga_gc_arena_restore(ai)
          skip = true
          beg = idx
          i += 1 if lim_p
        else
          en = idx
        end
      end
    else
      pat_len = __fpga_ld32(__fpga_addr(spat) + 8) # L:S_LEN
      idx = 0
      ai = __fpga_gc_arena_save
      while idx < str_len
        if pat_len > 0
          en = __fpga_memsearch(__fpga_ld32(__fpga_addr(spat) + 16), pat_len, sp + idx, str_len - idx) # L:S_PTR
          break if en < 0
        else
          en = __fpga_str_char_to_byte(self, idx, 1)
        end
        result.__fpga_push1(__fpga_str_byte_subseq(self, idx, en))
        __fpga_gc_arena_restore(ai)
        idx += en + pat_len
        i += 1
        break if lim_p && lim <= i
      end
      beg = idx
    end
    if str_len > 0 && (lim_p || str_len > beg || lim < 0)
      tmp = str_len == beg ? __fpga_str_new(sp, 0) : __fpga_str_byte_subseq(self, beg, str_len - beg)
      result.__fpga_push1(tmp)
    end
    if lim_p == false && lim == 0
      len = __fpga_alen(result)
      while len > 0 && __fpga_ld32(__fpga_addr(__fpga_aref(result, len - 1)) + 8) == 0 # L:S_LEN
        __fpga_st32(__fpga_addr(result) + 8, len - 1) # L:A_LEN mrb_ary_pop
        len = __fpga_alen(result)
      end
    end
    result
  end

  # C: src/string.c mrb_str_to_i
  def to_i(*args)
    __fpga_check_argc(args, 0, 1) # mrb_get_args の |i
    base = __fpga_alen(args) == 1 ? __fpga_as_int(__fpga_aref(args, 0)) : 10
    __fpga_raisef(ArgumentError, "illegal radix %i", [base]) if base < 0 || 36 < base
    __fpga_str_len_to_integer(__fpga_ld32(__fpga_addr(self) + 16), __fpga_ld32(__fpga_addr(self) + 8), base, false) # L:S_PTR L:S_LEN mrb_str_to_integer
  end

  # C: src/string.c sub_replace
  def __sub_replace(replace, pat, found)
    __fpga_ensure_string_type(replace) # mrb_get_args の SSi
    __fpga_ensure_string_type(pat)
    found = __fpga_as_int(found)
    slen = __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    __fpga_raise(RuntimeError, "argument out of range") if found < 0 || slen < found
    p = __fpga_ld32(__fpga_addr(replace) + 16) # L:S_PTR
    plen = __fpga_ld32(__fpga_addr(replace) + 8) # L:S_LEN
    match = __fpga_ld32(__fpga_addr(pat) + 16) # L:S_PTR
    mlen = __fpga_ld32(__fpga_addr(pat) + 8) # L:S_LEN
    sptr = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
    result = __fpga_str_new(p, 0)
    self_taken = false
    match_taken = false
    i = 0
    while i < plen
      if (__fpga_ld8(p + i) == 92) == false || i + 1 == plen # '\\'
        __fpga_str_cat(result, p + i, 1)
        i += 1
        next
      end
      i += 1
      c = __fpga_ld8(p + i)
      if c == 92 # '\\'
        __fpga_str_cat(result, p + i, 1) # "\\"
      elsif c == 96 # '`'
        __fpga_str_cat(result, sptr, found)
        self_taken = true
      elsif c == 38 || c == 48 # '&' '0'
        __fpga_str_cat(result, match, mlen)
        match_taken = true
      elsif c == 39 # '\''
        offset = found + mlen
        if slen > offset
          __fpga_str_cat(result, sptr + offset, slen - offset)
          self_taken = true
        end
      elsif c >= 49 && c <= 57 # '1'..'9' 部分の一致は無い (Regexp が無い)
        nil
      else
        __fpga_str_cat(result, p + i - 1, 2)
      end
      i += 1
    end
    if (__fpga_str_binary_p(replace) && __fpga_str_ascii_p(replace) == false) ||
       (match_taken && __fpga_str_binary_p(pat) && __fpga_str_ascii_p(pat) == false) ||
       (self_taken && __fpga_str_binary_p(self) && __fpga_str_ascii_p(self) == false)
      __fpga_str_encoding_set(result, true)
    end
    result
  end

  # C: src/string.c mrb_str_bytesplice
  def bytesplice(*args)
    argc = __fpga_alen(args)
    if argc == 3
      range1 = __fpga_aref(args, 0)
      replace = __fpga_aref(args, 1)
      range2 = __fpga_aref(args, 2)
      if __fpga_tag(range1) == 3 # L:TAG_INT mrb_get_args の iiS
        len1 = __fpga_as_int(replace)
        replace = __fpga_ensure_string_type(range2)
        return __fpga_str_bytesplice(self, range1, len1, replace, 0, __fpga_ld32(__fpga_addr(replace) + 8)) # L:S_LEN
      end
      __fpga_ensure_string_type(replace)
      bl1 = __fpga_range_beg_len(range1, __fpga_ld32(__fpga_addr(self) + 8), false) # L:S_LEN
      if bl1
        bl2 = __fpga_range_beg_len(range2, __fpga_ld32(__fpga_addr(replace) + 8), false) # L:S_LEN
        return __fpga_str_bytesplice(self, __fpga_aref(bl1, 0), __fpga_aref(bl1, 1), replace, __fpga_aref(bl2, 0), __fpga_aref(bl2, 1)) if bl2
      end
    elsif argc == 5
      idx1 = __fpga_as_int(__fpga_aref(args, 0)) # mrb_get_args の iiSii
      len1 = __fpga_as_int(__fpga_aref(args, 1))
      replace = __fpga_ensure_string_type(__fpga_aref(args, 2))
      idx2 = __fpga_as_int(__fpga_aref(args, 3))
      len2 = __fpga_as_int(__fpga_aref(args, 4))
      return __fpga_str_bytesplice(self, idx1, len1, replace, idx2, len2)
    elsif argc == 2
      range1 = __fpga_aref(args, 0) # mrb_get_args の oS
      replace = __fpga_ensure_string_type(__fpga_aref(args, 1))
      bl1 = __fpga_range_beg_len(range1, __fpga_ld32(__fpga_addr(self) + 8), false) # L:S_LEN
      return __fpga_str_bytesplice(self, __fpga_aref(bl1, 0), __fpga_aref(bl1, 1), replace, 0, __fpga_ld32(__fpga_addr(replace) + 8)) if bl1 # L:S_LEN
    end
    __fpga_raise(ArgumentError, "wrong number of arumgnts")
  end
end

class Symbol
  # C: src/object.c mrb_obj_itself
  def to_sym
    self
  end

  # 名前の String (frozen)
  # C: src/symbol.c sym_name
  def name
    s = __fpga_sym_str(__fpga_addr(self))
    __fpga_st32(__fpga_addr(s) + 4, __fpga_or(__fpga_ld32(__fpga_addr(s) + 4), 2048)) # L:H_FLAGS frozen の bit 11
    s
  end

  # C: src/symbol.c sym_cmp
  def <=>(s2)
    return nil unless __fpga_tag(s2) == 4 # L:TAG_SYM
    return 0 if __fpga_addr(s2) == __fpga_addr(self)
    tab = __fpga_image(1076) # L:IMG_symtbl
    i1 = __fpga_addr(self)
    i2 = __fpga_addr(s2)
    len1 = __fpga_ld32(tab + i1 * 8 + 4)
    len2 = __fpga_ld32(tab + i2 * 8 + 4)
    r = __fpga_memcmp(__fpga_ld32(tab + i1 * 8), __fpga_ld32(tab + i2 * 8), len1 < len2 ? len1 : len2)
    if r == 0
      return 0 if len1 == len2
      return len1 > len2 ? 1 : -1
    end
    r > 0 ? 1 : -1
  end

  # :名前。名前が symbol の literal として書けなければ :"..." (str_escape)
  # C: src/symbol.c sym_inspect
  def inspect
    name = __fpga_sym_str(__fpga_addr(self))
    str = ":"
    __fpga_str_cat_str(str, name)
    p = __fpga_ld32(__fpga_addr(name) + 16) # L:S_PTR
    len = __fpga_ld32(__fpga_addr(name) + 8) # L:S_LEN
    unless __fpga_symname_p(p) && __fpga_strlen(p) == len
      str = __fpga_str_escape(str, true)
      q = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
      __fpga_st8(q, 58) # :
      __fpga_st8(q + 1, 34) # "
    end
    str
  end

  # to_s / id2name (symbol.c): シンボル表の名前から新しい String
  # C: src/symbol.c sym_to_s
  def to_s
    __fpga_sym_str(__fpga_addr(self))
  end
end

class Object
  # C: none (D17)
  def __fpga_strlen(p)
    n = 0
    n += 1 until __fpga_ld8(p + n) == 0
    n
  end

  # C: src/symbol.c is_identchar
  def __fpga_identchar_p(c)
    (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
  end

  # C: src/symbol.c is_special_global_name
  def __fpga_special_global_name_p(m)
    c = __fpga_ld8(m)
    if c == 126 || c == 42 || c == 36 || c == 63 || c == 33 || c == 64 || c == 47 || c == 92 || c == 59 || c == 44 ||
       c == 46 || c == 61 || c == 58 || c == 60 || c == 62 || c == 34 || c == 38 || c == 96 || c == 39 || c == 43 || c == 48
      m += 1 # ~ * $ ? ! @ / \ ; , . = : < > " & ` ' + 0
    elsif c == 45 # -
      m += 1
      m += 1 if __fpga_identchar_p(__fpga_ld8(m))
    else
      return false unless c >= 48 && c <= 57 # ISDIGIT
      m += 1 while __fpga_ld8(m) >= 48 && __fpga_ld8(m) <= 57
    end
    __fpga_ld8(m) == 0
  end

  # 名前 (NUL で終わるバイト列) が symbol の literal (:名前) として書けるか
  # C: src/symbol.c symname_p
  def __fpga_symname_p(m)
    c = __fpga_ld8(m)
    return false if c == 0
    localid = false
    id = false
    if c == 36 # $
      m += 1
      return true if __fpga_special_global_name_p(m)
      id = true
    elsif c == 64 # @
      m += 1
      m += 1 if __fpga_ld8(m) == 64
      id = true
    elsif c == 60 # <
      m += 1
      if __fpga_ld8(m) == 60
        m += 1
      elsif __fpga_ld8(m) == 61
        m += 1
        m += 1 if __fpga_ld8(m) == 62
      end
    elsif c == 62 # >
      m += 1
      m += 1 if __fpga_ld8(m) == 62 || __fpga_ld8(m) == 61
    elsif c == 61 # =
      m += 1
      if __fpga_ld8(m) == 126
        m += 1
      elsif __fpga_ld8(m) == 61
        m += 1
        m += 1 if __fpga_ld8(m) == 61
      else
        return false
      end
    elsif c == 42 # *
      m += 1
      m += 1 if __fpga_ld8(m) == 42
    elsif c == 33 # !
      m += 1
      m += 1 if __fpga_ld8(m) == 61 || __fpga_ld8(m) == 126
    elsif c == 43 || c == 45 # + -
      m += 1
      m += 1 if __fpga_ld8(m) == 64
    elsif c == 124 # |
      m += 1
      m += 1 if __fpga_ld8(m) == 124
    elsif c == 38 # &
      m += 1
      m += 1 if __fpga_ld8(m) == 38
    elsif c == 94 || c == 47 || c == 37 || c == 126 || c == 96 # ^ / % ~ `
      m += 1
    elsif c == 91 # [
      m += 1
      return false unless __fpga_ld8(m) == 93
      m += 1
      m += 1 if __fpga_ld8(m) == 61
    else
      localid = (c >= 65 && c <= 90) == false # ISUPPER
      id = true
    end
    if id
      c = __fpga_ld8(m)
      return false unless c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) # ISALPHA
      m += 1 while __fpga_identchar_p(__fpga_ld8(m))
      if localid
        c = __fpga_ld8(m)
        m += 1 if c == 33 || c == 63 || c == 61 # ! ? =
      end
    end
    __fpga_ld8(m) == 0
  end

  # C: include/mruby/value.h mrb_undef_value
  def __fpga_undef
    __fpga_mkval(6, 0) # L:TAG_UNDEF
  end

  # mrb_utf8len の表: 先頭のバイトの上 5bit から、その文字のバイト数 (0 は文字の頭でない)
  # C: src/string.c mrb_utf8len
  def __fpga_utf8len(p, e)
    b = __fpga_ld8(p)
    len = __fpga_ld8(__fpga_ld32(__fpga_addr("\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x02\x02\x02\x02\x03\x03\x04\x00") + 16) + __fpga_shr(b, 3)) # L:S_PTR mrb_utf8len_table
    return 1 if len > e - p || len == 0
    k = 1
    while k < len
      return 1 unless __fpga_and(__fpga_ld8(p + k), 192) == 128 # utf8_islead
      k += 1
    end
    c1 = len > 1 ? __fpga_ld8(p + 1) : 0
    return 1 if b == 192 || b == 193 # 0xC0 0xC1 overlong
    return 1 if b == 224 && c1 < 160 # 0xE0 overlong
    return 1 if b == 237 && c1 > 159 # 0xED surrogate
    return 1 if b == 240 && c1 < 144 # 0xF0 overlong
    return 1 if b == 244 && c1 > 143 # 0xF4 above U+10FFFF
    return 1 if b >= 245 && b <= 247 # 0xF5..0xF7
    len
  end

  # C: src/string.c search_nonascii
  def __fpga_search_nonascii(p, e)
    while p < e
      return p if __fpga_ld8(p) >= 128
      p += 1
    end
    e
  end

  # [文字の数, 正しい UTF-8 か] (壊れた所で止まる)
  # C: src/string.c utf8_valid_count
  def __fpga_utf8_strlen_check(p, e)
    len = 0
    while p < e
      np = __fpga_search_nonascii(p, e)
      len += np - p
      break if np == e
      p = np
      while p < e && __fpga_ld8(p) >= 128
        clen = __fpga_utf8len(p, e)
        return [len, false] if clen == 1
        p += clen
        len += 1
      end
    end
    [len, true]
  end

  # BINARY の文字列 (バイトで読む) か
  #: %a{place:microcode} (untyped s) -> bool
  # C: include/mruby/string.h RSTR_BINARY_P
  def __fpga_str_binary_p(s)
    __fpga_and(__fpga_ld32(__fpga_addr(s) + 4), 8388608) > 0 # L:H_FLAGS L:STR_BINARY
  end

  # encoding の印を BINARY (true) か既定の UTF-8 (false) にする
  # C: include/mruby/internal.h RSTR_ENCODING_SET
  def __fpga_str_encoding_set(s, binary)
    a = __fpga_addr(s)
    f = __fpga_and(__fpga_ld32(a + 4), 4286578687) # L:H_FLAGS 0xFFFFFFFF から L:STR_BINARY (8388608) を除く
    f = __fpga_or(f, 8388608) if binary # L:STR_BINARY
    __fpga_st32(a + 4, f) # L:H_FLAGS
  end

  # 写しは元と同じ encoding で読む (coderange の印は持たない、D111。RSTR_ENC_CR_COPY と RSTR_ENC_CR_COPY_FOR_SUBSTR もこれ)
  # C: include/mruby/internal.h RSTR_ENC_COPY
  def __fpga_str_enc_copy(dst, src)
    __fpga_str_encoding_set(dst, __fpga_str_binary_p(src))
  end

  # 全部 ASCII か (C は答えを MRB_STR_CODERANGE_7BIT に残す。firmware は残さず毎回歩く、D111)
  # C: src/string.c str_ascii_p
  def __fpga_str_ascii_p(s)
    p = __fpga_ld32(__fpga_addr(s) + 16) # L:S_PTR
    e = p + __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    __fpga_search_nonascii(p, e) == e
  end

  # 足したバイトが BINARY で ASCII の外のものなら、足された側も BINARY (mrb_str_cat_str、str_mark_spliced_binary の形)
  # C: src/string.c str_mark_spliced_binary
  def __fpga_str_mark_spliced_binary(str, rep)
    __fpga_str_encoding_set(str, true) if __fpga_str_binary_p(str) == false && __fpga_str_binary_p(rep) && __fpga_str_ascii_p(rep) == false
  end

  # 文字列が UTF-8 として正しいか (BINARY は常に正しい。MRB_STR_CODERANGE の印は持たず、毎回歩く。答えは同じ、D111)
  # C: src/string.c mrb_str_valid_encoding_p
  def __fpga_str_valid_encoding_p(s)
    return true if __fpga_str_binary_p(s)
    p = __fpga_ld32(__fpga_addr(s) + 16) # L:S_PTR
    __fpga_aref(__fpga_utf8_strlen_check(p, p + __fpga_ld32(__fpga_addr(s) + 8)), 1) # L:S_LEN
  end

  # 1 文字 1 バイト (BINARY か全部 ASCII、RSTR_SINGLE_BYTE_P) か
  # C: src/string.c mrb_str_single_byte_p
  def __fpga_str_single_byte_p(s)
    __fpga_str_binary_p(s) || __fpga_str_ascii_p(s)
  end

  # C: src/string.c mrb_str_char_len
  def __fpga_str_char_len(s)
    p = __fpga_ld32(__fpga_addr(s) + 16) # L:S_PTR
    e = p + __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    return e - p if __fpga_str_binary_p(s) # RSTR_SINGLE_BYTE_P
    np = __fpga_search_nonascii(p, e)
    return e - p if np == e
    n = np - p
    while np < e # mrb_utf8_strlen
      if __fpga_ld8(np) < 128
        np += 1
      else
        np += __fpga_utf8len(np, e)
      end
      n += 1
    end
    n
  end

  # 文字の位置 idx (off のバイトから) → バイトの数
  # C: src/string.c mrb_str_char_to_byte
  def __fpga_str_char_to_byte(s, off, idx)
    return idx if __fpga_str_binary_p(s) # RSTR_SINGLE_BYTE_P (全部 ASCII の時は印が無いので歩く、D111)
    o = __fpga_ld32(__fpga_addr(s) + 16) # L:S_PTR
    e = o + __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    p0 = o + off
    p = p0
    i = 0
    while p < e && i < idx
      if __fpga_ld8(p) < 128
        p += 1
      else
        p += __fpga_utf8len(p, e)
      end
      i += 1
    end
    len = p - p0
    len += 1 if i < idx
    len
  end

  # バイトの位置 → 文字の位置 (文字の途中なら -1)
  # C: src/string.c mrb_str_byte_to_char
  def __fpga_str_byte_to_char(s, bi)
    o = __fpga_ld32(__fpga_addr(s) + 16) # L:S_PTR
    len = __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    return -1 if bi < 0 || len < bi
    return bi if __fpga_str_binary_p(s) # RSTR_SINGLE_BYTE_P
    e = o + len
    p = o
    pivot = o + bi
    i = 0
    while p < pivot
      if __fpga_ld8(p) < 128
        p += 1
      else
        p += __fpga_utf8len(p, e)
      end
      i += 1
    end
    return -1 unless p == pivot
    i
  end

  # C: src/string.c mrb_str_index
  def __fpga_str_index(s, sptr, slen, offset)
    len = __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    if offset < 0
      offset += len
      return -1 if offset < 0
    end
    return -1 if len - offset < slen
    return offset if slen == 0
    pos = __fpga_memsearch(sptr, slen, __fpga_ld32(__fpga_addr(s) + 16) + offset, len - offset) # L:S_PTR
    return pos if pos < 0
    pos + offset
  end

  # C: src/string.c str_index_str
  def __fpga_str_index_str(s, str2, offset)
    return -1 unless __fpga_str_valid_encoding_p(str2)
    __fpga_str_index(s, __fpga_ld32(__fpga_addr(str2) + 16), __fpga_ld32(__fpga_addr(str2) + 8), offset) # L:S_PTR L:S_LEN
  end

  # C: src/string.c str_index_str_by_char
  def __fpga_str_index_str_by_char(s, sub, pos)
    return -1 unless __fpga_str_valid_encoding_p(sub)
    pos = __fpga_str_char_to_byte(s, 0, pos) if pos > 0
    pos = __fpga_str_index(s, __fpga_ld32(__fpga_addr(sub) + 16), __fpga_ld32(__fpga_addr(sub) + 8), pos) # L:S_PTR L:S_LEN
    pos = __fpga_str_byte_to_char(s, pos) if pos > 0
    pos
  end

  # [beg, len] か false
  # C: src/string.c mrb_str_beg_len
  def __fpga_str_beg_len(str_len, beg, len)
    return false if str_len < beg || len < 0
    if beg < 0
      beg += str_len
      return false if beg < 0
    end
    len = str_len - beg if len > str_len - beg
    len = 0 if len <= 0
    [beg, len]
  end

  # バイトの部分を新しい String に (mruby は長ければ共有するが、見える意味は同じ)
  # C: src/string.c mrb_str_byte_subseq
  def __fpga_str_byte_subseq(s, beg, len)
    t = __fpga_str_new(__fpga_ld32(__fpga_addr(s) + 16) + beg, len) # L:S_PTR
    __fpga_str_enc_copy(t, s) # RSTR_ENC_CR_COPY_FOR_SUBSTR
    t
  end

  # C: src/string.c str_subseq
  def __fpga_str_subseq(s, beg, len)
    beg = __fpga_str_char_to_byte(s, 0, beg)
    len = __fpga_str_char_to_byte(s, beg, len)
    __fpga_str_byte_subseq(s, beg, len)
  end

  # 文字の頭 (p が続きのバイトなら、そこへ届く頭まで戻る)
  # C: src/string.c mrb_utf8_char_head
  def __fpga_utf8_char_head(o, p, e)
    return p if p >= e || (__fpga_and(__fpga_ld8(p), 192) == 128) == false
    back = 1
    while back <= 3 && back <= p - o
      lead = p - back
      unless __fpga_and(__fpga_ld8(lead), 192) == 128
        return __fpga_utf8len(lead, e) > back ? lead : p
      end
      back += 1
    end
    p
  end

  # C: src/string.c str_substr
  def __fpga_str_substr(s, beg, len)
    slen = __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    if __fpga_str_single_byte_p(s)
      bl = __fpga_str_beg_len(slen, beg, len)
      return bl ? __fpga_str_byte_subseq(s, __fpga_aref(bl, 0), __fpga_aref(bl, 1)) : nil
    end
    return nil if len < 0
    o = __fpga_ld32(__fpga_addr(s) + 16) # L:S_PTR
    if beg < 0
      e = o + slen
      p = e
      n = beg
      while n < 0
        return nil if p == o
        p = __fpga_utf8_char_head(o, p - 1, e)
        n += 1
      end
      bbeg = p - o
    else
      bbeg = __fpga_str_char_to_byte(s, 0, beg)
      return nil if bbeg > slen
    end
    blen = __fpga_str_char_to_byte(s, bbeg, len)
    blen = slen - bbeg if blen > slen - bbeg
    __fpga_str_byte_subseq(s, bbeg, blen)
  end

  # [種類, beg, len]。種類は 1 STR_BYTE_RANGE_CORRECTED、2 STR_CHAR_RANGE、3 STR_CHAR_RANGE_CORRECTED、-1 STR_OUT_OF_RANGE
  # C: src/string.c str_convert_range
  def __fpga_str_convert_range(str, idx, alen)
    return [2, __fpga_as_int(idx), __fpga_as_int(alen)] unless __fpga_tag(alen) == 6 # L:TAG_UNDEF
    if __fpga_tag(idx) == 7 && __fpga_tt(__fpga_addr(idx)) == 18 # L:TAG_OBJ L:TT_STRING
      beg = __fpga_str_index_str(str, idx, 0)
      return [-1, 0, 0] if beg < 0
      return [1, beg, __fpga_ld32(__fpga_addr(idx) + 8)] # L:S_LEN
    end
    if __fpga_tag(idx) == 7 && __fpga_tt(__fpga_addr(idx)) == 19 # L:TAG_OBJ L:TT_RANGE
      bl = __fpga_range_beg_len(idx, __fpga_str_char_len(str), true)
      return [-1, 0, 0] unless bl
      return [3, __fpga_aref(bl, 0), __fpga_aref(bl, 1)]
    end
    [2, __fpga_as_int(idx), 1] # mrb_ensure_int_type
  end

  # C: src/string.c mrb_str_aref
  def __fpga_str_aref(str, idx, alen)
    r = __fpga_str_convert_range(str, idx, alen)
    kind = __fpga_aref(r, 0)
    beg = __fpga_aref(r, 1)
    len = __fpga_aref(r, 2)
    return __fpga_str_subseq(str, beg, len) if kind == 3 # STR_CHAR_RANGE_CORRECTED
    if kind == 2 # STR_CHAR_RANGE
      str = __fpga_str_substr(str, beg, len)
      return nil if __fpga_tag(alen) == 6 && __fpga_tag(str) == 7 && __fpga_ld32(__fpga_addr(str) + 8) == 0 # L:TAG_UNDEF L:TAG_OBJ L:S_LEN
      return str
    end
    if kind == 1 # STR_BYTE_RANGE_CORRECTED
      return __fpga_str_dup(idx) if __fpga_tag(idx) == 7 && __fpga_tt(__fpga_addr(idx)) == 18 # L:TAG_OBJ L:TT_STRING
      return __fpga_str_byte_subseq(str, beg, len)
    end
    nil
  end

  # C: src/string.c str_out_of_index
  def __fpga_str_out_of_index(index)
    __fpga_raisef(IndexError, "index %v out of string", [index])
  end

  # pos から end の前までを rep (nil は空) にする
  # C: src/string.c str_replace_partial
  def __fpga_str_replace_partial(src, pos, en, rep)
    str = __fpga_addr(src)
    len = __fpga_ld32(str + 8) # L:S_LEN
    en = len if en > len
    __fpga_str_out_of_index(pos) if pos < 0 || pos > len
    replen = __fpga_tag(rep) == 0 ? 0 : __fpga_ld32(__fpga_addr(rep) + 8) # L:TAG_NIL L:S_LEN
    __fpga_raise(RuntimeError, "string size too big") if __fpga_int_add_overflow(replen, len - (en - pos))
    newlen = replen + len - (en - pos)
    if pos == en && en == len && __fpga_tag(rep) > 0 # L:TAG_NIL 終わりの空の範囲を替えるのは足すこと
      __fpga_str_cat(src, __fpga_ld32(__fpga_addr(rep) + 16), replen) # L:S_PTR
      __fpga_str_mark_spliced_binary(src, rep)
      return src
    end
    __fpga_str_modify(str)
    __fpga_str_resize_capa(str, newlen) if len < newlen
    strp = __fpga_ld32(str + 16) # L:S_PTR
    __fpga_move(strp + newlen - (len - en), strp + en, len - en)
    __fpga_move(strp + pos, __fpga_ld32(__fpga_addr(rep) + 16), replen) if __fpga_tag(rep) > 0 # L:TAG_NIL L:S_PTR
    __fpga_st32(str + 8, newlen) # L:S_LEN
    __fpga_st8(strp + newlen, 0)
    __fpga_str_resize_capa(str, newlen) if len - newlen >= 256 # shrink_threshold
    __fpga_str_mark_spliced_binary(src, rep) if __fpga_tag(rep) > 0 # L:TAG_NIL
    src
  end

  # C: src/string.c mrb_str_aset
  def __fpga_str_aset(str, idx, alen, replace)
    __fpga_ensure_string_type(replace)
    r = __fpga_str_convert_range(str, idx, alen)
    kind = __fpga_aref(r, 0)
    beg = __fpga_aref(r, 1)
    len = __fpga_aref(r, 2)
    __fpga_raise(IndexError, "string not matched") if kind == -1 # STR_OUT_OF_RANGE
    if kind == 2 # STR_CHAR_RANGE
      __fpga_raisef(IndexError, "negative length %v", [alen]) if len < 0
      charlen = __fpga_str_char_len(str)
      beg += charlen if beg < 0
      __fpga_str_out_of_index(idx) if beg < 0 || beg > charlen
    end
    if kind >= 2 # STR_CHAR_RANGE_CORRECTED
      beg = __fpga_str_char_to_byte(str, 0, beg)
      len = __fpga_str_char_to_byte(str, beg, len)
    end
    __fpga_raise(RuntimeError, "string index too big") if __fpga_int_add_overflow(beg, len)
    __fpga_str_replace_partial(str, beg, beg + len, replace)
  end

  # 書く前の用意: frozen なら FrozenError (firmware の String は buffer を共有しないので、共有を解くことは無い)
  # C: src/string.c mrb_str_modify
  def __fpga_str_modify(s)
    __fpga_check_frozen(s)
  end

  # 容量を capacity バイトにする (mrb_realloc と同じく、前の中身は収まるだけ写す)
  # C: src/string.c resize_capa
  def __fpga_str_resize_capa(s, capacity)
    buf = __fpga_ld32(s + 16) # L:S_PTR
    if buf == s + 24 # L:S_EMBED_AT
      if capacity <= 39 # L:S_EMBED
        capa = 39 # L:S_EMBED
      else
        capa = capacity
        buf = __fpga_malloc(capacity + 1)
        __fpga_copy(buf, s + 24, 40) # L:S_EMBED_AT 枠の中から外へ
      end
    else
      capa = capacity
      buf = __fpga_realloc(buf, capacity + 1)
    end
    # C の heap の道は realloc だけで NUL を書かない (容量に直に書いた中身が残る、base64 の encode など)。
    # 縮めて長さが容量を超える時だけ長さを詰める (C は mrb_str_resize がすぐ後に長さと NUL を書く)
    len = __fpga_ld32(s + 8) # L:S_LEN
    if len > capacity
      len = capacity
      __fpga_st8(buf + len, 0)
    end
    __fpga_st32(s + 8, len) # L:S_LEN
    __fpga_st32(s + 16, buf) # L:S_PTR
    __fpga_st32(s + 12, capa) # L:S_CAPA
  end

  # C: src/string.c mrb_str_resize
  def __fpga_str_resize(str, len)
    s = __fpga_addr(str)
    __fpga_str_modify(s)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    unless len == slen
      __fpga_str_resize_capa(s, len) if slen < len || slen - len > 256
      __fpga_st32(s + 8, len) # L:S_LEN
      __fpga_st8(__fpga_ld32(s + 16) + len, 0) # L:S_PTR
    end
    str
  end

  # C: src/string.c str_byteindex
  def __fpga_str_byteindex(str, args, check_pos)
    sub = __fpga_ensure_string_type(__fpga_aref(args, 0)) # mrb_get_args の S|i
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    if __fpga_alen(args) == 1
      pos = 0
    else
      pos = __fpga_as_int(__fpga_aref(args, 1))
      if pos < 0
        pos += len
        return nil if pos < 0
      end
    end
    return nil if pos > len
    __fpga_str_check_byte_pos(str, pos) if check_pos
    return nil unless __fpga_str_valid_encoding_p(sub) # str_index_str を見よ
    pos = __fpga_str_index_str(str, sub, pos)
    return nil if pos == -1
    pos
  end

  # initialize の中身。orig と capacity は無ければ undef
  # C: src/string.c mrb_str_initialize
  def __fpga_str_initialize(str, orig, capacity)
    orig = __fpga_str_new(0, 0) if __fpga_tag(orig) == 6 # L:TAG_UNDEF
    __fpga_str_replace(str, orig)
    unless __fpga_tag(capacity) == 6 # L:TAG_UNDEF
      s = __fpga_addr(str)
      capa = __fpga_as_int(capacity)
      if capa > __fpga_ld32(s + 8) # L:S_LEN
        __fpga_str_modify(s)
        __fpga_str_resize_capa(s, capa) if capa > __fpga_ld32(s + 12) # L:S_CAPA
      end
    end
  end

  # C: src/string.c mrb_str_new_capa
  def __fpga_str_new_capa(capa)
    s = __fpga_str_new(0, 0)
    __fpga_str_resize_capa(__fpga_addr(s), capa)
    s
  end

  # C: src/string.c mrb_str_dup
  def __fpga_str_dup(str)
    dup = __fpga_str_new(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8)) # L:S_PTR L:S_LEN
    __fpga_str_enc_copy(dup, str) # mrb_str_replace_str の RSTR_ENC_CR_COPY
    dup
  end

  # mrb_str_dup で、受け手のクラス (特異クラスでなく) を写す。initialize_copy は呼ばない。新しい object なので write barrier は要らない
  # C: mrbgems/mruby-string-ext/src/string.c str_copy_with_class
  def __fpga_str_copy_with_class(str)
    copy = __fpga_str_dup(str)
    __fpga_st32(__fpga_addr(copy) + 0, __fpga_addr(__fpga_obj_class(str))) # L:H_CLASS
    copy
  end

  # 中身を s2 の中身にする (mruby は短ければ埋め込み、長ければ共有するが、見える意味は同じ)
  # C: src/string.c str_replace
  def __fpga_str_replace(str1, str2)
    a = __fpga_addr(str1)
    __fpga_check_frozen(a)
    return str1 if a == __fpga_addr(str2)
    len = __fpga_ld32(__fpga_addr(str2) + 8) # L:S_LEN
    old = __fpga_ld32(a + 16) # L:S_PTR
    if len <= 39 # L:S_EMBED
      buf = a + 24 # L:S_EMBED_AT
      capa = 39 # L:S_EMBED
    else
      buf = __fpga_malloc(len + 1)
      capa = len
    end
    __fpga_copy(buf, __fpga_ld32(__fpga_addr(str2) + 16), len) # L:S_PTR
    __fpga_st8(buf + len, 0)
    __fpga_free(old) unless old == a + 24 # L:S_EMBED_AT
    __fpga_st32(a + 16, buf) # L:S_PTR
    __fpga_st32(a + 8, len) # L:S_LEN
    __fpga_st32(a + 12, capa) # L:S_CAPA
    __fpga_str_enc_copy(str1, str2) # RSTR_ENC_CR_COPY
    str1
  end

  # C: include/mruby.h ISUPPER
  def __fpga_isupper(c)
    c >= 65 && c <= 90
  end

  # C: include/mruby.h ISALPHA
  def __fpga_isalpha(c)
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
  end

  # C: include/mruby.h ISLOWER
  def __fpga_islower(c)
    c >= 97 && c <= 122
  end

  # C: include/mruby.h TOUPPER
  def __fpga_toupper(c)
    __fpga_islower(c) ? __fpga_and(c, 95) : c # 0x5f
  end

  # C: include/mruby.h TOLOWER
  def __fpga_tolower(c)
    __fpga_isupper(c) ? __fpga_or(c, 32) : c # 0x20
  end

  # C: src/string.c ascii_case_conv
  def __fpga_ascii_case_conv(c, mode, first)
    return __fpga_toupper(c) if mode == 1 # MRB_CASE_UP
    return first ? __fpga_toupper(c) : __fpga_tolower(c) if mode == 2 # MRB_CASE_CAPITALIZE
    return __fpga_isupper(c) ? __fpga_tolower(c) : __fpga_toupper(c) if mode == 3 # MRB_CASE_SWAP
    __fpga_tolower(c)
  end

  # C: src/string.c case_kind_of
  def __fpga_case_kind_of(mode, first)
    return 1 if mode == 1 # MRB_CASE_UP → MRB_CASE_KIND_UPPER
    return first ? 2 : 0 if mode == 2 # MRB_CASE_CAPITALIZE → TITLE か LOWER
    return 3 if mode == 3 # MRB_CASE_SWAP
    return 4 if mode == 4 # MRB_CASE_FOLD
    0 # MRB_CASE_KIND_LOWER
  end

  # o の len の後ろに need バイトの場所 (書く所の番地)
  # C: src/string.c case_out_room
  def __fpga_case_out_room(o, len, need)
    capa = __fpga_ld32(o + 12) # L:S_CAPA
    if capa - len < need
      __fpga_raise(ArgumentError, "string size too big") if __fpga_int_add_overflow(len, need)
      want = len + need
      while capa < want
        if __fpga_int_mul_overflow(capa, 2)
          capa = want
          break
        end
        capa *= 2
      end
      __fpga_st32(o + 8, len) # L:S_LEN
      __fpga_str_resize_capa(o, capa)
    end
    __fpga_ld32(o + 16) + len # L:S_PTR
  end

  # [符号位置, バイトの数]
  # C: src/string.c mrb_utf8_decode
  def __fpga_utf8_decode(p, e)
    c = __fpga_ld8(p)
    n = __fpga_utf8len(p, e)
    if n == 2
      return [__fpga_or(__fpga_shl(__fpga_and(c, 31), 6), __fpga_and(__fpga_ld8(p + 1), 63)), n]
    elsif n == 3
      cp = __fpga_or(__fpga_shl(__fpga_and(c, 15), 12), __fpga_shl(__fpga_and(__fpga_ld8(p + 1), 63), 6))
      return [__fpga_or(cp, __fpga_and(__fpga_ld8(p + 2), 63)), n]
    elsif n == 4
      cp = __fpga_or(__fpga_shl(__fpga_and(c, 7), 18), __fpga_shl(__fpga_and(__fpga_ld8(p + 1), 63), 12))
      cp = __fpga_or(cp, __fpga_shl(__fpga_and(__fpga_ld8(p + 2), 63), 6))
      return [__fpga_or(cp, __fpga_and(__fpga_ld8(p + 3), 63)), n]
    end
    [c, n]
  end

  # 表の言う文字を持つ文字列を変える。答えは横に作り、最後に文字列が中身を取る (変えなければ false)
  # C: src/string.c str_case_convert_utf8
  def __fpga_str_case_convert_utf8(str, mode)
    s = __fpga_addr(str)
    p = __fpga_ld32(s + 16) # L:S_PTR
    pend = p + __fpga_ld32(s + 8) # L:S_LEN
    out = __fpga_str_new_capa(__fpga_ld32(s + 8)) # L:S_LEN
    o = __fpga_addr(out)
    dlen = 0
    modify = false
    first = true
    while p < pend
      d = __fpga_case_out_room(o, dlen, 8) # MRB_UNI_CASE_MAX_BYTES
      if __fpga_ld8(p) < 128
        dend = __fpga_ld32(o + 16) + __fpga_ld32(o + 12) # L:S_PTR L:S_CAPA
        while true
          c = __fpga_ld8(p)
          p += 1
          r = __fpga_ascii_case_conv(c, mode, first)
          first = false
          modify = true unless r == c
          __fpga_st8(d, r)
          d += 1
          break unless p < pend && __fpga_ld8(p) < 128 && d < dend
        end
        dlen = d - __fpga_ld32(o + 16) # L:S_PTR
        next
      end
      src = p
      dec = __fpga_utf8_decode(p, pend)
      cp = __fpga_aref(dec, 0)
      clen = __fpga_aref(dec, 1)
      __fpga_raise(ArgumentError, "input string invalid") if clen == 1
      n = __fpga_uni_case_map(__fpga_case_kind_of(mode, first), cp, d)
      if n == 0 # 写しの無い文字はそのまま
        __fpga_copy(d, src, clen)
        n = clen
      end
      p += clen
      first = false
      modify = true unless n == clen && __fpga_memeq(d, src, n)
      dlen += n
    end
    return false unless modify
    __fpga_st32(o + 8, dlen) # L:S_LEN
    __fpga_st8(__fpga_ld32(o + 16) + dlen, 0) # L:S_PTR
    __fpga_str_replace(str, out)
    true
  end

  # 1 変えた、0 変えない、-1 全部 ASCII (呼んだ側の ASCII の loop に任せる)
  # C: src/string.c mrb_str_case_convert_unicode
  def __fpga_str_case_convert_unicode(str, mode)
    return -1 if __fpga_str_binary_p(str) || __fpga_str_ascii_p(str)
    __fpga_check_frozen(__fpga_addr(str))
    __fpga_str_case_convert_utf8(str, mode) ? 1 : 0
  end

  # C: src/string.c mrb_str_capitalize_bang
  def __fpga_str_capitalize_bang(str)
    uc = __fpga_str_case_convert_unicode(str, 2) # MRB_CASE_CAPITALIZE
    return uc == 1 ? str : nil if uc >= 0
    modify = false
    s = __fpga_addr(str)
    len = __fpga_ld32(s + 8) # L:S_LEN
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    p = __fpga_ld32(s + 16) # L:S_PTR
    pend = p + len
    return nil if len == 0
    if __fpga_islower(__fpga_ld8(p))
      __fpga_st8(p, __fpga_toupper(__fpga_ld8(p)))
      modify = true
    end
    p += 1
    while p < pend
      if __fpga_isupper(__fpga_ld8(p))
        __fpga_st8(p, __fpga_tolower(__fpga_ld8(p)))
        modify = true
      end
      p += 1
    end
    modify ? str : nil
  end

  # C: src/string.c mrb_str_downcase_bang
  def __fpga_str_downcase_bang(str)
    uc = __fpga_str_case_convert_unicode(str, 0) # MRB_CASE_DOWN
    return uc == 1 ? str : nil if uc >= 0
    modify = false
    s = __fpga_addr(str)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    p = __fpga_ld32(s + 16) # L:S_PTR
    pend = p + __fpga_ld32(s + 8) # L:S_LEN
    while p < pend
      if __fpga_isupper(__fpga_ld8(p))
        __fpga_st8(p, __fpga_tolower(__fpga_ld8(p)))
        modify = true
      end
      p += 1
    end
    modify ? str : nil
  end

  # C: src/string.c mrb_str_upcase_bang
  def __fpga_str_upcase_bang(str)
    uc = __fpga_str_case_convert_unicode(str, 1) # MRB_CASE_UP
    return uc == 1 ? str : nil if uc >= 0
    modify = false
    s = __fpga_addr(str)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    p = __fpga_ld32(s + 16) # L:S_PTR
    pend = p + __fpga_ld32(s + 8) # L:S_LEN
    while p < pend
      if __fpga_islower(__fpga_ld8(p))
        __fpga_st8(p, __fpga_toupper(__fpga_ld8(p)))
        modify = true
      end
      p += 1
    end
    modify ? str : nil
  end

  # C: src/string.c mrb_str_chomp_bang
  def __fpga_str_chomp_bang(str, args)
    __fpga_check_argc(args, 0, 1) # mrb_get_args の |S
    argc = __fpga_alen(args)
    rs = argc == 1 ? __fpga_ensure_string_type(__fpga_aref(args, 0)) : nil
    s = __fpga_addr(str)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    len = __fpga_ld32(s + 8) # L:S_LEN
    p = __fpga_ld32(s + 16) # L:S_PTR
    smart = argc == 0 # smart_chomp
    if smart
      return nil if len == 0
    else
      return nil if len == 0
      return nil unless __fpga_str_valid_encoding_p(rs) # str_index_str を見よ: 文字にならない区切りは何も終えない
      rsp = __fpga_ld32(__fpga_addr(rs) + 16) # L:S_PTR
      rslen = __fpga_ld32(__fpga_addr(rs) + 8) # L:S_LEN
      if rslen == 0
        while len > 0 && __fpga_ld8(p + len - 1) == 10 # '\n'
          len -= 1
          len -= 1 if len > 0 && __fpga_ld8(p + len - 1) == 13 # '\r'
        end
        if len < __fpga_ld32(s + 8) # L:S_LEN
          __fpga_st32(s + 8, len) # L:S_LEN
          __fpga_st8(p + len, 0)
          return str
        end
        return nil
      end
      return nil if rslen > len
      newline = __fpga_ld8(rsp + rslen - 1)
      smart = rslen == 1 && newline == 10 # '\n'
    end
    if smart
      c = __fpga_ld8(p + len - 1)
      if c == 10 # '\n'
        len -= 1
        len -= 1 if len > 0 && __fpga_ld8(p + len - 1) == 13 # '\r'
      elsif c == 13 # '\r'
        len -= 1
      else
        return nil
      end
      __fpga_st32(s + 8, len) # L:S_LEN
      __fpga_st8(p + len, 0)
      return str
    end
    pp = p + len - rslen
    if __fpga_ld8(p + len - 1) == newline && (rslen <= 1 || __fpga_memcmp(rsp, pp, rslen) == 0)
      # バイトが合っても、文字の終わりの一部なら切らない ("あ".chomp("\x82"))
      return nil if __fpga_str_single_byte_p(str) == false && (__fpga_utf8_char_head(p, pp, p + len) == pp) == false
      __fpga_st32(s + 8, len - rslen) # L:S_LEN
      __fpga_st8(p + len - rslen, 0)
      return str
    end
    nil
  end

  # C: src/string.c mrb_str_chop_bang
  def __fpga_str_chop_bang(str)
    s = __fpga_addr(str)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    slen = __fpga_ld32(s + 8) # L:S_LEN
    return nil unless slen > 0
    t = __fpga_ld32(s + 16) # L:S_PTR
    len = slen - 1
    len = __fpga_utf8_char_head(t, t + slen - 1, t + slen) - t unless __fpga_str_single_byte_p(str)
    len -= 1 if __fpga_ld8(t + len) == 10 && len > 0 && __fpga_ld8(t + len - 1) == 13 # '\n' '\r'
    __fpga_st32(s + 8, len) # L:S_LEN
    __fpga_st8(t + len, 0)
    str
  end

  # p から e までを逆に (両端を含む)
  # C: src/string.c str_reverse
  def __fpga_str_reverse(p, e)
    while p < e
      c = __fpga_ld8(p)
      __fpga_st8(p, __fpga_ld8(e))
      __fpga_st8(e, c)
      p += 1
      e -= 1
    end
  end

  # C: src/string.c mrb_str_reverse_bang
  def __fpga_str_reverse_bang(str)
    s = __fpga_addr(str)
    utf8_len = __fpga_str_char_len(str)
    len = __fpga_ld32(s + 8) # L:S_LEN
    if utf8_len < 2 # 1 文字か 0 文字はそのまま。それでも壊す呼び出しなので frozen は調べる
      __fpga_check_frozen(s)
      return str
    end
    if utf8_len < len
      __fpga_str_modify(s) # mrb_str_modify_keep_cr
      p = __fpga_ld32(s + 16) # L:S_PTR
      e = p + len
      while p < e # 文字ごとにバイトを逆にしてから、全体を逆に
        clen = __fpga_utf8len(p, e)
        __fpga_str_reverse(p, p + clen - 1)
        p += clen
      end
    elsif len > 1
      __fpga_str_modify(s) # mrb_str_modify_keep_cr
    else
      __fpga_check_frozen(s)
      return str
    end
    p = __fpga_ld32(s + 16) # L:S_PTR bytes:
    __fpga_str_reverse(p, p + len - 1)
    str
  end

  # 文字の途中を指すバイトの位置は IndexError (1 文字 1 バイトの文字列はどこも境目)
  # C: src/string.c mrb_str_check_byte_pos
  def __fpga_str_check_byte_pos(str, pos)
    return if __fpga_str_single_byte_p(str)
    b = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    p = b + pos
    unless __fpga_utf8_char_head(b, p, b + __fpga_ld32(__fpga_addr(str) + 8)) == p # L:S_LEN
      __fpga_raisef(IndexError, "offset %i does not land on character boundary", [pos])
    end
  end

  # C: src/string.c mrb_str_byterindex_m
  def __fpga_str_byterindex_m(str, args)
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    sub = __fpga_ensure_string_type(__fpga_aref(args, 0)) # mrb_get_args の S|i
    if __fpga_alen(args) == 1
      pos = len
    else
      pos = __fpga_as_int(__fpga_aref(args, 1))
      if pos < 0
        pos += len
        return nil if pos < 0
      end
      pos = len if pos > len
    end
    __fpga_str_check_byte_pos(str, pos)
    return nil unless __fpga_str_valid_encoding_p(sub) # str_index_str を見よ
    pos = __fpga_str_byterindex(str, sub, pos)
    return nil if pos < 0
    pos
  end

  # 後ろから 1 バイトずつ sub を探す
  # C: src/string.c str_byterindex
  def __fpga_str_byterindex(str, sub, pos)
    len = __fpga_ld32(__fpga_addr(sub) + 8) # L:S_LEN
    slen = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    return -1 if slen < len
    pos = slen - len if slen - pos < len
    return pos if len == 0
    sbeg = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    t = __fpga_ld32(__fpga_addr(sub) + 16) # L:S_PTR
    head = __fpga_ld8(t)
    i = pos
    while 0 <= i
      return i if __fpga_ld8(sbeg + i) == head && __fpga_memcmp(sbeg + i, t, len) == 0
      i -= 1
    end
    -1
  end

  # 後ろから文字の境目で sub を探す
  # C: src/string.c str_char_rindex
  def __fpga_str_char_rindex(str, sub, pos)
    len = __fpga_ld32(__fpga_addr(sub) + 8) # L:S_LEN
    slen = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    return -1 if slen < len
    pos = slen - len if slen - pos < len
    sbeg = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    send = sbeg + slen
    s = sbeg + pos
    t = __fpga_ld32(__fpga_addr(sub) + 16) # L:S_PTR
    return pos if len == 0
    s = __fpga_utf8_char_head(sbeg, s, send)
    head = __fpga_ld8(t)
    while true
      return s - sbeg if __fpga_ld8(s) == head && send - s >= len && __fpga_memcmp(s, t, len) == 0
      break if s == sbeg
      s = __fpga_utf8_char_head(sbeg, s - 1, send)
    end
    -1
  end

  # x (m バイト) が y (n バイト) の中にある位置 (無ければ -1)
  # C: src/string.c mrb_memsearch
  def __fpga_memsearch(x, m, y, n)
    return -1 if m > n
    return __fpga_memeq(x, y, m) ? 0 : -1 if m == n
    return 0 if m < 1
    k = 0
    while k + m <= n # memchr / memsearch_swar
      return k if __fpga_memeq(y + k, x, m)
      k += 1
    end
    -1
  end

  # C: src/string.c conv_digit
  def __fpga_conv_digit(c)
    return c - 48 if __fpga_isdigit(c)
    return c - 87 if __fpga_islower(c) # c - 'a' + 10
    return c - 55 if __fpga_isupper(c) # c - 'A' + 10
    -1
  end

  # C: src/string.c mrb_str_len_to_integer
  def __fpga_str_len_to_integer(str, len, base, badcheck)
    p = str
    pend = str + len
    sign = 1
    n = 0
    if p == 0
      __fpga_str_bad_number(str, len) if badcheck
      return 0
    end
    p += 1 while p < pend && __fpga_isspace(__fpga_ld8(p))
    if __fpga_ld8(p) == 43 # '+'
      p += 1
    elsif __fpga_ld8(p) == 45 # '-'
      p += 1
      sign = 0
    end
    if base <= 0
      if __fpga_ld8(p) == 48 # '0'
        c = __fpga_ld8(p + 1)
        if c == 120 || c == 88 # x X
          base = 16
        elsif c == 98 || c == 66 # b B
          base = 2
        elsif c == 111 || c == 79 # o O
          base = 8
        elsif c == 100 || c == 68 # d D
          base = 10
        else
          base = 8
        end
      elsif base < -1
        __fpga_raisef(ArgumentError, "illegal radix %i", [base]) if base < -9223372036854775807 # -MRB_INT_MAX
        base = 0 - base
      else
        base = 10
      end
    end
    c = __fpga_ld8(p + 1)
    if base == 2
      p += 2 if __fpga_ld8(p) == 48 && (c == 98 || c == 66) # 0b 0B
    elsif base == 8
      p += 2 if __fpga_ld8(p) == 48 && (c == 111 || c == 79) # 0o 0O
    elsif base == 10
      p += 2 if __fpga_ld8(p) == 48 && (c == 100 || c == 68) # 0d 0D
    elsif base == 16
      p += 2 if __fpga_ld8(p) == 48 && (c == 120 || c == 88) # 0x 0X
    elsif base < 2 || 36 < base
      __fpga_raisef(ArgumentError, "illegal radix %i", [base])
    end
    if p >= pend
      __fpga_str_bad_number(str, len) if badcheck
      return 0
    end
    if __fpga_ld8(p) == 48 # 前の 0 を詰める
      p += 1
      while p < pend
        c = __fpga_ld8(p)
        p += 1
        if c == 95 # '_'
          if p < pend && __fpga_ld8(p) == 95
            __fpga_str_bad_number(str, len) if badcheck
            break
          end
          next
        end
        unless c == 48
          p -= 1
          break
        end
      end
      p -= 1 if __fpga_ld8(p - 1) == 48
    end
    if p == pend || __fpga_ld8(p) == 95
      __fpga_str_bad_number(str, len) if badcheck
      return 0
    end
    while p < pend
      if __fpga_ld8(p) == 95 # '_'
        p += 1
        if p == pend
          __fpga_str_bad_number(str, len) if badcheck
          p += 1 # continue (for の p++)
          next
        end
        if __fpga_ld8(p) == 95
          __fpga_str_bad_number(str, len) if badcheck
          break
        end
      end
      __fpga_raise(ArgumentError, "string contains null byte") if badcheck && __fpga_ld8(p) == 0
      c = __fpga_conv_digit(__fpga_ld8(p))
      break if c < 0 || c >= base
      __fpga_raisef(RangeError, "string (%s) too big for integer", [__fpga_str_new(str, pend - str)]) if __fpga_int_mul_overflow(n, base) # %l overflow:
      n *= base
      if 9223372036854775807 - c < n # MRB_INT_MAX
        if sign == 0 && 9223372036854775807 - n == c - 1
          q = p + 1 < pend && __fpga_ld8(p + 1) == 95 ? p + 2 : p + 1
          d = q < pend ? __fpga_conv_digit(__fpga_ld8(q)) : -1
          if q >= pend || d < 0 || d >= base
            n = -9223372036854775807 - 1 # MRB_INT_MIN
            sign = 1
            p += 1 # 最後の数字の後 (trailingbad のため)
            break
          end
        end
        __fpga_raisef(RangeError, "string (%s) too big for integer", [__fpga_str_new(str, pend - str)]) # %l overflow:
      end
      n += c
      p += 1
    end
    __fpga_str_bad_number(str, len) if badcheck && __fpga_str_trailingbad(str, p, pend)
    sign == 1 ? n : 0 - n
  end

  # C: src/string.c trailingbad
  def __fpga_str_trailingbad(str, p, pend)
    return true if p == str # 数が無い
    return true if __fpga_ld8(p - 1) == 95 # 後ろの '_'
    p += 1 while p < pend && __fpga_isspace(__fpga_ld8(p))
    p < pend # 後ろのごみ
  end

  # mrb_str_len_to_integer の bad: (%!l は str から len バイトの inspect)
  # C: src/string.c mrb_str_len_to_integer
  def __fpga_str_bad_number(str, len)
    __fpga_raisef(ArgumentError, "invalid string for number(%!v)", [__fpga_str_new(str, len)])
  end

  # C: src/string.c str_bytesplice
  def __fpga_str_bytesplice(str, idx1, len1, replace, idx2, len2)
    s = __fpga_addr(str)
    rlen = __fpga_ld32(__fpga_addr(replace) + 8) # L:S_LEN
    idx1 += __fpga_ld32(s + 8) if idx1 < 0 # L:S_LEN
    idx2 += rlen if idx2 < 0
    if __fpga_ld32(s + 8) < idx1 || idx1 < 0 || rlen < idx2 || idx2 < 0 # L:S_LEN
      __fpga_raise(IndexError, "index out of string")
    end
    __fpga_raise(IndexError, "negative length") if len1 < 0 || len2 < 0
    len1 = __fpga_ld32(s + 8) - idx1 if __fpga_int_add_overflow(idx1, len1) || __fpga_ld32(s + 8) < idx1 + len1 # L:S_LEN L:S_LEN
    len2 = rlen - idx2 if __fpga_int_add_overflow(idx2, len2) || rlen < idx2 + len2
    rp = __fpga_ld32(__fpga_addr(replace) + 16) # L:S_PTR
    return __fpga_str_cat(str, rp + idx2, len2) if idx1 == __fpga_ld32(s + 8) # L:S_LEN 終わりの空の範囲は足すこと
    # 詰めた後に読むので、自分自身を足す時は呼んだ時の中身を取っておく
    if __fpga_addr(replace) == s
      replace = __fpga_str_dup(replace)
      rp = __fpga_ld32(__fpga_addr(replace) + 16) # L:S_PTR
    end
    __fpga_str_modify(s)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    if len1 >= len2
      __fpga_move(__fpga_ld32(s + 16) + idx1, rp + idx2, len2) # L:S_PTR
      if len1 > len2
        sp = __fpga_ld32(s + 16) # L:S_PTR
        __fpga_move(sp + idx1 + len2, sp + idx1 + len1, slen - (idx1 + len1))
        __fpga_st32(s + 8, slen - (len1 - len2)) # L:S_LEN
      end
    else
      __fpga_str_resize(str, slen + len2 - len1)
      sp = __fpga_ld32(s + 16) # L:S_PTR
      __fpga_move(sp + idx1 + len2, sp + idx1 + len1, slen - (idx1 + len1))
      __fpga_move(sp + idx1, __fpga_ld32(__fpga_addr(replace) + 16) + idx2, len2) # L:S_PTR
    end
    str
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_concat
  def __fpga_str_concat(s, obj)
    binary = __fpga_str_binary_p(s) # str_concat_m
    if binary && (__fpga_tag(obj) == 3 || __fpga_tag(obj) == 5) # L:TAG_INT L:TAG_FLOAT
      return __fpga_str_cat_str(s, __fpga_int_chr_binary(obj))
    end
    if __fpga_tag(obj) == 3 || __fpga_tag(obj) == 5 # L:TAG_INT L:TAG_FLOAT int_chr_utf8
      cp = __fpga_as_int(obj)
      buf = __fpga_temp_alloc(4) # char buf[4] (D84)
      len = __fpga_utf8_to_buf(buf, cp)
      __fpga_raisef(RangeError, "%v out of char range", [obj]) if len == 0 || (55296 <= cp && cp <= 57343) # 0xD800..0xDFFF
      return __fpga_str_cat(s, buf, len)
    end
    __fpga_ensure_string_type(obj)
    return __fpga_str_cat(s, __fpga_ld32(__fpga_addr(obj) + 16), __fpga_ld32(__fpga_addr(obj) + 8)) if binary # L:S_PTR L:S_LEN
    __fpga_str_cat_str(s, obj)
  end

  # 符号位置を UTF-8 に (バイトの数、範囲の外は 0)
  # C: src/string.c mrb_utf8_to_buf
  def __fpga_utf8_to_buf(buf, cp)
    return 0 if cp < 0
    if cp < 128
      __fpga_st8(buf, cp)
      return 1
    end
    if cp < 2048
      __fpga_st8(buf, 192 + __fpga_shr(cp, 6))
      __fpga_st8(buf + 1, 128 + __fpga_and(cp, 63))
      return 2
    end
    if cp < 65536
      __fpga_st8(buf, 224 + __fpga_shr(cp, 12))
      __fpga_st8(buf + 1, 128 + __fpga_and(__fpga_shr(cp, 6), 63))
      __fpga_st8(buf + 2, 128 + __fpga_and(cp, 63))
      return 3
    end
    return 0 if cp > 1114111 # 0x10FFFF
    __fpga_st8(buf, 240 + __fpga_shr(cp, 18))
    __fpga_st8(buf + 1, 128 + __fpga_and(__fpga_shr(cp, 12), 63))
    __fpga_st8(buf + 2, 128 + __fpga_and(__fpga_shr(cp, 6), 63))
    __fpga_st8(buf + 3, 128 + __fpga_and(cp, 63))
    4
  end

  # inspect の形: "..." の中で " \ #{ #$ #@ を \ で、印字できない文字を \n \t ... か \xNN で。UTF-8 の文字はそのまま
  # C: src/string.c str_escape
  def __fpga_str_escape(str, inspect)
    result = "\""
    p = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    pend = p + __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    hex = __fpga_ld32(__fpga_addr("0123456789ABCDEF") + 16) # L:S_PTR escape_hexmap
    buf = __fpga_temp_alloc(4) # char buf[4] (D84)
    inspect = false if __fpga_str_single_byte_p(str)
    while p < pend
      clen = inspect ? __fpga_utf8len(p, pend) : 1
      if clen > 1
        __fpga_str_cat(result, p, clen)
        p += clen
        next
      end
      c = __fpga_ld8(p)
      nx = p + 1 < pend ? __fpga_ld8(p + 1) : 0
      if c == 34 || c == 92 || (c == 35 && p + 1 < pend && (nx == 36 || nx == 64 || nx == 123)) # " \ #$ #@ #{ (IS_EVSTR)
        __fpga_st8(buf, 92)
        __fpga_st8(buf + 1, c)
        __fpga_str_cat(result, buf, 2)
      elsif c >= 32 && c <= 126 # ISPRINT
        __fpga_str_cat(result, p, 1)
      else
        cc = 0
        cc = 110 if c == 10 # \n
        cc = 114 if c == 13 # \r
        cc = 116 if c == 9 # \t
        cc = 102 if c == 12 # \f
        cc = 118 if c == 11 # \v
        cc = 98 if c == 8 # \b
        cc = 97 if c == 7 # \a
        cc = 101 if c == 27 # \e
        __fpga_st8(buf, 92)
        if cc > 0
          __fpga_st8(buf + 1, cc)
          __fpga_str_cat(result, buf, 2)
        else
          __fpga_st8(buf + 1, 120) # x
          __fpga_st8(buf + 2, __fpga_ld8(hex + __fpga_shr(c, 4)))
          __fpga_st8(buf + 3, __fpga_ld8(hex + __fpga_and(c, 15)))
          __fpga_str_cat(result, buf, 4)
        end
      end
      p += 1
    end
    __fpga_str_cat_str(result, "\"")
  end

  # 後ろに ptr から len バイトを足す (その場で。容量が足りなければ倍にしていった容量の領域に写す)。
  # ptr が s 自身の中身を指していてもよい (写した後の同じ位置から読む)
  # C: src/string.c mrb_str_cat
  def __fpga_str_cat(s, ptr, len)
    a = __fpga_addr(s)
    if len == 0 # 足すものが無くても足すことなので、frozen は調べる
      __fpga_check_frozen(a)
      return s
    end
    n = __fpga_ld32(a + 8) # L:S_LEN
    __fpga_raise(ArgumentError, "string size too big") if __fpga_int_add_overflow(n, len)
    total = n + len
    off = -1
    str_addr = __fpga_ld32(a + 16) # L:S_PTR
    if ptr >= str_addr && ptr - str_addr <= n
      off = ptr - str_addr
      if len > n - off
        tmp = __fpga_temp_alloc(len) # 自分の中身を足す時の写し (C は ptr の位置を覚えて realloc の後に指し直す、D84)
        __fpga_copy(tmp, ptr, len)
        ptr = tmp
        off = -1
      end
    end
    __fpga_str_modify(a) # str_modify_cat
    capa = __fpga_ld32(a + 12) # L:S_CAPA
    if capa <= total
      capa = 1 if capa == 0
      capa *= 2 while capa <= total
      __fpga_str_resize_capa(a, capa)
    end
    buf = __fpga_ld32(a + 16) # L:S_PTR
    ptr = buf + off unless off == -1
    __fpga_move(buf + n, ptr, len)
    __fpga_st32(a + 8, total) # L:S_LEN
    __fpga_st8(buf + total, 0)
    s
  end

  # 0、1、-1 (バイトの辞書順、短い方が小さい)
  # C: src/string.c mrb_str_cmp
  def __fpga_str_cmp(str1, str2)
    a = __fpga_addr(str1)
    b = __fpga_addr(str2)
    len1 = __fpga_ld32(a + 8) # L:S_LEN
    len2 = __fpga_ld32(b + 8) # L:S_LEN
    len = len1 < len2 ? len1 : len2
    r = len == 0 ? 0 : __fpga_memcmp(__fpga_ld32(a + 16), __fpga_ld32(b + 16), len) # L:S_PTR
    if r == 0
      return 0 if len1 == len2
      return len1 > len2 ? 1 : -1
    end
    r > 0 ? 1 : -1
  end

  # C: src/string.c mrb_str_equal
  def __fpga_str_equal(str1, str2)
    return false unless __fpga_tag(str2) == 7 && __fpga_tt(__fpga_addr(str2)) == 18 # L:TAG_OBJ L:TT_STRING
    __fpga_str_eql(str1, str2)
  end

  # 長さと中身が同じ
  # C: src/string.c str_eql
  def __fpga_str_eql(str1, str2)
    a = __fpga_addr(str1)
    b = __fpga_addr(str2)
    len = __fpga_ld32(a + 8) # L:S_LEN
    return false unless len == __fpga_ld32(b + 8) # L:S_LEN
    __fpga_memeq(__fpga_ld32(a + 16), __fpga_ld32(b + 16), len) # L:S_PTR
  end

  # FNV-1a (32bit)。hval ^= 1 バイト、hval *= FNV_32_PRIME (0x01000193)
  # C: src/string.c mrb_byte_hash_step
  def __fpga_byte_hash_step(s, len, hval)
    k = 0
    while k < len
      hval = __fpga_and(__fpga_xor(hval, __fpga_ld8(s + k)) * 16777619, 4294967295)
      k += 1
    end
    hval
  end

  # C: src/string.c mrb_str_hash
  def __fpga_str_hash(str)
    s = __fpga_addr(str)
    __fpga_byte_hash_step(__fpga_ld32(s + 16), __fpga_ld32(s + 8), 2166136261) # L:S_PTR L:S_LEN mrb_byte_hash (FNV1_32_INIT)
  end

  # 64bit の値の 8 バイトの mrb_byte_hash。バイトの順は host と R2P2 (どちらも little endian) の記憶の順
  # C: src/string.c mrb_byte_hash
  def __fpga_int64_byte_hash(n)
    hval = 2166136261 # FNV1_32_INIT
    k = 0
    while k < 8
      hval = __fpga_and(__fpga_xor(hval, __fpga_and(__fpga_shr(n, k * 8), 255)) * 16777619, 4294967295)
      k += 1
    end
    hval
  end

  # C: src/string.c mrb_str_cat_str
  def __fpga_str_cat_str(s, t)
    binary = __fpga_str_binary_p(s) == false && __fpga_str_binary_p(t) && __fpga_str_ascii_p(t) == false
    __fpga_str_cat(s, __fpga_ld32(__fpga_addr(t) + 16), __fpga_ld32(__fpga_addr(t) + 8)) # L:S_PTR L:S_LEN
    __fpga_str_encoding_set(s, true) if binary
    s
  end

  # シンボル表の名前から新しい String
  # C: src/symbol.c mrb_sym_str
  def __fpga_sym_str(i)
    tab = __fpga_image(1076) # L:IMG_symtbl
    __fpga_str_new(__fpga_ld32(tab + i * 8), __fpga_ld32(tab + i * 8 + 4))
  end

  # 配列の長さと要素を、メソッドを送らずに読む (C の RARRAY_LEN / RARRAY_PTR。firmware の残りの引数に使う)
  #: %a{place:microcode} (untyped a) -> Integer
  # C: include/mruby/array.h RARRAY_LEN
  def __fpga_alen(a)
    __fpga_ld32(__fpga_addr(a) + 8) # L:A_LEN
  end

  # C: include/mruby/array.h RARRAY_PTR
  def __fpga_aref(a, i)
    __fpga_ldv(__fpga_ld32(__fpga_addr(a) + 16) + i * 16) # L:A_PTR L:VALUE
  end
end

class String
  # C: mrbgems/mruby-string-ext/src/string.c str_tr_m
  def tr(p1, p2)
    __fpga_ensure_string_type(p1) # mrb_get_args の SS
    __fpga_ensure_string_type(p2)
    dup = __fpga_str_dup(self)
    __fpga_str_tr(dup, p1, p2, false)
    dup
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_tr_bang
  def tr!(p1, p2)
    __fpga_ensure_string_type(p1) # mrb_get_args の SS
    __fpga_ensure_string_type(p2)
    return self if __fpga_str_tr(self, p1, p2, false)
    nil
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_tr_s
  def tr_s(p1, p2)
    __fpga_ensure_string_type(p1) # mrb_get_args の SS
    __fpga_ensure_string_type(p2)
    dup = __fpga_str_dup(self)
    __fpga_str_tr(dup, p1, p2, true)
    dup
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_tr_s_bang
  def tr_s!(p1, p2)
    __fpga_ensure_string_type(p1) # mrb_get_args の SS
    __fpga_ensure_string_type(p2)
    return self if __fpga_str_tr(self, p1, p2, true)
    nil
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_squeeze_m
  def squeeze(*args)
    __fpga_check_argc(args, 0, 1)
    pat = __fpga_alen(args) > 0 ? __fpga_aref(args, 0) : nil
    __fpga_ensure_string_type(pat) if __fpga_alen(args) > 0
    dup = __fpga_str_dup(self)
    __fpga_str_filter(dup, pat, true)
    dup
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_squeeze_bang
  def squeeze!(*args)
    __fpga_check_argc(args, 0, 1)
    pat = __fpga_alen(args) > 0 ? __fpga_aref(args, 0) : nil
    __fpga_ensure_string_type(pat) if __fpga_alen(args) > 0
    return self if __fpga_str_filter(self, pat, true)
    nil
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_delete_m
  def delete(pat)
    __fpga_ensure_string_type(pat)
    dup = __fpga_str_dup(self)
    __fpga_str_filter(dup, pat, false)
    dup
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_delete_bang
  def delete!(pat)
    __fpga_ensure_string_type(pat)
    return self if __fpga_str_filter(self, pat, false)
    nil
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_swapcase_bang
  def swapcase!
    __fpga_str_swapcase_bang(self)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_swapcase
  def swapcase
    str = __fpga_str_dup(self)
    __fpga_str_swapcase_bang(str)
    str
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_casecmp
  def casecmp(str)
    __fpga_str_casecmp(self, str)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_casecmp_p
  def casecmp?(other)
    return nil unless __fpga_tag(other) == 7 && __fpga_tt(__fpga_addr(other)) == 18 # L:TAG_OBJ L:TT_STRING
    if __fpga_str_single_byte_p(self) == false || __fpga_str_single_byte_p(other) == false
      a = __fpga_str_dup(self)
      b = __fpga_str_dup(other)
      __fpga_str_fold_ascii(a) if __fpga_str_case_convert_unicode(a, 4) < 0
      __fpga_str_fold_ascii(b) if __fpga_str_case_convert_unicode(b, 4) < 0
      return __fpga_str_equal(a, b)
    end
    __fpga_str_casecmp(self, other) == 0
  end
end

class Object
  # C: mrbgems/mruby-string-ext/src/string.c str_casecmp
  def __fpga_str_casecmp(str1, str)
    return nil unless __fpga_tag(str) == 7 && __fpga_tt(__fpga_addr(str)) == 18 # L:TAG_OBJ L:TT_STRING
    s1 = __fpga_addr(str1)
    s2 = __fpga_addr(str)
    len1 = __fpga_ld32(s1 + 8) # L:S_LEN
    len2 = __fpga_ld32(s2 + 8) # L:S_LEN
    len = len1 < len2 ? len1 : len2
    p1 = __fpga_ld32(s1 + 16) # L:S_PTR
    p2 = __fpga_ld32(s2 + 16) # L:S_PTR
    return 0 if p1 == p2
    i = 0
    while i < len
      c1 = __fpga_ld8(p1 + i)
      c2 = __fpga_ld8(p2 + i)
      c1 = __fpga_tolower(c1) if c1 < 128 && __fpga_isupper(c1)
      c2 = __fpga_tolower(c2) if c2 < 128 && __fpga_isupper(c2)
      return 1 if c1 > c2
      return -1 if c1 < c2
      i += 1
    end
    return 0 if len1 == len2
    len1 > len2 ? 1 : -1
  end
end

class String
  # C: mrbgems/mruby-string-ext/src/string.c str_lines
  def __lines
    s = __fpga_addr(self)
    b = __fpga_ld32(s + 16) # L:S_PTR
    p = b
    e = b + __fpga_ld32(s + 8) # L:S_LEN
    result = []
    ai = __fpga_gc_arena_save
    while p < e
      t = p
      p += 1 until p >= e || __fpga_ld8(p) == 10
      p += 1 if p < e && __fpga_ld8(p) == 10
      line = __fpga_str_new(t, p - t)
      __fpga_str_enc_copy(line, self)
      result.__fpga_push1(line)
      __fpga_gc_arena_restore(ai)
    end
    result
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_succ_bang
  def succ!
    __fpga_str_succ_bang(self)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_succ_bang
  def next!
    __fpga_str_succ_bang(self)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_succ
  def succ
    str = __fpga_str_dup(self)
    __fpga_str_succ_bang(str)
    str
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_succ
  def next
    str = __fpga_str_dup(self)
    __fpga_str_succ_bang(str)
    str
  end

  # C: src/string.c mrb_str_dump
  def dump
    __fpga_str_escape(self, false)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_codepoints
  def __codepoints
    s = __fpga_addr(self)
    p = __fpga_ld32(s + 16) # L:S_PTR
    e = p + __fpga_ld32(s + 8) # L:S_LEN
    result = []
    if __fpga_str_single_byte_p(self)
      while p < e
        result.__fpga_push1(__fpga_ld8(p))
        p += 1
      end
      return result
    end
    while p < e
      d = __fpga_utf8_decode(p, e)
      __fpga_raise(ArgumentError, "invalid UTF-8 byte sequence") if __fpga_aref(d, 1) == 1 && __fpga_ld8(p) >= 128
      result.__fpga_push1(__fpga_aref(d, 0))
      p += __fpga_aref(d, 1)
    end
    result
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_chars_ary
  def __chars
    s = __fpga_addr(self)
    p = __fpga_ld32(s + 16) # L:S_PTR
    e = p + __fpga_ld32(s + 8) # L:S_LEN
    result = __fpga_obj(__fpga_ary_new_capa(__fpga_str_char_len(self)))
    ai = __fpga_gc_arena_save
    unless __fpga_str_single_byte_p(self)
      while p < e
        char_len = __fpga_utf8len(p, e)
        result.__fpga_push1(__fpga_str_new(p, char_len))
        p += char_len
        __fpga_gc_arena_restore(ai)
      end
      return result
    end
    while p < e
      piece = __fpga_str_new(p, 1)
      __fpga_str_enc_copy(piece, self)
      result.__fpga_push1(piece)
      p += 1
      __fpga_gc_arena_restore(ai)
    end
    result
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_scrub_core
  def __scrub(*args)
    __fpga_check_argc(args, 0, 1)
    repl = __fpga_alen(args) > 0 ? __fpga_aref(args, 0) : nil
    __fpga_ensure_string_type(repl) unless __fpga_tag(repl) == 0 # L:TAG_NIL
    if __fpga_tag(repl) == 0 # L:TAG_NIL
      repl = "\xEF\xBF\xBD"
    else
      __fpga_str_scrub_validate_replacement(repl)
    end
    replace = __fpga_ld32(__fpga_addr(repl) + 16) # L:S_PTR
    replace_len = __fpga_ld32(__fpga_addr(repl) + 8) # L:S_LEN
    return __fpga_str_dup(self) if __fpga_str_single_byte_p(self)
    s = __fpga_addr(self)
    q = __fpga_ld32(s + 16) # L:S_PTR
    e = q + __fpga_ld32(s + 8) # L:S_LEN
    valid_start = q
    result = nil
    while q < e
      len = __fpga_str_scrub_char_len(q, e)
      if len < 0
        result = __fpga_str_new(0, 0) if __fpga_tag(result) == 0 # L:TAG_NIL
        __fpga_str_cat(result, valid_start, q - valid_start)
        __fpga_str_cat(result, replace, replace_len)
        q += __fpga_str_scrub_subpart_len(q, e)
        valid_start = q
      else
        q += len
      end
    end
    return __fpga_str_dup(self) if __fpga_tag(result) == 0 # L:TAG_NIL
    __fpga_str_cat(result, valid_start, q - valid_start)
    result
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_scrub_chunks
  def __scrub_chunks
    ary = []
    if __fpga_str_single_byte_p(self)
      ary.__fpga_push1(__fpga_str_dup(self))
      return ary
    end
    s = __fpga_addr(self)
    q = __fpga_ld32(s + 16) # L:S_PTR
    e = q + __fpga_ld32(s + 8) # L:S_LEN
    valid_start = q
    while q < e
      len = __fpga_str_scrub_char_len(q, e)
      if len < 0
        ary.__fpga_push1(__fpga_str_new(valid_start, q - valid_start))
        invalid_start = q
        q += __fpga_str_scrub_subpart_len(q, e)
        ary.__fpga_push1(__fpga_str_new(invalid_start, q - invalid_start))
        valid_start = q
      else
        q += len
      end
    end
    ary.__fpga_push1(__fpga_str_new(valid_start, q - valid_start))
    ary
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_append_as_bytes
  def append_as_bytes(str)
    if __fpga_tag(str) == 3 || __fpga_tag(str) == 5 # L:TAG_INT L:TAG_FLOAT
      str = __fpga_int_chr_binary(str)
    else
      __fpga_ensure_string_type(str)
    end
    __fpga_str_cat(self, __fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8)) # L:S_PTR L:S_LEN
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_hex
  def hex
    __fpga_str_len_to_integer(__fpga_ld32(__fpga_addr(self) + 16), __fpga_ld32(__fpga_addr(self) + 8), 16, false) # L:S_PTR L:S_LEN
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_oct
  def oct
    __fpga_str_len_to_integer(__fpga_ld32(__fpga_addr(self) + 16), __fpga_ld32(__fpga_addr(self) + 8), -8, false) # L:S_PTR L:S_LEN
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_chr
  def chr
    __fpga_str_substr(self, 0, 1)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_clear
  def clear
    s = __fpga_addr(self)
    __fpga_str_modify(s)
    __fpga_st32(s + 8, 0) # L:S_LEN
    __fpga_st8(__fpga_ld32(s + 16), 0) # L:S_PTR
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_insert
  def insert(idx, str_to_insert)
    idx = __fpga_as_int(idx)
    __fpga_ensure_string_type(str_to_insert)
    s = __fpga_addr(self)
    self_len = __fpga_ld32(s + 8) # L:S_LEN
    insert_len = __fpga_ld32(__fpga_addr(str_to_insert) + 8) # L:S_LEN
    __fpga_check_frozen(s)
    if idx == -1
      idx = self_len
    else
      char_len = __fpga_str_char_len(self)
      idx = char_len + idx + 1 if idx < 0
      __fpga_raisef(IndexError, "index %S out of string", [idx]) if idx < 0 || idx > char_len
      idx = __fpga_str_char_to_byte(self, 0, idx)
    end
    if idx == self_len
      __fpga_str_cat(self, __fpga_ld32(__fpga_addr(str_to_insert) + 16), insert_len) # L:S_PTR
      __fpga_str_mark_spliced_binary(self, str_to_insert)
      return self
    end
    __fpga_str_modify(s)
    __fpga_str_resize(self, self_len + insert_len)
    p = __fpga_ld32(s + 16) # L:S_PTR
    __fpga_move(p + idx + insert_len, p + idx, self_len - idx)
    __fpga_move(p + idx, __fpga_ld32(__fpga_addr(str_to_insert) + 16), insert_len) # L:S_PTR
    __fpga_str_mark_spliced_binary(self, str_to_insert)
    self
  end

  # バイトの和の下 bits ビット (0 以下と 64 以上は全部)
  # C: mrbgems/mruby-string-ext/src/string.c str_sum
  def sum(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    bits = __fpga_alen(args) > 0 ? __fpga_as_int(__fpga_aref(args, 0)) : 16
    p = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
    en = p + __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN
    sum = 0
    while p < en
      sum += __fpga_ld8(p)
      p += 1
    end
    sum = __fpga_and(sum, __fpga_shl(1, bits) - 1) if 0 < bits && bits < 63 # 63 は和 (mrb_int に入る) が変わらない
    sum
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_prepend
  def prepend(*argv)
    s = __fpga_addr(self)
    __fpga_check_frozen(s)
    argc = __fpga_alen(argv)
    return self if argc == 0
    total = 0
    i = 0
    while i < argc
      __fpga_ensure_string_type(__fpga_aref(argv, i))
      total += __fpga_ld32(__fpga_addr(__fpga_aref(argv, i)) + 8) # L:S_LEN
      i += 1
    end
    return self if total == 0
    self_len = __fpga_ld32(s + 8) # L:S_LEN
    __fpga_str_modify(s)
    __fpga_str_resize(self, self_len + total)
    p = __fpga_ld32(s + 16) # L:S_PTR
    __fpga_move(p + total, p, self_len)
    offset = 0
    i = 0
    while i < argc
      arg = __fpga_aref(argv, i)
      if __fpga_addr(arg) == s
        src = p + total
        arg_len = self_len
      else
        src = __fpga_ld32(__fpga_addr(arg) + 16) # L:S_PTR
        arg_len = __fpga_ld32(__fpga_addr(arg) + 8) # L:S_LEN
      end
      if arg_len > 0
        __fpga_copy(p + offset, src, arg_len)
        offset += arg_len
      end
      __fpga_str_mark_spliced_binary(self, arg)
      i += 1
    end
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_s_try_convert
  def self.try_convert(obj)
    __fpga_tag(obj) == 7 && __fpga_tt(__fpga_addr(obj)) == 18 ? obj : nil # L:TAG_OBJ L:TT_STRING
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_del_prefix_bang
  def delete_prefix!(prefix)
    __fpga_ensure_string_type(prefix)
    s = __fpga_addr(self)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    plen = __fpga_ld32(__fpga_addr(prefix) + 8) # L:S_LEN
    return nil if plen > slen
    return nil unless __fpga_memcmp(__fpga_ld32(s + 16), __fpga_ld32(__fpga_addr(prefix) + 16), plen) == 0 # L:S_PTR
    __fpga_check_frozen(s)
    __fpga_str_modify(s)
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    __fpga_copy(ptr, ptr + plen, slen - plen)
    __fpga_st32(s + 8, slen - plen) # L:S_LEN
    __fpga_st8(ptr + slen - plen, 0)
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_del_prefix
  def delete_prefix(prefix)
    __fpga_ensure_string_type(prefix)
    s = __fpga_addr(self)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    plen = __fpga_ld32(__fpga_addr(prefix) + 8) # L:S_LEN
    return __fpga_str_dup(self) if plen > slen
    return __fpga_str_dup(self) unless __fpga_memcmp(__fpga_ld32(s + 16), __fpga_ld32(__fpga_addr(prefix) + 16), plen) == 0 # L:S_PTR
    __fpga_str_byte_subseq(self, plen, slen - plen)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_del_suffix_bang
  def delete_suffix!(suffix)
    __fpga_ensure_string_type(suffix)
    s = __fpga_addr(self)
    __fpga_check_frozen(s)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    plen = __fpga_ld32(__fpga_addr(suffix) + 8) # L:S_LEN
    return nil if plen > slen
    return nil unless __fpga_memcmp(__fpga_ld32(s + 16) + (slen - plen), __fpga_ld32(__fpga_addr(suffix) + 16), plen) == 0 # L:S_PTR
    __fpga_st32(s + 8, slen - plen) # L:S_LEN
    __fpga_st8(__fpga_ld32(s + 16) + slen - plen, 0) # L:S_PTR
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_del_suffix
  def delete_suffix(suffix)
    __fpga_ensure_string_type(suffix)
    s = __fpga_addr(self)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    plen = __fpga_ld32(__fpga_addr(suffix) + 8) # L:S_LEN
    return __fpga_str_dup(self) if plen > slen
    return __fpga_str_dup(self) unless __fpga_memcmp(__fpga_ld32(s + 16) + (slen - plen), __fpga_ld32(__fpga_addr(suffix) + 16), plen) == 0 # L:S_PTR
    __fpga_str_byte_subseq(self, 0, slen - plen)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_count
  def count(v_pat)
    __fpga_ensure_string_type(v_pat)
    __fpga_tr_validate(self)
    pat = __fpga_tr_parse_pattern(v_pat, true)
    s = __fpga_addr(self)
    p = __fpga_ld32(s + 16) # L:S_PTR
    e = p + __fpga_ld32(s + 8) # L:S_LEN
    count = 0
    while p < e
      r = __fpga_tr_next(p, e, __fpga_str_binary_p(self))
      p += __fpga_and(r, 7)
      count += 1 if __fpga_tr_matches(pat, __fpga_shr(r, 3))
    end
    count
  end
end

class Object
  # C: mrbgems/mruby-string-ext/src/string.c str_swapcase_bang
  def __fpga_str_swapcase_bang(str)
    uc = __fpga_str_case_convert_unicode(str, 3)
    return uc == 1 ? str : nil if uc >= 0
    modify = false
    s = __fpga_addr(str)
    __fpga_str_modify(s)
    p = __fpga_ld32(s + 16) # L:S_PTR
    pend = p + __fpga_ld32(s + 8) # L:S_LEN
    while p < pend
      c = __fpga_ld8(p)
      if __fpga_isupper(c)
        __fpga_st8(p, __fpga_tolower(c))
        modify = true
      elsif __fpga_islower(c)
        __fpga_st8(p, __fpga_toupper(c))
        modify = true
      end
      p += 1
    end
    modify ? str : nil
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_alnum_run
  def __fpga_succ_alnum_run(cp)
    return [0, 0] if cp < 128
    pr = __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(:__fpga_str_alnum_data)), -4) # L:IMG_object_class
    v = __fpga_ldv(__fpga_ld32(__fpga_ld32(pr + 8) + 20)) # L:P_BODY L:I_POOL
    tab = __fpga_lo(v)
    lo = 0
    hi = __fpga_hi(v) / 4
    while hi - lo > 1
      mid = __fpga_shr(lo + hi, 1)
      if __fpga_shr(__fpga_case_bits(tab + mid * 4, 4), 2) <= cp
        lo = mid
      else
        hi = mid
      end
    end
    ent = __fpga_case_bits(tab + lo * 4, 4)
    [__fpga_and(ent, 3), __fpga_shr(ent, 2)]
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_next_cp
  def __fpga_succ_next_cp(cp)
    cp + 1 == 55296 ? 57344 : cp + 1
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_first_of_len
  def __fpga_succ_first_of_len(len)
    return 128 if len == 2
    return 2048 if len == 3
    return 65536 if len == 4
    0
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_utf8_write
  def __fpga_succ_utf8_write(p, len, cp)
    return false if 55296 <= cp && cp <= 57343
    buf = __fpga_temp_alloc(4)
    return false unless __fpga_utf8_to_buf(buf, cp) == len
    __fpga_copy(p, buf, len)
    true
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_prev_char
  def __fpga_succ_prev_char(sbeg, p, e, chars)
    chars ? __fpga_utf8_char_head(sbeg, p - 1, e) : p - 1
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_char_len
  def __fpga_succ_char_len(p, e, chars)
    return 1 unless chars
    len = __fpga_utf8len(p, e)
    len == 1 && __fpga_ld8(p) >= 128 ? 0 : len
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_alnum
  def __fpga_succ_alnum(p, len, carry)
    c = __fpga_ld8(p)
    if len == 1
      return [0, 1] unless __fpga_isalpha(c) || __fpga_isdigit(c)
      if c == 57
        __fpga_st8(p, 48)
        __fpga_st8(carry, 49)
        return [2, 1]
      end
      if c == 122
        __fpga_st8(p, 97)
        __fpga_st8(carry, 97)
        return [2, 1]
      end
      if c == 90
        __fpga_st8(p, 65)
        __fpga_st8(carry, 65)
        return [2, 1]
      end
      __fpga_st8(p, c + 1)
      return [1, 1]
    end
    cp = __fpga_aref(__fpga_utf8_decode(p, p + len), 0)
    r = __fpga_succ_alnum_run(cp)
    kind = __fpga_aref(r, 0)
    return [0, 1] if kind == 0
    nxt = cp
    step = 0
    while step < 2
      nxt = __fpga_succ_next_cp(nxt)
      return [1, 1] if __fpga_aref(__fpga_succ_alnum_run(nxt), 0) == kind && __fpga_succ_utf8_write(p, len, nxt)
      step += 1
    end
    start = __fpga_aref(r, 1)
    fol = __fpga_succ_first_of_len(len)
    first = start > fol ? start : fol
    return [0, 1] if first == cp
    __fpga_succ_utf8_write(p, len, first)
    [2, __fpga_utf8_to_buf(carry, kind == 2 ? first + 1 : first)]
  end

  # C: mrbgems/mruby-string-ext/src/string.c succ_char
  def __fpga_succ_char(p, len, chars)
    if chars
      cp = __fpga_aref(__fpga_utf8_decode(p, p + len), 0)
      return 1 if __fpga_succ_utf8_write(p, len, __fpga_succ_next_cp(cp))
      __fpga_succ_utf8_write(p, len, __fpga_succ_first_of_len(len))
      return 2
    end
    if __fpga_ld8(p) == 255
      __fpga_st8(p, 0)
      return 2
    end
    __fpga_st8(p, __fpga_ld8(p) + 1)
    1
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_succ_bang
  def __fpga_str_succ_bang(str)
    s = __fpga_addr(str)
    slen = __fpga_ld32(s + 8) # L:S_LEN
    __fpga_str_modify(s)
    return str if slen == 0
    chars = __fpga_str_binary_p(str) == false
    sbeg = __fpga_ld32(s + 16) # L:S_PTR
    e = sbeg + slen
    last_alnum = 0
    found_alnum = false
    carry = __fpga_temp_alloc(4)
    __fpga_st8(carry, 1)
    carry_len = 1
    carry_pos = 0
    step = 1
    p = e
    while p > sbeg
      p = __fpga_succ_prev_char(sbeg, p, e, chars)
      if step == 0 && last_alnum > 0
        la = __fpga_ld8(last_alnum)
        pc = __fpga_ld8(p)
        if __fpga_isalpha(la)
          break if __fpga_isdigit(pc)
        elsif __fpga_isdigit(la)
          break if __fpga_isalpha(pc)
        end
      end
      len = __fpga_succ_char_len(p, e, chars)
      next if len == 0
      r = __fpga_succ_alnum(p, len, carry)
      step = __fpga_aref(r, 0)
      next if step == 0
      return str if step == 1
      carry_len = __fpga_aref(r, 1)
      last_alnum = p
      found_alnum = true
      carry_pos = p - sbeg
    end
    unless found_alnum
      p = e
      while p > sbeg
        p = __fpga_succ_prev_char(sbeg, p, e, chars)
        len = __fpga_succ_char_len(p, e, chars)
        next if len == 0
        return str if __fpga_succ_char(p, len, chars) == 1
        carry_pos = p - sbeg
      end
    end
    __fpga_str_resize(str, slen + carry_len)
    sbeg = __fpga_ld32(s + 16) # L:S_PTR
    __fpga_move(sbeg + carry_pos + carry_len, sbeg + carry_pos, slen - carry_pos)
    __fpga_copy(sbeg + carry_pos, carry, carry_len)
    str
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_scrub_char_len
  def __fpga_str_scrub_char_len(p, e)
    len = __fpga_utf8len(p, e)
    return -1 if len == 1 && __fpga_ld8(p) >= 128
    len
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_scrub_subpart_len
  def __fpga_str_scrub_subpart_len(p, e)
    c = __fpga_ld8(p)
    lo = 128
    hi = 191
    return 1 if c < 194 || 244 < c
    want = c < 224 ? 2 : (c < 240 ? 3 : 4)
    lo = 160 if c == 224
    hi = 159 if c == 237
    lo = 144 if c == 240
    hi = 143 if c == 244
    n = 1
    while n < want && p + n < e
      b = __fpga_ld8(p + n)
      break if n == 1 ? (b < lo || hi < b) : (b < 128 || 191 < b)
      n += 1
    end
    n
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_scrub_validate_replacement
  def __fpga_str_scrub_validate_replacement(repl)
    p = __fpga_ld32(__fpga_addr(repl) + 16) # L:S_PTR
    e = p + __fpga_ld32(__fpga_addr(repl) + 8) # L:S_LEN
    while p < e
      len = __fpga_str_scrub_char_len(p, e)
      __fpga_raise(ArgumentError, "replacement must be valid UTF-8") if len < 0
      p += len
    end
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_fold_ascii
  def __fpga_str_fold_ascii(str)
    s = __fpga_addr(str)
    __fpga_str_modify(s)
    p = __fpga_ld32(s + 16) # L:S_PTR
    pend = p + __fpga_ld32(s + 8) # L:S_LEN
    while p < pend
      __fpga_st8(p, __fpga_tolower(__fpga_ld8(p))) if __fpga_isupper(__fpga_ld8(p))
      p += 1
    end
  end

  # C: mrbgems/mruby-string-ext/src/string.c tr_matches
  def __fpga_tr_matches(pat, ch)
    if ch < 256
      found = __fpga_and(__fpga_ld8(__fpga_aref(pat, 1) + __fpga_shr(ch, 3)), __fpga_shl(1, __fpga_and(ch, 7))) > 0
      return found == (__fpga_aref(pat, 2) == false)
    end
    __fpga_tr_find_character(pat, ch) >= 0
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_filter
  def __fpga_str_filter(str, v_pat, squeeze)
    __fpga_check_frozen(__fpga_addr(str))
    __fpga_tr_validate(str)
    has_pattern = __fpga_tag(v_pat) > 0 # L:TAG_NIL
    pat = has_pattern ? __fpga_tr_parse_pattern(v_pat, true) : nil
    result = __fpga_str_new(0, 0)
    __fpga_str_enc_copy(result, str)
    changed = false
    last = -1
    s = __fpga_addr(str)
    p = __fpga_ld32(s + 16) # L:S_PTR
    e = p + __fpga_ld32(s + 8) # L:S_LEN
    while p < e
      start = p
      r = __fpga_tr_next(p, e, __fpga_str_binary_p(str))
      ch = __fpga_shr(r, 3)
      p += __fpga_and(r, 7)
      matches = has_pattern == false || __fpga_tr_matches(pat, ch)
      if matches && (squeeze == false || ch == last)
        changed = true
      else
        __fpga_str_cat(result, start, p - start)
      end
      last = ch
    end
    __fpga_tr_commit(str, result) if changed
    changed
  end
end

class Object
  # --- tr の型 (mruby-string-ext の struct tr_pattern を [ranges, bitmap の番地, reverse] の並びに、D84)。
  # BINARY の文字列はバイト、ほかは UTF-8 の符号位置で数える
  # C: mrbgems/mruby-string-ext/src/string.c tr_validate
  def __fpga_tr_validate(str)
    __fpga_raise(ArgumentError, "invalid UTF-8 byte sequence") unless __fpga_str_valid_encoding_p(str)
  end

  # 符号位置 * 8 + バイト数 (C は進めた番地を p に書く)
  # C: mrbgems/mruby-string-ext/src/string.c tr_next
  def __fpga_tr_next(p, e, binary)
    b = __fpga_ld8(p)
    return b * 8 + 1 if binary || b < 128
    d = __fpga_utf8_decode(p, e)
    __fpga_aref(d, 0) * 8 + __fpga_aref(d, 1)
  end

  # C: mrbgems/mruby-string-ext/src/string.c tr_pattern_next
  def __fpga_tr_pattern_next(p, e, binary)
    r = __fpga_tr_next(p, e, binary)
    r = __fpga_tr_next(p + 1, e, binary) + 1 if r == 737 && p + 1 < e # '\\' (92 * 8 + 1) は飛ばす。バイト数に足す
    r
  end

  # C: mrbgems/mruby-string-ext/src/string.c tr_parse_pattern
  def __fpga_tr_parse_pattern(str, reverse)
    __fpga_tr_validate(str)
    bitmap = __fpga_temp_alloc(32)
    __fpga_fill(bitmap, 0, 32) # memset
    ranges = []
    s = __fpga_addr(str)
    p = __fpga_ld32(s + 16) # L:S_PTR
    e = p + __fpga_ld32(s + 8) # L:S_LEN
    binary = __fpga_str_binary_p(str)
    rev = reverse && e - p > 1 && __fpga_ld8(p) == 94 # '^'
    p += 1 if rev
    total = 0
    while p < e
      r = __fpga_tr_pattern_next(p, e, binary)
      first = __fpga_shr(r, 3)
      last = first
      p += __fpga_and(r, 7)
      if e - p > 1 && __fpga_ld8(p) == 45 # '-'
        p += 1
        # 範囲の端の \ は escape でなく字そのもの
        r = __fpga_tr_next(p, e, binary)
        last = __fpga_shr(r, 3)
        p += __fpga_and(r, 7)
        __fpga_raise(ArgumentError, "invalid character range") if first > last
      end
      n = last - first + 1
      __fpga_raise(ArgumentError, "tr pattern too long") if total > 9223372036854775807 - n # MRB_INT_MAX
      total += n
      __fpga_raise(ArgumentError, "tr pattern too long (max 65535)") if __fpga_alen(ranges) >= 65535 * 2 # TR_RANGE_MAX
      ch = first
      while ch <= last && ch < 256
        b = bitmap + __fpga_shr(ch, 3)
        __fpga_st8(b, __fpga_or(__fpga_ld8(b), __fpga_shl(1, __fpga_and(ch, 7))))
        ch += 1
      end
      ranges.__fpga_push1(first)
      ranges.__fpga_push1(last)
    end
    [ranges, bitmap, rev]
  end

  # C: mrbgems/mruby-string-ext/src/string.c tr_find_character
  def __fpga_tr_find_character(pat, ch)
    r = __fpga_aref(pat, 0)
    len = __fpga_alen(r)
    found = -1
    offset = 0
    i = 0
    while i < len
      first = __fpga_aref(r, i)
      last = __fpga_aref(r, i + 1)
      found = offset + (ch - first) if first <= ch && ch <= last
      offset += last - first + 1
      i += 2
    end
    return found if __fpga_aref(pat, 2) == false
    found < 0 ? 9223372036854775807 : -1 # MRB_INT_MAX
  end

  # C: mrbgems/mruby-string-ext/src/string.c tr_get_character
  def __fpga_tr_get_character(pat, index)
    r = __fpga_aref(pat, 0)
    len = __fpga_alen(r)
    last = -1
    i = 0
    while i < len
      first = __fpga_aref(r, i)
      rlast = __fpga_aref(r, i + 1)
      n = rlast - first + 1
      return first + index if index < n
      index -= n
      last = rlast
      i += 2
    end
    last
  end

  # 受け手と型を全部読んでから書く (引数が受け手そのものでもよく、置き換えはバイトが増えてもよい)
  # C: mrbgems/mruby-string-ext/src/string.c tr_commit
  def __fpga_tr_commit(str, result)
    len = __fpga_ld32(__fpga_addr(result) + 8) # L:S_LEN
    __fpga_str_resize(str, len)
    __fpga_copy(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(result) + 16), len) # L:S_PTR memcpy
    __fpga_str_enc_copy(str, result)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_tr
  def __fpga_str_tr(str, p1, p2, squeeze)
    __fpga_check_frozen(__fpga_addr(str))
    __fpga_tr_validate(str)
    pat = __fpga_tr_parse_pattern(p1, true)
    rep = __fpga_tr_parse_pattern(p2, false)
    result = __fpga_str_new(0, 0)
    __fpga_str_enc_copy(result, str)
    changed = false
    last = -1
    buf = __fpga_temp_alloc(4) # char buf[4]
    s = __fpga_addr(str)
    p = __fpga_ld32(s + 16) # L:S_PTR
    e = p + __fpga_ld32(s + 8) # L:S_LEN
    while p < e
      start = p
      r = __fpga_tr_next(p, e, __fpga_str_binary_p(str))
      ch = __fpga_shr(r, 3)
      p += __fpga_and(r, 7)
      index = __fpga_tr_find_character(pat, ch)
      if index < 0
        __fpga_str_cat(result, start, p - start)
        last = -1
        next
      end
      changed = true
      ch = __fpga_tr_get_character(rep, index)
      next if ch < 0 || (squeeze && ch == last)
      last = ch
      if __fpga_str_binary_p(p2)
        __fpga_st8(buf, ch)
        __fpga_str_cat(result, buf, 1)
        __fpga_str_encoding_set(result, true) if ch >= 128 # 0x80
      else
        __fpga_str_cat(result, buf, __fpga_utf8_to_buf(buf, ch))
      end
    end
    __fpga_tr_commit(str, result) if changed
    changed
  end
end

class Integer
  # 引数の無い時と ASCII-8BIT / BINARY は 1 バイト、UTF-8 は符号位置の文字
  # C: mrbgems/mruby-string-ext/src/string.c int_chr
  def chr(*args)
    __fpga_check_argc(args, 0, 1) # mrb_get_args の |S?
    enc_given = __fpga_alen(args) > 0
    enc = enc_given ? __fpga_ensure_string_type(__fpga_aref(args, 0)) : nil
    if enc_given == false || __fpga_str_casecmp_p(enc, "ASCII-8BIT") || __fpga_str_casecmp_p(enc, "BINARY")
      return __fpga_int_chr_binary(self)
    elsif __fpga_str_casecmp_p(enc, "UTF-8")
      return __fpga_int_chr_utf8(self)
    end
    __fpga_raisef(ArgumentError, "unknown encoding name - %v", [enc])
  end
end

class Object
  # 0x80 以上は BINARY の文字列 (0x80 より下の 7BIT の印は持たない、D111)
  # C: mrbgems/mruby-string-ext/src/string.c int_chr_binary
  def __fpga_int_chr_binary(num)
    cp = __fpga_as_int(num)
    __fpga_raisef(RangeError, "%v out of char range", [num]) if cp < 0 || 255 < cp
    c = __fpga_temp_alloc(1)
    __fpga_st8(c, cp)
    str = __fpga_str_new(c, 1)
    __fpga_str_encoding_set(str, true) if cp >= 128 # 0x80
    str
  end

  # Unicode の外は長さ 0、surrogate は Integer#chr が断る
  # C: mrbgems/mruby-string-ext/src/string.c int_chr_utf8
  def __fpga_int_chr_utf8(num)
    cp = num
    utf8 = __fpga_temp_alloc(4)
    len = __fpga_utf8_to_buf(utf8, cp)
    __fpga_raisef(RangeError, "%v out of char range", [num]) if len == 0 || (55296 <= cp && cp <= 57343) # 0xD800 0xDFFF
    __fpga_str_new(utf8, len)
  end

  # MRB_STR_CASECMP_P (str と C の文字列の lit)
  # C: src/string.c mrb_strcasecmp_p
  def __fpga_str_casecmp_p(str, lit)
    s1 = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    len1 = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    s2 = __fpga_ld32(__fpga_addr(lit) + 16) # L:S_PTR
    return false unless len1 == __fpga_ld32(__fpga_addr(lit) + 8) # L:S_LEN
    e1 = s1 + len1
    while s1 < e1
      a = __fpga_ld8(s1)
      b = __fpga_ld8(s2)
      return false unless a == b || __fpga_toupper(a) == __fpga_toupper(b)
      s1 += 1
      s2 += 1
    end
    true
  end
end

class String
  # C: mrbgems/mruby-string-ext/src/string.c str_lstrip
  def lstrip
    s = __fpga_addr(self)
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    len = __fpga_ld32(s + 8) # L:S_LEN
    start = 0
    start += 1 while start < len && __fpga_is_whitespace(__fpga_ld8(ptr + start))
    return "" if start >= len # mrb_str_new_lit
    __fpga_str_byte_subseq(self, start, len - start)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_rstrip
  def rstrip
    s = __fpga_addr(self)
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    len = __fpga_ld32(s + 8) # L:S_LEN
    e = len
    e -= 1 while e > 0 && __fpga_is_whitespace(__fpga_ld8(ptr + e - 1))
    return "" if e <= 0 # mrb_str_new_lit
    __fpga_str_byte_subseq(self, 0, e)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_strip
  def strip
    s = __fpga_addr(self)
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    len = __fpga_ld32(s + 8) # L:S_LEN
    start = 0
    e = len
    start += 1 while start < len && __fpga_is_whitespace(__fpga_ld8(ptr + start))
    e -= 1 while e > start && __fpga_is_whitespace(__fpga_ld8(ptr + e - 1))
    return "" if start >= e # mrb_str_new_lit
    __fpga_str_byte_subseq(self, start, e - start)
  end

  # 空白は ASCII なので、切る所は文字の終わり (firmware の String は buffer を共有しない、mrb_str_modify_keep_cr は frozen だけ)
  # C: mrbgems/mruby-string-ext/src/string.c str_lstrip_bang
  def lstrip!
    s = __fpga_addr(self)
    len = __fpga_ld32(s + 8) # L:S_LEN
    start = 0
    __fpga_check_frozen(s)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    start += 1 while start < len && __fpga_is_whitespace(__fpga_ld8(ptr + start))
    return nil if start == 0
    if start < len
      __fpga_copy(ptr, ptr + start, len - start) # memmove
      __fpga_st32(s + 8, len - start) # L:S_LEN RSTR_SET_LEN
      __fpga_st8(ptr + len - start, 0)
    else
      __fpga_st32(s + 8, 0) # L:S_LEN RSTR_SET_LEN
      __fpga_st8(ptr, 0)
    end
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_rstrip_bang
  def rstrip!
    s = __fpga_addr(self)
    len = __fpga_ld32(s + 8) # L:S_LEN
    e = len
    __fpga_check_frozen(s)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    e -= 1 while e > 0 && __fpga_is_whitespace(__fpga_ld8(ptr + e - 1))
    return nil if e == len
    __fpga_st32(s + 8, e) # L:S_LEN RSTR_SET_LEN
    __fpga_st8(ptr + e, 0)
    self
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_strip_bang
  def strip!
    s = __fpga_addr(self)
    len = __fpga_ld32(s + 8) # L:S_LEN
    start = 0
    e = len
    changed = false
    __fpga_check_frozen(s)
    __fpga_str_modify(s) # mrb_str_modify_keep_cr
    ptr = __fpga_ld32(s + 16) # L:S_PTR
    start += 1 while start < len && __fpga_is_whitespace(__fpga_ld8(ptr + start))
    e -= 1 while e > start && __fpga_is_whitespace(__fpga_ld8(ptr + e - 1))
    if start > 0
      changed = true
      __fpga_copy(ptr, ptr + start, e - start) if start < e # memmove
    end
    changed = true unless e == len
    return nil unless changed
    __fpga_st32(s + 8, e - start) # L:S_LEN RSTR_SET_LEN
    __fpga_st8(ptr + e - start, 0)
    self
  end
end

class Object
  # C: mrbgems/mruby-string-ext/src/string.c is_whitespace
  def __fpga_is_whitespace(c)
    c == 32 || c == 9 || c == 10 || c == 13 || c == 12 || c == 11 || c == 0
  end
end

class String
  # C: mrbgems/mruby-string-ext/src/string.c str_ljust_core
  def ljust(width, padstr = " ")
    pad = __fpga_str_justify_args(self, width, padstr)
    return __fpga_str_dup(self) if pad == 0
    __fpga_str_justify(self, padstr, 0, pad)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_rjust_core
  def rjust(width, padstr = " ")
    pad = __fpga_str_justify_args(self, width, padstr)
    return __fpga_str_dup(self) if pad == 0
    __fpga_str_justify(self, padstr, pad, 0)
  end

  # C: mrbgems/mruby-string-ext/src/string.c str_center_core
  def center(width, padstr = " ")
    pad = __fpga_str_justify_args(self, width, padstr)
    return __fpga_str_dup(self) if pad == 0
    __fpga_str_justify(self, padstr, pad / 2, pad - pad / 2)
  end
end

class Object
  # 幅が求める詰め物の文字の数 (もう幅があれば 0)
  # C: mrbgems/mruby-string-ext/src/string.c str_justify_args
  def __fpga_str_justify_args(s, width, padstr)
    width = __fpga_as_int(width) # mrb_get_args の i|S
    __fpga_ensure_string_type(padstr)
    __fpga_raise(ArgumentError, "zero width padding") if __fpga_ld32(__fpga_addr(padstr) + 8) == 0 # L:S_LEN
    char_len = __fpga_str_char_len(s)
    width <= char_len ? 0 : width - char_len
  end

  # 詰め物の文字 nchars のバイトの上限 (padstr の丸ごとの写しと、切った 1 つ)
  # C: mrbgems/mruby-string-ext/src/string.c str_padding_len
  def __fpga_str_padding_len(padstr, nchars, pad_char_len)
    pad_len = __fpga_ld32(__fpga_addr(padstr) + 8) # L:S_LEN
    reps = __fpga_div_trunc(nchars, pad_char_len)
    __fpga_raise(ArgumentError, "argument too big") if __fpga_int_mul_overflow(reps, pad_len)
    len = reps * pad_len
    more = __fpga_rem(nchars, pad_char_len) > 0 ? pad_len : 0
    __fpga_raise(ArgumentError, "argument too big") if __fpga_int_add_overflow(len, more)
    len + more
  end

  # dst に padstr を nchars 文字まで (最後の写しは切る)。写しはその場で倍にする
  # C: mrbgems/mruby-string-ext/src/string.c str_cat_padding
  def __fpga_str_cat_padding(dst, padstr, nchars, pad_char_len)
    pad_len = __fpga_ld32(__fpga_addr(padstr) + 8) # L:S_LEN
    reps = __fpga_div_trunc(nchars, pad_char_len)
    rest = __fpga_rem(nchars, pad_char_len)
    if reps > 0
      start = __fpga_ld32(__fpga_addr(dst) + 8) # L:S_LEN
      n = 1
      __fpga_str_cat_str(dst, padstr)
      while n <= reps / 2
        __fpga_str_cat(dst, __fpga_ld32(__fpga_addr(dst) + 16) + start, n * pad_len) # L:S_PTR
        n *= 2
      end
      __fpga_str_cat(dst, __fpga_ld32(__fpga_addr(dst) + 16) + start, (reps - n) * pad_len) if n < reps # L:S_PTR
    end
    __fpga_str_cat_str(dst, __fpga_str_substr(padstr, 0, rest)) if rest > 0
  end

  # self の前に left 文字、後ろに right 文字の詰め物
  # C: mrbgems/mruby-string-ext/src/string.c str_justify
  def __fpga_str_justify(s, padstr, left, right)
    pad_char_len = __fpga_str_char_len(padstr)
    __fpga_raise(ArgumentError, "zero width padding") if pad_char_len == 0
    capa = __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
    l = __fpga_str_padding_len(padstr, left, pad_char_len)
    __fpga_raise(ArgumentError, "argument too big") if __fpga_int_add_overflow(capa, l)
    capa += l
    r = __fpga_str_padding_len(padstr, right, pad_char_len)
    __fpga_raise(ArgumentError, "argument too big") if __fpga_int_add_overflow(capa, r) || __fpga_int_add_overflow(capa + r, 1)
    result = __fpga_str_new_capa(capa + r + 1)
    __fpga_str_cat_padding(result, padstr, left, pad_char_len)
    __fpga_str_cat_str(result, s)
    __fpga_str_cat_padding(result, padstr, right, pad_char_len)
    __fpga_str_encoding_set(result, true) if __fpga_str_binary_p(s) # RSTR_ENCODING_SET(MRB_STR_ENCODING_BINARY)
    result
  end
end

class Object
  # C: mrbgems/mruby-string-ext/src/str_alnum.h str_alnum_runs
  def __fpga_str_alnum_data
    "\x00\x02\x00\x00\xA9\x02\x00\x00\xAC\x02\x00\x00\xD5\x02\x00\x00\xD8\x02\x00\x00\xE9\x02\x00\x00\xEC\x02\x00\x00\x01\x03\x00\x00\
\x5C\x03\x00\x00\x61\x03\x00\x00\xDC\x03\x00\x00\xE1\x03\x00\x00\x08\x0B\x00\x00\x19\x0B\x00\x00\x48\x0B\x00\x00\x81\x0B\x00\x00\
\x94\x0B\x00\x00\xB1\x0B\x00\x00\xB4\x0B\x00\x00\xB9\x0B\x00\x00\xBC\x0B\x00\x00\x15\x0D\x00\x00\x18\x0D\x00\x00\x8D\x0D\x00\x00\
\xD4\x0D\x00\x00\xD9\x0D\x00\x00\xE0\x0D\x00\x00\xE9\x0D\x00\x00\xF8\x0D\x00\x00\xFD\x0D\x00\x00\x00\x0E\x00\x00\x19\x0E\x00\x00\
\x1C\x0E\x00\x00\x21\x0E\x00\x00\x2C\x0E\x00\x00\x31\x0E\x00\x00\x34\x0E\x00\x00\x39\x0E\x00\x00\x88\x0E\x00\x00\x8D\x0E\x00\x00\
\xD8\x0F\x00\x00\xDD\x0F\x00\x00\x08\x12\x00\x00\x29\x12\x00\x00\xC0\x14\x00\x00\xC5\x14\x00\x00\x5C\x15\x00\x00\x65\x15\x00\x00\
\x68\x15\x00\x00\x81\x15\x00\x00\x24\x16\x00\x00\xC1\x16\x00\x00\xF8\x16\x00\x00\xFD\x16\x00\x00\x00\x17\x00\x00\x05\x17\x00\x00\
\x0C\x17\x00\x00\x11\x17\x00\x00\x18\x17\x00\x00\x1D\x17\x00\x00\x20\x17\x00\x00\x41\x17\x00\x00\xAC\x17\x00\x00\xBD\x17\x00\x00\
\xCC\x17\x00\x00\x41\x18\x00\x00\x6C\x18\x00\x00\x81\x18\x00\x00\x60\x19\x00\x00\x65\x19\x00\x00\x82\x19\x00\x00\xA8\x19\x00\x00\
\xB9\x19\x00\x00\x50\x1B\x00\x00\x55\x1B\x00\x00\x74\x1B\x00\x00\x85\x1B\x00\x00\xA4\x1B\x00\x00\xB5\x1B\x00\x00\xC2\x1B\x00\x00\
\xE9\x1B\x00\x00\xF4\x1B\x00\x00\xFD\x1B\x00\x00\x00\x1C\x00\x00\x41\x1C\x00\x00\x00\x1D\x00\x00\x35\x1D\x00\x00\xC8\x1E\x00\x00\
\x02\x1F\x00\x00\x29\x1F\x00\x00\xAC\x1F\x00\x00\xD1\x1F\x00\x00\xD8\x1F\x00\x00\xE9\x1F\x00\x00\xEC\x1F\x00\x00\x01\x20\x00\x00\
\x60\x20\x00\x00\x69\x20\x00\x00\xB4\x20\x00\x00\x01\x21\x00\x00\x64\x21\x00\x00\x81\x21\x00\x00\xAC\x21\x00\x00\xC1\x21\x00\x00\
\x20\x22\x00\x00\x25\x22\x00\x00\x40\x22\x00\x00\x5D\x22\x00\x00\x60\x22\x00\x00\x81\x22\x00\x00\x28\x23\x00\x00\x51\x23\x00\x00\
\x80\x23\x00\x00\x8D\x23\x00\x00\xA8\x23\x00\x00\xC1\x23\x00\x00\xF0\x24\x00\x00\xF5\x24\x00\x00\x34\x25\x00\x00\x39\x25\x00\x00\
\x44\x25\x00\x00\x55\x25\x00\x00\x90\x25\x00\x00\x9A\x25\x00\x00\xC0\x25\x00\x00\xC5\x25\x00\x00\x10\x26\x00\x00\x15\x26\x00\x00\
\x34\x26\x00\x00\x3D\x26\x00\x00\x44\x26\x00\x00\x4D\x26\x00\x00\xA4\x26\x00\x00\xA9\x26\x00\x00\xC4\x26\x00\x00\xC9\x26\x00\x00\
\xCC\x26\x00\x00\xD9\x26\x00\x00\xE8\x26\x00\x00\xF5\x26\x00\x00\x14\x27\x00\x00\x1D\x27\x00\x00\x24\x27\x00\x00\x2D\x27\x00\x00\
\x34\x27\x00\x00\x39\x27\x00\x00\x3C\x27\x00\x00\x5D\x27\x00\x00\x60\x27\x00\x00\x71\x27\x00\x00\x78\x27\x00\x00\x7D\x27\x00\x00\
\x90\x27\x00\x00\x9A\x27\x00\x00\xC1\x27\x00\x00\xC8\x27\x00\x00\xF1\x27\x00\x00\xF4\x27\x00\x00\x05\x28\x00\x00\x10\x28\x00\x00\
\x15\x28\x00\x00\x2C\x28\x00\x00\x3D\x28\x00\x00\x44\x28\x00\x00\x4D\x28\x00\x00\xA4\x28\x00\x00\xA9\x28\x00\x00\xC4\x28\x00\x00\
\xC9\x28\x00\x00\xD0\x28\x00\x00\xD5\x28\x00\x00\xDC\x28\x00\x00\xE1\x28\x00\x00\xE8\x28\x00\x00\xF9\x28\x00\x00\x0C\x29\x00\x00\
\x1D\x29\x00\x00\x24\x29\x00\x00\x2D\x29\x00\x00\x34\x29\x00\x00\x45\x29\x00\x00\x48\x29\x00\x00\x65\x29\x00\x00\x74\x29\x00\x00\
\x79\x29\x00\x00\x7C\x29\x00\x00\x9A\x29\x00\x00\xC1\x29\x00\x00\xD8\x29\x00\x00\x05\x2A\x00\x00\x10\x2A\x00\x00\x15\x2A\x00\x00\
\x38\x2A\x00\x00\x3D\x2A\x00\x00\x48\x2A\x00\x00\x4D\x2A\x00\x00\xA4\x2A\x00\x00\xA9\x2A\x00\x00\xC4\x2A\x00\x00\xC9\x2A\x00\x00\
\xD0\x2A\x00\x00\xD5\x2A\x00\x00\xE8\x2A\x00\x00\xF5\x2A\x00\x00\x18\x2B\x00\x00\x1D\x2B\x00\x00\x28\x2B\x00\x00\x2D\x2B\x00\x00\
\x34\x2B\x00\x00\x41\x2B\x00\x00\x44\x2B\x00\x00\x81\x2B\x00\x00\x90\x2B\x00\x00\x9A\x2B\x00\x00\xC0\x2B\x00\x00\xE5\x2B\x00\x00\
\xF4\x2B\x00\x00\x05\x2C\x00\x00\x10\x2C\x00\x00\x15\x2C\x00\x00\x34\x2C\x00\x00\x3D\x2C\x00\x00\x44\x2C\x00\x00\x4D\x2C\x00\x00\
\xA4\x2C\x00\x00\xA9\x2C\x00\x00\xC4\x2C\x00\x00\xC9\x2C\x00\x00\xD0\x2C\x00\x00\xD5\x2C\x00\x00\xE8\x2C\x00\x00\xF5\x2C\x00\x00\
\x14\x2D\x00\x00\x1D\x2D\x00\x00\x24\x2D\x00\x00\x2D\x2D\x00\x00\x34\x2D\x00\x00\x59\x2D\x00\x00\x60\x2D\x00\x00\x71\x2D\x00\x00\
\x78\x2D\x00\x00\x7D\x2D\x00\x00\x90\x2D\x00\x00\x9A\x2D\x00\x00\xC0\x2D\x00\x00\xC5\x2D\x00\x00\xC8\x2D\x00\x00\x09\x2E\x00\x00\
\x10\x2E\x00\x00\x15\x2E\x00\x00\x2C\x2E\x00\x00\x39\x2E\x00\x00\x44\x2E\x00\x00\x49\x2E\x00\x00\x58\x2E\x00\x00\x65\x2E\x00\x00\
\x6C\x2E\x00\x00\x71\x2E\x00\x00\x74\x2E\x00\x00\x79\x2E\x00\x00\x80\x2E\x00\x00\x8D\x2E\x00\x00\x94\x2E\x00\x00\xA1\x2E\x00\x00\
\xAC\x2E\x00\x00\xB9\x2E\x00\x00\xE8\x2E\x00\x00\xF9\x2E\x00\x00\x0C\x2F\x00\x00\x19\x2F\x00\x00\x24\x2F\x00\x00\x29\x2F\x00\x00\
\x34\x2F\x00\x00\x41\x2F\x00\x00\x44\x2F\x00\x00\x5D\x2F\x00\x00\x60\x2F\x00\x00\x9A\x2F\x00\x00\xC0\x2F\x00\x00\x01\x30\x00\x00\
\x34\x30\x00\x00\x39\x30\x00\x00\x44\x30\x00\x00\x49\x30\x00\x00\xA4\x30\x00\x00\xA9\x30\x00\x00\xE8\x30\x00\x00\xF5\x30\x00\x00\
\x14\x31\x00\x00\x19\x31\x00\x00\x24\x31\x00\x00\x29\x31\x00\x00\x34\x31\x00\x00\x55\x31\x00\x00\x5C\x31\x00\x00\x61\x31\x00\x00\
\x6C\x31\x00\x00\x71\x31\x00\x00\x78\x31\x00\x00\x81\x31\x00\x00\x90\x31\x00\x00\x9A\x31\x00\x00\xC0\x31\x00\x00\x01\x32\x00\x00\
\x10\x32\x00\x00\x15\x32\x00\x00\x34\x32\x00\x00\x39\x32\x00\x00\x44\x32\x00\x00\x49\x32\x00\x00\xA4\x32\x00\x00\xA9\x32\x00\x00\
\xD0\x32\x00\x00\xD5\x32\x00\x00\xE8\x32\x00\x00\xF5\x32\x00\x00\x14\x33\x00\x00\x19\x33\x00\x00\x24\x33\x00\x00\x29\x33\x00\x00\
\x34\x33\x00\x00\x55\x33\x00\x00\x5C\x33\x00\x00\x71\x33\x00\x00\x7C\x33\x00\x00\x81\x33\x00\x00\x90\x33\x00\x00\x9A\x33\x00\x00\
\xC0\x33\x00\x00\xC5\x33\x00\x00\xD0\x33\x00\x00\x01\x34\x00\x00\x34\x34\x00\x00\x39\x34\x00\x00\x44\x34\x00\x00\x49\x34\x00\x00\
\xEC\x34\x00\x00\xF5\x34\x00\x00\x14\x35\x00\x00\x19\x35\x00\x00\x24\x35\x00\x00\x29\x35\x00\x00\x34\x35\x00\x00\x39\x35\x00\x00\
\x3C\x35\x00\x00\x51\x35\x00\x00\x60\x35\x00\x00\x7D\x35\x00\x00\x90\x35\x00\x00\x9A\x35\x00\x00\xC0\x35\x00\x00\xE9\x35\x00\x00\
\x00\x36\x00\x00\x05\x36\x00\x00\x10\x36\x00\x00\x15\x36\x00\x00\x5C\x36\x00\x00\x69\x36\x00\x00\xC8\x36\x00\x00\xCD\x36\x00\x00\
\xF0\x36\x00\x00\xF5\x36\x00\x00\xF8\x36\x00\x00\x01\x37\x00\x00\x1C\x37\x00\x00\x3D\x37\x00\x00\x54\x37\x00\x00\x59\x37\x00\x00\
\x5C\x37\x00\x00\x61\x37\x00\x00\x80\x37\x00\x00\x9A\x37\x00\x00\xC0\x37\x00\x00\xC9\x37\x00\x00\xD0\x37\x00\x00\x05\x38\x00\x00\
\xEC\x38\x00\x00\x01\x39\x00\x00\x1C\x39\x00\x00\x35\x39\x00\x00\x38\x39\x00\x00\x42\x39\x00\x00\x68\x39\x00\x00\x05\x3A\x00\x00\
\x0C\x3A\x00\x00\x11\x3A\x00\x00\x14\x3A\x00\x00\x19\x3A\x00\x00\x2C\x3A\x00\x00\x31\x3A\x00\x00\x90\x3A\x00\x00\x95\x3A\x00\x00\
\x98\x3A\x00\x00\x9D\x3A\x00\x00\xE8\x3A\x00\x00\xED\x3A\x00\x00\xF8\x3A\x00\x00\x01\x3B\x00\x00\x14\x3B\x00\x00\x19\x3B\x00\x00\
\x1C\x3B\x00\x00\x35\x3B\x00\x00\x38\x3B\x00\x00\x42\x3B\x00\x00\x68\x3B\x00\x00\x71\x3B\x00\x00\x80\x3B\x00\x00\x01\x3C\x00\x00\
\x04\x3C\x00\x00\x82\x3C\x00\x00\xA8\x3C\x00\x00\x01\x3D\x00\x00\x20\x3D\x00\x00\x25\x3D\x00\x00\xB4\x3D\x00\x00\xC5\x3D\x00\x00\
\x10\x3E\x00\x00\x21\x3E\x00\x00\x60\x3E\x00\x00\x65\x3E\x00\x00\xF4\x3E\x00\x00\x01\x40\x00\x00\xDC\x40\x00\x00\xE1\x40\x00\x00\
\xE4\x40\x00\x00\xED\x40\x00\x00\x02\x41\x00\x00\x28\x41\x00\x00\x41\x41\x00\x00\x42\x42\x00\x00\x69\x42\x00\x00\x78\x42\x00\x00\
\x81\x42\x00\x00\x18\x43\x00\x00\x1D\x43\x00\x00\x20\x43\x00\x00\x35\x43\x00\x00\x38\x43\x00\x00\x41\x43\x00\x00\xEC\x43\x00\x00\
\xF1\x43\x00\x00\x24\x49\x00\x00\x29\x49\x00\x00\x38\x49\x00\x00\x41\x49\x00\x00\x5C\x49\x00\x00\x61\x49\x00\x00\x64\x49\x00\x00\
\x69\x49\x00\x00\x78\x49\x00\x00\x81\x49\x00\x00\x24\x4A\x00\x00\x29\x4A\x00\x00\x38\x4A\x00\x00\x41\x4A\x00\x00\xC4\x4A\x00\x00\
\xC9\x4A\x00\x00\xD8\x4A\x00\x00\xE1\x4A\x00\x00\xFC\x4A\x00\x00\x01\x4B\x00\x00\x04\x4B\x00\x00\x09\x4B\x00\x00\x18\x4B\x00\x00\
\x21\x4B\x00\x00\x5C\x4B\x00\x00\x61\x4B\x00\x00\x44\x4C\x00\x00\x49\x4C\x00\x00\x58\x4C\x00\x00\x61\x4C\x00\x00\x6C\x4D\x00\x00\
\x01\x4E\x00\x00\x40\x4E\x00\x00\x81\x4E\x00\x00\xD8\x4F\x00\x00\xE1\x4F\x00\x00\xF8\x4F\x00\x00\x05\x50\x00\x00\xB4\x59\x00\x00\
\xBD\x59\x00\x00\x00\x5A\x00\x00\x05\x5A\x00\x00\x6C\x5A\x00\x00\x81\x5A\x00\x00\xAC\x5B\x00\x00\xB9\x5B\x00\x00\xE4\x5B\x00\x00\
\x01\x5C\x00\x00\x50\x5C\x00\x00\x7D\x5C\x00\x00\xD0\x5C\x00\x00\x01\x5D\x00\x00\x50\x5D\x00\x00\x81\x5D\x00\x00\xB4\x5D\x00\x00\
\xB9\x5D\x00\x00\xC4\x5D\x00\x00\xC9\x5D\x00\x00\xD0\x5D\x00\x00\x01\x5E\x00\x00\xD0\x5E\x00\x00\xD9\x5E\x00\x00\x24\x5F\x00\x00\
\x5D\x5F\x00\x00\x60\x5F\x00\x00\x71\x5F\x00\x00\x74\x5F\x00\x00\x82\x5F\x00\x00\xA8\x5F\x00\x00\x42\x60\x00\x00\x68\x60\x00\x00\
\x81\x60\x00\x00\xE4\x61\x00\x00\x01\x62\x00\x00\xAC\x62\x00\x00\xC1\x62\x00\x00\xD8\x63\x00\x00\x01\x64\x00\x00\x7C\x64\x00\x00\
\x81\x64\x00\x00\xB0\x64\x00\x00\xC1\x64\x00\x00\xE4\x64\x00\x00\x1A\x65\x00\x00\x41\x65\x00\x00\xB8\x65\x00\x00\xC1\x65\x00\x00\
\xD4\x65\x00\x00\x01\x66\x00\x00\xB0\x66\x00\x00\xC1\x66\x00\x00\x28\x67\x00\x00\x42\x67\x00\x00\x68\x67\x00\x00\x01\x68\x00\x00\
\x70\x68\x00\x00\x81\x68\x00\x00\x7C\x69\x00\x00\x85\x69\x00\x00\xD4\x69\x00\x00\x02\x6A\x00\x00\x28\x6A\x00\x00\x42\x6A\x00\x00\
\x68\x6A\x00\x00\x9D\x6A\x00\x00\xA0\x6A\x00\x00\xFD\x6A\x00\x00\x04\x6B\x00\x00\x31\x6B\x00\x00\x3C\x6B\x00\x00\x01\x6C\x00\x00\
\xD0\x6C\x00\x00\xD5\x6C\x00\x00\x10\x6D\x00\x00\x15\x6D\x00\x00\x34\x6D\x00\x00\x42\x6D\x00\x00\x68\x6D\x00\x00\x01\x6E\x00\x00\
\xA8\x6E\x00\x00\xB1\x6E\x00\x00\xC2\x6E\x00\x00\xE9\x6E\x00\x00\x98\x6F\x00\x00\x9D\x6F\x00\x00\xC8\x6F\x00\x00\x01\x70\x00\x00\
\xDC\x70\x00\x00\x02\x71\x00\x00\x28\x71\x00\x00\x35\x71\x00\x00\x42\x71\x00\x00\x69\x71\x00\x00\xF8\x71\x00\x00\x01\x72\x00\x00\
\x2C\x72\x00\x00\x41\x72\x00\x00\xEC\x72\x00\x00\xF5\x72\x00\x00\x00\x73\x00\x00\xA5\x73\x00\x00\xB4\x73\x00\x00\xB9\x73\x00\x00\
\xD0\x73\x00\x00\xD5\x73\x00\x00\xDC\x73\x00\x00\xE9\x73\x00\x00\xEC\x73\x00\x00\x01\x74\x00\x00\x00\x77\x00\x00\x4D\x77\x00\x00\
\xD4\x77\x00\x00\x01\x78\x00\x00\x58\x7C\x00\x00\x61\x7C\x00\x00\x78\x7C\x00\x00\x81\x7C\x00\x00\x18\x7D\x00\x00\x21\x7D\x00\x00\
\x38\x7D\x00\x00\x41\x7D\x00\x00\x60\x7D\x00\x00\x65\x7D\x00\x00\x68\x7D\x00\x00\x6D\x7D\x00\x00\x70\x7D\x00\x00\x75\x7D\x00\x00\
\x78\x7D\x00\x00\x7D\x7D\x00\x00\xF8\x7D\x00\x00\x01\x7E\x00\x00\xD4\x7E\x00\x00\xD9\x7E\x00\x00\xF4\x7E\x00\x00\xF9\x7E\x00\x00\
\xFC\x7E\x00\x00\x09\x7F\x00\x00\x14\x7F\x00\x00\x19\x7F\x00\x00\x34\x7F\x00\x00\x41\x7F\x00\x00\x50\x7F\x00\x00\x59\x7F\x00\x00\
\x70\x7F\x00\x00\x81\x7F\x00\x00\xB4\x7F\x00\x00\xC9\x7F\x00\x00\xD4\x7F\x00\x00\xD9\x7F\x00\x00\xF4\x7F\x00\x00\xC5\x81\x00\x00\
\xC8\x81\x00\x00\xFD\x81\x00\x00\x00\x82\x00\x00\x41\x82\x00\x00\x74\x82\x00\x00\x09\x84\x00\x00\x0C\x84\x00\x00\x1D\x84\x00\x00\
\x20\x84\x00\x00\x29\x84\x00\x00\x50\x84\x00\x00\x55\x84\x00\x00\x58\x84\x00\x00\x65\x84\x00\x00\x78\x84\x00\x00\x91\x84\x00\x00\
\x94\x84\x00\x00\x99\x84\x00\x00\x9C\x84\x00\x00\xA1\x84\x00\x00\xA4\x84\x00\x00\xA9\x84\x00\x00\xB8\x84\x00\x00\xBD\x84\x00\x00\
\xE8\x84\x00\x00\xF1\x84\x00\x00\x00\x85\x00\x00\x15\x85\x00\x00\x28\x85\x00\x00\x39\x85\x00\x00\x3C\x85\x00\x00\x81\x85\x00\x00\
\x24\x86\x00\x00\xD9\x92\x00\x00\xA8\x93\x00\x00\x01\xB0\x00\x00\x94\xB3\x00\x00\xAD\xB3\x00\x00\xBC\xB3\x00\x00\xC9\xB3\x00\x00\
\xD0\xB3\x00\x00\x01\xB4\x00\x00\x98\xB4\x00\x00\x9D\xB4\x00\x00\xA0\xB4\x00\x00\xB5\xB4\x00\x00\xB8\xB4\x00\x00\xC1\xB4\x00\x00\
\xA0\xB5\x00\x00\xBD\xB5\x00\x00\xC0\xB5\x00\x00\x01\xB6\x00\x00\x5C\xB6\x00\x00\x81\xB6\x00\x00\x9C\xB6\x00\x00\xA1\xB6\x00\x00\
\xBC\xB6\x00\x00\xC1\xB6\x00\x00\xDC\xB6\x00\x00\xE1\xB6\x00\x00\xFC\xB6\x00\x00\x01\xB7\x00\x00\x1C\xB7\x00\x00\x21\xB7\x00\x00\
\x3C\xB7\x00\x00\x41\xB7\x00\x00\x5C\xB7\x00\x00\x61\xB7\x00\x00\x7C\xB7\x00\x00\x81\xB7\x00\x00\x00\xB8\x00\x00\xBD\xB8\x00\x00\
\xC0\xB8\x00\x00\x15\xC0\x00\x00\x20\xC0\x00\x00\x85\xC0\x00\x00\xA8\xC0\x00\x00\xC5\xC0\x00\x00\xD8\xC0\x00\x00\xE1\xC0\x00\x00\
\xF4\xC0\x00\x00\x05\xC1\x00\x00\x5C\xC2\x00\x00\x75\xC2\x00\x00\x80\xC2\x00\x00\x85\xC2\x00\x00\xEC\xC3\x00\x00\xF1\xC3\x00\x00\
\x00\xC4\x00\x00\x15\xC4\x00\x00\xC0\xC4\x00\x00\xC5\xC4\x00\x00\x3C\xC6\x00\x00\x81\xC6\x00\x00\x00\xC7\x00\x00\xC1\xC7\x00\x00\
\x00\xC8\x00\x00\x01\xD0\x00\x00\x00\x37\x01\x00\x01\x38\x01\x00\x34\x92\x02\x00\x41\x93\x02\x00\xF8\x93\x02\x00\x01\x94\x02\x00\
\x34\x98\x02\x00\x41\x98\x02\x00\x82\x98\x02\x00\xA9\x98\x02\x00\xB0\x98\x02\x00\x01\x99\x02\x00\xBC\x99\x02\x00\xD1\x99\x02\x00\
\xF0\x99\x02\x00\xFD\x99\x02\x00\xC0\x9B\x02\x00\x5D\x9C\x02\x00\x80\x9C\x02\x00\x89\x9C\x02\x00\x24\x9E\x02\x00\x2D\x9E\x02\x00\
\x74\x9F\x02\x00\xC5\x9F\x02\x00\x18\xA0\x02\x00\x1D\xA0\x02\x00\xA0\xA0\x02\x00\x01\xA1\x02\x00\xD0\xA1\x02\x00\x01\xA2\x02\x00\
\x10\xA3\x02\x00\x15\xA3\x02\x00\x18\xA3\x02\x00\x42\xA3\x02\x00\x68\xA3\x02\x00\xC9\xA3\x02\x00\xE0\xA3\x02\x00\xED\xA3\x02\x00\
\xF0\xA3\x02\x00\xF5\xA3\x02\x00\x02\xA4\x02\x00\x29\xA4\x02\x00\xAC\xA4\x02\x00\xC1\xA4\x02\x00\x4C\xA5\x02\x00\x81\xA5\x02\x00\
\xF4\xA5\x02\x00\x01\xA6\x02\x00\xCC\xA6\x02\x00\xD1\xA6\x02\x00\x00\xA7\x02\x00\x3D\xA7\x02\x00\x42\xA7\x02\x00\x68\xA7\x02\x00\
\x81\xA7\x02\x00\xC2\xA7\x02\x00\xE9\xA7\x02\x00\xFC\xA7\x02\x00\x01\xA8\x02\x00\xDC\xA8\x02\x00\x01\xA9\x02\x00\x38\xA9\x02\x00\
\x42\xA9\x02\x00\x68\xA9\x02\x00\x81\xA9\x02\x00\xDC\xA9\x02\x00\xE9\xA9\x02\x00\xFC\xAA\x02\x00\x01\xAB\x02\x00\x04\xAB\x02\x00\
\x09\xAB\x02\x00\x0C\xAB\x02\x00\x6D\xAB\x02\x00\x78\xAB\x02\x00\x81\xAB\x02\x00\xC0\xAB\x02\x00\xC9\xAB\x02\x00\xD8\xAB\x02\x00\
\x05\xAC\x02\x00\x1C\xAC\x02\x00\x25\xAC\x02\x00\x3C\xAC\x02\x00\x45\xAC\x02\x00\x5C\xAC\x02\x00\x81\xAC\x02\x00\x9C\xAC\x02\x00\
\xA1\xAC\x02\x00\xBC\xAC\x02\x00\xC1\xAC\x02\x00\x6C\xAD\x02\x00\x71\xAD\x02\x00\xA8\xAD\x02\x00\xC1\xAD\x02\x00\xAC\xAF\x02\x00\
\xC2\xAF\x02\x00\xE8\xAF\x02\x00\x01\xB0\x02\x00\x90\x5E\x03\x00\xC1\x5E\x03\x00\x1C\x5F\x03\x00\x2D\x5F\x03\x00\xF0\x5F\x03\x00\
\x01\xE4\x03\x00\xB8\xE9\x03\x00\xC1\xE9\x03\x00\x68\xEB\x03\x00\x01\xEC\x03\x00\x1C\xEC\x03\x00\x4D\xEC\x03\x00\x60\xEC\x03\x00\
\x75\xEC\x03\x00\xA4\xEC\x03\x00\xA9\xEC\x03\x00\xDC\xEC\x03\x00\xE1\xEC\x03\x00\xF4\xEC\x03\x00\xF9\xEC\x03\x00\xFC\xEC\x03\x00\
\x01\xED\x03\x00\x08\xED\x03\x00\x0D\xED\x03\x00\x14\xED\x03\x00\x19\xED\x03\x00\xC8\xEE\x03\x00\x4D\xEF\x03\x00\xF8\xF4\x03\x00\
\x41\xF5\x03\x00\x40\xF6\x03\x00\x49\xF6\x03\x00\x20\xF7\x03\x00\xC1\xF7\x03\x00\xF0\xF7\x03\x00\xC1\xF9\x03\x00\xD4\xF9\x03\x00\
\xD9\xF9\x03\x00\xF4\xFB\x03\x00\x42\xFC\x03\x00\x68\xFC\x03\x00\x85\xFC\x03\x00\xEC\xFC\x03\x00\x05\xFD\x03\x00\x6C\xFD\x03\x00\
\x99\xFD\x03\x00\xFC\xFE\x03\x00\x09\xFF\x03\x00\x20\xFF\x03\x00\x29\xFF\x03\x00\x40\xFF\x03\x00\x49\xFF\x03\x00\x60\xFF\x03\x00\
\x69\xFF\x03\x00\x74\xFF\x03\x00\x01\x00\x04\x00\x30\x00\x04\x00\x35\x00\x04\x00\x9C\x00\x04\x00\xA1\x00\x04\x00\xEC\x00\x04\x00\
\xF1\x00\x04\x00\xF8\x00\x04\x00\xFD\x00\x04\x00\x38\x01\x04\x00\x41\x01\x04\x00\x78\x01\x04\x00\x01\x02\x04\x00\xEC\x03\x04\x00\
\x01\x05\x04\x00\xD4\x05\x04\x00\x01\x0A\x04\x00\x74\x0A\x04\x00\x81\x0A\x04\x00\x44\x0B\x04\x00\x01\x0C\x04\x00\x80\x0C\x04\x00\
\xB5\x0C\x04\x00\x2C\x0D\x04\x00\x41\x0D\x04\x00\xEC\x0D\x04\x00\x01\x0E\x04\x00\x78\x0E\x04\x00\x81\x0E\x04\x00\x10\x0F\x04\x00\
\x21\x0F\x04\x00\x40\x0F\x04\x00\x45\x0F\x04\x00\x58\x0F\x04\x00\x01\x10\x04\x00\x78\x12\x04\x00\x82\x12\x04\x00\xA8\x12\x04\x00\
\xC1\x12\x04\x00\x50\x13\x04\x00\x61\x13\x04\x00\xF0\x13\x04\x00\x01\x14\x04\x00\xA0\x14\x04\x00\xC1\x14\x04\x00\x90\x15\x04\x00\
\xC1\x15\x04\x00\xEC\x15\x04\x00\xF1\x15\x04\x00\x2C\x16\x04\x00\x31\x16\x04\x00\x4C\x16\x04\x00\x51\x16\x04\x00\x58\x16\x04\x00\
\x5D\x16\x04\x00\x88\x16\x04\x00\x8D\x16\x04\x00\xC8\x16\x04\x00\xCD\x16\x04\x00\xE8\x16\x04\x00\xED\x16\x04\x00\xF4\x16\x04\x00\
\x01\x17\x04\x00\xD0\x17\x04\x00\x01\x18\x04\x00\xDC\x1C\x04\x00\x01\x1D\x04\x00\x58\x1D\x04\x00\x81\x1D\x04\x00\xA0\x1D\x04\x00\
\x01\x1E\x04\x00\x18\x1E\x04\x00\x1D\x1E\x04\x00\xC4\x1E\x04\x00\xC9\x1E\x04\x00\xEC\x1E\x04\x00\x01\x20\x04\x00\x18\x20\x04\x00\
\x21\x20\x04\x00\x24\x20\x04\x00\x29\x20\x04\x00\xD8\x20\x04\x00\xDD\x20\x04\x00\xE4\x20\x04\x00\xF1\x20\x04\x00\xF4\x20\x04\x00\
\xFD\x20\x04\x00\x58\x21\x04\x00\x81\x21\x04\x00\xDC\x21\x04\x00\x01\x22\x04\x00\x7C\x22\x04\x00\x81\x23\x04\x00\xCC\x23\x04\x00\
\xD1\x23\x04\x00\xD8\x23\x04\x00\x01\x24\x04\x00\x58\x24\x04\x00\x81\x24\x04\x00\xE8\x24\x04\x00\x01\x25\x04\x00\x68\x25\x04\x00\
\x01\x26\x04\x00\xE0\x26\x04\x00\xF9\x26\x04\x00\x00\x27\x04\x00\x01\x28\x04\x00\x10\x28\x04\x00\x15\x28\x04\x00\x1C\x28\x04\x00\
\x31\x28\x04\x00\x50\x28\x04\x00\x55\x28\x04\x00\x60\x28\x04\x00\x65\x28\x04\x00\xD8\x28\x04\x00\x81\x29\x04\x00\xF4\x29\x04\x00\
\x01\x2A\x04\x00\x74\x2A\x04\x00\x01\x2B\x04\x00\x20\x2B\x04\x00\x25\x2B\x04\x00\x94\x2B\x04\x00\x01\x2C\x04\x00\xD8\x2C\x04\x00\
\x01\x2D\x04\x00\x58\x2D\x04\x00\x81\x2D\x04\x00\xCC\x2D\x04\x00\x01\x2E\x04\x00\x48\x2E\x04\x00\x01\x30\x04\x00\x24\x31\x04\x00\
\x01\x32\x04\x00\xCC\x32\x04\x00\x01\x33\x04\x00\xCC\x33\x04\x00\x01\x34\x04\x00\xA0\x34\x04\x00\xC2\x34\x04\x00\xE8\x34\x04\x00\
\x02\x35\x04\x00\x29\x35\x04\x00\x98\x35\x04\x00\xA5\x35\x04\x00\xA8\x35\x04\x00\xBD\x35\x04\x00\x18\x36\x04\x00\x01\x3A\x04\x00\
\xA8\x3A\x04\x00\xAD\x3A\x04\x00\xB4\x3A\x04\x00\xC1\x3A\x04\x00\xC8\x3A\x04\x00\x09\x3B\x04\x00\x20\x3B\x04\x00\xE9\x3B\x04\x00\
\xF4\x3B\x04\x00\x01\x3C\x04\x00\x74\x3C\x04\x00\x9D\x3C\x04\x00\xA0\x3C\x04\x00\xC1\x3C\x04\x00\x18\x3D\x04\x00\xC1\x3D\x04\x00\
\x08\x3E\x04\x00\xC1\x3E\x04\x00\x14\x3F\x04\x00\x81\x3F\x04\x00\xDC\x3F\x04\x00\x01\x40\x04\x00\x18\x41\x04\x00\x9A\x41\x04\x00\
\xC0\x41\x04\x00\xC5\x41\x04\x00\xD8\x41\x04\x00\x01\x42\x04\x00\xE4\x42\x04\x00\x09\x43\x04\x00\x0C\x43\x04\x00\x41\x43\x04\x00\
\xA4\x43\x04\x00\xC2\x43\x04\x00\xE8\x43\x04\x00\x01\x44\x04\x00\xCC\x44\x04\x00\xDA\x44\x04\x00\x00\x45\x04\x00\x11\x45\x04\x00\
\x20\x45\x04\x00\x41\x45\x04\x00\xCC\x45\x04\x00\xD9\x45\x04\x00\xDC\x45\x04\x00\x01\x46\x04\x00\x00\x47\x04\x00\x05\x47\x04\x00\
\x14\x47\x04\x00\x39\x47\x04\x00\x42\x47\x04\x00\x69\x47\x04\x00\x6C\x47\x04\x00\x71\x47\x04\x00\x74\x47\x04\x00\x01\x48\x04\x00\
\x48\x48\x04\x00\x4D\x48\x04\x00\xD4\x48\x04\x00\xDD\x48\x04\x00\xE0\x48\x04\x00\xF9\x48\x04\x00\x08\x49\x04\x00\x01\x4A\x04\x00\
\x1C\x4A\x04\x00\x21\x4A\x04\x00\x24\x4A\x04\x00\x29\x4A\x04\x00\x38\x4A\x04\x00\x3D\x4A\x04\x00\x78\x4A\x04\x00\x7D\x4A\x04\x00\
\xA4\x4A\x04\x00\xC1\x4A\x04\x00\xA4\x4B\x04\x00\xC2\x4B\x04\x00\xE8\x4B\x04\x00\x01\x4C\x04\x00\x10\x4C\x04\x00\x15\x4C\x04\x00\
\x34\x4C\x04\x00\x3D\x4C\x04\x00\x44\x4C\x04\x00\x4D\x4C\x04\x00\xA4\x4C\x04\x00\xA9\x4C\x04\x00\xC4\x4C\x04\x00\xC9\x4C\x04\x00\
\xD0\x4C\x04\x00\xD5\x4C\x04\x00\xE8\x4C\x04\x00\xF5\x4C\x04\x00\x14\x4D\x04\x00\x1D\x4D\x04\x00\x24\x4D\x04\x00\x2D\x4D\x04\x00\
\x34\x4D\x04\x00\x41\x4D\x04\x00\x44\x4D\x04\x00\x5D\x4D\x04\x00\x60\x4D\x04\x00\x75\x4D\x04\x00\x90\x4D\x04\x00\x01\x4E\x04\x00\
\x28\x4E\x04\x00\x2D\x4E\x04\x00\x30\x4E\x04\x00\x39\x4E\x04\x00\x3C\x4E\x04\x00\x41\x4E\x04\x00\xD8\x4E\x04\x00\xDD\x4E\x04\x00\
\x04\x4F\x04\x00\x09\x4F\x04\x00\x0C\x4F\x04\x00\x15\x4F\x04\x00\x18\x4F\x04\x00\x1D\x4F\x04\x00\x2C\x4F\x04\x00\x31\x4F\x04\x00\
\x38\x4F\x04\x00\x45\x4F\x04\x00\x48\x4F\x04\x00\x4D\x4F\x04\x00\x50\x4F\x04\x00\x01\x50\x04\x00\x08\x51\x04\x00\x0D\x51\x04\x00\
\x18\x51\x04\x00\x1D\x51\x04\x00\x2C\x51\x04\x00\x42\x51\x04\x00\x68\x51\x04\x00\x7D\x51\x04\x00\x88\x51\x04\x00\x01\x52\x04\x00\
\x08\x53\x04\x00\x11\x53\x04\x00\x18\x53\x04\x00\x1D\x53\x04\x00\x20\x53\x04\x00\x42\x53\x04\x00\x68\x53\x04\x00\x01\x56\x04\x00\
\xD8\x56\x04\x00\xE1\x56\x04\x00\xFC\x56\x04\x00\x61\x57\x04\x00\x78\x57\x04\x00\x01\x58\x04\x00\xFC\x58\x04\x00\x01\x59\x04\x00\
\x04\x59\x04\x00\x11\x59\x04\x00\x14\x59\x04\x00\x42\x59\x04\x00\x68\x59\x04\x00\x01\x5A\x04\x00\xD8\x5A\x04\x00\xE1\x5A\x04\x00\
\xE4\x5A\x04\x00\x02\x5B\x04\x00\x28\x5B\x04\x00\x42\x5B\x04\x00\x90\x5B\x04\x00\x01\x5C\x04\x00\x6C\x5C\x04\x00\x75\x5C\x04\x00\
\xAC\x5C\x04\x00\xC2\x5C\x04\x00\xE8\x5C\x04\x00\x01\x5D\x04\x00\x1C\x5D\x04\x00\x01\x60\x04\x00\xE4\x60\x04\x00\x81\x62\x04\x00\
\x82\x63\x04\x00\xA8\x63\x04\x00\xFD\x63\x04\x00\x1C\x64\x04\x00\x25\x64\x04\x00\x28\x64\x04\x00\x31\x64\x04\x00\x50\x64\x04\x00\
\x55\x64\x04\x00\x5C\x64\x04\x00\x61\x64\x04\x00\xD8\x64\x04\x00\xDD\x64\x04\x00\xE4\x64\x04\x00\xED\x64\x04\x00\xF4\x64\x04\x00\
\xFD\x64\x04\x00\x0C\x65\x04\x00\x42\x65\x04\x00\x68\x65\x04\x00\x81\x66\x04\x00\xA0\x66\x04\x00\xA9\x66\x04\x00\x60\x67\x04\x00\
\x69\x67\x04\x00\x80\x67\x04\x00\x85\x67\x04\x00\x88\x67\x04\x00\x8D\x67\x04\x00\x94\x67\x04\x00\x01\x68\x04\x00\xCC\x68\x04\x00\
\xD5\x68\x04\x00\xFC\x68\x04\x00\x41\x69\x04\x00\x60\x6A\x04\x00\x75\x6A\x04\x00\x78\x6A\x04\x00\xC1\x6A\x04\x00\xE4\x6B\x04\x00\
\x81\x6D\x04\x00\xA0\x6D\x04\x00\x01\x6F\x04\x00\x84\x6F\x04\x00\xC2\x6F\x04\x00\xE8\x6F\x04\x00\x01\x70\x04\x00\x24\x70\x04\x00\
\x29\x70\x04\x00\xDC\x70\x04\x00\xE1\x70\x04\x00\xFC\x70\x04\x00\x01\x71\x04\x00\x04\x71\x04\x00\x42\x71\x04\x00\x68\x71\x04\x00\
\xC9\x71\x04\x00\x40\x72\x04\x00\x49\x72\x04\x00\xA0\x72\x04\x00\xA5\x72\x04\x00\xDC\x72\x04\x00\x01\x74\x04\x00\x1C\x74\x04\x00\
\x21\x74\x04\x00\x28\x74\x04\x00\x2D\x74\x04\x00\xDC\x74\x04\x00\xE9\x74\x04\x00\xEC\x74\x04\x00\xF1\x74\x04\x00\xF8\x74\x04\x00\
\xFD\x74\x04\x00\x08\x75\x04\x00\x0D\x75\x04\x00\x10\x75\x04\x00\x19\x75\x04\x00\x20\x75\x04\x00\x42\x75\x04\x00\x68\x75\x04\x00\
\x81\x75\x04\x00\x98\x75\x04\x00\x9D\x75\x04\x00\xA4\x75\x04\x00\xA9\x75\x04\x00\x3C\x76\x04\x00\x41\x76\x04\x00\x48\x76\x04\x00\
\x4D\x76\x04\x00\x5C\x76\x04\x00\x61\x76\x04\x00\x64\x76\x04\x00\x82\x76\x04\x00\xA8\x76\x04\x00\xC1\x76\x04\x00\x70\x77\x04\x00\
\x82\x77\x04\x00\xA8\x77\x04\x00\x81\x7B\x04\x00\xDC\x7B\x04\x00\x01\x7C\x04\x00\x44\x7C\x04\x00\x49\x7C\x04\x00\xEC\x7C\x04\x00\
\xF9\x7C\x04\x00\x04\x7D\x04\x00\x42\x7D\x04\x00\x68\x7D\x04\x00\xC1\x7E\x04\x00\xC4\x7E\x04\x00\x01\x80\x04\x00\x68\x8E\x04\x00\
\x01\x90\x04\x00\xBC\x91\x04\x00\x01\x92\x04\x00\x10\x95\x04\x00\x41\xBE\x04\x00\xC4\xBF\x04\x00\x01\xC0\x04\x00\xC0\xD0\x04\x00\
\x05\xD1\x04\x00\x1C\xD1\x04\x00\x81\xD1\x04\x00\xEC\x0F\x05\x00\x01\x10\x05\x00\x1C\x19\x05\x00\x01\x84\x05\x00\xBC\x84\x05\x00\
\xC2\x84\x05\x00\xE8\x84\x05\x00\x01\xA0\x05\x00\xE4\xA8\x05\x00\x01\xA9\x05\x00\x7C\xA9\x05\x00\x82\xA9\x05\x00\xA8\xA9\x05\x00\
\xC1\xA9\x05\x00\xFC\xAA\x05\x00\x02\xAB\x05\x00\x28\xAB\x05\x00\x41\xAB\x05\x00\xB8\xAB\x05\x00\x01\xAC\x05\x00\xC0\xAC\x05\x00\
\x01\xAD\x05\x00\x10\xAD\x05\x00\x42\xAD\x05\x00\x68\xAD\x05\x00\x8D\xAD\x05\x00\xE0\xAD\x05\x00\xF5\xAD\x05\x00\x40\xAE\x05\x00\
\x01\xB5\x05\x00\xB4\xB5\x05\x00\xC2\xB5\x05\x00\xE8\xB5\x05\x00\x01\xB9\x05\x00\x00\xBA\x05\x00\x81\xBA\x05\x00\xE4\xBA\x05\x00\
\xED\xBA\x05\x00\x50\xBB\x05\x00\x01\xBC\x05\x00\x2C\xBD\x05\x00\x3D\xBD\x05\x00\x20\xBE\x05\x00\x3D\xBE\x05\x00\x80\xBE\x05\x00\
\x81\xBF\x05\x00\x88\xBF\x05\x00\x8D\xBF\x05\x00\x90\xBF\x05\x00\xC1\xBF\x05\x00\xDC\xBF\x05\x00\x01\xC0\x05\x00\x58\x33\x06\x00\
\xFD\x33\x06\x00\x7C\x34\x06\x00\x01\x36\x06\x00\xCC\x37\x06\x00\xC1\xBF\x06\x00\xD0\xBF\x06\x00\xD5\xBF\x06\x00\xF0\xBF\x06\x00\
\xF5\xBF\x06\x00\xFC\xBF\x06\x00\x01\xC0\x06\x00\x8C\xC4\x06\x00\xC9\xC4\x06\x00\xCC\xC4\x06\x00\x41\xC5\x06\x00\x4C\xC5\x06\x00\
\x55\xC5\x06\x00\x58\xC5\x06\x00\x91\xC5\x06\x00\xA0\xC5\x06\x00\xC1\xC5\x06\x00\xF0\xCB\x06\x00\x01\xF0\x06\x00\xAC\xF1\x06\x00\
\xC1\xF1\x06\x00\xF4\xF1\x06\x00\x01\xF2\x06\x00\x24\xF2\x06\x00\x41\xF2\x06\x00\x68\xF2\x06\x00\x79\xF2\x06\x00\x7C\xF2\x06\x00\
\xC2\x33\x07\x00\xE8\x33\x07\x00\x01\x50\x07\x00\x54\x51\x07\x00\x59\x51\x07\x00\x74\x52\x07\x00\x79\x52\x07\x00\x80\x52\x07\x00\
\x89\x52\x07\x00\x8C\x52\x07\x00\x95\x52\x07\x00\x9C\x52\x07\x00\xA5\x52\x07\x00\xB4\x52\x07\x00\xB9\x52\x07\x00\xE8\x52\x07\x00\
\xED\x52\x07\x00\xF0\x52\x07\x00\xF5\x52\x07\x00\x10\x53\x07\x00\x15\x53\x07\x00\x18\x54\x07\x00\x1D\x54\x07\x00\x2C\x54\x07\x00\
\x35\x54\x07\x00\x54\x54\x07\x00\x59\x54\x07\x00\x74\x54\x07\x00\x79\x54\x07\x00\xE8\x54\x07\x00\xED\x54\x07\x00\xFC\x54\x07\x00\
\x01\x55\x07\x00\x14\x55\x07\x00\x19\x55\x07\x00\x1C\x55\x07\x00\x29\x55\x07\x00\x44\x55\x07\x00\x49\x55\x07\x00\x98\x5A\x07\x00\
\xA1\x5A\x07\x00\x04\x5B\x07\x00\x09\x5B\x07\x00\x6C\x5B\x07\x00\x71\x5B\x07\x00\xEC\x5B\x07\x00\xF1\x5B\x07\x00\x54\x5C\x07\x00\
\x59\x5C\x07\x00\xD4\x5C\x07\x00\xD9\x5C\x07\x00\x3C\x5D\x07\x00\x41\x5D\x07\x00\xBC\x5D\x07\x00\xC1\x5D\x07\x00\x24\x5E\x07\x00\
\x29\x5E\x07\x00\xA4\x5E\x07\x00\xA9\x5E\x07\x00\x0C\x5F\x07\x00\x11\x5F\x07\x00\x30\x5F\x07\x00\x3A\x5F\x07\x00\x00\x60\x07\x00\
\x01\x7C\x07\x00\x7C\x7C\x07\x00\x95\x7C\x07\x00\xAC\x7C\x07\x00\x01\x80\x07\x00\x1C\x80\x07\x00\x21\x80\x07\x00\x64\x80\x07\x00\
\x6D\x80\x07\x00\x88\x80\x07\x00\x8D\x80\x07\x00\x94\x80\x07\x00\x99\x80\x07\x00\xAC\x80\x07\x00\xC1\x80\x07\x00\xB8\x81\x07\x00\
\x3D\x82\x07\x00\x40\x82\x07\x00\x01\x84\x07\x00\xB4\x84\x07\x00\xDD\x84\x07\x00\xF8\x84\x07\x00\x02\x85\x07\x00\x28\x85\x07\x00\
\x39\x85\x07\x00\x3C\x85\x07\x00\x41\x8A\x07\x00\xB8\x8A\x07\x00\x01\x8B\x07\x00\xB0\x8B\x07\x00\xC2\x8B\x07\x00\xE8\x8B\x07\x00\
\x41\x93\x07\x00\xB0\x93\x07\x00\xC2\x93\x07\x00\xE8\x93\x07\x00\x41\x97\x07\x00\xB8\x97\x07\x00\xC1\x97\x07\x00\xC6\x97\x07\x00\
\xEC\x97\x07\x00\x01\x9B\x07\x00\x7C\x9B\x07\x00\x81\x9B\x07\x00\xD8\x9B\x07\x00\xF9\x9B\x07\x00\x00\x9C\x07\x00\x81\x9F\x07\x00\
\x9C\x9F\x07\x00\xA1\x9F\x07\x00\xB0\x9F\x07\x00\xB5\x9F\x07\x00\xBC\x9F\x07\x00\xC1\x9F\x07\x00\xFC\x9F\x07\x00\x01\xA0\x07\x00\
\x14\xA3\x07\x00\x01\xA4\x07\x00\x10\xA5\x07\x00\x1D\xA5\x07\x00\x20\xA5\x07\x00\x2D\xA5\x07\x00\x30\xA5\x07\x00\x42\xA5\x07\x00\
\x68\xA5\x07\x00\x01\xB8\x07\x00\x10\xB8\x07\x00\x15\xB8\x07\x00\x80\xB8\x07\x00\x85\xB8\x07\x00\x8C\xB8\x07\x00\x91\xB8\x07\x00\
\x94\xB8\x07\x00\x9D\xB8\x07\x00\xA0\xB8\x07\x00\xA5\xB8\x07\x00\xCC\xB8\x07\x00\xD1\xB8\x07\x00\xE0\xB8\x07\x00\xE5\xB8\x07\x00\
\xE8\xB8\x07\x00\xED\xB8\x07\x00\xF0\xB8\x07\x00\x09\xB9\x07\x00\x0C\xB9\x07\x00\x1D\xB9\x07\x00\x20\xB9\x07\x00\x25\xB9\x07\x00\
\x28\xB9\x07\x00\x2D\xB9\x07\x00\x30\xB9\x07\x00\x35\xB9\x07\x00\x40\xB9\x07\x00\x45\xB9\x07\x00\x4C\xB9\x07\x00\x51\xB9\x07\x00\
\x54\xB9\x07\x00\x5D\xB9\x07\x00\x60\xB9\x07\x00\x65\xB9\x07\x00\x68\xB9\x07\x00\x6D\xB9\x07\x00\x70\xB9\x07\x00\x75\xB9\x07\x00\
\x78\xB9\x07\x00\x7D\xB9\x07\x00\x80\xB9\x07\x00\x85\xB9\x07\x00\x8C\xB9\x07\x00\x91\xB9\x07\x00\x94\xB9\x07\x00\x9D\xB9\x07\x00\
\xAC\xB9\x07\x00\xB1\xB9\x07\x00\xCC\xB9\x07\x00\xD1\xB9\x07\x00\xE0\xB9\x07\x00\xE5\xB9\x07\x00\xF4\xB9\x07\x00\xF9\xB9\x07\x00\
\xFC\xB9\x07\x00\x01\xBA\x07\x00\x28\xBA\x07\x00\x2D\xBA\x07\x00\x70\xBA\x07\x00\x85\xBA\x07\x00\x90\xBA\x07\x00\x95\xBA\x07\x00\
\xA8\xBA\x07\x00\xAD\xBA\x07\x00\xF0\xBA\x07\x00\xC1\xC4\x07\x00\x28\xC5\x07\x00\x41\xC5\x07\x00\xA8\xC5\x07\x00\xC1\xC5\x07\x00\
\x28\xC6\x07\x00\xC2\xEF\x07\x00\xE8\xEF\x07\x00\x01\x00\x08\x00\x80\x9B\x0A\x00\x01\x9C\x0A\x00\x78\xE0\x0A\x00\x81\xE0\x0A\x00\
\xB8\x3A\x0B\x00\xC1\x3A\x0B\x00\x84\xAF\x0B\x00\xC1\xAF\x0B\x00\x78\xB9\x0B\x00\x01\xE0\x0B\x00\x78\xE8\x0B\x00\x01\x00\x0C\x00\
\x2C\x4D\x0C\x00\x41\x4D\x0C\x00\xE8\xD1\x0C\x00"
  end
end
