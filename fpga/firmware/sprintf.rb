# firmware: mruby-sprintf の C (mrbgems/mruby-sprintf/src/sprintf.c、Kernel#sprintf と format)。mrblib (String#%) はそのまま
# 像に入る。結果は C の sbuf と sprintf_grow の伸ばす buffer でなく、firmware の String に足していく (D162)
module Kernel
  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_f_sprintf
  def sprintf(*args)
    __fpga_f_sprintf(args)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_f_sprintf
  def self.sprintf(*args)
    __fpga_f_sprintf(args)
  end

  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_f_sprintf
  def format(*args)
    __fpga_f_sprintf(args)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_f_sprintf
  def self.format(*args)
    __fpga_f_sprintf(args)
  end
end

class Object
  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_f_sprintf
  def __fpga_f_sprintf(args)
    __fpga_raise(ArgumentError, "too few arguments") if __fpga_alen(args) <= 0
    __fpga_str_format(args)
  end

  # 符号付きの数の文字列 (負なら '-')。基数は 2〜36
  # C: src/numeric.c mrb_int_to_cstr
  def __fpga_int_to_cstr(x, base)
    return "0" if x == 0
    digits = "0123456789abcdefghijklmnopqrstuvwxyz" # mrb_digitmap
    dp = __fpga_ld32(__fpga_addr(digits) + 16) # L:S_PTR
    neg = x < 0
    buf = __fpga_temp_alloc(66) # char buf[MRB_INT_BIT+1] (D84)
    k = 66
    until x == 0
      d = __fpga_rem(x, base)
      x = (x - d) / base
      k -= 1
      __fpga_st8(buf + k, __fpga_ld8(dp + (neg ? 0 - d : d)))
    end
    if neg
      k -= 1
      __fpga_st8(buf + k, 45) # '-'
    end
    __fpga_str_new(buf + k, 66 - k)
  end

  # 2 の補数の bit をそのまま 16 / 8 / 2 進に。負の数は上の符号の桁 (f、7、1) を落とす
  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_uint_to_cstr
  def __fpga_uint_to_cstr(num, base)
    return "0" if num == 0
    shift = base == 16 ? 4 : (base == 8 ? 3 : 1)
    mask = base - 1
    digits = "0123456789abcdefghijklmnopqrstuvwxyz" # mrb_digitmap
    dp = __fpga_ld32(__fpga_addr(digits) + 16) # L:S_PTR
    buf = __fpga_temp_alloc(68) # nbuf (D84)
    k = 68
    val = num
    while true
      k -= 1
      __fpga_st8(buf + k, __fpga_ld8(dp + __fpga_and(val, mask)))
      val = __fpga_u64_shr(val, shift)
      break if val == 0
    end
    if num < 0 # remove_sign_bits
      if base == 16
        k += 1 while __fpga_ld8(buf + k) == 102 # 'f'
      elsif base == 8
        l = 68 - k
        ext = __fpga_and(__fpga_shr(__fpga_and(__fpga_shl(4294967295, 3), 4294967295), __fpga_rem(3 * l, 64)), 7) # EXTENDSIGN(3, strlen(t))
        __fpga_st8(buf + k, __fpga_or(__fpga_ld8(buf + k), ext))
        k += 1 while __fpga_ld8(buf + k) == 55 # '7'
      else
        k += 1 while __fpga_ld8(buf + k) == 49 # '1'
      end
    end
    __fpga_str_new(buf + k, 68 - k)
  end

  # FILL: c のバイトを l 個
  # C: mrbgems/mruby-sprintf/src/sprintf.c FILL
  def __fpga_sprintf_fill(result, c, l)
    b = __fpga_temp_alloc(1) # (D84)
    __fpga_st8(b, c)
    while l > 0
      __fpga_str_cat(result, b, 1)
      l -= 1
    end
  end

  # GETNTHARG: args (0 は書式) の nth
  # C: mrbgems/mruby-sprintf/src/sprintf.c GETNTHARG
  def __fpga_sprintf_nth(args, nth)
    __fpga_raise(ArgumentError, "too few arguments") if nth >= __fpga_alen(args)
    __fpga_aref(args, nth)
  end

  # GETNEXTARG。st は [posarg, nextarg]
  # C: mrbgems/mruby-sprintf/src/sprintf.c check_next_arg
  def __fpga_sprintf_next(args, st)
    posarg = __fpga_aref(st, 0)
    nextarg = __fpga_aref(st, 1)
    __fpga_raisef(ArgumentError, "unnumbered(%d) mixed with numbered", [nextarg]) if posarg == -1
    __fpga_raisef(ArgumentError, "unnumbered(%d) mixed with named", [nextarg]) if posarg == -2
    __fpga_ary_set(st, 0, nextarg)
    __fpga_ary_set(st, 1, nextarg + 1)
    __fpga_sprintf_nth(args, nextarg)
  end

  # GETPOSARG
  # C: mrbgems/mruby-sprintf/src/sprintf.c check_pos_arg
  def __fpga_sprintf_pos(args, st, n)
    posarg = __fpga_aref(st, 0)
    __fpga_raisef(ArgumentError, "numbered(%i) after unnumbered(%d)", [n, posarg]) if posarg > 0
    __fpga_raisef(ArgumentError, "numbered(%i) after named", [n]) if posarg == -2
    __fpga_raisef(ArgumentError, "invalid index - %i$", [n]) if n < 1
    __fpga_ary_set(st, 0, -1)
    __fpga_sprintf_nth(args, n)
  end

  # CHECKNAMEARG
  # C: mrbgems/mruby-sprintf/src/sprintf.c check_name_arg
  def __fpga_sprintf_name(st, name)
    posarg = __fpga_aref(st, 0)
    __fpga_raisef(ArgumentError, "named%v after unnumbered(%d)", [name, posarg]) if posarg > 0
    __fpga_raisef(ArgumentError, "named%v after numbered", [name]) if posarg == -1
    __fpga_ary_set(st, 0, -2)
  end

  # GETNUM: [次の位置, 数] か、INT_MAX を超えれば nil
  # C: mrbgems/mruby-sprintf/src/sprintf.c get_num
  def __fpga_sprintf_get_num(p, e)
    r = __fpga_read_int(p, e)
    return nil if __fpga_aref(r, 0) == false || 2147483647 < __fpga_aref(r, 2)
    [__fpga_aref(r, 1), __fpga_aref(r, 2)]
  end

  # GETASTER: [次の位置 (* の位置か $ の位置), 数]
  # C: mrbgems/mruby-sprintf/src/sprintf.c GETASTER
  def __fpga_sprintf_aster(args, st, p, e, what)
    t = p
    p += 1
    g = __fpga_sprintf_get_num(p, e)
    __fpga_raise(ArgumentError, "val too big") if __fpga_tag(g) == 0 # L:TAG_NIL GETNUM(n, val)
    p = __fpga_aref(g, 0)
    n = __fpga_aref(g, 1)
    if p < e && __fpga_ld8(p) == 36 # '$'
      v = __fpga_sprintf_pos(args, st, n)
    else
      v = __fpga_sprintf_next(args, st)
      p = t
    end
    tmp_n = __fpga_as_int(v)
    __fpga_raisef(ArgumentError, "%s too big", [what]) if tmp_n < -2147483648 || 2147483647 < tmp_n
    [p, tmp_n]
  end

  # get_hash: 引数が書式と Hash 1 つ
  # C: mrbgems/mruby-sprintf/src/sprintf.c get_hash
  def __fpga_sprintf_get_hash(args)
    __fpga_raise(ArgumentError, "one hash required") unless __fpga_alen(args) == 2
    tmp = __fpga_aref(args, 1)
    unless __fpga_hash_p(tmp) # mrb_check_hash_type
      tmp = nil
      tmp = __fpga_sendv(__fpga_aref(args, 1), :to_hash, [], nil, true) if __fpga_search(__fpga_addr(__fpga_class_of(__fpga_aref(args, 1))), __fpga_addr(:to_hash)) > 0
      __fpga_raise(ArgumentError, "one hash required") unless __fpga_hash_p(tmp)
    end
    tmp
  end

  # name は括弧つきの名前、id はその中のシンボル
  # C: mrbgems/mruby-sprintf/src/sprintf.c raise_key_error
  def __fpga_sprintf_raise_key_error(hash, name, id)
    exc = __fpga_exc_new_str(KeyError, __fpga_format("key%v not found", [name]))
    __fpga_iv_set(exc, __fpga_addr(:@receiver), hash)
    __fpga_iv_set(exc, __fpga_addr(:@key), __fpga_mkval(4, id)) # L:TAG_SYM
    __fpga_exc_raise(exc)
  end

  # ASCII でないバイトを持つ BINARY の文字列を書けば、結果も BINARY
  # C: mrbgems/mruby-sprintf/src/sprintf.c mark_written_bytes
  def __fpga_sprintf_mark(enc, src)
    return enc if enc || __fpga_str_binary_p(src) == false
    p = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    e = p + __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    p += 1 while p < e && __fpga_and(__fpga_ld8(p), 128) == 0
    p < e
  end

  # buf に width まで詰めた浮動小数点の文字列 (mrb_format_float の後、左寄せと 0 埋め)。書いた長さを返す
  # C: mrbgems/mruby-sprintf/src/sprintf.c fmt_float
  def __fpga_fmt_float(buf, buf_size, fmt, flags, width, prec, f)
    sign = 0
    fmt = __fpga_or(fmt, 128) if __fpga_and(flags, 1) > 0 # FSHARP
    sign = 32 if __fpga_and(flags, 16) > 0 # FSPACE ' '
    sign = 43 if __fpga_and(flags, 4) > 0 # FPLUS '+' (両方あれば +)
    left_align = __fpga_and(flags, 2) > 0 # FMINUS
    zero_pad = __fpga_and(flags, 8) > 0 # FZERO
    len = __fpga_format_float(f, buf, buf_size, fmt, prec, sign)
    sign_len = 0
    if __fpga_ld8(buf) < 48 && zero_pad # the sign stays in front, and the zeros go after it
      buf += 1
      width -= 1
      len -= 1
      sign_len = 1
    end
    return sign_len + len if len >= width
    __fpga_st8(buf + width, 0)
    if left_align
      k = len
      while k < width # memset(&buf[len], ' ', width - len)
        __fpga_st8(buf + k, 32)
        k += 1
      end
      return sign_len + width
    end
    __fpga_move(buf + width - len, buf, len)
    k = 0
    while k < width - len # memset(buf, zero_pad ? '0' : ' ', width - len)
      __fpga_st8(buf + k, zero_pad ? 48 : 32)
      k += 1
    end
    sign_len + width
  end

  # 書式の本体。args の 0 は書式、1 から引数 (C の argc++、argv--)
  # C: mrbgems/mruby-sprintf/src/sprintf.c mrb_str_format
  def __fpga_str_format(args)
    fmt = __fpga_ensure_string_type(__fpga_aref(args, 0))
    fmt = __fpga_obj_freeze(__fpga_str_dup(fmt)) unless __fpga_frozen_p(__fpga_addr(fmt)) # mrb_str_dup_frozen
    p = __fpga_ld32(__fpga_addr(fmt) + 16) # L:S_PTR
    e = p + __fpga_ld32(__fpga_addr(fmt) + 8) # L:S_LEN
    result = __fpga_str_new(0, 0)
    __fpga_st32(__fpga_addr(result) + 0, 0) # L:H_CLASS sprintf_grow: hide from ObjectSpace.each_object (to_s / inspect の callback が result に届かない)
    st = [0, 1] # posarg, nextarg
    hash = __fpga_undef
    enc = __fpga_str_binary_p(fmt) # RSTR_ENCODING(fmt) (真は BINARY)
    ai = __fpga_gc_arena_save
    while p < e
      id = 0
      flags = 0 # FNONE
      t = p
      t += 1 while t < e && (__fpga_ld8(t) == 37) == false # '%'
      __fpga_raise(ArgumentError, "incomplete format specifier; use %% (double %) instead") if t + 1 == e
      __fpga_str_cat(result, p, t - p) # PUSH
      break if t >= e # sprint_exit
      p = t + 1 # skip '%'
      width = -1
      prec = -1
      nextvalue = __fpga_undef
      while true # retry
        __fpga_raise(ArgumentError, "malformed format string - unexpected end") if p >= e
        c = __fpga_ld8(p)
        f = __fpga_sprintf_flag_bit(c)
        if f > 0 # FMT_FLAG
          __fpga_raise(ArgumentError, "flag after width") if __fpga_and(flags, 32) > 0 # FWIDTH
          __fpga_raise(ArgumentError, "flag after precision") if __fpga_and(flags, 128) > 0 # FPREC0
          flags = __fpga_or(flags, f)
          p += 1
          next
        end
        if 49 <= c && c <= 57 # FMT_DIGIT '1'..'9'
          g = __fpga_sprintf_get_num(p, e)
          __fpga_raise(ArgumentError, "width too big") if __fpga_tag(g) == 0 # L:TAG_NIL GETNUM(n, width)
          p = __fpga_aref(g, 0)
          n = __fpga_aref(g, 1)
          if p < e && __fpga_ld8(p) == 36 # '$'
            __fpga_raisef(ArgumentError, "value given twice - %i$", [n]) unless __fpga_tag(nextvalue) == 6 # L:TAG_UNDEF
            nextvalue = __fpga_sprintf_pos(args, st, n)
            p += 1
            next
          end
          __fpga_raise(ArgumentError, "width given twice") if __fpga_and(flags, 32) > 0 # CHECK_FOR_WIDTH FWIDTH
          __fpga_raise(ArgumentError, "width after precision") if __fpga_and(flags, 128) > 0 # FPREC0
          width = n
          flags = __fpga_or(flags, 32) # FWIDTH
          next
        end
        if c == 60 || c == 123 # FMT_NAMED '<' '{'
          start = p
          term = c == 60 ? 62 : 125 # '>' '}'
          p += 1 while p < e && (__fpga_ld8(p) == term) == false
          name = __fpga_str_new(start, p - start + 1)
          __fpga_raisef(ArgumentError, "name%v after <%n>", [name, __fpga_mkval(4, id)]) if id > 0 # L:TAG_SYM
          __fpga_sprintf_name(st, name)
          hash = __fpga_sprintf_get_hash(args) if __fpga_tag(hash) == 6 # L:TAG_UNDEF
          id = __fpga_intern_copy(start + 1, p - start - 1) # mrb_intern_check (無い名前は Hash に無い、D162)。fmt は heap の String なので写す
          nextvalue = __fpga_hash_fetch(hash, __fpga_mkval(4, id), __fpga_undef) # L:TAG_SYM
          __fpga_sprintf_raise_key_error(hash, name, id) if __fpga_tag(nextvalue) == 6 # L:TAG_UNDEF
          if term == 125 # '}'
            c = 115 # goto format_s ('s')
            break
          end
          p += 1
          next
        end
        if c == 42 # FMT_WIDTH '*'
          __fpga_raise(ArgumentError, "width given twice") if __fpga_and(flags, 32) > 0 # CHECK_FOR_WIDTH FWIDTH
          __fpga_raise(ArgumentError, "width after precision") if __fpga_and(flags, 128) > 0 # FPREC0
          flags = __fpga_or(flags, 32) # FWIDTH
          g = __fpga_sprintf_aster(args, st, p, e, "width")
          p = __fpga_aref(g, 0)
          width = __fpga_aref(g, 1)
          __fpga_raise(ArgumentError, "width too big") if width > 32767 || -32768 > width
          if width < 0
            flags = __fpga_or(flags, 2) # FMINUS
            width = 0 - width
          end
          p += 1
          next
        end
        if c == 46 # FMT_PREC '.'
          __fpga_raise(ArgumentError, "precision given twice") if __fpga_and(flags, 128) > 0 # FPREC0
          flags = __fpga_or(flags, 192) # FPREC|FPREC0
          p += 1
          if p < e && __fpga_ld8(p) == 42 # '*'
            g = __fpga_sprintf_aster(args, st, p, e, "prec")
            p = __fpga_aref(g, 0)
            prec = __fpga_aref(g, 1)
            if prec < 0 # ignore negative precision
              flags = __fpga_and(flags, -65) # ~FPREC
              prec = -1
            end
            p += 1
            next
          end
          g = __fpga_sprintf_get_num(p, e)
          __fpga_raise(ArgumentError, "precision too big") if __fpga_tag(g) == 0 # L:TAG_NIL GETNUM(prec, precision)
          p = __fpga_aref(g, 0)
          prec = __fpga_aref(g, 1)
          next
        end
        break
      end
      if c == 37 || c == 10 || c == 0 # FMT_LITERAL '%' '\n' '\0'
        p -= 1 unless c == 37 # \n or \0
        __fpga_raise(ArgumentError, "invalid format character - %") unless flags == 0 # FNONE
        __fpga_str_cat_str(result, "%")
      elsif c == 99 # FMT_CHAR 'c'
        val = __fpga_tag(nextvalue) == 6 ? __fpga_sprintf_next(args, st) : nextvalue # L:TAG_UNDEF GETARG
        cbuf = __fpga_temp_alloc(4) # (D84)
        if __fpga_tag(val) == 3 # L:TAG_INT mrb_integer_p
          clen = __fpga_utf8_to_buf(cbuf, val)
          __fpga_raise(ArgumentError, "invalid character") if clen == 0
          cp = cbuf
        else
          tmp = val
          __fpga_raise(ArgumentError, "invalid character") unless __fpga_tag(tmp) == 7 && __fpga_tt(__fpga_addr(tmp)) == 18 # L:TAG_OBJ L:TT_STRING mrb_check_string_type
          enc = __fpga_sprintf_mark(enc, tmp)
          cp = __fpga_ld32(__fpga_addr(tmp) + 16) # L:S_PTR
          clen = __fpga_ld32(__fpga_addr(tmp) + 8) > 0 ? __fpga_str_char_to_byte(tmp, 0, 1) : 0 # L:S_LEN
        end
        width -= 1 if clen > 0
        if __fpga_and(flags, 32) == 0 # FWIDTH
          __fpga_str_cat(result, cp, clen)
        elsif __fpga_and(flags, 2) > 0 # FMINUS
          __fpga_str_cat(result, cp, clen)
          __fpga_sprintf_fill(result, 32, width) if width > 0
        else
          __fpga_sprintf_fill(result, 32, width) if width > 0
          __fpga_str_cat(result, cp, clen)
        end
      elsif c == 115 || c == 112 # FMT_STRING 's' 'p'
        arg = __fpga_tag(nextvalue) == 6 ? __fpga_sprintf_next(args, st) : nextvalue # L:TAG_UNDEF GETARG
        arg = __fpga_inspect(arg) if c == 112 # 'p' format
        str = __fpga_obj_as_string(arg)
        enc = __fpga_sprintf_mark(enc, str)
        len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
        padded = false
        if __fpga_and(flags, 96) > 0 # FPREC|FWIDTH
          slen = __fpga_str_char_len(str)
          __fpga_raise(ArgumentError, "invalid mbstring sequence") if slen < 0
          if __fpga_and(flags, 64) > 0 && prec < slen # FPREC
            slen = prec
            len = __fpga_str_char_to_byte(str, 0, prec)
          end
          if __fpga_and(flags, 32) > 0 && width > slen # FWIDTH
            width -= slen
            __fpga_sprintf_fill(result, 32, width) if __fpga_and(flags, 2) == 0 # FMINUS
            __fpga_str_cat(result, __fpga_ld32(__fpga_addr(str) + 16), len) # L:S_PTR
            __fpga_sprintf_fill(result, 32, width) if __fpga_and(flags, 2) > 0 # FMINUS
            padded = true
          end
        end
        __fpga_str_cat(result, __fpga_ld32(__fpga_addr(str) + 16), len) unless padded # L:S_PTR
        __fpga_gc_arena_restore(ai)
        __fpga_gc_protect_value(result)
      elsif c == 100 || c == 105 || c == 117 || c == 111 || c == 120 || c == 88 || c == 98 || c == 66 # FMT_INTEGER d i u o x X b B
        val = __fpga_tag(nextvalue) == 6 ? __fpga_sprintf_next(args, st) : nextvalue # L:TAG_UNDEF GETARG
        base = (c == 111 ? 8 : (c == 120 || c == 88 ? 16 : (c == 98 || c == 66 ? 2 : 10)))
        upper = c == 88 || c == 66 || c == 100 || c == 105 || c == 117 # spec.subtype == 1
        prefix = nil
        dots = false
        sc = 0
        sign = base == 10 || __fpga_and(flags, 20) > 0 # FPLUS|FSPACE
        if __fpga_and(flags, 1) > 0 # FSHARP
          prefix = "0" if base == 8
          prefix = upper ? "0X" : "0x" if base == 16
          prefix = upper ? "0B" : "0b" if base == 2
        end
        while true # bin_retry
          if __fpga_tag(val) == 5 # L:TAG_FLOAT
            val = __fpga_float_to_integer(val)
            next
          end
          if __fpga_tag(val) == 7 && __fpga_tt(__fpga_addr(val)) == 18 # L:TAG_OBJ L:TT_STRING
            val = __fpga_str_len_to_integer(__fpga_ld32(__fpga_addr(val) + 16), __fpga_ld32(__fpga_addr(val) + 8), 0, true) # L:S_PTR L:S_LEN mrb_str_to_integer
            next
          end
          break
        end
        v = __fpga_tag(val) == 3 ? val : __fpga_as_int(val) # L:TAG_INT
        if sign
          if v >= 0
            if __fpga_and(flags, 4) > 0 # FPLUS
              sc = 43 # '+'
              width -= 1
            elsif __fpga_and(flags, 16) > 0 # FSPACE
              sc = 32 # ' '
              width -= 1
            end
          else
            sc = 45 # '-'
            width -= 1
          end
          s = __fpga_int_to_cstr(v, base)
          s = __fpga_str_substr(s, 1, __fpga_ld32(__fpga_addr(s) + 8) - 1) if v < 0 # L:S_LEN skip minus sign
        else
          s = __fpga_uint_to_cstr(v, base) # print as unsigned
          dots = true if v < 0
        end
        fc = base == 16 ? 102 : (base == 8 ? 55 : (base == 2 ? 49 : 0)) # 'f' '7' '1'
        if dots
          s = __fpga_str_substr(s, 1, __fpga_ld32(__fpga_addr(s) + 8) - 1) while __fpga_ld32(__fpga_addr(s) + 8) > 0 && __fpga_ld8(__fpga_ld32(__fpga_addr(s) + 16)) == fc # L:S_LEN L:S_PTR
          prec -= 3 # the ".." and the leading fc count toward width and precision
          width -= 3
        end
        if c == 88 || c == 66 # uppercase formats: X, B
          s = __fpga_str_dup(s)
          __fpga_str_upcase_bang(s)
          fc = 70 if base == 16 # 'F'
        end
        len = __fpga_ld32(__fpga_addr(s) + 8) # L:S_LEN
        s0 = len > 0 ? __fpga_ld8(__fpga_ld32(__fpga_addr(s) + 16)) : 0 # L:S_PTR *s
        if (__fpga_tag(prefix) == 0) == false && __fpga_ld32(__fpga_addr(prefix) + 8) == 1 # L:TAG_NIL L:S_LEN octal (!prefix[1])
          if dots
            prefix = nil
          elsif len == 1 && s0 == 48 # '0'
            len = 0
            prec -= 1 if __fpga_and(flags, 64) > 0 # FPREC
          elsif __fpga_and(flags, 64) > 0 && prec > len # FPREC
            prefix = nil
          end
        elsif dots == false && len == 1 && s0 == 48 # '0'
          prefix = nil
        end
        width -= __fpga_ld32(__fpga_addr(prefix) + 8) unless __fpga_tag(prefix) == 0 # L:S_LEN L:TAG_NIL
        if __fpga_and(flags, 74) == 8 # (FZERO|FMINUS|FPREC) == FZERO
          prec = width
          width = 0
        else
          if prec < len
            len = 0 if dots == false && __fpga_tag(prefix) == 0 && prec == 0 && len == 1 && s0 == 48 # L:TAG_NIL '0'
            prec = len
          end
          width = width > prec ? width - prec : 0
        end
        if __fpga_and(flags, 2) == 0 && width > 0 # FMINUS
          __fpga_sprintf_fill(result, 32, width)
          width = 0
        end
        __fpga_sprintf_fill(result, sc, 1) if sc > 0
        __fpga_str_cat_str(result, prefix) unless __fpga_tag(prefix) == 0 # L:TAG_NIL
        if dots
          __fpga_str_cat_str(result, "..")
          __fpga_sprintf_fill(result, fc, 1)
        end
        if prec > len
          if dots
            __fpga_sprintf_fill(result, fc, prec - len)
          elsif (__fpga_and(flags, 66) == 2) == false # (FMINUS|FPREC) != FMINUS
            __fpga_sprintf_fill(result, 48, prec - len) # '0'
          end
        end
        __fpga_str_cat(result, __fpga_ld32(__fpga_addr(s) + 16), len) # L:S_PTR
        __fpga_sprintf_fill(result, 32, width) if width > 0
      elsif c == 102 || c == 101 || c == 69 || c == 103 || c == 71 # FMT_FLOAT f e E g G
        val = __fpga_tag(nextvalue) == 6 ? __fpga_sprintf_next(args, st) : nextvalue # L:TAG_UNDEF GETARG
        fval = __fpga_as_float(val)
        if __fpga_f64_nan_p(fval) || __fpga_f64_inf_p(fval) # !isfinite
          expr = __fpga_f64_nan_p(fval) ? "NaN" : "Inf"
          need = 3
          sign = 0
          if __fpga_f64_nan_p(fval) == false && __fpga_f64_cmp(fval, 0) < 0
            sign = 45 # '-'
          elsif __fpga_and(flags, 20) > 0 # FPLUS|FSPACE
            sign = __fpga_and(flags, 4) > 0 ? 43 : 32 # '+' ' '
          end
          need += 1 if sign > 0
          need = width if __fpga_and(flags, 32) > 0 && need < width # FWIDTH
          __fpga_raise(ArgumentError, "width too big") if need < 0
          if __fpga_and(flags, 2) > 0 # FMINUS
            __fpga_sprintf_fill(result, sign, 1) if sign > 0
            __fpga_str_cat_str(result, expr)
            __fpga_sprintf_fill(result, 32, need - 3 - (sign > 0 ? 1 : 0))
          else
            __fpga_sprintf_fill(result, 32, need - 3 - (sign > 0 ? 1 : 0))
            __fpga_sprintf_fill(result, sign, 1) if sign > 0
            __fpga_str_cat_str(result, expr)
          end
        else
          need = 0
          if c == 102 # 'f'
            i = __fpga_and(__fpga_shr(fval, 52), 2047) - 1022 # (uf.u >> 52) & 0x7FF
            need = (i * 146) / 485 + 1 if i > 0 # BIT_DIGITS(i)
          end
          fp = __fpga_and(flags, 64) > 0 ? prec : 6 # FPREC
          __fpga_raise(ArgumentError, width > prec ? "width too big" : "prec too big") if need > 2147483647 - fp # INT_MAX (too_big_width_prec)
          need += fp
          need = width if __fpga_and(flags, 32) > 0 && need < width # FWIDTH
          __fpga_raise(ArgumentError, width > prec ? "width too big" : "prec too big") if need > 2147483647 - 20
          need += 20
          fbuf = __fpga_temp_alloc(need) # CHECK(need) の buf[blen] (D162 の firmware の String に後で足す)
          n = __fpga_fmt_float(fbuf, need, c, flags, width, prec, fval)
          __fpga_raise(RuntimeError, "formatting error") if n < 0 || n >= need
          __fpga_str_cat(result, fbuf, n)
        end
      else # FMT_INVALID
        __fpga_raisef(ArgumentError, "malformed format string - %%%c", [__fpga_str_new(p, 1)])
      end
      p += 1
    end
    __fpga_st32(__fpga_addr(result) + 0, __fpga_image(9)) # L:H_CLASS L:IMG_string_class sprint_exit
    __fpga_str_encoding_set(result, enc) # RSTR_ENCODING_SET(mrb_str_ptr(result), enc)
    result
  end

  # FMT_FLAG の bit (space # + - 0)、ほかは 0
  # C: mrbgems/mruby-sprintf/src/sprintf.c get_fmt_spec
  def __fpga_sprintf_flag_bit(c)
    return 16 if c == 32 # ' ' FSPACE
    return 1 if c == 35 # '#' FSHARP
    return 4 if c == 43 # '+' FPLUS
    return 2 if c == 45 # '-' FMINUS
    return 8 if c == 48 # '0' FZERO
    0
  end
end
