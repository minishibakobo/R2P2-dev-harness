# firmware: picoruby-regexp の engine (lib/regex_engine.c) と、VM の両方の binding が共有する所 (src/regexp.c)。
# Regexp と MatchData のメソッド (src/mruby/regexp.c) もここに。String と Symbol のメソッドは string_regexp.rb
# (core の String#index ほかの後に定義し、元の版を別の名前に残すため、string.rb の後の file に置く)。
#
# C の構造体は記憶の上の語の並び (D84 の temp_alloc か regex_malloc の領域)。欄の位置は下の表 (バイト):
#   rx_parser (108): src 0 len 4 pos 8 nodes 12 nnodes 16 cap_nodes 20 cls 24 ncls 28 cap_cls 32 names 36 nnames 40
#                    cap_names 44 nnamed 48 ngroups 52 ncalls 56 over_at 60 named_over_at 64 nlook 68 ncall_numbered 72
#                    nbrefs 76 look_depth 80 look_depth_max 84 flags 88 bytes 92 has_high 96 err 100 err_at 104
#   rx_node (20):    t 0 a 4 b 8 x 12 y 16 (符号付き)
#   rx_gen (48):     code 0 ninst 4 cap 8 err 12 depth 16 call_depth 20 call_max 24 open 28 nlook 32 look_depth 36
#                    look_depth_max 40
#   rx_shared (48):  code 0 cls 4 ninst 8 nsave 12 nlook 16 err 20 s 24 len 28 start 32 scratch 36 level_words 40 bytes 44
#   rx_vm (68):      sh 0 depth 4 a (rx_list) 8 b (rx_list) 28 work 48 lout 52 stack 56 gen 60 end_at 64
#   rx_list (20):    n 0 pc 4 caps 8 mark 12 gen 16
#   rx_bt (40):      sh 0 work 4 visit 8 lout 12 stk 16 sp 20 cap 24 steps 28 err 32
# C の const char * の誤りの文言は番号で持つ (__fpga_rx_err_msg、D170)。RX_ANY_END ((size_t)-1) は 4294967295
class Object
  # ================================================================ 記憶 (src/mruby/regexp.c の regex_malloc ほか)

  # C: picoruby-regexp/src/mruby/regexp.c regex_malloc
  def __fpga_regex_malloc(n)
    __fpga_malloc_simple(n)
  end

  # C: picoruby-regexp/src/mruby/regexp.c regex_realloc
  def __fpga_regex_realloc(p, n)
    __fpga_realloc_simple(p, n)
  end

  # C: picoruby-regexp/src/mruby/regexp.c regex_free
  def __fpga_regex_free(p)
    __fpga_free(p)
  end

  # 誤りの番号の文言 (C は文字列の literal の番地を持つ。firmware は番号、D170)
  # C: none (D170)
  def __fpga_rx_err_msg(e)
    return "out of memory" if e == 1
    return "pattern too large" if e == 2
    return "program too large" if e == 3
    return "end pattern in group" if e == 4
    return "invalid hex escape" if e == 5
    return "invalid multibyte escape" if e == 6
    return "invalid Unicode escape" if e == 7
    return "invalid Unicode range" if e == 8
    return "UTF-8 character in binary regexp" if e == 9
    return "class nested too deep" if e == 10
    return "invalid POSIX bracket type" if e == 11
    return "invalid character property name {}" if e == 12
    return "invalid character property name" if e == 13
    return "trailing backslash" if e == 14
    return "unsupported escape in class" if e == 15
    return "premature end of char-class" if e == 16
    return "bad range in class" if e == 17
    return "reversed range in class" if e == 18
    return "missing )" if e == 19
    return "unsupported group syntax" if e == 20
    return "lookaround nested too deep" if e == 21
    return "lookbehind must have a bounded length" if e == 22
    return "invalid group name" if e == 23
    return "group name too long" if e == 24
    return "unterminated group name" if e == 25
    return "undefined group" if e == 26
    return "undefined name reference" if e == 27
    return "numbered backref/call is not allowed (use name)" if e == 28
    return "invalid backref number/name" if e == 29
    return "too many groups" if e == 30
    return "unmatched )" if e == 31
    return "nothing to repeat" if e == 32
    return "unsupported escape" if e == 33
    return "repeat count too large" if e == 34
    return "reversed repeat count" if e == 35
    return "groups nested too deep" if e == 36
    return "pattern nested too deep" if e == 37
    return "subexpression call nested too deep" if e == 38
    return "backtracking limit exceeded" if e == 39
    ""
  end

  # ================================================================ UTF-8 (regex_engine.c)

  # 文字の値 (幅は __fpga_rx_utf8_width)
  # C: picoruby-regexp/lib/regex_engine.c utf8_decode
  def __fpga_rx_utf8_decode(p, len)
    b = __fpga_ld8(p)
    return b if b < 128 || len < 2
    return __fpga_or(__fpga_shl(__fpga_and(b, 31), 6), __fpga_and(__fpga_ld8(p + 1), 63)) if b < 224 || len < 3
    if b < 240 || len < 4
      return __fpga_or(__fpga_or(__fpga_shl(__fpga_and(b, 15), 12), __fpga_shl(__fpga_and(__fpga_ld8(p + 1), 63), 6)),
                       __fpga_and(__fpga_ld8(p + 2), 63))
    end
    __fpga_or(__fpga_or(__fpga_shl(__fpga_and(b, 7), 18), __fpga_shl(__fpga_and(__fpga_ld8(p + 1), 63), 12)),
              __fpga_or(__fpga_shl(__fpga_and(__fpga_ld8(p + 2), 63), 6), __fpga_and(__fpga_ld8(p + 3), 63)))
  end

  # utf8_decode の *width
  # C: picoruby-regexp/lib/regex_engine.c utf8_decode
  def __fpga_rx_utf8_width(p, len)
    b = __fpga_ld8(p)
    return 1 if b < 128 || len < 2
    return 2 if b < 224 || len < 3
    return 3 if b < 240 || len < 4
    4
  end

  # C: picoruby-regexp/lib/regex_engine.c fold
  def __fpga_rx_fold(c)
    c >= 65 && c <= 90 ? c + 32 : c
  end

  # C: picoruby-regexp/lib/regex_engine.c unfold
  def __fpga_rx_unfold(c)
    c >= 97 && c <= 122 ? c - 32 : c
  end

  # ================================================================ 構文木 (Parser)

  # *buf を need 個 (1 つ elem バイト) 以上に。buf と cap と err は欄の番地。cap は今の個数
  # C: picoruby-regexp/lib/regex_engine.c rx_grow
  def __fpga_rx_grow(buf, cap, need, elem, max, err, too_large)
    c = __fpga_ld32(cap)
    return true if need <= c
    if need > max
      __fpga_st32(err, too_large) if __fpga_ld32(err) == 0
      return false
    end
    ncap = c < 32 ? 32 : c # RX_INIT
    ncap *= 2 while ncap < need
    ncap = max if ncap > max
    nb = __fpga_regex_realloc(__fpga_ld32(buf), elem * ncap)
    if nb == 0
      __fpga_st32(err, 1) if __fpga_ld32(err) == 0 # "out of memory"
      return false
    end
    __fpga_st32(buf, nb)
    __fpga_st32(cap, ncap)
    true
  end

  # C: picoruby-regexp/lib/regex_engine.c perr
  def __fpga_rx_perr(p, msg)
    return unless __fpga_ld32(p + 100) == 0 # err
    __fpga_st32(p + 100, msg)
    __fpga_st32(p + 104, __fpga_ld32(p + 8)) # err_at = pos
  end

  # C: picoruby-regexp/lib/regex_engine.c nodes_room
  def __fpga_rx_nodes_room(p, n)
    e = __fpga_temp_alloc(4)
    __fpga_st32(e, 0)
    return true if __fpga_rx_grow(p + 12, p + 20, __fpga_ld32(p + 16) + n, 20, 4096, e, 2) # RX_MAX_NODES "pattern too large"
    __fpga_rx_perr(p, __fpga_ld32(e))
    false
  end

  # C: picoruby-regexp/lib/regex_engine.c cls_room
  def __fpga_rx_cls_room(p, n)
    e = __fpga_temp_alloc(4)
    __fpga_st32(e, 0)
    return true if __fpga_rx_grow(p + 24, p + 32, __fpga_ld32(p + 28) + n, 4, 65536, e, 2) # RX_MAX_CLASS
    __fpga_rx_perr(p, __fpga_ld32(e))
    false
  end

  # C: picoruby-regexp/lib/regex_engine.c names_room
  def __fpga_rx_names_room(p, n)
    e = __fpga_temp_alloc(4)
    __fpga_st32(e, 0)
    return true if __fpga_rx_grow(p + 36, p + 44, __fpga_ld32(p + 40) + n, 1, 512, e, 2) # RX_MAX_NAMES
    __fpga_rx_perr(p, __fpga_ld32(e))
    false
  end

  # 節の番地 (節の並びは広がると動くので、毎回 nodes から)
  # C: picoruby-regexp/lib/regex_engine.c rx_node
  def __fpga_rx_nd(p, n)
    __fpga_ld32(p + 12) + n * 20
  end

  # C: picoruby-regexp/lib/regex_engine.c node_new
  def __fpga_rx_node_new(p, t, a, b, x, y)
    return 0 if __fpga_ld32(p + 100) > 0
    return 0 unless __fpga_rx_nodes_room(p, 1)
    k = __fpga_ld32(p + 16)
    nd = __fpga_rx_nd(p, k)
    __fpga_st32(nd, t)
    __fpga_st32(nd + 4, a)
    __fpga_st32(nd + 8, b)
    __fpga_st32(nd + 12, x)
    __fpga_st32(nd + 16, y)
    __fpga_st32(p + 16, k + 1)
    k
  end

  # C: picoruby-regexp/lib/regex_engine.c at_end
  def __fpga_rx_at_end(p)
    __fpga_ld32(p + 8) >= __fpga_ld32(p + 4)
  end

  # 今の位置のバイト
  # C: picoruby-regexp/lib/regex_engine.c rx_parser
  def __fpga_rx_src_at(p, i)
    __fpga_ld8(__fpga_ld32(p) + i)
  end

  # C: picoruby-regexp/lib/regex_engine.c skip_extended
  def __fpga_rx_skip_extended(p)
    x = __fpga_and(__fpga_ld32(p + 88), 4) > 0 # RX_EXTENDED
    len = __fpga_ld32(p + 4)
    while __fpga_ld32(p + 8) < len
      pos = __fpga_ld32(p + 8)
      c = __fpga_rx_src_at(p, pos)
      if c == 40 && pos + 2 < len && __fpga_rx_src_at(p, pos + 1) == 63 && __fpga_rx_src_at(p, pos + 2) == 35 # ( ? #
        pos += 3
        while pos < len && (__fpga_rx_src_at(p, pos) == 41) == false # )
          pos += 1 if __fpga_rx_src_at(p, pos) == 92 # \
          pos += 1
        end
        __fpga_st32(p + 8, pos)
        if pos >= len
          __fpga_rx_perr(p, 4) # "end pattern in group"
          return
        end
        __fpga_st32(p + 8, pos + 1)
      elsif x == false
        break
      elsif c == 32 || c == 9 || c == 10 || c == 13 || c == 12 || c == 11
        __fpga_st32(p + 8, pos + 1)
      elsif c == 35 # #
        pos += 1 while pos < len && (__fpga_rx_src_at(p, pos) == 10) == false
        __fpga_st32(p + 8, pos)
      else
        break
      end
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c peek
  def __fpga_rx_peek(p)
    pos = __fpga_ld32(p + 8)
    return __fpga_rx_src_at(p, pos) if __fpga_ld32(p + 92) > 0 # bytes
    __fpga_rx_utf8_decode(__fpga_ld32(p) + pos, __fpga_ld32(p + 4) - pos)
  end

  # C: picoruby-regexp/lib/regex_engine.c next
  def __fpga_rx_next(p)
    pos = __fpga_ld32(p + 8)
    if __fpga_ld32(p + 92) > 0 # bytes
      c = __fpga_rx_src_at(p, pos)
      w = 1
    else
      c = __fpga_rx_utf8_decode(__fpga_ld32(p) + pos, __fpga_ld32(p + 4) - pos)
      w = __fpga_rx_utf8_width(__fpga_ld32(p) + pos, __fpga_ld32(p + 4) - pos)
    end
    __fpga_st32(p + 8, pos + w)
    __fpga_st32(p + 96, 1) if c >= 128 # has_high
    c
  end

  # ---- classes

  # C: picoruby-regexp/lib/regex_engine.c class_begin
  def __fpga_rx_class_begin(p, negated)
    return 0 if __fpga_ld32(p + 100) > 0
    return 0 unless __fpga_rx_cls_room(p, 2)
    off = __fpga_ld32(p + 28)
    cls = __fpga_ld32(p + 24)
    __fpga_st32(cls + off * 4, negated ? 1 : 0)
    __fpga_st32(cls + off * 4 + 4, 0)
    __fpga_st32(p + 28, off + 2)
    off
  end

  # C: picoruby-regexp/lib/regex_engine.c class_add
  def __fpga_rx_class_add(p, off, lo, hi)
    return if __fpga_ld32(p + 100) > 0
    return unless __fpga_rx_cls_room(p, 2)
    n = __fpga_ld32(p + 28)
    cls = __fpga_ld32(p + 24)
    __fpga_st32(cls + n * 4, lo)
    __fpga_st32(cls + n * 4 + 4, hi)
    __fpga_st32(p + 28, n + 2)
    __fpga_st32(cls + off * 4 + 4, __fpga_ld32(cls + off * 4 + 4) + 1)
  end

  # C: picoruby-regexp/lib/regex_engine.c class_add_escape
  def __fpga_rx_class_add_escape(p, off, e)
    if e == 100 # d
      __fpga_rx_class_add(p, off, 48, 57)
    elsif e == 119 # w
      __fpga_rx_class_add(p, off, 97, 122)
      __fpga_rx_class_add(p, off, 65, 90)
      __fpga_rx_class_add(p, off, 48, 57)
      __fpga_rx_class_add(p, off, 95, 95)
    elsif e == 115 # s
      __fpga_rx_class_add(p, off, 32, 32)
      __fpga_rx_class_add(p, off, 9, 13)
    elsif e == 104 # h
      __fpga_rx_class_add(p, off, 48, 57)
      __fpga_rx_class_add(p, off, 97, 102)
      __fpga_rx_class_add(p, off, 65, 70)
    else
      return false
    end
    true
  end

  # C: picoruby-regexp/lib/regex_engine.c negated_escape_class
  def __fpga_rx_negated_escape_class(p, e)
    off = __fpga_rx_class_begin(p, true)
    __fpga_rx_class_add_escape(p, off, e)
    off
  end

  # 1 つの文字の escape の値。無ければ -1 (C は bool と *out)
  # C: picoruby-regexp/lib/regex_engine.c literal_escape
  def __fpga_rx_literal_escape(e)
    return 10 if e == 110 # n
    return 9 if e == 116 # t
    return 13 if e == 114 # r
    return 12 if e == 102 # f
    return 11 if e == 118 # v
    return 7 if e == 97 # a
    return 27 if e == 101 # e
    if e < 128 && ((e >= 97 && e <= 122) || (e >= 65 && e <= 90) || (e >= 48 && e <= 57)) == false
      return e # an escaped punctuation character is itself
    end
    -1
  end

  # C: picoruby-regexp/lib/regex_engine.c hex_value
  def __fpga_rx_hex_value(c)
    return c - 48 if c >= 48 && c <= 57
    return c - 87 if c >= 97 && c <= 102
    return c - 55 if c >= 65 && c <= 70
    -1
  end

  # C: picoruby-regexp/lib/regex_engine.c hex_byte_escape
  def __fpga_rx_hex_byte_escape(p)
    v = 0
    n = 0
    while n < 2 && __fpga_rx_at_end(p) == false && __fpga_rx_hex_value(__fpga_rx_src_at(p, __fpga_ld32(p + 8))) >= 0
      pos = __fpga_ld32(p + 8)
      v = v * 16 + __fpga_rx_hex_value(__fpga_rx_src_at(p, pos))
      __fpga_st32(p + 8, pos + 1)
      n += 1
    end
    n == 0 ? -1 : v
  end

  # \xHH、\uHHHH、\u{H...} の値。誤りは -1 (C は false、値は *out)
  # C: picoruby-regexp/lib/regex_engine.c code_escape
  def __fpga_rx_code_escape(p, e)
    v = 0
    n = 0
    bytes = __fpga_ld32(p + 92) > 0
    if e == 120 # x
      b = __fpga_rx_hex_byte_escape(p)
      if b < 0
        __fpga_rx_perr(p, 5) # "invalid hex escape"
        return -1
      end
      v = b
      __fpga_st32(p + 96, 1) if v >= 128 # has_high
      if v >= 128 && bytes == false
        if v >= 194 && v <= 223
          more = 1
          v = __fpga_and(v, 31)
          min = 128
        elsif v >= 224 && v <= 239
          more = 2
          v = __fpga_and(v, 15)
          min = 2048
        elsif v >= 240 && v <= 244
          more = 3
          v = __fpga_and(v, 7)
          min = 65536
        else
          __fpga_rx_perr(p, 6) # "invalid multibyte escape"
          return -1
        end
        while more > 0
          more -= 1
          pos = __fpga_ld32(p + 8)
          if __fpga_ld32(p + 4) - pos < 2 || (__fpga_rx_src_at(p, pos) == 92) == false || (__fpga_rx_src_at(p, pos + 1) == 120) == false
            __fpga_rx_perr(p, 6)
            return -1
          end
          __fpga_st32(p + 8, pos + 2)
          b = __fpga_rx_hex_byte_escape(p)
          if b < 128 || b > 191
            __fpga_rx_perr(p, 6)
            return -1
          end
          v = __fpga_or(__fpga_shl(v, 6), __fpga_and(b, 63))
        end
        if v < min || v > 1114111 || (v >= 55296 && v <= 57343)
          __fpga_rx_perr(p, 6)
          return -1
        end
      end
    elsif __fpga_rx_at_end(p) == false && __fpga_rx_src_at(p, __fpga_ld32(p + 8)) == 123 # {
      __fpga_st32(p + 8, __fpga_ld32(p + 8) + 1)
      while __fpga_rx_at_end(p) == false && __fpga_rx_hex_value(__fpga_rx_src_at(p, __fpga_ld32(p + 8))) >= 0
        pos = __fpga_ld32(p + 8)
        v = v * 16 + __fpga_rx_hex_value(__fpga_rx_src_at(p, pos))
        __fpga_st32(p + 8, pos + 1)
        n += 1
        if n > 8
          __fpga_rx_perr(p, 7) # "invalid Unicode escape"
          return -1
        end
      end
      if n == 0 || __fpga_rx_at_end(p) || (__fpga_rx_next(p) == 125) == false # }
        __fpga_rx_perr(p, 7)
        return -1
      end
    else
      while n < 4 && __fpga_rx_at_end(p) == false && __fpga_rx_hex_value(__fpga_rx_src_at(p, __fpga_ld32(p + 8))) >= 0
        pos = __fpga_ld32(p + 8)
        v = v * 16 + __fpga_rx_hex_value(__fpga_rx_src_at(p, pos))
        __fpga_st32(p + 8, pos + 1)
        n += 1
      end
      if n < 4
        __fpga_rx_perr(p, 7)
        return -1
      end
    end
    if v > 1114111
      __fpga_rx_perr(p, 7)
      return -1
    end
    if v >= 55296 && v <= 57343 # a surrogate is no character, so it could never match
      __fpga_rx_perr(p, 8) # "invalid Unicode range"
      return -1
    end
    if bytes && e == 117 && v >= 128 # u
      __fpga_rx_perr(p, 9) # "UTF-8 character in binary regexp"
      return -1
    end
    __fpga_st32(p + 96, 1) if v >= 128
    v
  end

  # C: picoruby-regexp/lib/regex_engine.c octal_escape
  def __fpga_rx_octal_escape(p, first)
    v = first - 48
    n = 1
    while n < 3 && __fpga_rx_at_end(p) == false
      pos = __fpga_ld32(p + 8)
      d = __fpga_rx_src_at(p, pos)
      break if d < 48 || d > 55
      v = v * 8 + (d - 48)
      __fpga_st32(p + 8, pos + 1)
      n += 1
    end
    if v >= 128
      if __fpga_ld32(p + 92) == 0 || v > 255
        __fpga_rx_perr(p, 6) # "invalid multibyte escape"
        return 0
      end
      __fpga_st32(p + 96, 1)
    end
    v
  end

  # from から後ろの範囲 (重ならず、並んでいる) を、その補集合に
  # C: picoruby-regexp/lib/regex_engine.c class_complement_tail
  def __fpga_rx_class_complement_tail(p, off, from)
    return if __fpga_ld32(p + 100) > 0
    ncls = __fpga_ld32(p + 28)
    n = (ncls - from) / 2
    return unless __fpga_rx_cls_room(p, 2 * (n + 1))
    cls = __fpga_ld32(p + 24)
    r = cls + from * 4
    out = cls + ncls * 4
    m = 0
    lo = 0
    i = 0
    while i < n
      r0 = __fpga_ld32(r + 8 * i)
      if r0 > lo
        __fpga_st32(out + 8 * m, lo)
        __fpga_st32(out + 8 * m + 4, r0 - 1)
        m += 1
      end
      lo = __fpga_ld32(r + 8 * i + 4) + 1
      i += 1
    end
    if lo <= 1114111
      __fpga_st32(out + 8 * m, lo)
      __fpga_st32(out + 8 * m + 4, 1114111)
      m += 1
    end
    __fpga_copy(r, out, 8 * m) # memmove
    __fpga_st32(p + 28, from + 2 * m)
    __fpga_st32(cls + off * 4 + 4, __fpga_ld32(cls + off * 4 + 4) - n + m)
  end

  # 名前 (s から n バイト、大文字と小文字を問わない) の POSIX の class の ASCII の範囲を足す。知らない名前は false
  # C: picoruby-regexp/lib/regex_engine.c class_add_named
  def __fpga_rx_class_add_named(p, off, s, n)
    return false if n >= 8
    name = __fpga_temp_alloc(8) # char name[8] (D84)
    k = 0
    while k < n
      ch = __fpga_ld8(s + k)
      __fpga_st8(name + k, ch >= 65 && ch <= 90 ? ch + 32 : ch)
      k += 1
    end
    if __fpga_rx_name_is(name, n, "alnum")
      __fpga_rx_class_add(p, off, 48, 57)
      __fpga_rx_class_add(p, off, 65, 90)
      __fpga_rx_class_add(p, off, 97, 122)
    elsif __fpga_rx_name_is(name, n, "alpha")
      __fpga_rx_class_add(p, off, 65, 90)
      __fpga_rx_class_add(p, off, 97, 122)
    elsif __fpga_rx_name_is(name, n, "ascii")
      __fpga_rx_class_add(p, off, 0, 127)
    elsif __fpga_rx_name_is(name, n, "blank")
      __fpga_rx_class_add(p, off, 9, 9)
      __fpga_rx_class_add(p, off, 32, 32)
    elsif __fpga_rx_name_is(name, n, "cntrl")
      __fpga_rx_class_add(p, off, 0, 31)
      __fpga_rx_class_add(p, off, 127, 127)
    elsif __fpga_rx_name_is(name, n, "digit")
      __fpga_rx_class_add(p, off, 48, 57)
    elsif __fpga_rx_name_is(name, n, "graph")
      __fpga_rx_class_add(p, off, 33, 126)
    elsif __fpga_rx_name_is(name, n, "lower")
      __fpga_rx_class_add(p, off, 97, 122)
    elsif __fpga_rx_name_is(name, n, "print")
      __fpga_rx_class_add(p, off, 32, 126)
    elsif __fpga_rx_name_is(name, n, "punct")
      __fpga_rx_class_add(p, off, 33, 47)
      __fpga_rx_class_add(p, off, 58, 64)
      __fpga_rx_class_add(p, off, 91, 96)
      __fpga_rx_class_add(p, off, 123, 126)
    elsif __fpga_rx_name_is(name, n, "space")
      __fpga_rx_class_add(p, off, 9, 13)
      __fpga_rx_class_add(p, off, 32, 32)
    elsif __fpga_rx_name_is(name, n, "upper")
      __fpga_rx_class_add(p, off, 65, 90)
    elsif __fpga_rx_name_is(name, n, "word")
      __fpga_rx_class_add(p, off, 48, 57)
      __fpga_rx_class_add(p, off, 65, 90)
      __fpga_rx_class_add(p, off, 95, 95)
      __fpga_rx_class_add(p, off, 97, 122)
    elsif __fpga_rx_name_is(name, n, "xdigit")
      __fpga_rx_class_add(p, off, 48, 57)
      __fpga_rx_class_add(p, off, 65, 70)
      __fpga_rx_class_add(p, off, 97, 102)
    else
      return false
    end
    true
  end

  # NAME_IS(lit): n == sizeof(lit) - 1 && memcmp(name, lit, n) == 0
  # C: picoruby-regexp/lib/regex_engine.c class_add_named
  def __fpga_rx_name_is(name, n, lit)
    a = __fpga_addr(lit)
    n == __fpga_ld32(a + 8) && __fpga_memcmp(name, __fpga_ld32(a + 16), n) == 0 # L:S_LEN L:S_PTR
  end

  # C: picoruby-regexp/lib/regex_engine.c class_posix
  def __fpga_rx_class_posix(p, off)
    save = __fpga_ld32(p + 8)
    len = __fpga_ld32(p + 4)
    return false if __fpga_rx_at_end(p) || (__fpga_rx_src_at(p, save) == 58) == false # :
    i = save + 1
    neg = i < len && __fpga_rx_src_at(p, i) == 94 # ^
    i += 1 if neg
    name = i
    i += 1 while i < len && __fpga_rx_src_at(p, i) >= 97 && __fpga_rx_src_at(p, i) <= 122
    return false if i + 1 >= len || (__fpga_rx_src_at(p, i) == 58) == false || (__fpga_rx_src_at(p, i + 1) == 93) == false # : ]
    from = __fpga_ld32(p + 28)
    unless __fpga_rx_class_add_named(p, off, __fpga_ld32(p) + name, i - name)
      __fpga_st32(p + 8, save)
      __fpga_rx_perr(p, 11) # "invalid POSIX bracket type"
      return true
    end
    __fpga_rx_class_complement_tail(p, off, from) if neg
    __fpga_st32(p + 8, i + 2)
    true
  end

  # C: picoruby-regexp/lib/regex_engine.c class_property
  def __fpga_rx_class_property(p, off, neg)
    len = __fpga_ld32(p + 4)
    if __fpga_rx_at_end(p) || (__fpga_rx_src_at(p, __fpga_ld32(p + 8)) == 123) == false # {
      __fpga_rx_perr(p, 12) # "invalid character property name {}"
      return
    end
    i = __fpga_ld32(p + 8) + 1
    if i < len && __fpga_rx_src_at(p, i) == 94 # ^
      neg = neg ? false : true
      i += 1
    end
    name = i
    i += 1 while i < len && (__fpga_rx_src_at(p, i) == 125) == false # }
    if i >= len
      __fpga_rx_perr(p, 12)
      return
    end
    from = __fpga_ld32(p + 28)
    unless __fpga_rx_class_add_named(p, off, __fpga_ld32(p) + name, i - name)
      __fpga_rx_perr(p, 13) # "invalid character property name"
      return
    end
    __fpga_rx_class_complement_tail(p, off, from) if neg
    __fpga_st32(p + 8, i + 1)
  end

  # [...] の中の 1 つ: 文字か、集合の escape。集合なら -1 (C の *was_set)
  # C: picoruby-regexp/lib/regex_engine.c class_item
  def __fpga_rx_class_item(p, off)
    c = __fpga_rx_next(p)
    return c unless c == 92 # \
    if __fpga_rx_at_end(p)
      __fpga_rx_perr(p, 14) # "trailing backslash"
      return 0
    end
    e = __fpga_rx_next(p)
    return -1 if __fpga_rx_class_add_escape(p, off, e)
    if e == 87 || e == 68 || e == 83 || e == 72 # W D S H
      from = __fpga_ld32(p + 28) # sorted ranges, so that their complement can be taken
      if e == 87
        __fpga_rx_class_add(p, off, 48, 57)
        __fpga_rx_class_add(p, off, 65, 90)
        __fpga_rx_class_add(p, off, 95, 95)
        __fpga_rx_class_add(p, off, 97, 122)
      elsif e == 68
        __fpga_rx_class_add(p, off, 48, 57)
      elsif e == 83
        __fpga_rx_class_add(p, off, 9, 13)
        __fpga_rx_class_add(p, off, 32, 32)
      else
        __fpga_rx_class_add(p, off, 48, 57)
        __fpga_rx_class_add(p, off, 65, 70)
        __fpga_rx_class_add(p, off, 97, 102)
      end
      __fpga_rx_class_complement_tail(p, off, from)
      return -1
    end
    if e == 112 || e == 80 # p P
      __fpga_rx_class_property(p, off, e == 80)
      return -1
    end
    return __fpga_rx_octal_escape(p, e) if e >= 48 && e <= 55
    if e == 120 || e == 117 # x u
      lit = __fpga_rx_code_escape(p, e)
      return lit < 0 ? 0 : lit
    end
    lit = __fpga_rx_literal_escape(e)
    return lit if lit >= 0
    __fpga_rx_perr(p, 15) # "unsupported escape in class"
    0
  end

  # from から後ろの範囲を並べ、重なりと隣り合いをまとめる
  # C: picoruby-regexp/lib/regex_engine.c class_normalize
  def __fpga_rx_class_normalize(p, off, from)
    return if __fpga_ld32(p + 100) > 0
    cls = __fpga_ld32(p + 24)
    r = cls + from * 4
    n = (__fpga_ld32(p + 28) - from) / 2
    i = 1
    while i < n # insertion sort by the lower bound
      lo = __fpga_ld32(r + 8 * i)
      hi = __fpga_ld32(r + 8 * i + 4)
      j = i - 1
      while j >= 0 && __fpga_ld32(r + 8 * j) > lo
        __fpga_st32(r + 8 * j + 8, __fpga_ld32(r + 8 * j))
        __fpga_st32(r + 8 * j + 12, __fpga_ld32(r + 8 * j + 4))
        j -= 1
      end
      __fpga_st32(r + 8 * j + 8, lo)
      __fpga_st32(r + 8 * j + 12, hi)
      i += 1
    end
    m = 0
    i = 0
    while i < n
      lo = __fpga_ld32(r + 8 * i)
      hi = __fpga_ld32(r + 8 * i + 4)
      if m > 0 && lo <= __fpga_ld32(r + 8 * m - 4) + 1
        __fpga_st32(r + 8 * m - 4, hi) if hi > __fpga_ld32(r + 8 * m - 4)
      else
        __fpga_st32(r + 8 * m, lo)
        __fpga_st32(r + 8 * m + 4, hi)
        m += 1
      end
      i += 1
    end
    __fpga_st32(p + 28, from + 2 * m)
    __fpga_st32(cls + off * 4 + 4, __fpga_ld32(cls + off * 4 + 4) - (n - m))
  end

  # a から b までの範囲と、b から後ろの範囲を、その共通の部分に (どちらも並んでいて重ならない)
  # C: picoruby-regexp/lib/regex_engine.c class_intersect_tail
  def __fpga_rx_class_intersect_tail(p, off, a, b)
    return if __fpga_ld32(p + 100) > 0
    ncls = __fpga_ld32(p + 28)
    na = (b - a) / 2
    nb = (ncls - b) / 2
    return unless __fpga_rx_cls_room(p, 2 * (na + nb))
    cls = __fpga_ld32(p + 24)
    out = cls + ncls * 4
    x = cls + a * 4
    y = cls + b * 4
    i = 0
    j = 0
    m = 0
    while i < na && j < nb
      xlo = __fpga_ld32(x + 8 * i)
      xhi = __fpga_ld32(x + 8 * i + 4)
      ylo = __fpga_ld32(y + 8 * j)
      yhi = __fpga_ld32(y + 8 * j + 4)
      lo = xlo > ylo ? xlo : ylo
      hi = xhi < yhi ? xhi : yhi
      if lo <= hi
        __fpga_st32(out + 8 * m, lo)
        __fpga_st32(out + 8 * m + 4, hi)
        m += 1
      end
      if xhi < yhi
        i += 1
      else
        j += 1
      end
    end
    __fpga_copy(x, out, 8 * m) # memmove
    __fpga_st32(p + 28, a + 2 * m)
    __fpga_st32(cls + off * 4 + 4, __fpga_ld32(cls + off * 4 + 4) - (na + nb - m))
  end

  # [ の次から ] まで。中の [...] は入れ子で、&& は左と右の共通の部分
  # C: picoruby-regexp/lib/regex_engine.c class_body
  def __fpga_rx_class_body(p, off, depth)
    if depth > 16 # RX_MAX_CLASS_DEPTH
      __fpga_rx_perr(p, 10) # "class nested too deep"
      return
    end
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    start = __fpga_ld32(p + 28) # where the ranges of this class begin
    opnd = start # and those of the operand being read
    and_seen = false
    first = true
    open = false # `lo-` read, and a [ follows
    open_lo = 0
    len = __fpga_ld32(p + 4)
    while true
      if __fpga_rx_at_end(p)
        __fpga_rx_perr(p, 16) # "premature end of char-class"
        return
      end
      c = __fpga_rx_peek(p)
      if c == 93 && first == false # ]
        __fpga_rx_next(p)
        break
      end
      first = false
      pos = __fpga_ld32(p + 8)
      if c == 38 && pos + 1 < len && __fpga_rx_src_at(p, pos + 1) == 38 # &&
        __fpga_st32(p + 8, pos + 2)
        open = false
        __fpga_rx_class_normalize(p, off, opnd)
        __fpga_rx_class_intersect_tail(p, off, start, opnd) if and_seen
        and_seen = true
        opnd = __fpga_ld32(p + 28)
        return if __fpga_ld32(p + 100) > 0
        next
      end
      if c == 91 # [
        __fpga_rx_next(p)
        if __fpga_rx_class_posix(p, off)
          return if __fpga_ld32(p + 100) > 0
          if open
            __fpga_rx_perr(p, 17) # "bad range in class"
            return
          end
          next
        end
        neg = false
        if __fpga_rx_at_end(p) == false && __fpga_rx_peek(p) == 94 # ^
          __fpga_rx_next(p)
          neg = true
        end
        from = __fpga_ld32(p + 28)
        __fpga_rx_class_body(p, off, depth + 1)
        return if __fpga_ld32(p + 100) > 0
        if neg
          __fpga_rx_class_normalize(p, off, from)
          __fpga_rx_class_complement_tail(p, off, from)
        end
        next
      end
      lo = __fpga_rx_class_item(p, off)
      return if __fpga_ld32(p + 100) > 0
      if open
        open = false
        if lo < 0
          __fpga_rx_perr(p, 17)
          return
        end
        if lo < open_lo
          __fpga_rx_perr(p, 18) # "reversed range in class"
          return
        end
        __fpga_rx_class_add(p, off, open_lo, lo)
        next
      end
      next if lo < 0
      # a range? `-` is literal at either end of the class and before &&
      pos = __fpga_ld32(p + 8)
      if __fpga_rx_at_end(p) == false && __fpga_rx_peek(p) == 45 && pos + 1 < len && (__fpga_rx_src_at(p, pos + 1) == 93) == false &&
         (__fpga_rx_src_at(p, pos + 1) == 38 && pos + 2 < len && __fpga_rx_src_at(p, pos + 2) == 38) == false
        __fpga_rx_next(p)
        if __fpga_rx_at_end(p) == false && __fpga_rx_peek(p) == 91 # [
          open = true
          open_lo = lo
          next
        end
        hi = __fpga_rx_class_item(p, off)
        return if __fpga_ld32(p + 100) > 0
        if hi < 0
          __fpga_rx_perr(p, 17)
          return
        end
        if hi < lo
          __fpga_rx_perr(p, 18)
          return
        end
        __fpga_rx_class_add(p, off, lo, hi)
      else
        __fpga_rx_class_add(p, off, lo, lo)
      end
    end
    if and_seen
      __fpga_rx_class_normalize(p, off, opnd)
      __fpga_rx_class_intersect_tail(p, off, start, opnd)
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_class
  def __fpga_rx_parse_class(p)
    negated = false
    if __fpga_rx_at_end(p) == false && __fpga_rx_peek(p) == 94 # ^
      __fpga_rx_next(p)
      negated = true
    end
    off = __fpga_rx_class_begin(p, negated)
    __fpga_rx_class_body(p, off, 0)
    off
  end

  # ---- expressions

  # C: picoruby-regexp/lib/regex_engine.c sat_add
  def __fpga_rx_sat_add(a, b)
    a + b > 1048576 ? 1048576 : a + b # RX_LEN_CAP
  end

  # 節 n が合う文字の数の最大 (RX_LEN_CAP で頭打ち)。上限が無ければ *unbounded (ub は 1 語の番地) に 1
  # C: picoruby-regexp/lib/regex_engine.c max_len
  def __fpga_rx_max_len(p, n, ub)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    acc = 0
    best = 0
    alt = false
    while true
      nd = __fpga_rx_nd(p, n)
      t = __fpga_ld32(nd)
      if t == 4 && alt == false # N_CAT
        acc = __fpga_rx_sat_add(acc, __fpga_rx_max_len(p, __fpga_int32(__fpga_ld32(nd + 4)), ub))
        n = __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 8))
        next
      end
      if t == 5 # N_ALT
        alt = true
        l = __fpga_rx_max_len(p, __fpga_int32(__fpga_ld32(nd + 4)), ub)
        best = l if l > best
        n = __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 8))
        next
      end
      if t == 1 || t == 2 || t == 3 # N_CHAR N_ANY N_CLASS
        v = 1
      elsif t == 7 # N_GROUP
        v = __fpga_rx_max_len(p, __fpga_int32(__fpga_ld32(nd + 4)), ub)
      elsif t == 4 # N_CAT: the last alternative
        v = __fpga_rx_max_len(p, n, ub)
      elsif t == 13 || t == 14 # N_CALL (may recurse) N_BREF
        __fpga_st32(ub, 1)
        v = 0
      elsif t == 6 # N_REP
        y = __fpga_int32(__fpga_ld32(nd + 16))
        if y < 0
          __fpga_st32(ub, 1)
          v = 0
        else
          one = __fpga_rx_max_len(p, __fpga_int32(__fpga_ld32(nd + 4)), ub)
          v = one > 1048576 / (y == 0 ? 1 : y) ? 1048576 : one * y
        end
      else
        v = 0 # EMPTY, BOL, EOL, WORDB, NWORDB, LOOK
      end
      v = best if alt && best > v
      return __fpga_rx_sat_add(acc, v)
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c starts_with_bol
  def __fpga_rx_starts_with_bol(p, n)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    while true
      nd = __fpga_rx_nd(p, n)
      t = __fpga_ld32(nd)
      if t == 8 # N_BOL
        x = __fpga_ld32(nd + 12)
        return x == 1 || x == 2 # RX_AT_BEGIN RX_AT_SEARCH
      elsif t == 4 || t == 7 # N_CAT N_GROUP
        n = __fpga_int32(__fpga_ld32(nd + 4))
      elsif t == 5 # N_ALT
        return false unless __fpga_rx_starts_with_bol(p, __fpga_int32(__fpga_ld32(nd + 4)))
        n = __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 8))
      elsif t == 6 # N_REP
        return false if __fpga_int32(__fpga_ld32(nd + 12)) < 1
        n = __fpga_int32(__fpga_ld32(nd + 4))
      else
        return false
      end
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c group_of
  def __fpga_rx_group_of(p, inner)
    return inner unless __fpga_ld32(__fpga_rx_nd(p, inner)) == 0 # N_EMPTY
    __fpga_rx_node_new(p, 7, inner, 0, 0, 0) # N_GROUP
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_options
  def __fpga_rx_parse_options(p, depth)
    flags = __fpga_ld32(p + 88)
    on = true
    while true
      if __fpga_rx_at_end(p)
        __fpga_rx_perr(p, 19) # "missing )"
        return 0
      end
      c = __fpga_rx_src_at(p, __fpga_ld32(p + 8))
      if c == 105 # i
        flags = on ? __fpga_or(flags, 1) : __fpga_and(flags, -2)
      elsif c == 109 # m
        flags = on ? __fpga_or(flags, 2) : __fpga_and(flags, -3)
      elsif c == 120 # x
        flags = on ? __fpga_or(flags, 4) : __fpga_and(flags, -5)
      elsif c == 45 # -
        on = false
      elsif c == 58 # :
        __fpga_st32(p + 8, __fpga_ld32(p + 8) + 1)
        saved = __fpga_ld32(p + 88)
        __fpga_st32(p + 88, flags)
        inner = __fpga_rx_parse_alt(p, depth + 1)
        __fpga_st32(p + 88, saved)
        return 0 if __fpga_ld32(p + 100) > 0
        if __fpga_rx_at_end(p) || (__fpga_rx_next(p) == 41) == false
          __fpga_rx_perr(p, 19)
          return 0
        end
        return __fpga_rx_group_of(p, inner)
      elsif c == 41 # )
        __fpga_st32(p + 8, __fpga_ld32(p + 8) + 1)
        saved = __fpga_ld32(p + 88)
        __fpga_st32(p + 88, flags)
        rest = __fpga_rx_parse_alt(p, depth + 1)
        __fpga_st32(p + 88, saved)
        return __fpga_ld32(p + 100) > 0 ? 0 : rest
      else
        __fpga_rx_perr(p, 20) # "unsupported group syntax"
        return 0
      end
      __fpga_st32(p + 8, __fpga_ld32(p + 8) + 1)
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_look
  def __fpga_rx_parse_look(p, depth, look)
    ld = __fpga_ld32(p + 80) + 1
    __fpga_st32(p + 80, ld)
    if ld > 4 # RX_MAX_LOOK_DEPTH
      __fpga_rx_perr(p, 21) # "lookaround nested too deep"
      return 0
    end
    __fpga_st32(p + 84, ld) if ld > __fpga_ld32(p + 84)
    groups_before = __fpga_ld32(p + 52)
    saved = __fpga_ld32(p + 88)
    inner = __fpga_rx_parse_alt(p, depth + 1)
    __fpga_st32(p + 88, saved)
    return 0 if __fpga_ld32(p + 100) > 0
    if __fpga_rx_at_end(p) || (__fpga_rx_next(p) == 41) == false
      __fpga_rx_perr(p, 19) # "missing )"
      return 0
    end
    __fpga_st32(p + 80, __fpga_ld32(p + 80) - 1)
    __fpga_st32(p + 68, __fpga_ld32(p + 68) + 1) # nlook
    look = __fpga_or(look, 4) unless __fpga_ld32(p + 52) == groups_before # RX_LOOK_CAPS
    if __fpga_and(look, 2) > 0 # RX_LOOK_BEHIND
      ub = __fpga_temp_alloc(4) # bool unbounded (D84)
      __fpga_st32(ub, 0)
      len = __fpga_rx_max_len(p, inner, ub)
      if __fpga_ld32(ub) > 0
        __fpga_rx_perr(p, 22) # "lookbehind must have a bounded length"
        return 0
      end
      look = __fpga_or(look, __fpga_shl(len, 3)) # RX_LOOK_SHIFT
    end
    __fpga_rx_node_new(p, 12, inner, 0, look, 0) # N_LOOK
  end

  # (?<name>...) の名前。p->names に [group, length, bytes...] を足し、その位置を返す。誤りは -1
  # C: picoruby-regexp/lib/regex_engine.c parse_group_name
  def __fpga_rx_parse_group_name(p, close)
    start = __fpga_ld32(p + 8)
    len = __fpga_ld32(p + 4)
    if start < len
      c = __fpga_rx_src_at(p, start)
      if (c >= 48 && c <= 57) || c == 45
        __fpga_rx_perr(p, 23) # "invalid group name"
        return -1
      end
    end
    pos = start
    pos += 1 while pos < len && (__fpga_rx_src_at(p, pos) == close) == false
    __fpga_st32(p + 8, pos)
    n = pos - start
    if n == 0 || n > 64 # RX_MAX_NAME_LEN
      __fpga_st32(p + 8, start)
      __fpga_rx_perr(p, n == 0 ? 23 : 24) # "group name too long"
      return -1
    end
    if __fpga_rx_at_end(p)
      __fpga_rx_perr(p, 25) # "unterminated group name"
      return -1
    end
    __fpga_st32(p + 8, pos + 1)
    return -1 unless __fpga_rx_names_room(p, 2 + n)
    entry = __fpga_ld32(p + 40)
    names = __fpga_ld32(p + 36)
    __fpga_st8(names + entry, 0)
    __fpga_st8(names + entry + 1, n)
    __fpga_copy(names + entry + 2, __fpga_ld32(p) + start, n)
    __fpga_st32(p + 40, entry + 2 + n)
    entry
  end

  # C: picoruby-regexp/lib/regex_engine.c renumber_groups
  def __fpga_rx_renumber_groups(p)
    map = __fpga_temp_alloc(256) # uint8_t map[256] (D84)
    __fpga_memzero(map, 256)
    next_idx = 1
    names = __fpga_ld32(p + 36)
    i = 0
    while i < __fpga_ld32(p + 40)
      __fpga_st8(map + __fpga_ld8(names + i), next_idx)
      __fpga_st8(names + i, next_idx)
      next_idx += 1
      i += 2 + __fpga_ld8(names + i + 1)
    end
    i = 0
    while i < __fpga_ld32(p + 16)
      nd = __fpga_rx_nd(p, i)
      __fpga_st32(nd + 12, __fpga_ld8(map + __fpga_ld32(nd + 12))) if __fpga_ld32(nd) == 7 # N_GROUP
      i += 1
    end
    __fpga_st32(p + 52, next_idx)
  end

  # \g<n>、\g<-n>、\g<+n>、\g<name> (と引用符の形)
  # C: picoruby-regexp/lib/regex_engine.c parse_call
  def __fpga_rx_parse_call(p)
    pos = __fpga_ld32(p + 8)
    len = __fpga_ld32(p + 4)
    if __fpga_rx_at_end(p) || ((__fpga_rx_src_at(p, pos) == 60) == false && (__fpga_rx_src_at(p, pos) == 39) == false) # < '
      return __fpga_rx_node_new(p, 1, 0, 0, 103, __fpga_ld32(p + 88)) # CRuby warns and takes a bare \g as a g
    end
    close = __fpga_rx_src_at(p, pos) == 60 ? 62 : 39
    start = pos + 1
    pos = start
    __fpga_st32(p + 56, __fpga_ld32(p + 56) + 1) # ncalls
    pos += 1 while pos < len && (__fpga_rx_src_at(p, pos) == close) == false
    __fpga_st32(p + 8, pos)
    if __fpga_rx_at_end(p)
      __fpga_rx_perr(p, 25) # "unterminated group name"
      return 0
    end
    n = pos - start
    __fpga_st32(p + 8, pos + 1)
    s = __fpga_ld32(p) + start
    i = 0
    sign = 0
    if n > 0 && (__fpga_ld8(s) == 45 || __fpga_ld8(s) == 43) # - +
      sign = __fpga_ld8(s) == 45 ? -1 : 1
      i = 1
    end
    if i < n && __fpga_ld8(s + i) >= 48 && __fpga_ld8(s + i) <= 57
      num = 0
      while i < n
        d = __fpga_ld8(s + i)
        if d < 48 || d > 57
          __fpga_rx_perr(p, 23) # "invalid group name"
          return 0
        end
        num = num * 10 + (d - 48)
        if num > 16 # RX_MAX_GROUPS
          __fpga_rx_perr(p, 26) # "undefined group"
          return 0
        end
        i += 1
      end
      if sign < 0
        num = __fpga_ld32(p + 52) - num
      elsif sign > 0
        num = __fpga_ld32(p + 52) - 1 + num
      end
      if num < 0 || ((sign == 0) == false && num == 0)
        __fpga_rx_perr(p, 26)
        return 0
      end
      __fpga_st32(p + 72, __fpga_ld32(p + 72) + 1) # ncall_numbered
      return __fpga_rx_node_new(p, 13, -1, 0, num, 0) # N_CALL
    end
    if (sign == 0) == false || n == 0 || n > 64
      __fpga_rx_perr(p, 23)
      return 0
    end
    __fpga_rx_node_new(p, 13, -1, n, 0, start)
  end

  # 名前 (pattern の y から b バイト) の group の番号。無ければ -1
  # C: picoruby-regexp/lib/regex_engine.c resolve_calls
  def __fpga_rx_name_lookup(p, nb, ny)
    names = __fpga_ld32(p + 36)
    e = 0
    while e < __fpga_ld32(p + 40)
      if __fpga_ld8(names + e + 1) == nb && __fpga_memcmp(names + e + 2, __fpga_ld32(p) + ny, nb) == 0
        return __fpga_ld8(names + e)
      end
      e += 2 + __fpga_ld8(names + e + 1)
    end
    -1
  end

  # C: picoruby-regexp/lib/regex_engine.c resolve_calls
  def __fpga_rx_resolve_calls(p, root)
    i = 0
    while i < __fpga_ld32(p + 16) && __fpga_ld32(p + 100) == 0
      nd = __fpga_rx_nd(p, i)
      if __fpga_ld32(nd) == 13 # N_CALL
        idx = __fpga_int32(__fpga_ld32(nd + 12))
        nb = __fpga_int32(__fpga_ld32(nd + 8))
        if nb > 0
          idx = __fpga_rx_name_lookup(p, nb, __fpga_int32(__fpga_ld32(nd + 16)))
          if idx < 0
            __fpga_rx_perr(p, 27) # "undefined name reference"
            return
          end
        elsif __fpga_ld32(p + 48) > 0 # nnamed
          __fpga_rx_perr(p, 28) # "numbered backref/call is not allowed (use name)"
          return
        end
        target = -1
        if idx == 0
          target = root
        else
          j = 0
          while j < __fpga_ld32(p + 16)
            nj = __fpga_rx_nd(p, j)
            if __fpga_ld32(nj) == 7 && __fpga_int32(__fpga_ld32(nj + 12)) == idx # N_GROUP
              target = j
              break
            end
            j += 1
          end
        end
        if target < 0
          __fpga_rx_perr(p, 26) # "undefined group"
          return
        end
        __fpga_st32(nd + 12, idx)
        __fpga_st32(nd + 4, target)
      end
      i += 1
    end
  end

  # \k<n>、\k<-n>、\k<name> (と引用符の形)、num > 0 は \1..\9 と後ろの数字
  # C: picoruby-regexp/lib/regex_engine.c parse_backref
  def __fpga_rx_parse_backref(p, num)
    len = __fpga_ld32(p + 4)
    if num > 0
      first_at = __fpga_ld32(p + 8) - 1
      while __fpga_rx_at_end(p) == false && __fpga_rx_src_at(p, __fpga_ld32(p + 8)) >= 48 && __fpga_rx_src_at(p, __fpga_ld32(p + 8)) <= 57
        pos = __fpga_ld32(p + 8)
        num = num * 10 + (__fpga_rx_src_at(p, pos) - 48) if num < 100000
        __fpga_st32(p + 8, pos + 1)
      end
      if num <= 9 || num < __fpga_ld32(p + 52)
        __fpga_st32(p + 76, __fpga_ld32(p + 76) + 1) # nbrefs
        return __fpga_rx_node_new(p, 14, __fpga_ld32(p + 88), 0, num, -1) # N_BREF
      end
      __fpga_st32(p + 8, first_at + 1)
      first = __fpga_rx_src_at(p, first_at)
      return __fpga_rx_node_new(p, 1, 0, 0, first, __fpga_ld32(p + 88)) if first >= 56 # '8'
      v = __fpga_rx_octal_escape(p, first)
      return 0 if __fpga_ld32(p + 100) > 0
      return __fpga_rx_node_new(p, 1, 0, 0, v, __fpga_ld32(p + 88))
    end
    pos = __fpga_ld32(p + 8)
    if __fpga_rx_at_end(p) || ((__fpga_rx_src_at(p, pos) == 60) == false && (__fpga_rx_src_at(p, pos) == 39) == false)
      return __fpga_rx_node_new(p, 1, 0, 0, 107, __fpga_ld32(p + 88)) # k
    end
    close = __fpga_rx_src_at(p, pos) == 60 ? 62 : 39
    start = pos + 1
    pos = start
    pos += 1 while pos < len && (__fpga_rx_src_at(p, pos) == close) == false
    __fpga_st32(p + 8, pos)
    if __fpga_rx_at_end(p)
      __fpga_rx_perr(p, 25) # "unterminated group name"
      return 0
    end
    n = pos - start
    __fpga_st32(p + 8, pos + 1)
    s = __fpga_ld32(p) + start
    i = 0
    sign = 0
    __fpga_st32(p + 76, __fpga_ld32(p + 76) + 1)
    if n > 0 && __fpga_ld8(s) == 45
      sign = -1
      i = 1
    end
    if i < n && __fpga_ld8(s + i) >= 48 && __fpga_ld8(s + i) <= 57
      v = 0
      while i < n
        d = __fpga_ld8(s + i)
        if d < 48 || d > 57
          __fpga_rx_perr(p, 29) # "invalid backref number/name"
          return 0
        end
        v = v * 10 + (d - 48)
        if v > 16
          __fpga_rx_perr(p, 29)
          return 0
        end
        i += 1
      end
      v = __fpga_ld32(p + 52) - v if sign < 0 # relative to the groups opened so far
      if v <= 0
        __fpga_rx_perr(p, 29)
        return 0
      end
      __fpga_st32(p + 72, __fpga_ld32(p + 72) + 1)
      return __fpga_rx_node_new(p, 14, __fpga_ld32(p + 88), 0, v, -1)
    end
    if (sign == 0) == false || n == 0 || n > 64
      __fpga_rx_perr(p, 29)
      return 0
    end
    __fpga_rx_node_new(p, 14, __fpga_ld32(p + 88), n, 0, start)
  end

  # C: picoruby-regexp/lib/regex_engine.c resolve_brefs
  def __fpga_rx_resolve_brefs(p)
    i = 0
    while i < __fpga_ld32(p + 16) && __fpga_ld32(p + 100) == 0
      nd = __fpga_rx_nd(p, i)
      if __fpga_ld32(nd) == 14 # N_BREF
        idx = __fpga_int32(__fpga_ld32(nd + 12))
        nb = __fpga_int32(__fpga_ld32(nd + 8))
        if nb > 0
          idx = __fpga_rx_name_lookup(p, nb, __fpga_int32(__fpga_ld32(nd + 16)))
          if idx < 0
            __fpga_rx_perr(p, 27) # "undefined name reference"
            return
          end
        elsif __fpga_ld32(p + 48) > 0
          __fpga_rx_perr(p, 28)
          return
        end
        if idx <= 0 || idx >= __fpga_ld32(p + 52)
          __fpga_rx_perr(p, 29) # "invalid backref number/name"
          return
        end
        __fpga_st32(nd + 12, idx)
      end
      i += 1
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_atom
  def __fpga_rx_parse_atom(p, depth)
    c = __fpga_rx_next(p)
    flags = __fpga_ld32(p + 88)
    if c == 40 # (
      capture = true
      name_entry = -1
      pos = __fpga_ld32(p + 8)
      len = __fpga_ld32(p + 4)
      if pos + 1 < len && __fpga_rx_src_at(p, pos) == 63 # ?
        k = __fpga_rx_src_at(p, pos + 1)
        if k == 58 || k == 62 # : > (an atomic group (?>...) is a plain one)
          __fpga_st32(p + 8, pos + 2)
          capture = false
        elsif k == 105 || k == 109 || k == 120 || k == 45 # i m x -
          __fpga_st32(p + 8, pos + 1)
          return __fpga_rx_parse_options(p, depth)
        elsif k == 61 # =
          __fpga_st32(p + 8, pos + 2)
          return __fpga_rx_parse_look(p, depth, 0)
        elsif k == 33 # !
          __fpga_st32(p + 8, pos + 2)
          return __fpga_rx_parse_look(p, depth, 1) # RX_LOOK_NEG
        elsif k == 60 && pos + 2 < len && (__fpga_rx_src_at(p, pos + 2) == 61 || __fpga_rx_src_at(p, pos + 2) == 33) # < = !
          look = 2 # RX_LOOK_BEHIND
          look = __fpga_or(look, 1) if __fpga_rx_src_at(p, pos + 2) == 33
          __fpga_st32(p + 8, pos + 3)
          return __fpga_rx_parse_look(p, depth, look)
        elsif k == 60 || k == 39 # < '
          __fpga_st32(p + 8, pos + 2)
          name_entry = __fpga_rx_parse_group_name(p, k == 60 ? 62 : 39)
          return 0 if name_entry < 0
        else
          __fpga_rx_perr(p, 20) # "unsupported group syntax"
          return 0
        end
      end
      idx = 0
      if capture
        ng = __fpga_ld32(p + 52)
        if ng >= 255
          __fpga_rx_perr(p, 30) # "too many groups"
          return 0
        end
        idx = ng
        __fpga_st32(p + 52, ng + 1)
        __fpga_st32(p + 60, __fpga_ld32(p + 8)) if ng + 1 == 17 # RX_MAX_GROUPS + 1: over_at
        if name_entry >= 0
          __fpga_st8(__fpga_ld32(p + 36) + name_entry, idx)
          nn = __fpga_ld32(p + 48) + 1
          __fpga_st32(p + 48, nn)
          __fpga_st32(p + 64, __fpga_ld32(p + 8)) if nn == 16 # named_over_at
        end
      end
      saved = __fpga_ld32(p + 88)
      inner = __fpga_rx_parse_alt(p, depth + 1)
      __fpga_st32(p + 88, saved)
      return 0 if __fpga_ld32(p + 100) > 0
      if __fpga_rx_at_end(p) || (__fpga_rx_next(p) == 41) == false
        __fpga_rx_perr(p, 19) # "missing )"
        return 0
      end
      return __fpga_rx_node_new(p, 7, inner, 0, idx, name_entry >= 0 ? 1 : 0) if capture # N_GROUP
      return __fpga_rx_group_of(p, inner)
    end
    if c == 41 # )
      __fpga_rx_perr(p, 31) # "unmatched )"
      return 0
    end
    return __fpga_rx_node_new(p, 3, 0, 0, __fpga_rx_parse_class(p), __fpga_ld32(p + 88)) if c == 91 # [ N_CLASS
    return __fpga_rx_node_new(p, 2, 0, 0, 0, flags) if c == 46 # . N_ANY
    return __fpga_rx_node_new(p, 8, 0, 0, 0, 0) if c == 94 # ^ N_BOL RX_AT_LINE_BEGIN
    return __fpga_rx_node_new(p, 9, 0, 0, 3, 0) if c == 36 # $ N_EOL RX_AT_LINE_END
    if c == 42 || c == 43 || c == 63 # * + ?
      __fpga_rx_perr(p, 32) # "nothing to repeat"
      return 0
    end
    return __fpga_rx_node_new(p, 1, 0, 0, 123, flags) if c == 123 # {
    return __fpga_rx_node_new(p, 1, 0, 0, c, flags) unless c == 92 # \
    if __fpga_rx_at_end(p)
      __fpga_rx_perr(p, 14) # "trailing backslash"
      return 0
    end
    e = __fpga_rx_next(p)
    return __fpga_rx_node_new(p, 8, 0, 0, 1, 0) if e == 65 # A: RX_AT_BEGIN
    return __fpga_rx_node_new(p, 8, 0, 0, 2, 0) if e == 71 # G: RX_AT_SEARCH
    return __fpga_rx_node_new(p, 9, 0, 0, 4, 0) if e == 122 # z: RX_AT_END
    return __fpga_rx_node_new(p, 9, 0, 0, 5, 0) if e == 90 # Z: RX_AT_END_NL
    return __fpga_rx_node_new(p, 10, 0, 0, 0, 0) if e == 98 # b: N_WORDB
    return __fpga_rx_node_new(p, 11, 0, 0, 0, 0) if e == 66 # B: N_NWORDB
    if e == 100 || e == 119 || e == 115 || e == 104 # d w s h
      off = __fpga_rx_class_begin(p, false)
      __fpga_rx_class_add_escape(p, off, e)
      return __fpga_rx_node_new(p, 3, 0, 0, off, flags)
    end
    if e == 68 || e == 87 || e == 83 || e == 72 # D W S H
      return __fpga_rx_node_new(p, 3, 0, 0, __fpga_rx_negated_escape_class(p, e + 32), flags)
    end
    if e == 112 || e == 80 # p P
      off = __fpga_rx_class_begin(p, false)
      __fpga_rx_class_property(p, off, e == 80)
      return 0 if __fpga_ld32(p + 100) > 0
      return __fpga_rx_node_new(p, 3, 0, 0, off, flags)
    end
    if e == 120 || e == 117 # x u
      lit = __fpga_rx_code_escape(p, e)
      return 0 if lit < 0
      return __fpga_rx_node_new(p, 1, 0, 0, lit, flags)
    end
    return __fpga_rx_parse_call(p) if e == 103 # g
    if e == 48 # 0
      lit = __fpga_rx_octal_escape(p, e)
      return 0 if __fpga_ld32(p + 100) > 0
      return __fpga_rx_node_new(p, 1, 0, 0, lit, flags)
    end
    return __fpga_rx_parse_backref(p, 0) if e == 107 # k
    # X は、host の build も regex_set_grapheme_end を呼ばない (grapheme_end_fn が NULL) ので "unsupported escape" (N_GCLUSTER と OP_GCLUSTER は出ない)
    lit = __fpga_rx_literal_escape(e)
    return __fpga_rx_node_new(p, 1, 0, 0, lit, flags) if lit >= 0
    return __fpga_rx_parse_backref(p, e - 48) if e >= 49 && e <= 57
    __fpga_rx_perr(p, 33) # "unsupported escape"
    0
  end

  # {n}、{n,}、{n,m}。数え方の括弧でなければ nil (`{` は文字)。[min, max] (C は bool と *min *max)
  # C: picoruby-regexp/lib/regex_engine.c parse_braces
  def __fpga_rx_parse_braces(p)
    save = __fpga_ld32(p + 8)
    len = __fpga_ld32(p + 4)
    pos = save
    n = 0
    m = -1
    any = false
    while pos < len && __fpga_rx_src_at(p, pos) >= 48 && __fpga_rx_src_at(p, pos) <= 57
      n = n * 10 + (__fpga_rx_src_at(p, pos) - 48)
      if n > 256 # RX_MAX_REPEAT
        __fpga_st32(p + 8, pos)
        __fpga_rx_perr(p, 34) # "repeat count too large"
        return nil
      end
      pos += 1
      any = true
    end
    return nil unless any
    if pos < len && __fpga_rx_src_at(p, pos) == 44 # ,
      pos += 1
      if pos < len && __fpga_rx_src_at(p, pos) >= 48 && __fpga_rx_src_at(p, pos) <= 57
        m = 0
        while pos < len && __fpga_rx_src_at(p, pos) >= 48 && __fpga_rx_src_at(p, pos) <= 57
          m = m * 10 + (__fpga_rx_src_at(p, pos) - 48)
          if m > 256
            __fpga_st32(p + 8, pos)
            __fpga_rx_perr(p, 34)
            return nil
          end
          pos += 1
        end
        if m < n
          __fpga_st32(p + 8, pos)
          __fpga_rx_perr(p, 35) # "reversed repeat count"
          return nil
        end
      end
    else
      m = n
    end
    return nil if pos >= len || (__fpga_rx_src_at(p, pos) == 125) == false # }
    __fpga_st32(p + 8, pos + 1)
    [n, m]
  end

  # C: picoruby-regexp/lib/regex_engine.c copy_char_atom
  def __fpga_rx_copy_char_atom(p, i)
    nd = __fpga_rx_nd(p, i)
    t = __fpga_ld32(nd)
    return -1 unless t == 1 || t == 2 || t == 3 # N_CHAR N_ANY N_CLASS
    a = __fpga_ld32(nd + 4)
    b = __fpga_ld32(nd + 8)
    x = __fpga_ld32(nd + 12)
    y = __fpga_ld32(nd + 16)
    __fpga_rx_node_new(p, t, a, b, x, y)
  end

  # C: picoruby-regexp/lib/regex_engine.c possessive_char_rep
  def __fpga_rx_possessive_char_rep(p, atom, min, max)
    return __fpga_rx_node_new(p, 6, atom, 1, min, max) if max == min # N_REP
    if __fpga_ld32(p + 80) + 1 > 4 # RX_MAX_LOOK_DEPTH
      __fpga_rx_perr(p, 21) # "lookaround nested too deep"
      return 0
    end
    not_x = __fpga_rx_copy_char_atom(p, atom)
    look = __fpga_rx_node_new(p, 12, not_x, 0, 1, 0) # N_LOOK RX_LOOK_NEG
    return 0 if __fpga_ld32(p + 100) > 0
    __fpga_st32(p + 68, __fpga_ld32(p + 68) + 1)
    __fpga_st32(p + 84, __fpga_ld32(p + 80) + 1) if __fpga_ld32(p + 80) + 1 > __fpga_ld32(p + 84)
    if max < 0
      rep = __fpga_rx_node_new(p, 6, atom, 1, min, max)
      return __fpga_rx_node_new(p, 4, rep, look, 0, 0) # N_CAT
    end
    all = __fpga_rx_node_new(p, 6, atom, 1, max, max)
    fewer = __fpga_rx_node_new(p, 6, __fpga_rx_copy_char_atom(p, atom), 1, min, max - 1)
    stop = __fpga_rx_node_new(p, 4, fewer, look, 0, 0)
    __fpga_rx_node_new(p, 5, all, stop, 0, 0) # N_ALT
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_repeat
  def __fpga_rx_parse_repeat(p, depth)
    atom = __fpga_rx_parse_atom(p, depth)
    return 0 if __fpga_ld32(p + 100) > 0
    while true
      __fpga_rx_skip_extended(p)
      return 0 if __fpga_ld32(p + 100) > 0
      return atom if __fpga_rx_at_end(p)
      c = __fpga_rx_peek(p)
      braces = false
      if c == 42 # *
        __fpga_rx_next(p)
        min = 0
        max = -1
      elsif c == 43 # +
        __fpga_rx_next(p)
        min = 1
        max = -1
      elsif c == 63 # ?
        __fpga_rx_next(p)
        min = 0
        max = 1
      elsif c == 123 # {
        __fpga_rx_next(p)
        braces = true
        mm = __fpga_rx_parse_braces(p)
        if mm == nil
          return 0 if __fpga_ld32(p + 100) > 0
          __fpga_st32(p + 8, __fpga_ld32(p + 8) - 1) # a literal brace follows the atom: leave it for the caller
          return atom
        end
        min, max = mm
      else
        return atom
      end
      t = __fpga_ld32(__fpga_rx_nd(p, atom))
      if t == 8 || t == 9 || t == 0 # N_BOL N_EOL N_EMPTY
        __fpga_rx_perr(p, 32) # "nothing to repeat"
        return 0
      end
      greedy = true
      if __fpga_rx_at_end(p) == false && __fpga_rx_peek(p) == 63 # ?
        __fpga_rx_next(p)
        greedy = false
      elsif braces == false && __fpga_rx_at_end(p) == false && __fpga_rx_peek(p) == 43 # + (X{n,m}+ is (?:X{n,m})+ in Ruby)
        __fpga_rx_next(p)
        if t == 1 || t == 2 || t == 3 # N_CHAR N_ANY N_CLASS
          atom = __fpga_rx_possessive_char_rep(p, atom, min, max)
          return 0 if __fpga_ld32(p + 100) > 0
          next
        end
      end
      atom = __fpga_rx_node_new(p, 6, atom, greedy ? 1 : 0, min, max) # N_REP
      return 0 if __fpga_ld32(p + 100) > 0
    end
  end

  # 右に傾いた鎖に足す。root と tail は 2 語の番地 (root, tail)
  # C: picoruby-regexp/lib/regex_engine.c chain_append
  def __fpga_rx_chain_append(p, t, rt, item)
    root = __fpga_int32(__fpga_ld32(rt))
    tail = __fpga_int32(__fpga_ld32(rt + 4))
    if root < 0
      __fpga_st32(rt, item)
    elsif tail < 0
      k = __fpga_rx_node_new(p, t, root, item, 0, 0)
      __fpga_st32(rt, k)
      __fpga_st32(rt + 4, k)
    else
      last = __fpga_ld32(__fpga_rx_nd(p, tail) + 8) # node_new may move p->nodes: read before, index after
      c = __fpga_rx_node_new(p, t, last, item, 0, 0)
      return false if __fpga_ld32(p + 100) > 0
      __fpga_st32(__fpga_rx_nd(p, tail) + 8, c)
      __fpga_st32(rt + 4, c)
    end
    __fpga_ld32(p + 100) == 0
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_cat
  def __fpga_rx_parse_cat(p, depth)
    rt = __fpga_temp_alloc(8) # int root, tail (D84)
    __fpga_st32(rt, 4294967295)
    __fpga_st32(rt + 4, 4294967295)
    while true
      __fpga_rx_skip_extended(p)
      break if __fpga_rx_at_end(p) || __fpga_ld32(p + 100) > 0
      c = __fpga_rx_peek(p)
      break if c == 124 || c == 41 # | )
      r = __fpga_rx_parse_repeat(p, depth)
      return 0 if __fpga_ld32(p + 100) > 0
      return 0 unless __fpga_rx_chain_append(p, 4, rt, r) # N_CAT
    end
    root = __fpga_int32(__fpga_ld32(rt))
    root < 0 ? __fpga_rx_node_new(p, 0, 0, 0, 0, 0) : root
  end

  # C: picoruby-regexp/lib/regex_engine.c parse_alt
  def __fpga_rx_parse_alt(p, depth)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    if depth > 64
      __fpga_rx_perr(p, 36) # "groups nested too deep"
      return 0
    end
    rt = __fpga_temp_alloc(8) # int root, tail (D84)
    __fpga_st32(rt, 4294967295)
    __fpga_st32(rt + 4, 4294967295)
    first = __fpga_rx_parse_cat(p, depth)
    return 0 if __fpga_ld32(p + 100) > 0
    __fpga_rx_chain_append(p, 5, rt, first) # N_ALT
    while __fpga_rx_at_end(p) == false && __fpga_ld32(p + 100) == 0 && __fpga_rx_peek(p) == 124 # |
      __fpga_rx_next(p)
      right = __fpga_rx_parse_cat(p, depth)
      return 0 if __fpga_ld32(p + 100) > 0
      return 0 unless __fpga_rx_chain_append(p, 5, rt, right)
    end
    __fpga_int32(__fpga_ld32(rt))
  end

  # ================================================================ Code generation: AST -> program words

  # C: picoruby-regexp/lib/regex_engine.c emit
  def __fpga_rx_emit(g, op, x, y)
    return 0 if __fpga_ld32(g + 12) > 0 # err
    return 0 unless __fpga_rx_grow(g, g + 8, __fpga_ld32(g + 4) + 1, 12, 2048, g + 12, 3) # RX_MAX_INST "program too large"
    n = __fpga_ld32(g + 4)
    i = __fpga_ld32(g) + 12 * n
    __fpga_st32(i, op)
    __fpga_st32(i + 4, x)
    __fpga_st32(i + 8, y)
    __fpga_st32(g + 4, n + 1)
    n
  end

  # C: picoruby-regexp/lib/regex_engine.c patch
  def __fpga_rx_patch(g, at, slot, target)
    return if __fpga_ld32(g + 12) > 0
    __fpga_st32(__fpga_ld32(g) + 12 * at + 4 * slot, target)
  end

  # C: picoruby-regexp/lib/regex_engine.c gen_star
  def __fpga_rx_gen_star(g, p, body, greedy)
    l1 = __fpga_rx_emit(g, 4, 0, 0) # OP_SPLIT
    l2 = __fpga_ld32(g + 4)
    __fpga_rx_gen(g, p, body)
    __fpga_rx_emit(g, 5, l1, 0) # OP_JMP
    l3 = __fpga_ld32(g + 4)
    if greedy
      __fpga_rx_patch(g, l1, 1, l2)
      __fpga_rx_patch(g, l1, 2, l3)
    else
      __fpga_rx_patch(g, l1, 1, l3)
      __fpga_rx_patch(g, l1, 2, l2)
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c gen_optional
  def __fpga_rx_gen_optional(g, p, body, nopt, greedy)
    chain = 4294967295 # RX_NONE
    i = 0
    while i < nopt
      chain = __fpga_rx_emit(g, 4, 0, chain) # OP_SPLIT
      __fpga_rx_gen(g, p, body)
      i += 1
    end
    return if __fpga_ld32(g + 12) > 0
    e = __fpga_ld32(g + 4)
    while (chain == 4294967295) == false
      at = chain
      chain = __fpga_ld32(__fpga_ld32(g) + 12 * at + 8)
      next_inst = at + 1
      if greedy
        __fpga_rx_patch(g, at, 1, next_inst)
        __fpga_rx_patch(g, at, 2, e)
      else
        __fpga_rx_patch(g, at, 1, e)
        __fpga_rx_patch(g, at, 2, next_inst)
      end
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c emits_nothing
  def __fpga_rx_emits_nothing(p, n)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    while true
      nd = __fpga_rx_nd(p, n)
      t = __fpga_ld32(nd)
      if t == 0 # N_EMPTY
        return true
      elsif t == 4 # N_CAT
        return false unless __fpga_rx_emits_nothing(p, __fpga_int32(__fpga_ld32(nd + 4)))
        n = __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 8))
      elsif t == 7 # N_GROUP
        return false unless __fpga_ld32(nd + 12) == 0
        n = __fpga_int32(__fpga_ld32(nd + 4))
      elsif t == 6 # N_REP
        return true if __fpga_ld32(nd + 16) == 0
        n = __fpga_int32(__fpga_ld32(nd + 4))
      else
        return false
      end
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c gen
  def __fpga_rx_gen(g, p, n)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    return if __fpga_ld32(g + 12) > 0
    d = __fpga_ld32(g + 16) + 1
    __fpga_st32(g + 16, d)
    if d > 260 # RX_MAX_GEN_DEPTH
      __fpga_st32(g + 12, 37) # "pattern nested too deep"
    else
      __fpga_rx_gen_node(g, p, n)
    end
    __fpga_st32(g + 16, __fpga_ld32(g + 16) - 1)
  end

  # C: picoruby-regexp/lib/regex_engine.c gen_node
  def __fpga_rx_gen_node(g, p, n)
    jmps = 4294967295 # RX_NONE
    while true
      return if __fpga_ld32(g + 12) > 0
      nd = __fpga_rx_nd(p, n)
      t = __fpga_ld32(nd)
      if t == 4 # N_CAT
        __fpga_rx_gen(g, p, __fpga_int32(__fpga_ld32(nd + 4)))
        n = __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 8))
        next
      end
      if t == 5 # N_ALT
        split = __fpga_rx_emit(g, 4, 0, 0) # OP_SPLIT
        l1 = __fpga_ld32(g + 4)
        __fpga_rx_gen(g, p, __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 4)))
        jmps = __fpga_rx_emit(g, 5, jmps, 0) # OP_JMP
        __fpga_rx_patch(g, split, 1, l1)
        __fpga_rx_patch(g, split, 2, __fpga_ld32(g + 4))
        n = __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 8))
        next
      end
      x = __fpga_ld32(nd + 12)
      y = __fpga_ld32(nd + 16)
      if t == 1 # N_CHAR
        __fpga_rx_emit(g, 1, x, y) # OP_CHAR
      elsif t == 2 # N_ANY
        __fpga_rx_emit(g, 2, 0, y) # OP_ANY
      elsif t == 3 # N_CLASS
        __fpga_rx_emit(g, 3, x, y) # OP_CLASS
      elsif t == 8 # N_BOL
        __fpga_rx_emit(g, 7, x, 0) # OP_BOL
      elsif t == 9 # N_EOL
        __fpga_rx_emit(g, 8, x, 0) # OP_EOL
      elsif t == 10 # N_WORDB
        __fpga_rx_emit(g, 9, 0, 0) # OP_WORDB
      elsif t == 11 # N_NWORDB
        __fpga_rx_emit(g, 10, 0, 0) # OP_NWORDB
      elsif t == 14 # N_BREF
        __fpga_rx_emit(g, 15, x, __fpga_ld32(nd + 4)) # OP_BREF
      elsif t == 7 # N_GROUP
        # A copy of the group inside itself (a recursive \g<n>) ends before the enclosing one
        if x == 0 || __fpga_and(__fpga_ld32(g + 28), __fpga_shl(1, x)) > 0
          __fpga_rx_gen(g, p, __fpga_int32(__fpga_ld32(nd + 4)))
        else
          __fpga_st32(g + 28, __fpga_or(__fpga_ld32(g + 28), __fpga_shl(1, x)))
          __fpga_rx_emit(g, 6, 2 * x, 0) # OP_SAVE
          __fpga_rx_gen(g, p, __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 4)))
          __fpga_rx_emit(g, 6, 2 * x + 1, 0)
          __fpga_st32(g + 28, __fpga_and(__fpga_ld32(g + 28), __fpga_xor(__fpga_shl(1, x), 4294967295)))
        end
      elsif t == 6 # N_REP
        a = __fpga_int32(__fpga_ld32(nd + 4))
        unless __fpga_rx_emits_nothing(p, a)
          greedy = (__fpga_ld32(nd + 8) == 0) == false
          min = __fpga_int32(x)
          max = __fpga_int32(y)
          i = 0
          while i < min
            __fpga_rx_gen(g, p, a)
            i += 1
          end
          if max < 0
            __fpga_rx_gen_star(g, p, a, greedy)
          else
            __fpga_rx_gen_optional(g, p, a, max - min, greedy)
          end
        end
      elsif t == 13 # N_CALL: the group written out again, unrolled call_max deep
        cd = __fpga_ld32(g + 20)
        if cd >= __fpga_ld32(g + 24)
          __fpga_rx_emit(g, 14, 0, 0) # OP_DEEP
        else
          __fpga_st32(g + 20, cd + 1)
          __fpga_rx_gen(g, p, __fpga_int32(__fpga_ld32(nd + 4)))
          __fpga_st32(g + 20, __fpga_ld32(g + 20) - 1)
        end
      elsif t == 12 # N_LOOK
        ld = __fpga_ld32(g + 36) + 1
        __fpga_st32(g + 36, ld)
        if ld > 4 # RX_MAX_LOOK_DEPTH
          __fpga_st32(g + 12, 21) # "lookaround nested too deep"
        else
          __fpga_st32(g + 40, ld) if ld > __fpga_ld32(g + 40)
          __fpga_st32(g + 32, __fpga_ld32(g + 32) + 1) # nlook
          look = __fpga_rx_emit(g, 11, 0, x) # OP_LOOK
          over = __fpga_rx_emit(g, 5, 0, 0) # OP_JMP
          body = __fpga_ld32(g + 4)
          __fpga_rx_patch(g, look, 1, body)
          __fpga_rx_gen(g, p, __fpga_int32(__fpga_ld32(__fpga_rx_nd(p, n) + 4)))
          __fpga_rx_emit(g, 12, 0, 0) # OP_LMATCH
          __fpga_rx_patch(g, over, 1, __fpga_ld32(g + 4))
          __fpga_st32(g + 36, __fpga_ld32(g + 36) - 1)
          if __fpga_ld32(g + 12) == 0
            code = __fpga_ld32(g)
            k = body
            while k < __fpga_ld32(g + 4)
              if __fpga_ld32(code + 12 * k) == 6 # OP_SAVE
                __fpga_st32(code + 12 * look + 8, __fpga_or(__fpga_ld32(code + 12 * look + 8), 4)) # RX_LOOK_CAPS
                break
              end
              k += 1
            end
          end
        end
      end
      break
    end
    return if __fpga_ld32(g + 12) > 0
    e = __fpga_ld32(g + 4)
    while (jmps == 4294967295) == false
      at = jmps
      jmps = __fpga_ld32(__fpga_ld32(g) + 12 * at + 4)
      __fpga_rx_patch(g, at, 1, e)
    end
  end

  # ---- the whole compile: pattern + flags -> program words

  # 型と誤り: [prog (0 は誤り), nwords, err (番号), err_at] (C は *nwords *err *err_at)
  # C: picoruby-regexp/lib/regex_engine.c regex_compile_words
  def __fpga_regex_compile_words(src, len, flags)
    p = __fpga_temp_alloc(108) # rx_parser p (D84)
    __fpga_memzero(p, 108)
    flags = __fpga_and(flags, -17) # ~REGEX_HAS_HIGH: the compiler's to set, below
    __fpga_st32(p, src)
    __fpga_st32(p + 4, len)
    __fpga_st32(p + 88, flags)
    __fpga_st32(p + 92, __fpga_and(flags, 8) > 0 ? 1 : 0) # REGEX_BYTES
    __fpga_st32(p + 52, 1) # ngroups
    err = 0
    err_at = 0
    nwords = 0

    root = __fpga_rx_parse_alt(p, 0)
    __fpga_rx_perr(p, 31) if __fpga_ld32(p + 100) == 0 && __fpga_rx_at_end(p) == false # "unmatched )"
    nnamed = __fpga_ld32(p + 48)
    if __fpga_ld32(p + 100) == 0 && (nnamed > 0 ? nnamed + 1 : __fpga_ld32(p + 52)) > 16 # RX_MAX_GROUPS
      __fpga_st32(p + 100, 30) # "too many groups"
      __fpga_st32(p + 104, nnamed > 0 ? __fpga_ld32(p + 64) : __fpga_ld32(p + 60))
    end
    __fpga_rx_renumber_groups(p) if __fpga_ld32(p + 100) == 0 && nnamed > 0
    __fpga_rx_resolve_calls(p, root) if __fpga_ld32(p + 100) == 0
    __fpga_rx_resolve_brefs(p) if __fpga_ld32(p + 100) == 0 && __fpga_ld32(p + 76) > 0

    g = __fpga_temp_alloc(48) # rx_gen g (D84)
    __fpga_memzero(g, 48)
    prog = 0
    if __fpga_ld32(p + 100) == 0
      # Each level of recursion a call is unrolled to copies the group again; when that outgrows the
      # program, the C stack or the lookaround nesting, settle for fewer
      __fpga_st32(g + 24, 8) # RX_MAX_CALL_DEPTH
      while true
        __fpga_rx_emit(g, 6, 0, 0) # OP_SAVE
        __fpga_rx_gen(g, p, root)
        __fpga_rx_emit(g, 6, 1, 0)
        __fpga_rx_emit(g, 13, 0, 0) # OP_MATCH
        ge = __fpga_ld32(g + 12)
        break if ge == 0 || __fpga_ld32(p + 56) == 0 || __fpga_ld32(g + 24) <= 1 || (ge == 3 || ge == 37 || ge == 21) == false
        __fpga_st32(g + 12, 0)
        __fpga_st32(g + 4, 0)
        __fpga_st32(g + 16, 0)
        __fpga_st32(g + 20, 0)
        __fpga_st32(g + 28, 0)
        __fpga_st32(g + 32, 0)
        __fpga_st32(g + 36, 0)
        __fpga_st32(g + 40, 0)
        __fpga_st32(g + 24, __fpga_ld32(g + 24) - 1)
      end
      err = __fpga_ld32(g + 12)
    else
      err = __fpga_ld32(p + 100)
      err_at = __fpga_ld32(p + 104)
    end

    # the name table: a count, then [group, length, name bytes] per named group, padded to whole words
    names = __fpga_ld32(p + 36)
    nnames = __fpga_ld32(p + 40)
    name_words = 0
    if __fpga_ld32(p + 48) > 0
      name_words = 1
      i = 0
      while i < nnames
        name_words += 2 + (__fpga_ld8(names + i + 1) + 3) / 4
        i += 2 + __fpga_ld8(names + i + 1)
      end
    end
    ninst = __fpga_ld32(g + 4)
    ncls = __fpga_ld32(p + 28)
    words = 9 + 3 * ninst + ncls + name_words # H_WORDS
    if err == 0
      prog = __fpga_regex_malloc(words * 4)
      if prog == 0
        err = 1 # "out of memory"
        err_at = 0
      end
    end
    if prog > 0
      __fpga_st32(prog, ninst) # H_NINST
      __fpga_st32(prog + 4, 2 * __fpga_ld32(p + 52)) # H_NSAVE
      __fpga_st32(prog + 8, __fpga_or(flags, __fpga_ld32(p + 96) > 0 ? 16 : 0)) # H_FLAGS REGEX_HAS_HIGH
      __fpga_st32(prog + 12, 9 + 3 * ninst) # H_CLASS_OFF
      __fpga_st32(prog + 16, __fpga_ld32(g + 32)) # H_NLOOK
      __fpga_st32(prog + 20, __fpga_ld32(g + 40)) # H_LOOK_DEPTH
      __fpga_st32(prog + 24, __fpga_rx_starts_with_bol(p, root) ? 1 : 0) # H_ANCHORED
      __fpga_st32(prog + 28, 0) # H_NAMES_OFF
      __fpga_st32(prog + 32, 0) # H_BACKTRACK
      i = 0
      while i < __fpga_ld32(p + 16) # a pattern with a backreference runs on the backtracker
        if __fpga_ld32(__fpga_rx_nd(p, i)) == 14 # N_BREF
          __fpga_st32(prog + 32, 1)
          break
        end
        i += 1
      end
      __fpga_copy(prog + 36, __fpga_ld32(g), 12 * ninst)
      __fpga_copy(prog + (9 + 3 * ninst) * 4, __fpga_ld32(p + 24), ncls * 4) if ncls > 0
      if name_words > 0
        t = prog + (words - name_words) * 4
        __fpga_st32(prog + 28, words - name_words)
        __fpga_st32(t, __fpga_ld32(p + 48))
        t += 4
        i = 0
        while i < nnames
          n = __fpga_ld8(names + i + 1)
          __fpga_st32(t, __fpga_ld8(names + i))
          __fpga_st32(t + 4, n)
          t += 8
          __fpga_memzero(t, ((n + 3) / 4) * 4)
          __fpga_copy(t, names + i + 2, n)
          t += ((n + 3) / 4) * 4
          i += 2 + n
        end
      end
      nwords = words
    end
    __fpga_regex_free(__fpga_ld32(g))
    __fpga_regex_free(__fpga_ld32(p + 12))
    __fpga_regex_free(__fpga_ld32(p + 24))
    __fpga_regex_free(names)
    [prog, nwords, err, err_at]
  end

  # group の名前の番地 (長さは __fpga_regex_group_name_len)。無ければ 0
  # C: picoruby-regexp/lib/regex_engine.c regex_group_name
  def __fpga_regex_group_name(prog, group)
    t = __fpga_rx_group_name_entry(prog, group)
    t == 0 ? 0 : t + 8
  end

  # C: picoruby-regexp/lib/regex_engine.c regex_group_name
  def __fpga_regex_group_name_len(prog, group)
    __fpga_ld32(__fpga_rx_group_name_entry(prog, group) + 4)
  end

  # 名前の表の group の行の番地 (0 は無し)
  # C: picoruby-regexp/lib/regex_engine.c regex_group_name
  def __fpga_rx_group_name_entry(prog, group)
    off = __fpga_ld32(prog + 28) # H_NAMES_OFF
    return 0 if off == 0
    t = prog + off * 4
    n = __fpga_ld32(t)
    t += 4
    i = 0
    while i < n
      l = __fpga_ld32(t + 4)
      return t if __fpga_ld32(t) == group
      t += 8 + ((l + 3) / 4) * 4
      i += 1
    end
    0
  end

  # ================================================================ The Pike VM

  # 位置 pos の単位 (C の step の戻り値。幅は __fpga_rx_step_w)
  # C: picoruby-regexp/lib/regex_engine.c step
  def __fpga_rx_step_c(sh, pos)
    s = __fpga_ld32(sh + 24)
    return __fpga_ld8(s + pos) if __fpga_ld32(sh + 44) > 0 # bytes
    __fpga_rx_utf8_decode(s + pos, __fpga_ld32(sh + 28) - pos)
  end

  # C: picoruby-regexp/lib/regex_engine.c step
  def __fpga_rx_step_w(sh, pos)
    return 1 if __fpga_ld32(sh + 44) > 0
    __fpga_rx_utf8_width(__fpga_ld32(sh + 24) + pos, __fpga_ld32(sh + 28) - pos)
  end

  # C: picoruby-regexp/lib/regex_engine.c anchor_holds
  def __fpga_rx_anchor_holds(sh, at, pos)
    s = __fpga_ld32(sh + 24)
    len = __fpga_ld32(sh + 28)
    return pos == 0 || (pos < len && __fpga_ld8(s + pos - 1) == 10) if at == 0 # RX_AT_LINE_BEGIN
    return pos == 0 if at == 1 # RX_AT_BEGIN
    return pos == __fpga_ld32(sh + 32) if at == 2 # RX_AT_SEARCH
    return pos == len || __fpga_ld8(s + pos) == 10 if at == 3 # RX_AT_LINE_END
    return pos == len if at == 4 # RX_AT_END
    return pos == len || (pos + 1 == len && __fpga_ld8(s + pos) == 10) if at == 5 # RX_AT_END_NL
    false
  end

  # C: picoruby-regexp/lib/regex_engine.c class_has
  def __fpga_rx_class_has(c, ch)
    n = __fpga_ld32(c + 4)
    r = c + 8
    i = 0
    while i < n
      return true if ch >= __fpga_ld32(r + 8 * i) && ch <= __fpga_ld32(r + 8 * i + 4)
      i += 1
    end
    false
  end

  # C: picoruby-regexp/lib/regex_engine.c class_match
  def __fpga_rx_class_match(sh, off, flags, ch)
    c = __fpga_ld32(sh + 4) + off * 4
    hit = __fpga_rx_class_has(c, ch)
    if hit == false && __fpga_and(flags, 1) > 0 # RX_ICASE
      f = __fpga_rx_fold(ch)
      u = __fpga_rx_unfold(ch)
      hit = ((f == ch) == false && __fpga_rx_class_has(c, f)) || ((u == ch) == false && __fpga_rx_class_has(c, u))
    end
    __fpga_ld32(c) > 0 ? hit == false : hit
  end

  # C: picoruby-regexp/lib/regex_engine.c word_byte
  def __fpga_rx_word_byte(b)
    (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 95
  end

  # C: picoruby-regexp/lib/regex_engine.c at_word_boundary
  def __fpga_rx_at_word_boundary(sh, pos)
    s = __fpga_ld32(sh + 24)
    before = pos > 0 && __fpga_rx_word_byte(__fpga_ld8(s + pos - 1))
    after = pos < __fpga_ld32(sh + 28) && __fpga_rx_word_byte(__fpga_ld8(s + pos))
    (before == after) == false
  end

  # C: picoruby-regexp/lib/regex_engine.c back_chars
  def __fpga_rx_back_chars(sh, pos, n)
    return pos > n ? pos - n : 0 if __fpga_ld32(sh + 44) > 0
    s = __fpga_ld32(sh + 24)
    while n > 0 && pos > 0
      n -= 1
      pos -= 1
      pos -= 1 while pos > 0 && __fpga_and(__fpga_ld8(s + pos), 192) == 128
    end
    pos
  end

  # C: picoruby-regexp/lib/regex_engine.c look_test
  def __fpga_rx_look_test(vm, i, pos)
    sh = __fpga_ld32(vm)
    body = __fpga_ld32(i + 4)
    y = __fpga_ld32(i + 8)
    neg = __fpga_and(y, 1) > 0 # RX_LOOK_NEG
    first_only = neg || __fpga_and(y, 4) == 0 # RX_LOOK_CAPS
    if __fpga_and(y, 2) > 0 # RX_LOOK_BEHIND
      from = __fpga_rx_back_chars(sh, pos, __fpga_shr(y, 3))
      hit = __fpga_rx_run(sh, __fpga_ld32(vm + 4) + 1, body, from, pos, false, __fpga_ld32(vm + 48), __fpga_ld32(vm + 52), first_only)
    else
      hit = __fpga_rx_run(sh, __fpga_ld32(vm + 4) + 1, body, pos, 4294967295, true, __fpga_ld32(vm + 48), __fpga_ld32(vm + 52), first_only)
    end
    (hit == neg) == false
  end

  # epsilon の辺を辿り、命令を消費するものを優先の順に l へ。stack は 2 語ずつ: (pc, RX_EXPLORE) か (slot, old)
  # C: picoruby-regexp/lib/regex_engine.c addthread
  def __fpga_rx_addthread(vm, l, pc0, pos)
    sh = __fpga_ld32(vm)
    code = __fpga_ld32(sh)
    nsave = __fpga_ld32(sh + 12)
    work = __fpga_ld32(vm + 48)
    stack = __fpga_ld32(vm + 56)
    mark = __fpga_ld32(l + 12)
    gen = __fpga_ld32(l + 16)
    sp = stack
    __fpga_st32(sp, pc0)
    __fpga_st32(sp + 4, 4294967294) # RX_EXPLORE
    sp += 8
    while sp > stack
      sp -= 8
      x = __fpga_ld32(sp)
      y = __fpga_ld32(sp + 4)
      unless y == 4294967294
        __fpga_st32(work + 4 * x, y)
        next
      end
      pc = x
      next if __fpga_ld32(mark + 4 * pc) == gen
      __fpga_st32(mark + 4 * pc, gen)
      i = code + 12 * pc
      op = __fpga_ld32(i)
      if op == 5 # OP_JMP
        __fpga_st32(sp, __fpga_ld32(i + 4))
        __fpga_st32(sp + 4, 4294967294)
        sp += 8
      elsif op == 4 # OP_SPLIT: push second first so the preferred branch is explored first
        __fpga_st32(sp, __fpga_ld32(i + 8))
        __fpga_st32(sp + 4, 4294967294)
        __fpga_st32(sp + 8, __fpga_ld32(i + 4))
        __fpga_st32(sp + 12, 4294967294)
        sp += 16
      elsif op == 6 # OP_SAVE
        slot = __fpga_ld32(i + 4)
        __fpga_st32(sp, slot)
        __fpga_st32(sp + 4, __fpga_ld32(work + 4 * slot))
        __fpga_st32(work + 4 * slot, pos)
        __fpga_st32(sp + 8, pc + 1)
        __fpga_st32(sp + 12, 4294967294)
        sp += 16
      elsif op == 7 || op == 8 # OP_BOL OP_EOL
        if __fpga_rx_anchor_holds(sh, __fpga_ld32(i + 4), pos)
          __fpga_st32(sp, pc + 1)
          __fpga_st32(sp + 4, 4294967294)
          sp += 8
        end
      elsif op == 9 # OP_WORDB
        if __fpga_rx_at_word_boundary(sh, pos)
          __fpga_st32(sp, pc + 1)
          __fpga_st32(sp + 4, 4294967294)
          sp += 8
        end
      elsif op == 10 # OP_NWORDB
        unless __fpga_rx_at_word_boundary(sh, pos)
          __fpga_st32(sp, pc + 1)
          __fpga_st32(sp + 4, 4294967294)
          sp += 8
        end
      elsif op == 11 # OP_LOOK
        if __fpga_rx_look_test(vm, i, pos)
          y2 = __fpga_ld32(i + 8)
          if __fpga_and(y2, 1) == 0 && __fpga_and(y2, 4) > 0 # take the body's captures, restorable like a SAVE
            lout = __fpga_ld32(vm + 52)
            k = 0
            while k < nsave
              lv = __fpga_ld32(lout + 4 * k)
              wv = __fpga_ld32(work + 4 * k)
              unless lv == wv
                __fpga_st32(sp, k)
                __fpga_st32(sp + 4, wv)
                sp += 8
                __fpga_st32(work + 4 * k, lv)
              end
              k += 1
            end
          end
          __fpga_st32(sp, pc + 1)
          __fpga_st32(sp + 4, 4294967294)
          sp += 8
        end
      else
        ln = __fpga_ld32(l)
        __fpga_st32(__fpga_ld32(l + 4) + 4 * ln, pc)
        __fpga_copy(__fpga_ld32(l + 8) + 4 * ln * nsave, work, 4 * nsave)
        __fpga_st32(l, ln + 1)
      end
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c list_init
  def __fpga_rx_list_init(l, scratch, ninst, nsave)
    __fpga_st32(l, 0)
    __fpga_st32(l + 4, scratch)
    __fpga_st32(l + 8, scratch + 4 * ninst)
    mark = scratch + 4 * (ninst + ninst * nsave)
    __fpga_st32(l + 12, mark)
    __fpga_memzero(mark, 4 * ninst)
    __fpga_st32(l + 16, 0)
    mark + 4 * ninst
  end

  # C: picoruby-regexp/lib/regex_engine.c level_words
  def __fpga_rx_level_words(ninst, nsave, nlook)
    2 * (ninst + ninst * nsave + ninst) + 2 * nsave + 2 * (2 * ninst + 2 + nlook * nsave)
  end

  # C: picoruby-regexp/lib/regex_engine.c regex_scratch_words
  def __fpga_regex_scratch_words(prog)
    ninst = __fpga_ld32(prog)
    nsave = __fpga_ld32(prog + 4)
    if __fpga_ld32(prog + 32) > 0 # H_BACKTRACK
      return 1 + nsave + ninst + nsave * (1 + __fpga_ld32(prog + 20))
    end
    1 + __fpga_rx_level_words(ninst, nsave, __fpga_ld32(prog + 16)) * (1 + __fpga_ld32(prog + 20))
  end

  # 走り 1 つ (本体か lookaround の下の走り)。vm の構造体は __fpga_rx_exec_at が深さごとに用意したもの
  # C: picoruby-regexp/lib/regex_engine.c run
  def __fpga_rx_run(sh, depth, pc0, start, end_at, anchored, init, out, first_only)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    vm = __fpga_ld32(sh + 48 + 4 * depth) # rx_vm vm (D84: exec の時に深さごとに)
    ninst = __fpga_ld32(sh + 8)
    nsave = __fpga_ld32(sh + 12)
    code = __fpga_ld32(sh)
    __fpga_st32(vm, sh)
    __fpga_st32(vm + 4, depth)
    __fpga_st32(vm + 64, end_at)
    sp = __fpga_ld32(sh + 36) + 4 * depth * __fpga_ld32(sh + 40)
    sp = __fpga_rx_list_init(vm + 8, sp, ninst, nsave)
    sp = __fpga_rx_list_init(vm + 28, sp, ninst, nsave)
    __fpga_st32(vm + 48, sp)
    work = sp
    sp += 4 * nsave
    __fpga_st32(vm + 52, sp)
    sp += 4 * nsave
    __fpga_st32(vm + 56, sp)
    vgen = 0

    len = __fpga_ld32(sh + 28)
    clist = vm + 8
    nlist = vm + 28
    matched = false
    pos = start
    vgen += 1
    __fpga_st32(clist + 16, vgen)
    __fpga_st32(clist, 0)

    while true
      if matched == false && (anchored == false || pos == start)
        # a fresh attempt at this position, below every thread that started earlier
        __fpga_copy(work, init, 4 * nsave)
        __fpga_rx_addthread(vm, clist, pc0, pos)
      end
      # no thread is alive: done, unless a later start may still pass an assertion that failed here
      break if __fpga_ld32(clist) == 0 && (matched || anchored || pos >= len)

      c = 0
      w = 0
      if pos < len
        c = __fpga_rx_step_c(sh, pos)
        w = __fpga_rx_step_w(sh, pos)
      end

      vgen += 1
      __fpga_st32(nlist + 16, vgen)
      __fpga_st32(nlist, 0)
      cn = __fpga_ld32(clist)
      cpc = __fpga_ld32(clist + 4)
      ccaps = __fpga_ld32(clist + 8)
      t = 0
      while t < cn
        pc = __fpga_ld32(cpc + 4 * t)
        i = code + 12 * pc
        caps = ccaps + 4 * t * nsave
        stepped = false
        op = __fpga_ld32(i)
        if op == 1 # OP_CHAR
          x = __fpga_ld32(i + 4)
          stepped = pos < len && (c == x || (__fpga_and(__fpga_ld32(i + 8), 1) > 0 && __fpga_rx_fold(c) == __fpga_rx_fold(x)))
        elsif op == 2 # OP_ANY
          stepped = pos < len && (__fpga_and(__fpga_ld32(i + 8), 2) > 0 || (c == 10) == false) # RX_DOTALL
        elsif op == 3 # OP_CLASS
          stepped = pos < len && __fpga_rx_class_match(sh, __fpga_ld32(i + 4), __fpga_ld32(i + 8), c)
        elsif op == 14 # OP_DEEP: a recursive call went deeper than it was unrolled
          __fpga_st32(__fpga_ld32(sh + 20), 1) # RX_ERR_DEEP
        elsif op == 12 || op == 13 # OP_LMATCH OP_MATCH
          if op == 13 || end_at == 4294967295 || pos == end_at
            __fpga_copy(out, caps, 4 * nsave)
            matched = true
            t = cn # lower-priority threads can only produce worse matches
          end
        end
        break if matched && first_only
        if stepped
          __fpga_copy(work, caps, 4 * nsave)
          __fpga_rx_addthread(vm, nlist, pc + 1, pos + w)
        end
        t += 1
      end
      break if matched && first_only
      tmp = clist
      clist = nlist
      nlist = tmp
      # at the end of the subject, or of a lookbehind's window, the step above ran with no character
      break if pos >= len || pos >= end_at
      pos += w
    end
    matched
  end

  # ---- the backtracker

  # C: picoruby-regexp/lib/regex_engine.c bt_push
  def __fpga_rx_bt_push(bt, type, a, b)
    sp = __fpga_ld32(bt + 20)
    cap = __fpga_ld32(bt + 24)
    if sp == cap
      if cap >= 1048576 # RX_BT_MAX_STACK
        __fpga_st32(bt + 32, 2) # RX_ERR_LIMIT
        return false
      end
      cap = cap > 0 ? 2 * cap : 64
      cap = 1048576 if cap > 1048576
      n = __fpga_regex_realloc(__fpga_ld32(bt + 16), 12 * cap)
      if n == 0
        __fpga_st32(bt + 32, 3) # RX_ERR_NOMEM
        return false
      end
      __fpga_st32(bt + 16, n)
      __fpga_st32(bt + 24, cap)
    end
    e = __fpga_ld32(bt + 16) + 12 * sp
    __fpga_st32(bt + 20, sp + 1)
    __fpga_st32(e, type)
    __fpga_st32(e + 4, a)
    __fpga_st32(e + 8, b)
    true
  end

  # base まで戻る (捕まえと SPLIT の位置を戻しながら)。分かれ道があれば真で、C の *pc と *pos は今取り出した枠 stk + 12 * sp の 2 語目と 3 語目に残る。
  # Array で返すと、探索が終わるまで arena に残り、戻った数だけヒープを使う
  # C: picoruby-regexp/lib/regex_engine.c bt_backtrack
  def __fpga_rx_bt_backtrack(bt, base)
    while __fpga_ld32(bt + 20) > base
      sp = __fpga_ld32(bt + 20) - 1
      __fpga_st32(bt + 20, sp)
      e = __fpga_ld32(bt + 16) + 12 * sp
      t = __fpga_ld32(e)
      if t == 1 # RX_BT_CAP
        __fpga_st32(__fpga_ld32(bt + 4) + 4 * __fpga_ld32(e + 4), __fpga_ld32(e + 8))
      elsif t == 2 # RX_BT_VISIT
        __fpga_st32(__fpga_ld32(bt + 8) + 4 * __fpga_ld32(e + 4), __fpga_ld32(e + 8))
      else
        return true
      end
    end
    false
  end

  # C: picoruby-regexp/lib/regex_engine.c bt_unwind
  def __fpga_rx_bt_unwind(bt, base)
    while __fpga_rx_bt_backtrack(bt, base)
    end
  end

  # group g の文字が pos にあるか。あればその長さ、無ければ -1 (C は bool と *w)
  # C: picoruby-regexp/lib/regex_engine.c bt_bref
  def __fpga_rx_bt_bref(bt, g, flags, pos)
    sh = __fpga_ld32(bt)
    s = __fpga_ld32(sh + 24)
    len = __fpga_ld32(sh + 28)
    work = __fpga_ld32(bt + 4)
    b = __fpga_int32(__fpga_ld32(work + 8 * g))
    e = __fpga_int32(__fpga_ld32(work + 8 * g + 4))
    return -1 if b < 0 || e < 0 || e < b
    n = e - b
    if __fpga_and(flags, 1) == 0 # RX_ICASE
      return -1 if pos + n > len || (__fpga_memcmp(s + pos, s + b, n) == 0) == false
      return n
    end
    i = b
    j = pos
    while i < e
      return -1 if j >= len
      ci = __fpga_rx_step_c(sh, i)
      wi = __fpga_rx_step_w(sh, i)
      cj = __fpga_rx_step_c(sh, j)
      wj = __fpga_rx_step_w(sh, j)
      return -1 if (ci == cj) == false && (__fpga_rx_fold(ci) == __fpga_rx_fold(cj)) == false
      i += wi
      j += wj
    end
    j - pos
  end

  # LOOK の判定: 1、0、誤りは -1
  # C: picoruby-regexp/lib/regex_engine.c bt_look
  def __fpga_rx_bt_look(bt, depth, i, pos)
    sh = __fpga_ld32(bt)
    body = __fpga_ld32(i + 4)
    y = __fpga_ld32(i + 8)
    neg = __fpga_and(y, 1) > 0
    nsave = __fpga_ld32(sh + 12)
    lout = __fpga_ld32(bt + 12) + 4 * depth * nsave
    base = __fpga_ld32(bt + 20)
    if __fpga_and(y, 2) > 0 # RX_LOOK_BEHIND
      from = __fpga_rx_back_chars(sh, pos, __fpga_shr(y, 3))
      while true
        r = __fpga_rx_bt_match(bt, depth + 1, body, from, pos)
        break if (r == 0) == false || from >= pos
        from += __fpga_rx_step_w(sh, from)
      end
    else
      r = __fpga_rx_bt_match(bt, depth + 1, body, pos, 4294967295)
    end
    return -1 if r < 0
    if r > 0
      __fpga_copy(lout, __fpga_ld32(bt + 4), 4 * nsave)
      __fpga_rx_bt_unwind(bt, base)
    end
    ((r == 0) == false) == neg ? 0 : 1
  end

  # 1 回の試み: 1 は MATCH、0 は全部戻した、-1 は誤り
  # C: picoruby-regexp/lib/regex_engine.c bt_match
  def __fpga_rx_bt_match(bt, depth, pc, pos, end_at)
    __fpga_stack_reserve # 入れ子の分だけ再帰する (C は C のスタックで)
    sh = __fpga_ld32(bt)
    code = __fpga_ld32(sh)
    len = __fpga_ld32(sh + 28)
    base = __fpga_ld32(bt + 20)
    while true
      steps = __fpga_ld32(bt + 28) + 1
      __fpga_st32(bt + 28, steps)
      if steps > 10000000 # RX_BT_MAX_STEPS
        __fpga_st32(bt + 32, 2) # RX_ERR_LIMIT
        return -1
      end
      i = code + 12 * pc
      op = __fpga_ld32(i)
      ok = true
      if op == 1 || op == 2 || op == 3 # OP_CHAR OP_ANY OP_CLASS
        c = 0
        w = 0
        if pos < len
          c = __fpga_rx_step_c(sh, pos)
          w = __fpga_rx_step_w(sh, pos)
        end
        if op == 1
          x = __fpga_ld32(i + 4)
          ok = pos < len && (c == x || (__fpga_and(__fpga_ld32(i + 8), 1) > 0 && __fpga_rx_fold(c) == __fpga_rx_fold(x)))
        elsif op == 2
          ok = pos < len && (__fpga_and(__fpga_ld32(i + 8), 2) > 0 || (c == 10) == false)
        else
          ok = pos < len && __fpga_rx_class_match(sh, __fpga_ld32(i + 4), __fpga_ld32(i + 8), c)
        end
        if ok
          pos += w
          pc += 1
          next
        end
      elsif op == 15 # OP_BREF
        n = __fpga_rx_bt_bref(bt, __fpga_ld32(i + 4), __fpga_ld32(i + 8), pos)
        ok = n >= 0
        if ok
          pos += n
          pc += 1
          next
        end
      elsif op == 4 # OP_SPLIT
        visit = __fpga_ld32(bt + 8)
        if __fpga_ld32(visit + 4 * pc) == pos
          ok = false
        else
          return -1 unless __fpga_rx_bt_push(bt, 2, pc, __fpga_ld32(visit + 4 * pc)) && __fpga_rx_bt_push(bt, 0, __fpga_ld32(i + 8), pos) # RX_BT_VISIT RX_BT_BRANCH
          __fpga_st32(visit + 4 * pc, pos)
          pc = __fpga_ld32(i + 4)
          next
        end
      elsif op == 5 # OP_JMP
        pc = __fpga_ld32(i + 4)
        next
      elsif op == 6 # OP_SAVE
        work = __fpga_ld32(bt + 4)
        slot = __fpga_ld32(i + 4)
        return -1 unless __fpga_rx_bt_push(bt, 1, slot, __fpga_ld32(work + 4 * slot)) # RX_BT_CAP
        __fpga_st32(work + 4 * slot, pos)
        pc += 1
        next
      elsif op == 7 || op == 8 # OP_BOL OP_EOL
        ok = __fpga_rx_anchor_holds(sh, __fpga_ld32(i + 4), pos)
      elsif op == 9 # OP_WORDB
        ok = __fpga_rx_at_word_boundary(sh, pos)
      elsif op == 10 # OP_NWORDB
        ok = __fpga_rx_at_word_boundary(sh, pos) == false
      elsif op == 11 # OP_LOOK
        r = __fpga_rx_bt_look(bt, depth, i, pos)
        return -1 if r < 0
        ok = (r == 0) == false
        y = __fpga_ld32(i + 8)
        if ok && __fpga_and(y, 1) == 0 && __fpga_and(y, 4) > 0
          nsave = __fpga_ld32(sh + 12)
          lout = __fpga_ld32(bt + 12) + 4 * depth * nsave
          work = __fpga_ld32(bt + 4)
          k = 0
          while k < nsave
            lv = __fpga_ld32(lout + 4 * k)
            wv = __fpga_ld32(work + 4 * k)
            unless lv == wv
              return -1 unless __fpga_rx_bt_push(bt, 1, k, wv)
              __fpga_st32(work + 4 * k, lv)
            end
            k += 1
          end
        end
      elsif op == 12 # OP_LMATCH
        if (end_at == 4294967295) == false && (pos == end_at) == false
          ok = false
        else
          return 1
        end
      elsif op == 13 # OP_MATCH
        return 1
      elsif op == 14 # OP_DEEP: this path comes before any match still to be found
        __fpga_st32(bt + 32, 1) # RX_ERR_DEEP
        return -1
      else
        ok = false
      end
      if ok
        pc += 1
        next
      end
      return 0 unless __fpga_rx_bt_backtrack(bt, base)
      e = __fpga_ld32(bt + 16) + 12 * __fpga_ld32(bt + 20)
      pc = __fpga_ld32(e + 4)
      pos = __fpga_ld32(e + 8)
    end
  end

  # C: picoruby-regexp/lib/regex_engine.c bt_exec
  def __fpga_rx_bt_exec(sh, prog, start, out, anchored, scratch, bt)
    nsave = __fpga_ld32(sh + 12)
    ninst = __fpga_ld32(sh + 8)
    len = __fpga_ld32(sh + 28)
    __fpga_st32(bt, sh)
    work = scratch + 4
    __fpga_st32(bt + 4, work)
    __fpga_st32(bt + 8, work + 4 * nsave)
    __fpga_st32(bt + 12, work + 4 * nsave + 4 * ninst)
    __fpga_st32(bt + 16, 0)
    __fpga_st32(bt + 20, 0)
    __fpga_st32(bt + 24, 0)
    __fpga_st32(bt + 28, 0)
    __fpga_st32(bt + 32, 0) # RX_ERR_NONE
    __fpga_fill(work + 4 * nsave, 255, 4 * ninst) # visit[k] = -1
    hit = false
    pos = start
    while true
      __fpga_fill(work, 255, 4 * nsave) # work[k] = -1
      r = __fpga_rx_bt_match(bt, 0, 0, pos, 4294967295)
      break if r < 0
      if r > 0
        __fpga_copy(out, work, 4 * nsave)
        hit = true
        break
      end
      break if anchored || pos >= len
      pos += __fpga_rx_step_w(sh, pos)
    end
    __fpga_regex_free(__fpga_ld32(bt + 16))
    __fpga_st32(scratch, __fpga_ld32(bt + 32))
    hit
  end

  # C: picoruby-regexp/lib/regex_engine.c regex_prog_flags
  def __fpga_regex_prog_flags(prog)
    __fpga_ld32(prog + 8)
  end

  # C: picoruby-regexp/lib/regex_engine.c regex_exec
  def __fpga_regex_exec(prog, s, len, start, out, first_only, bytes, scratch)
    __fpga_regex_exec_at(prog, s, len, start, out, first_only, bytes, false, scratch)
  end

  # rx_shared と深さごとの rx_vm と rx_bt と init は C の自動変数。1 つの temp_alloc に置き、戻る前に arena を戻す (D84)
  # C: picoruby-regexp/lib/regex_engine.c regex_exec_at
  def __fpga_regex_exec_at(prog, s, len, start, out, first_only, bytes, anchored, scratch)
    ai = __fpga_gc_arena_save
    anchored = anchored || __fpga_ld32(prog + 24) > 0 # H_ANCHORED
    ninst = __fpga_ld32(prog)
    nsave = __fpga_ld32(prog + 4)
    nlook = __fpga_ld32(prog + 16)
    sh = __fpga_temp_alloc(68 + 5 * 68 + 40 + 4 * 32) # rx_shared (48 + 5 段の vm の番地) + rx_vm 5 + rx_bt + init[2 * RX_MAX_GROUPS]
    vms = sh + 68
    k = 0
    while k < 5 # RX_MAX_LOOK_DEPTH + 1
      __fpga_st32(sh + 48 + 4 * k, vms + 68 * k)
      k += 1
    end
    bt = vms + 5 * 68
    init = bt + 40
    __fpga_st32(sh + 44, bytes ? 1 : 0)
    __fpga_st32(sh, prog + 36) # code: prog + H_WORDS
    __fpga_st32(sh + 4, prog + 4 * __fpga_ld32(prog + 12)) # cls: prog + prog[H_CLASS_OFF]
    __fpga_st32(sh + 8, ninst)
    __fpga_st32(sh + 12, nsave)
    __fpga_st32(sh + 16, nlook)
    __fpga_st32(sh + 24, s)
    __fpga_st32(sh + 28, len)
    __fpga_st32(sh + 32, start)
    __fpga_st32(sh + 20, scratch) # err
    __fpga_st32(scratch, 0)
    __fpga_st32(sh + 36, scratch + 4)
    __fpga_st32(sh + 40, __fpga_rx_level_words(ninst, nsave, nlook))
    if __fpga_ld32(prog + 32) > 0 # H_BACKTRACK
      hit = __fpga_rx_bt_exec(sh, prog, start, out, anchored, scratch, bt)
      __fpga_gc_arena_restore(ai)
      return hit
    end
    __fpga_fill(init, 255, 4 * nsave) # every thread of the main run starts with no group set
    hit = __fpga_rx_run(sh, 0, 0, start, 4294967295, anchored, init, out, first_only)
    if __fpga_ld32(scratch) > 0
      if hit && first_only
        __fpga_st32(scratch, 0)
      else
        hit = false
      end
    end
    __fpga_gc_arena_restore(ai)
    hit
  end

  # 誤りの番号 (0 は無し。__fpga_rx_err_msg の番号)
  # C: picoruby-regexp/lib/regex_engine.c regex_exec_error
  def __fpga_regex_exec_error(prog, scratch)
    e = __fpga_ld32(scratch)
    return 38 if e == 1 # RX_ERR_DEEP "subexpression call nested too deep"
    return 39 if e == 2 # RX_ERR_LIMIT "backtracking limit exceeded"
    return 1 if e == 3 # RX_ERR_NOMEM "out of memory"
    0
  end

  # ================================================================ src/regexp.c (両方の binding が共有する所)

  # C: picoruby-regexp/src/regexp.c picorb_rx_options_from_letters
  def __fpga_picorb_rx_options_from_letters(s, len)
    options = 0
    i = 0
    while i < len
      c = __fpga_ld8(s + i)
      if c == 105 # i
        options = __fpga_or(options, 1) # PICORB_RX_IGNORECASE
      elsif c == 120 # x
        options = __fpga_or(options, 2) # PICORB_RX_EXTENDED
      elsif c == 109 # m
        options = __fpga_or(options, 4) # PICORB_RX_MULTILINE
      elsif c == 110 # n
        options = __fpga_or(options, 32) # PICORB_RX_NOENCODING
      elsif c == 101 || c == 115 || c == 117 # e s u
        options = __fpga_or(options, 16) # PICORB_RX_FIXEDENCODING
      else
        return -1
      end
      i += 1
    end
    options
  end

  # C: picoruby-regexp/src/regexp.c picorb_rx_engine_flags
  def __fpga_picorb_rx_engine_flags(options)
    flags = 0
    flags = __fpga_or(flags, 1) if __fpga_and(options, 1) > 0 # REGEX_ICASE
    flags = __fpga_or(flags, 2) if __fpga_and(options, 4) > 0 # REGEX_DOTALL
    flags = __fpga_or(flags, 4) if __fpga_and(options, 2) > 0 # REGEX_EXTENDED
    flags = __fpga_or(flags, 8) if __fpga_and(options, 32) > 0 # REGEX_BYTES
    flags
  end

  # 0 CHARS、1 BYTES、-1 BINARY regexp と UTF-8 の文字列、-2 UTF-8 の regexp と BINARY の文字列
  # C: picoruby-regexp/src/regexp.c picorb_rx_mode
  def __fpga_picorb_rx_mode(prog_flags, subject_binary, subject_high)
    return subject_binary ? 1 : 0 if __fpga_and(prog_flags, 16) == 0 # REGEX_HAS_HIGH
    if __fpga_and(prog_flags, 8) > 0 # REGEX_BYTES
      return 1 if subject_binary || subject_high == false
      return -1
    end
    return 0 if subject_binary == false
    subject_high ? -2 : 1
  end

  # C: picoruby-regexp/src/regexp.c picorb_rx_mode_error
  def __fpga_picorb_rx_mode_error(mode)
    return "incompatible encoding regexp match (BINARY (ASCII-8BIT) regexp with UTF-8 string)" if mode == -1
    "incompatible encoding regexp match (UTF-8 regexp with BINARY (ASCII-8BIT) string)"
  end

  # C: picoruby-regexp/src/regexp.c picorb_rx_has_high
  def __fpga_picorb_rx_has_high(s, len)
    i = 0
    while i < len
      return true if __fpga_ld8(s + i) >= 128
      i += 1
    end
    false
  end

  # 立っている印の文字 ("mixn" の順) を out の String に足す (C は char の並びに書いて長さを返す)
  # C: picoruby-regexp/src/regexp.c picorb_rx_letters
  def __fpga_picorb_rx_letters(options, out)
    __fpga_str_cat_str(out, "m") if __fpga_and(options, 4) > 0
    __fpga_str_cat_str(out, "i") if __fpga_and(options, 1) > 0
    __fpga_str_cat_str(out, "x") if __fpga_and(options, 2) > 0
    __fpga_str_cat_str(out, "n") if __fpga_and(options, 32) > 0
    out
  end

  # C: picoruby-regexp/src/regexp.c picorb_rx_to_s_prefix
  def __fpga_picorb_rx_to_s_prefix(options, out)
    __fpga_str_cat_str(out, "(?")
    __fpga_picorb_rx_letters(__fpga_and(options, 7), out) # PICORB_RX_SYNTAX
    off = __fpga_and(__fpga_xor(options, -1), 7) # MULTILINE | IGNORECASE | EXTENDED
    if off > 0
      __fpga_str_cat_str(out, "-")
      __fpga_picorb_rx_letters(off, out)
    end
    __fpga_str_cat_str(out, ":")
  end

  # C: picoruby-regexp/src/regexp.c picorb_utf8_cont
  def __fpga_picorb_utf8_cont(b)
    __fpga_and(b, 192) == 128
  end

  # C: picoruby-regexp/src/regexp.c picorb_utf8_char_to_byte
  def __fpga_picorb_utf8_char_to_byte(s, len, cpos)
    return -1 if cpos < 0
    b = 0
    c = 0
    while c < cpos && b < len
      b += 1
      b += 1 while b < len && __fpga_picorb_utf8_cont(__fpga_ld8(s + b))
      c += 1
    end
    return -1 if c < cpos
    b
  end

  # C: picoruby-regexp/src/regexp.c picorb_utf8_byte_to_char
  def __fpga_picorb_utf8_byte_to_char(s, len, boff)
    return -1 if boff < 0
    boff = len if boff > len
    c = 0
    b = 0
    while b < boff
      c += 1 unless __fpga_picorb_utf8_cont(__fpga_ld8(s + b))
      b += 1
    end
    c
  end

  # C: picoruby-regexp/src/regexp.c picorb_utf8_length
  def __fpga_picorb_utf8_length(s, len)
    __fpga_picorb_utf8_byte_to_char(s, len, len)
  end

  # C: picoruby-regexp/src/regexp.c picorb_utf8_charlen
  def __fpga_picorb_utf8_charlen(s, len, i)
    n = 1
    n += 1 while i + n < len && __fpga_picorb_utf8_cont(__fpga_ld8(s + i + n))
    n
  end

  # Regexp.escape の本体。out (String) に足す (C の emit は mrb_str_cat)
  # C: picoruby-regexp/src/regexp.c picorb_rx_escape
  def __fpga_picorb_rx_escape(s, len, out)
    i = 0
    while i < len
      c = __fpga_ld8(s + i)
      if c == 10
        __fpga_str_cat_str(out, "\\n")
      elsif c == 9
        __fpga_str_cat_str(out, "\\t")
      elsif c == 13
        __fpga_str_cat_str(out, "\\r")
      elsif c == 12
        __fpga_str_cat_str(out, "\\f")
      elsif c == 11
        __fpga_str_cat_str(out, "\\v")
      elsif c == 46 || c == 42 || c == 43 || c == 63 || c == 40 || c == 41 || c == 91 || c == 93 || c == 123 || c == 125 ||
            c == 124 || c == 94 || c == 36 || c == 92 || c == 47 || c == 35 || c == 45 # .*+?()[]{}|^$\/#-
        __fpga_str_cat_str(out, "\\")
        __fpga_str_cat(out, s + i, 1)
      else
        __fpga_str_cat(out, s + i, 1)
      end
      i += 1
    end
  end

  # 名前の group: その名前の group のうち、合いに加わった最後のもの (caps が 0 なら見ない)。無ければ -1
  # C: picoruby-regexp/src/regexp.c picorb_rx_group_named
  def __fpga_picorb_rx_group_named(prog, caps, name, nlen)
    n = __fpga_ld32(prog + 4) / 2
    found = -1
    g = 1
    while g < n
      gname = __fpga_regex_group_name(prog, g)
      if gname > 0 && __fpga_regex_group_name_len(prog, g) == nlen && __fpga_memcmp(gname, name, nlen) == 0
        if found < 0 || caps == 0 || __fpga_int32(__fpga_ld32(caps + 8 * g)) >= 0 || __fpga_int32(__fpga_ld32(caps + 8 * found)) < 0
          found = g
        end
      end
      g += 1
    end
    found
  end

  # C: picoruby-regexp/src/regexp.c picorb_rx_name_is_first
  def __fpga_picorb_rx_name_is_first(prog, g)
    name = __fpga_regex_group_name(prog, g)
    return false if name == 0
    len = __fpga_regex_group_name_len(prog, g)
    h = 1
    while h < g
      hname = __fpga_regex_group_name(prog, h)
      return false if hname > 0 && __fpga_regex_group_name_len(prog, h) == len && __fpga_memcmp(hname, name, len) == 0
      h += 1
    end
    true
  end

  # 置き換えの型を 1 つの合いで広げて out に足す。知らない \k<name> は、その名前の String を返す (C は false と *bad_name)。ほかは nil
  # C: picoruby-regexp/src/regexp.c picorb_rx_expand
  def __fpga_picorb_rx_expand(prog, repl, rlen, s, caps, nsave, out)
    run = 0
    i = 0
    while i < rlen
      if (__fpga_ld8(repl + i) == 92) == false || i + 1 >= rlen # \
        i += 1
        next
      end
      c = __fpga_ld8(repl + i + 1)
      group = -1
      skip = 1
      if c == 48 || c == 38 # 0 &
        group = 0
      elsif c >= 49 && c <= 57
        group = c - 48
      elsif c == 107 && i + 2 < rlen && __fpga_ld8(repl + i + 2) == 60 # k <
        close = i + 3
        close += 1 while close < rlen && (__fpga_ld8(repl + close) == 62) == false # >
        if close >= rlen
          i += 1
          next
        end
        group = __fpga_picorb_rx_group_named(prog, caps, repl + i + 3, close - (i + 3))
        return __fpga_str_new(repl + i + 3, close - (i + 3)) if group < 0
        skip = close - i
      elsif (c == 92) == false
        i += 1
        next
      end
      __fpga_str_cat(out, repl + run, i - run)
      if group < 0
        __fpga_str_cat_str(out, "\\")
      elsif 2 * group + 1 < nsave && __fpga_int32(__fpga_ld32(caps + 8 * group)) >= 0
        b = __fpga_ld32(caps + 8 * group)
        __fpga_str_cat(out, s + b, __fpga_ld32(caps + 8 * group + 4) - b)
      end
      i += skip
      run = i + 1
      i += 1
    end
    __fpga_str_cat(out, repl + run, rlen - run)
    nil
  end

  # sub (global false) と gsub (global true) の型の道。合いの数を返す。型が知らない名前の group を言えば、その名前の String
  # (C は -1 と *bad_name)
  # C: picoruby-regexp/src/regexp.c picorb_rx_sub
  def __fpga_picorb_rx_sub(prog, scratch, s, len, repl, rlen, global, bytes, last_caps, out)
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    nsave = __fpga_ld32(prog + 4)
    pos = 0
    last = 0
    count = 0
    while pos <= len
      break unless __fpga_regex_exec(prog, s, len, pos, caps, false, bytes, scratch)
      b = __fpga_ld32(caps)
      e = __fpga_ld32(caps + 4)
      count += 1
      __fpga_copy(last_caps, caps, 4 * nsave) if last_caps > 0
      __fpga_str_cat(out, s + last, b - last)
      bad = __fpga_picorb_rx_expand(prog, repl, rlen, s, caps, nsave, out)
      return bad unless bad == nil
      if e == b
        if b >= len
          last = len
          break
        end
        w = bytes ? 1 : __fpga_picorb_utf8_charlen(s, len, b)
        __fpga_str_cat(out, s + b, w)
        pos = b + w
        last = pos
      else
        pos = e
        last = e
      end
      break unless global
    end
    __fpga_str_cat(out, s + last, len - last) if count > 0
    count
  end

  # scan: 合いごとに __fpga_scan_match で out (Array) に足す
  # C: picoruby-regexp/src/regexp.c picorb_rx_scan
  def __fpga_picorb_rx_scan(prog, scratch, s, len, bytes, last_caps, out, subject)
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    nsave = __fpga_ld32(prog + 4)
    pos = 0
    count = 0
    while pos <= len
      break unless __fpga_regex_exec(prog, s, len, pos, caps, false, bytes, scratch)
      b = __fpga_ld32(caps)
      e = __fpga_ld32(caps + 4)
      count += 1
      __fpga_copy(last_caps, caps, 4 * nsave) if last_caps > 0
      __fpga_scan_match(out, subject, caps, nsave) # on_match
      if e == b
        break if b >= len
        pos = b + (bytes ? 1 : __fpga_picorb_utf8_charlen(s, len, b))
      else
        pos = e
      end
    end
    count
  end

  # C: picoruby-regexp/src/regexp.c picorb_rx_rindex
  def __fpga_picorb_rx_rindex(prog, scratch, s, len, max_start, bytes, caps)
    found = __fpga_temp_alloc(128) # int32_t found[PICORB_RX_MAX_NSAVE] (D84)
    nsave = __fpga_ld32(prog + 4)
    hit = false
    pos = 0
    while pos <= len && pos <= max_start
      break unless __fpga_regex_exec(prog, s, len, pos, found, false, bytes, scratch)
      b = __fpga_ld32(found)
      break if b > max_start
      __fpga_copy(caps, found, 4 * nsave)
      hit = true
      break if b >= len
      pos = b + (bytes ? 1 : __fpga_picorb_utf8_charlen(s, len, b))
    end
    hit
  end

  # split: 合いの間の切れと、各合いの加わった group。切れは __fpga_split_piece で out (Array) に足す
  # C: picoruby-regexp/src/regexp.c picorb_rx_split
  def __fpga_picorb_rx_split(prog, scratch, s, len, limit, bytes, out, subject)
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    nsave = __fpga_ld32(prog + 4)
    pos = 0
    beg = 0
    count = 0
    __fpga_st32(scratch, 0) # a split that runs no search leaves no error from an earlier one
    return if len == 0
    while pos <= len
      break if limit > 0 && count >= limit - 1
      break unless __fpga_regex_exec(prog, s, len, pos, caps, false, bytes, scratch)
      b = __fpga_ld32(caps)
      e = __fpga_ld32(caps + 4)
      if e == b
        break if b >= len
        w = bytes ? 1 : __fpga_picorb_utf8_charlen(s, len, b)
        if b == beg
          pos = b + w
          next
        end
        __fpga_split_piece(out, subject, beg, b)
        count += 1
        beg = b
        pos = b + w
      else
        __fpga_split_piece(out, subject, beg, b)
        count += 1
        g = 1
        while 2 * g + 1 < nsave
          cb = __fpga_int32(__fpga_ld32(caps + 8 * g))
          __fpga_split_piece(out, subject, cb, __fpga_ld32(caps + 8 * g + 4)) if cb >= 0
          g += 1
        end
        pos = e
        beg = e
      end
    end
    __fpga_split_piece(out, subject, beg, len)
  end

  # ================================================================ src/mruby/regexp.c (mruby の binding)
  # picorb_regexp (16): prog 0、scratch 4、options 8、footprint 12。picorb_match_data (16): caps 0、nsave 4、bytes 8、busy 12

  # C: picoruby-regexp/src/mruby/regexp.c regexp_free
  def __fpga_regexp_free(re)
    return if re == 0
    __fpga_free(__fpga_ld32(re))
    __fpga_free(__fpga_ld32(re + 4))
    __fpga_free(re)
  end

  # C: picoruby-regexp/src/mruby/regexp.c match_data_free
  def __fpga_match_data_free(md)
    return if md == 0
    __fpga_free(__fpga_ld32(md))
    __fpga_free(md)
  end

  # C: picoruby-regexp/src/mruby/regexp.c get_regexp
  def __fpga_get_regexp(obj)
    __fpga_data_get_ptr(obj, 6) # L:DATA_TYPE_REGEXP
  end

  # C: picoruby-regexp/src/mruby/regexp.c get_match_data
  def __fpga_get_match_data(obj)
    __fpga_data_get_ptr(obj, 7) # L:DATA_TYPE_MATCH_DATA
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_p
  def __fpga_regexp_p(obj)
    __fpga_kind_of(obj, Regexp)
  end

  # pattern (String) の中身を写した型。bytes は binary の pattern の String を byte で読む
  # C: picoruby-regexp/src/mruby/regexp.c regexp_compile
  def __fpga_regexp_compile(src, options, bytes)
    sp = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    slen = __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    flags = __fpga_picorb_rx_engine_flags(options)
    flags = __fpga_or(flags, 8) if bytes # REGEX_BYTES
    prog, nwords, err, err_at = __fpga_regex_compile_words(sp, slen, flags)
    __fpga_raisef(RegexpError, "%s at byte %i: /%s/", [__fpga_rx_err_msg(err), err_at, __fpga_str_new(sp, slen)]) if prog == 0
    swords = __fpga_regex_scratch_words(prog)
    scratch = __fpga_malloc_simple(4 * swords)
    re = __fpga_malloc_simple(16)
    if scratch == 0 || re == 0
      __fpga_free(prog)
      __fpga_free(scratch)
      __fpga_free(re)
      __fpga_raise_nomemory
    end
    __fpga_st32(scratch, 0) # no search yet, no error (regex_exec_error)
    __fpga_st32(re, prog)
    __fpga_st32(re + 4, scratch)
    __fpga_st32(re + 8, options)
    __fpga_st32(re + 12, 4 * (nwords + swords)) # footprint
    re
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_new
  def __fpga_regexp_new(src, options, bytes)
    re = __fpga_regexp_compile(src, options, bytes)
    obj = __fpga_obj(__fpga_data_object_alloc(__fpga_addr(Regexp), re, 6)) # L:DATA_TYPE_REGEXP class_Regexp
    source = __fpga_str_new(__fpga_ld32(__fpga_addr(src) + 16), __fpga_ld32(__fpga_addr(src) + 8)) # L:S_PTR L:S_LEN
    __fpga_obj_freeze(source)
    __fpga_iv_set(obj, __fpga_addr(:@source), source)
    obj
  end

  # 正規表現の literal (Regexp.compile) の置き場から。無ければ作って凍らせ、FIFO の 8 個 (PICORB_REGEXP_CACHE_SIZE、板の大きさ) に入れる。
  # 1024 バイト (PICORB_REGEXP_CACHE_MAX_BYTES) を超える物は入れない。rx_slots は {Regexp, bytes} の並び (C の khash の鍵は、
  # Regexp の @source と options と bytes なので、8 個を順に見る)
  # C: picoruby-regexp/src/mruby/regexp.c regexp_cached
  def __fpga_regexp_cached(src, options, bytes)
    slots = __fpga_obj(__fpga_image(1151)) # L:IMG_rx_slots
    i = 0
    while i < 16
      re = __fpga_aref(slots, i)
      break if __fpga_tag(re) == 0 # L:TAG_NIL 埋まるのは頭から
      if __fpga_ld32(__fpga_get_regexp(re) + 8) == options && __fpga_aref(slots, i + 1) == bytes && # rx_key_eq
         __fpga_str_equal(__fpga_iv_get(re, __fpga_addr(:@source)), src)
        return re
      end
      i += 2
    end
    re = __fpga_regexp_new(src, options, bytes)
    __fpga_obj_freeze(re)
    return re if 1024 < __fpga_ld32(__fpga_get_regexp(re) + 12)
    slot = __fpga_image(1152) # L:IMG_rx_next
    __fpga_ary_set(slots, slot * 2, re)
    __fpga_ary_set(slots, slot * 2 + 1, bytes)
    __fpga_st32(1152 * 4, __fpga_and(slot + 1, 7)) # L:IMG_rx_next L:WORD
    re
  end

  # Regexp.compile (cached) と Regexp.new の本体
  # C: picoruby-regexp/src/mruby/regexp.c regexp_from_args
  def __fpga_regexp_from_args(pattern, flags, cached)
    if __fpga_regexp_p(pattern)
      re = __fpga_get_regexp(pattern)
      return __fpga_regexp_new(__fpga_iv_get(pattern, __fpga_addr(:@source)), __fpga_ld32(re + 8), __fpga_and(__fpga_regex_prog_flags(__fpga_ld32(re)), 8) > 0) # REGEX_BYTES
    end
    __fpga_ensure_string_type(pattern)
    options = __fpga_regexp_options_from_arg(flags)
    binary = __fpga_str_binary_p(pattern) # a binary pattern String makes a byte regexp with a fixed encoding
    options = __fpga_or(options, 16) if binary # PICORB_RX_FIXEDENCODING
    return __fpga_regexp_cached(pattern, options, binary) if cached
    __fpga_regexp_new(pattern, options, binary)
  end

  # C: picoruby-regexp/src/mruby/regexp.c options_from_arg
  def __fpga_regexp_options_from_arg(flags)
    return 0 if __fpga_tag(flags) == 0 || __fpga_tag(flags) == 1 # L:TAG_NIL L:TAG_FALSE
    if __fpga_tag(flags) == 7 && __fpga_tt(__fpga_addr(flags)) == 18 # L:TAG_OBJ L:TT_STRING
      options = __fpga_picorb_rx_options_from_letters(__fpga_ld32(__fpga_addr(flags) + 16), __fpga_ld32(__fpga_addr(flags) + 8)) # L:S_PTR L:S_LEN
      __fpga_raisef(ArgumentError, "unknown regexp option: %v", [flags]) if options < 0
      return options
    end
    return __fpga_and(flags, 55) if __fpga_tag(flags) == 3 # L:TAG_INT PICORB_RX_ALL
    1 # any other truthy value means IGNORECASE, as in CRuby
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_check_exec
  def __fpga_regexp_check_exec(re)
    e = __fpga_regex_exec_error(__fpga_ld32(re), __fpga_ld32(re + 4))
    __fpga_raise(RegexpError, __fpga_rx_err_msg(e)) if e > 0
  end

  # C: picoruby-regexp/src/mruby/regexp.c str_has_high
  def __fpga_regexp_str_has_high(str)
    __fpga_picorb_rx_has_high(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8)) # L:S_PTR L:S_LEN (coderange は無い、D111)
  end

  # C: picoruby-regexp/src/mruby/regexp.c raise_incompatible
  def __fpga_regexp_raise_incompatible(mode)
    c = ArgumentError
    object = __fpga_image(5) # L:IMG_object_class
    enc_sym = __fpga_addr(:Encoding)
    if __fpga_const_lookup(object, enc_sym, false) > 0 # mrb_const_defined_at
      enc = __fpga_const_get(__fpga_obj(object), enc_sym)
      err_sym = __fpga_addr(:CompatibilityError)
      if __fpga_tag(enc) == 7 && (__fpga_tt(__fpga_addr(enc)) == 9 || __fpga_tt(__fpga_addr(enc)) == 10) # L:TAG_OBJ L:TT_CLASS L:TT_MODULE
        if __fpga_const_lookup(__fpga_addr(enc), err_sym, false) > 0
          k = __fpga_const_get(enc, err_sym)
          c = k if __fpga_tag(k) == 7 && __fpga_tt(__fpga_addr(k)) == 9 # L:TAG_OBJ L:TT_CLASS
        else
          sup = StandardError
          base_sym = __fpga_addr(:EncodingError)
          if __fpga_const_lookup(object, base_sym, false) > 0
            base = __fpga_const_get(__fpga_obj(object), base_sym)
            sup = base if __fpga_tag(base) == 7 && __fpga_tt(__fpga_addr(base)) == 9 # L:TAG_OBJ L:TT_CLASS
          end
          c = __fpga_obj(__fpga_class_new(__fpga_addr(sup), err_sym, __fpga_addr(enc))) # mrb_define_class_under_id
          __fpga_tbl_set(__fpga_iv_tbl(__fpga_addr(enc)), err_sym, c)
          __fpga_field_write_barrier_value(__fpga_addr(enc), c)
          __fpga_const_cache_clear
          __fpga_sendv(sup, :inherited, [c], nil, true) # mrb_class_inherited
        end
      end
    end
    __fpga_raise(c, __fpga_picorb_rx_mode_error(mode))
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_bytes_p
  def __fpga_regexp_bytes_p(re, str)
    flags = __fpga_regex_prog_flags(__fpga_ld32(re))
    binary = __fpga_str_binary_p(str)
    high = false
    high = __fpga_regexp_str_has_high(str) if __fpga_and(flags, 16) > 0 && (__fpga_and(flags, 8) > 0) == (binary == false)
    mode = __fpga_picorb_rx_mode(flags, binary, high)
    __fpga_regexp_raise_incompatible(mode) if mode < 0
    mode == 1
  end

  # re を str の cpos から。外れは false、合えば byte で走ったなら 2、文字なら 1 (C は bool と *bytes)。caps に byte の位置
  # C: picoruby-regexp/src/mruby/regexp.c regexp_run
  def __fpga_regexp_run(re, str, cpos, caps, first_only)
    s = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    by = __fpga_regexp_bytes_p(re, str)
    if by
      cpos += len if cpos < 0
      return false if cpos < 0 || cpos > len
      b = cpos
    else
      if cpos < 0
        cpos += __fpga_picorb_utf8_length(s, len)
        return false if cpos < 0
      end
      b = __fpga_picorb_utf8_char_to_byte(s, len, cpos)
      return false if b < 0
    end
    hit = __fpga_regex_exec(__fpga_ld32(re), s, len, b, caps, first_only, by, __fpga_ld32(re + 4))
    __fpga_regexp_check_exec(re) unless hit
    return false unless hit
    by ? 2 : 1
  end

  # 合わせた文字列の凍った写し。凍っていればそのまま、前の写し kept と中身が同じならそれ
  # C: picoruby-regexp/src/mruby/regexp.c frozen_subject
  def __fpga_frozen_subject(str, kept)
    s = __fpga_addr(str)
    return str if __fpga_frozen_p(s)
    if __fpga_tag(kept) == 7 && __fpga_tt(__fpga_addr(kept)) == 18 # L:TAG_OBJ L:TT_STRING
      k = __fpga_addr(kept)
      len = __fpga_ld32(s + 8) # L:S_LEN
      if __fpga_ld32(k + 8) == len && __fpga_str_binary_p(kept) == __fpga_str_binary_p(str) && # L:S_LEN
         __fpga_memcmp(__fpga_ld32(k + 16), __fpga_ld32(s + 16), len) == 0 # L:S_PTR
        return kept
      end
    end
    frozen = __fpga_str_dup(str)
    __fpga_obj_freeze(frozen)
    frozen
  end

  # reuse なら、$~ の物を Ruby のコードがまだ見ていない (busy でない) 時に、作らずに書き直す
  # C: picoruby-regexp/src/mruby/regexp.c match_data_new
  def __fpga_match_data_new(re_obj, str, caps, nsave, bytes, reuse)
    cur = reuse ? __fpga_last_match : nil
    if __fpga_match_data_p(cur)
      old = __fpga_ld32(__fpga_addr(cur) + 12) # L:D_DATA DATA_PTR(cur)
      if old > 0 && __fpga_ld32(old + 12) == 0
        frozen = __fpga_frozen_subject(str, __fpga_iv_get(cur, __fpga_addr(:@string)))
        unless __fpga_ld32(old + 4) == nsave
          grown = __fpga_realloc_simple(__fpga_ld32(old), 4 * nsave)
          __fpga_raise_nomemory if grown == 0
          __fpga_st32(old, grown)
          __fpga_st32(old + 4, nsave)
        end
        __fpga_copy(__fpga_ld32(old), caps, 4 * nsave)
        __fpga_st32(old + 8, bytes ? 1 : 0)
        __fpga_iv_set(cur, __fpga_addr(:@string), frozen)
        __fpga_iv_set(cur, __fpga_addr(:@regexp), re_obj)
        return cur
      end
    end
    copy = __fpga_malloc_simple(4 * nsave)
    md = __fpga_malloc_simple(16)
    if copy == 0 || md == 0
      __fpga_free(copy)
      __fpga_free(md)
      __fpga_raise_nomemory
    end
    __fpga_copy(copy, caps, 4 * nsave)
    __fpga_st32(md, copy)
    __fpga_st32(md + 4, nsave)
    __fpga_st32(md + 8, bytes ? 1 : 0)
    __fpga_st32(md + 12, 0) # busy
    obj = __fpga_obj(__fpga_data_object_alloc(__fpga_addr(MatchData), md, 7)) # L:DATA_TYPE_MATCH_DATA class_MatchData
    __fpga_iv_set(obj, __fpga_addr(:@string), __fpga_frozen_subject(str, nil))
    __fpga_iv_set(obj, __fpga_addr(:@regexp), re_obj)
    obj
  end

  # C: picoruby-regexp/src/mruby/regexp.c match_data_type
  def __fpga_match_data_p(v)
    __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 13 && __fpga_ld32(__fpga_addr(v) + 8) == 7 # L:TAG_OBJ L:TT_CDATA L:D_TYPE L:DATA_TYPE_MATCH_DATA
  end

  # Ruby のコードに渡す MatchData に印を付け、渡した md を返す
  # C: picoruby-regexp/src/mruby/regexp.c match_data_expose
  def __fpga_match_data_expose(md)
    if __fpga_match_data_p(md)
      d = __fpga_ld32(__fpga_addr(md) + 12) # L:D_DATA
      __fpga_st32(d + 12, 1) if d > 0
    end
    md
  end

  # C: picoruby-regexp/src/mruby/regexp.c set_last_match
  def __fpga_set_last_match(md)
    __fpga_vm_svar_set(1, md) # L:MRB_SVAR_BACKREF
  end

  # C: picoruby-regexp/src/mruby/regexp.c last_match
  def __fpga_last_match
    __fpga_vm_svar_get(1) # L:MRB_SVAR_BACKREF
  end

  # C: picoruby-regexp/src/mruby/regexp.c backref_gv_get
  def __fpga_backref_gv_get
    __fpga_match_data_expose(__fpga_last_match)
  end

  # $~ = v: nil か MatchData
  # C: picoruby-regexp/src/mruby/regexp.c backref_gv_set
  def __fpga_backref_gv_set(v)
    unless __fpga_tag(v) == 0 || __fpga_match_data_p(v) # L:TAG_NIL
      __fpga_raisef(TypeError, "wrong argument type %C (expected MatchData)", [__fpga_obj_class(v)])
    end
    __fpga_set_last_match(__fpga_match_data_expose(v))
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_match_at
  def __fpga_regexp_match_at(re_obj, str, cpos, reuse)
    re = __fpga_get_regexp(re_obj)
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    md = nil
    r = __fpga_regexp_run(re, str, cpos, caps, false)
    md = __fpga_match_data_new(re_obj, str, caps, __fpga_ld32(__fpga_ld32(re) + 4), r == 2, reuse) if r
    __fpga_set_last_match(md)
    md
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_test_at
  def __fpga_regexp_test_at(re_obj, str, cpos)
    re = __fpga_get_regexp(re_obj)
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    __fpga_regexp_run(re, str, cpos, caps, true) ? true : false
  end

  # C: picoruby-regexp/src/mruby/regexp.c md_offset_value
  def __fpga_md_offset_value(str, md, boff)
    return boff if __fpga_ld32(md + 8) > 0 # md->bytes
    __fpga_picorb_utf8_byte_to_char(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8), boff) # L:S_PTR L:S_LEN
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_index_of
  def __fpga_regexp_index_of(re_obj, str)
    md = __fpga_regexp_match_at(re_obj, str, 0, true)
    return md if __fpga_tag(md) == 0 # L:TAG_NIL
    m = __fpga_get_match_data(md)
    __fpga_md_offset_value(str, m, __fpga_ld32(__fpga_ld32(m)))
  end

  # C: picoruby-regexp/src/mruby/regexp.c regexp_target_str
  def __fpga_regexp_target_str(obj)
    return __fpga_sym_str(__fpga_int(obj)) if __fpga_tag(obj) == 4 # L:TAG_SYM
    __fpga_ensure_string_type(obj)
  end

  # C: picoruby-regexp/src/mruby/regexp.c md_string
  def __fpga_md_string(self_)
    __fpga_iv_get(self_, __fpga_addr(:@string))
  end

  # C: picoruby-regexp/src/mruby/regexp.c md_group
  def __fpga_md_group(self_, md, idx)
    caps = __fpga_ld32(md)
    b = __fpga_int32(__fpga_ld32(caps + 8 * idx))
    return nil if b < 0
    str = __fpga_md_string(self_)
    __fpga_str_new(__fpga_ld32(__fpga_addr(str) + 16) + b, __fpga_ld32(caps + 8 * idx + 4) - b) # L:S_PTR
  end

  # C: picoruby-regexp/src/mruby/regexp.c md_char_offset
  def __fpga_md_char_offset(self_, md, boff)
    __fpga_md_offset_value(__fpga_md_string(self_), md, boff)
  end

  # 負の添字は後ろから。範囲の外は false、中なら直した添字 (C は bool と *idx)
  # C: picoruby-regexp/src/mruby/regexp.c md_index
  def __fpga_md_index(md, idx)
    n = __fpga_ld32(md + 4) / 2
    idx += n if idx < 0
    0 <= idx && idx < n ? idx : false
  end

  # 型の Regexp。String の型で合わせた物 (sub_literal) は @regexp に String を置いてあり、尋ねられた時に Regexp を作る
  # C: picoruby-regexp/src/mruby/regexp.c md_regexp
  def __fpga_md_regexp(self_)
    re = __fpga_iv_get(self_, __fpga_addr(:@regexp))
    if __fpga_tag(re) == 7 && __fpga_tt(__fpga_addr(re)) == 18 # L:TAG_OBJ L:TT_STRING
      re = __fpga_pattern_regexp(re)
      __fpga_iv_set(self_, __fpga_addr(:@regexp), re) unless __fpga_frozen_p(__fpga_addr(self_))
    end
    re
  end

  # 引数の group: Integer の添字か、String か Symbol の名前。範囲の外は false (C は bool と *idx)
  # C: picoruby-regexp/src/mruby/regexp.c md_resolve
  def __fpga_md_resolve(self_, md, arg)
    if __fpga_tag(arg) == 4 # L:TAG_SYM
      name = __fpga_sym_str(__fpga_int(arg))
    elsif __fpga_tag(arg) == 7 && __fpga_tt(__fpga_addr(arg)) == 18 # L:TAG_OBJ L:TT_STRING
      name = arg
    else
      return __fpga_md_index(md, __fpga_as_int(arg))
    end
    nptr = __fpga_ld32(__fpga_addr(name) + 16) # L:S_PTR
    nlen = __fpga_ld32(__fpga_addr(name) + 8) # L:S_LEN
    g = -1
    re = __fpga_iv_get(self_, __fpga_addr(:@regexp))
    unless __fpga_tag(re) == 7 && __fpga_tt(__fpga_addr(re)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
      g = __fpga_picorb_rx_group_named(__fpga_ld32(__fpga_get_regexp(__fpga_md_regexp(self_))), __fpga_ld32(md), nptr, nlen)
    end
    __fpga_raisef(IndexError, "undefined group name reference: %s", [__fpga_str_new(nptr, nlen)]) if g < 0
    g
  end

  # C: picoruby-regexp/src/mruby/regexp.c md_groups
  def __fpga_md_groups(self_, from)
    md = __fpga_get_match_data(self_)
    n = __fpga_ld32(md + 4) / 2
    ary = __fpga_obj(__fpga_ary_new_capa(n - from))
    i = from
    while i < n
      ary.__fpga_push1(__fpga_md_group(self_, md, i))
      i += 1
    end
    ary
  end

  # C: picoruby-regexp/src/mruby/regexp.c md_offset_index
  def __fpga_md_offset_index(self_, md, arg)
    idx = __fpga_md_resolve(self_, md, arg)
    __fpga_raisef(IndexError, "index %v out of matches", [arg]) if idx == false
    idx
  end

  # 引数の Regexp: String は型として compile する
  # C: picoruby-regexp/src/mruby/regexp.c ensure_regexp
  def __fpga_ensure_regexp(pattern)
    return pattern if __fpga_regexp_p(pattern)
    if __fpga_tag(pattern) == 7 && __fpga_tt(__fpga_addr(pattern)) == 18 # L:TAG_OBJ L:TT_STRING
      binary = __fpga_str_binary_p(pattern)
      return __fpga_regexp_new(pattern, binary ? 16 : 0, binary) # PICORB_RX_FIXEDENCODING
    end
    __fpga_raisef(TypeError, "wrong argument type %C (expected Regexp)", [__fpga_obj_class(pattern)])
  end

  # sub、gsub、scan の pattern の引数の Regexp: String はそれ自身に合うよう escape する
  # C: picoruby-regexp/src/mruby/regexp.c pattern_regexp
  def __fpga_pattern_regexp(pattern)
    return pattern if __fpga_regexp_p(pattern)
    if __fpga_tag(pattern) == 7 && __fpga_tt(__fpga_addr(pattern)) == 18 # L:TAG_OBJ L:TT_STRING
      out = __fpga_str_new_capa(__fpga_ld32(__fpga_addr(pattern) + 8)) # L:S_LEN
      __fpga_picorb_rx_escape(__fpga_ld32(__fpga_addr(pattern) + 16), __fpga_ld32(__fpga_addr(pattern) + 8), out) # L:S_PTR L:S_LEN
      binary = __fpga_str_binary_p(pattern)
      return __fpga_regexp_new(out, binary ? 16 : 0, binary)
    end
    __fpga_raisef(TypeError, "wrong argument type %C (expected Regexp)", [__fpga_obj_class(pattern)])
  end

  # re を str の byte の位置 bpos から。合えば byte で走ったなら 2、文字なら 1、外れは false
  # C: picoruby-regexp/src/mruby/regexp.c regexp_run_bytes
  def __fpga_regexp_run_bytes(re, str, bpos, caps, first_only)
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    by = __fpga_regexp_bytes_p(re, str)
    return false if bpos < 0 || bpos > len
    hit = __fpga_regex_exec(__fpga_ld32(re), __fpga_ld32(__fpga_addr(str) + 16), len, bpos, caps, first_only, by, __fpga_ld32(re + 4)) # L:S_PTR
    __fpga_regexp_check_exec(re) unless hit
    return false unless hit
    by ? 2 : 1
  end

  # 1 つの scan の合い: 合った文字列か、group があれば group の配列
  # C: picoruby-regexp/src/mruby/regexp.c scan_match
  def __fpga_scan_match(out, subject, caps, nsave)
    s = __fpga_ld32(__fpga_addr(subject) + 16) # L:S_PTR
    if nsave <= 2
      b = __fpga_ld32(caps)
      out.__fpga_push1(__fpga_str_new(s + b, __fpga_ld32(caps + 4) - b))
      return
    end
    groups = __fpga_obj(__fpga_ary_new_capa(nsave / 2 - 1))
    g = 1
    while 2 * g + 1 < nsave
      b = __fpga_int32(__fpga_ld32(caps + 8 * g))
      groups.__fpga_push1(b < 0 ? nil : __fpga_str_new(s + b, __fpga_ld32(caps + 8 * g + 4) - b))
      g += 1
    end
    out.__fpga_push1(groups)
  end

  # C: picoruby-regexp/src/mruby/regexp.c split_piece
  def __fpga_split_piece(out, subject, b, e)
    out.__fpga_push1(__fpga_str_new(__fpga_ld32(__fpga_addr(subject) + 16) + b, e - b)) # L:S_PTR
  end

  # mrblib の String のメソッド mid を、この (C の関数の) フレームの上で走らせる (vm.c の mrb_exec_irep)。
  # 走らせる Proc は、そのメソッドの irep の写しで、scope も env も持たない (svar はこのフレームを越えて呼んだ側のもの)
  # C: picoruby-regexp/src/mruby/regexp.c exec_ruby_loop
  def __fpga_exec_ruby_loop(self_, mid, args, blk)
    e = __fpga_and(__fpga_search(__fpga_image(9), mid), -4) # L:IMG_string_class L:VIS_MASK (~3)
    if e == 0 || __fpga_bt_cfunc_p(e) # MRB_METHOD_UNDEF_P || MRB_METHOD_CFUNC_P
      return __fpga_sendv(self_, __fpga_mkval(4, mid), args, blk, true) # L:TAG_SYM mrb_funcall_with_block
    end
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
    p = __fpga_proc_new(__fpga_ld32(e + 8), __fpga_ci_tclass(ci), 256) # L:P_BODY L:PROC_STRICT mrb_proc_new と MRB_PROC_STRICT
    __fpga_st32(p + 24, __fpga_ld32(ci + 8)) # L:P_UPPER L:CI_PROC p->upper = ci->proc
    __fpga_exec_irep(self_, __fpga_obj(p), args, blk)
  end

  # sub / gsub のブロックか Hash の形: mrblib の String#__sub_loop を、このフレームの上で
  # C: picoruby-regexp/src/mruby/regexp.c sub_loop
  def __fpga_sub_loop(self_, re, repl, blk, global, bang)
    __fpga_exec_ruby_loop(self_, __fpga_addr(:__sub_loop), [re, repl, global, bang], blk)
  end

  # sub / gsub の置き換えが String の形: 新しい String、合わなければ nil。$~ も
  # C: picoruby-regexp/src/mruby/regexp.c sub_string
  def __fpga_sub_string(self_, re_obj, repl, global)
    re = __fpga_get_regexp(re_obj)
    bytes = __fpga_regexp_bytes_p(re, self_)
    out = __fpga_str_new_capa(__fpga_ld32(__fpga_addr(self_) + 8)) # L:S_LEN
    last = __fpga_temp_alloc(128) # int32_t last[PICORB_RX_MAX_NSAVE] (D84)
    n = __fpga_picorb_rx_sub(__fpga_ld32(re), __fpga_ld32(re + 4), __fpga_ld32(__fpga_addr(self_) + 16), __fpga_ld32(__fpga_addr(self_) + 8), # L:S_PTR L:S_LEN
                             __fpga_ld32(__fpga_addr(repl) + 16), __fpga_ld32(__fpga_addr(repl) + 8), global, bytes, last, out) # L:S_PTR L:S_LEN
    __fpga_raisef(IndexError, "undefined group name reference: %s", [n]) unless __fpga_tag(n) == 3 # L:TAG_INT
    __fpga_regexp_check_exec(re)
    __fpga_set_last_match(n > 0 ? __fpga_match_data_new(re_obj, self_, last, __fpga_ld32(__fpga_ld32(re) + 4), bytes, true) : nil)
    n > 0 ? out : nil
  end

  # C: picoruby-regexp/src/mruby/regexp.c literal_find
  def __fpga_literal_find(s, len, pos, needle, nlen)
    return -1 if pos + nlen > len
    at = __fpga_memsearch(needle, nlen, s + pos, len - pos)
    at < 0 ? -1 : pos + at
  end

  # 型も置き換えも String で、置き換えに \ が無い時は、Regexp を作らずに探して置き換える。使えなければ undef、合わなければ nil。$~ も
  # C: picoruby-regexp/src/mruby/regexp.c sub_literal
  def __fpga_sub_literal(self_, pattern, repl, global)
    pp = __fpga_ld32(__fpga_addr(pattern) + 16) # L:S_PTR
    plen = __fpga_ld32(__fpga_addr(pattern) + 8) # L:S_LEN
    rp = __fpga_ld32(__fpga_addr(repl) + 16) # L:S_PTR
    rlen = __fpga_ld32(__fpga_addr(repl) + 8) # L:S_LEN
    return __fpga_undef if plen == 0 || __fpga_str_binary_p(pattern) || __fpga_str_binary_p(self_)
    k = 0
    while k < rlen # memchr
      return __fpga_undef if __fpga_ld8(rp + k) == 92 # \
      k += 1
    end
    return __fpga_undef unless __fpga_str_valid_encoding_p(pattern) && __fpga_str_valid_encoding_p(self_)
    s = __fpga_ld32(__fpga_addr(self_) + 16) # L:S_PTR
    len = __fpga_ld32(__fpga_addr(self_) + 8) # L:S_LEN
    at = __fpga_literal_find(s, len, 0, pp, plen)
    if at < 0
      __fpga_set_last_match(nil)
      return nil
    end
    out = __fpga_str_new_capa(len)
    last = 0
    found = at
    while at >= 0
      __fpga_str_cat(out, s + last, at - last)
      __fpga_str_cat(out, rp, rlen)
      found = at
      last = at + plen
      break unless global
      at = __fpga_literal_find(s, len, last, pp, plen)
    end
    __fpga_str_cat(out, s + last, len - last)
    caps = __fpga_temp_alloc(8) # int32_t caps[2] (D84)
    __fpga_st32(caps, found)
    __fpga_st32(caps + 4, found + plen)
    pat = pattern
    unless __fpga_frozen_p(__fpga_addr(pattern))
      pat = __fpga_str_dup(pattern)
      __fpga_obj_freeze(pat)
    end
    __fpga_set_last_match(__fpga_match_data_new(pat, self_, caps, 2, false, true))
    out
  end

  # sub、gsub、sub!、gsub! の本体
  # C: picoruby-regexp/src/mruby/regexp.c sub_common
  def __fpga_sub_common(self_, args, blk, global, bang)
    pattern = __fpga_aref(args, 0) # mrb_get_args "o*&"
    argc = __fpga_alen(args) - 1
    __fpga_check_frozen(__fpga_addr(self_)) if bang # mrb_check_frozen_value
    result = __fpga_undef
    if argc == 1 && __fpga_tag(pattern) == 7 && __fpga_tt(__fpga_addr(pattern)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
      repl = __fpga_aref(args, 1)
      if __fpga_tag(repl) == 7 && __fpga_tt(__fpga_addr(repl)) == 18 # L:TAG_OBJ L:TT_STRING
        result = __fpga_sub_literal(self_, pattern, repl, global)
      end
    end
    if (__fpga_tag(result) == 6) == false # L:TAG_UNDEF 済んだ
    elsif argc == 1
      re = __fpga_pattern_regexp(pattern)
      repl = __fpga_aref(args, 1)
      return __fpga_sub_loop(self_, re, repl, nil, global, bang) if __fpga_hash_p(repl)
      unless __fpga_tag(repl) == 7 && __fpga_tt(__fpga_addr(repl)) == 18 # L:TAG_OBJ L:TT_STRING
        __fpga_raisef(TypeError, "no implicit conversion of %C into String", [__fpga_obj_class(repl)])
      end
      result = __fpga_sub_string(self_, re, repl, global)
    elsif argc == 0 && (__fpga_tag(blk) == 0) == false # L:TAG_NIL
      return __fpga_sub_loop(self_, __fpga_pattern_regexp(pattern), nil, blk, global, bang)
    else
      __fpga_raisef(ArgumentError, "wrong number of arguments (given %i, expected 2)", [argc + 1])
    end
    if bang
      return nil if __fpga_tag(result) == 0 # L:TAG_NIL
      return self_.replace(result) # mrb_funcall_argv(replace)
    end
    __fpga_tag(result) == 0 ? __fpga_str_dup(self_) : result # L:TAG_NIL
  end

  # 引数の並びの頭が Regexp なら、その Regexp (C は bool と *re)。ほかは nil
  # C: picoruby-regexp/src/mruby/regexp.c regexp_first
  def __fpga_regexp_first(args)
    return nil if __fpga_alen(args) < 1 || __fpga_regexp_p(__fpga_aref(args, 0)) == false
    __fpga_aref(args, 0)
  end

  # VM の元の版 (init で別の名前に残したもの) を呼ぶ
  # C: picoruby-regexp/src/mruby/regexp.c fallback
  def __fpga_regexp_fallback(self_, name, args, blk)
    __fpga_sendv(self_, name, args, blk, true) # mrb_funcall_with_block
  end

  # C: picoruby-regexp/src/mruby/regexp.c match_start
  def __fpga_regexp_match_start(str, md)
    m = __fpga_get_match_data(md)
    __fpga_md_offset_value(str, m, __fpga_ld32(__fpga_ld32(m)))
  end

  # cpos より前から始まる最後の合い (MatchData か nil)。$~ も
  # C: picoruby-regexp/src/mruby/regexp.c regexp_rmatch_at
  def __fpga_regexp_rmatch_at(re_obj, str, cpos)
    re = __fpga_get_regexp(re_obj)
    s = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    bytes = __fpga_regexp_bytes_p(re, str)
    chars = bytes ? len : __fpga_picorb_utf8_length(s, len)
    cpos += chars if cpos < 0
    md = nil
    if cpos >= 0
      cpos = chars if cpos > chars
      b = bytes ? cpos : __fpga_picorb_utf8_char_to_byte(s, len, cpos)
      caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
      hit = __fpga_picorb_rx_rindex(__fpga_ld32(re), __fpga_ld32(re + 4), s, len, b, bytes, caps)
      __fpga_regexp_check_exec(re)
      md = __fpga_match_data_new(re_obj, str, caps, __fpga_ld32(__fpga_ld32(re) + 4), bytes, true) if hit
    end
    __fpga_set_last_match(md)
    md
  end

  # String#[] と slice の Regexp の形
  # C: picoruby-regexp/src/mruby/regexp.c aref_common
  def __fpga_regexp_aref_common(self_, args, blk, fallback_name)
    re = __fpga_regexp_first(args)
    return __fpga_regexp_fallback(self_, fallback_name, args, blk) if re == nil
    __fpga_check_argc(args, 1, 2) # mrb_get_args "o|o"
    cap = __fpga_alen(args) > 1 ? __fpga_aref(args, 1) : nil
    md = __fpga_regexp_match_at(re, self_, 0, true)
    return md if __fpga_tag(md) == 0 # L:TAG_NIL
    m = __fpga_get_match_data(md)
    idx = 0
    unless __fpga_tag(cap) == 0 # L:TAG_NIL
      idx = __fpga_md_resolve(md, m, cap)
      return nil if idx == false
    end
    __fpga_md_group(md, m, idx)
  end

  # [前, 合い, 後] (合わなければ [str, "", ""]、右からなら ["", "", str])
  # C: picoruby-regexp/src/mruby/regexp.c partition_result
  def __fpga_partition_result(str, b, e, from_right)
    s = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    if b < 0
      p0 = from_right ? "" : __fpga_str_dup(str)
      p1 = ""
      p2 = from_right ? __fpga_str_dup(str) : ""
    else
      p0 = __fpga_str_new(s, b)
      p1 = __fpga_str_new(s + b, e - b)
      p2 = __fpga_str_new(s + e, len - e)
    end
    [p0, p1, p2] # mrb_ary_new_from_values
  end

  # C: picoruby-regexp/src/mruby/regexp.c rindex_bytes
  def __fpga_rindex_bytes(str, needle)
    nlen = __fpga_ld32(__fpga_addr(needle) + 8) # L:S_LEN
    sp = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    np = __fpga_ld32(__fpga_addr(needle) + 16) # L:S_PTR
    b = __fpga_ld32(__fpga_addr(str) + 8) - nlen # L:S_LEN
    while b >= 0
      return b if __fpga_memcmp(sp + b, np, nlen) == 0
      b -= 1
    end
    -1
  end

  # C: picoruby-regexp/src/mruby/regexp.c partition_common
  def __fpga_partition_common(self_, pat, from_right)
    b = -1
    e = -1
    if __fpga_regexp_p(pat)
      md = from_right ? __fpga_regexp_rmatch_at(pat, self_, __fpga_ld32(__fpga_addr(self_) + 8)) : __fpga_regexp_match_at(pat, self_, 0, true) # L:S_LEN
      unless __fpga_tag(md) == 0 # L:TAG_NIL
        m = __fpga_get_match_data(md)
        b = __fpga_ld32(__fpga_ld32(m))
        e = __fpga_ld32(__fpga_ld32(m) + 4)
      end
    else
      __fpga_ensure_string_type(pat)
      plen = __fpga_ld32(__fpga_addr(pat) + 8) # L:S_LEN
      b = from_right ? __fpga_rindex_bytes(self_, pat) : __fpga_str_index(self_, __fpga_ld32(__fpga_addr(pat) + 16), plen, 0) # L:S_PTR
      e = b + plen if b >= 0
    end
    __fpga_partition_result(self_, b, e, from_right)
  end

  # picoruby-regexp の gem の C の init のうち、実行時に要る所 (ROM の表は像が作る、D95)。core の mrblib の後に走る (D174):
  # allocate と MatchData.new の undef、$~ の仮想の大域変数、core の mrblib が定義した String#sub ほかの上書き
  # C: picoruby-regexp/src/mruby/regexp.c mrb_picoruby_regexp_gem_init (D174)
  def __fpga_init_regexp
    __fpga_undef_method(__fpga_singleton(Regexp), __fpga_addr(:allocate)) # mrb_undef_class_method_id
    slots = __fpga_obj(__fpga_ary_new_capa(16)) # rx_slots (PICORB_REGEXP_CACHE_SIZE の 8 つに Regexp と bytes)
    __fpga_ary_set(slots, 15, nil)
    __fpga_gc_register(slots)
    __fpga_st32(1151 * 4, __fpga_addr(slots)) # L:IMG_rx_slots L:WORD
    __fpga_st32(1152 * 4, 0) # L:IMG_rx_next L:WORD
    __fpga_gv_define_virtual(__fpga_addr(:$~), 1, 1) # backref_gv_get、backref_gv_set
    __fpga_undef_method(__fpga_singleton(MatchData), __fpga_addr(:new))
    s = __fpga_image(9) # L:IMG_string_class
    rom = __fpga_ld32(s + 16) # L:C_ROM
    __fpga_method_raw(s, __fpga_addr(:sub), __fpga_mt_get(rom, __fpga_addr(:sub)))
    __fpga_method_raw(s, __fpga_addr(:gsub), __fpga_mt_get(rom, __fpga_addr(:gsub)))
    __fpga_method_raw(s, __fpga_addr(:sub!), __fpga_mt_get(rom, __fpga_addr(:sub!)))
    __fpga_method_raw(s, __fpga_addr(:gsub!), __fpga_mt_get(rom, __fpga_addr(:gsub!)))
  end
end

# Regexp (picoruby-regexp の src/mruby/regexp.c)。物は class Regexp (CDATA) の data object で、data は picorb_regexp の番地
# (regexp_type は DATA_TYPE_REGEXP、D108)。型の文字列は iv の @source
class Regexp
  # 正規表現の literal の値。同じ型なら同じ凍った Regexp
  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_s_compile
  def self.compile(pattern, flags = nil, enc = nil)
    __fpga_regexp_from_args(pattern, flags, true)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_s_new
  def self.new(pattern, flags = nil, enc = nil)
    __fpga_regexp_from_args(pattern, flags, false)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_s_cache_size
  def self.__cache_size
    8 # PICORB_REGEXP_CACHE_SIZE
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_s_cache_max_bytes
  def self.__cache_max_bytes
    1024 # PICORB_REGEXP_CACHE_MAX_BYTES
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_s_last_match
  def self.last_match(arg = __fpga_undef)
    md = __fpga_last_match
    return __fpga_match_data_expose(md) if __fpga_tag(arg) == 6 # L:TAG_UNDEF argc == 0
    return md if __fpga_tag(md) == 0 # L:TAG_NIL
    m = __fpga_get_match_data(md)
    idx = __fpga_md_resolve(md, m, arg)
    return nil if idx == false
    __fpga_md_group(md, m, idx)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_escape
  def self.escape(str)
    __fpga_ensure_string_type(str) # mrb_get_args "S"
    out = __fpga_str_new_capa(__fpga_ld32(__fpga_addr(str) + 8)) # L:S_LEN
    __fpga_picorb_rx_escape(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8), out) # L:S_PTR L:S_LEN
    out
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_escape
  def self.quote(str)
    __fpga_ensure_string_type(str)
    out = __fpga_str_new_capa(__fpga_ld32(__fpga_addr(str) + 8)) # L:S_LEN
    __fpga_picorb_rx_escape(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_addr(str) + 8), out) # L:S_PTR L:S_LEN
    out
  end

  # dup と clone の写し: 型を compile し直して自分の prog と scratch を持つ
  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_init_copy
  def initialize_copy(src)
    return self if __fpga_tag(src) == __fpga_tag(self) && __fpga_int(src) == __fpga_int(self) # mrb_obj_equal
    __fpga_check_frozen(__fpga_addr(self)) # mrb_check_frozen_value (literal の分け合う Regexp は書き直せない)
    unless __fpga_tag(src) == 7 && __fpga_real(__fpga_addr(__fpga_class_of(src))) == __fpga_real(__fpga_addr(__fpga_class_of(self))) # L:TAG_OBJ mrb_obj_is_instance_of
      __fpga_raise(TypeError, "initialize_copy should take same class object")
    end
    from = __fpga_get_regexp(src)
    __fpga_raise(TypeError, "uninitialized Regexp") if from == 0
    re = __fpga_regexp_compile(__fpga_iv_get(src, __fpga_addr(:@source)), __fpga_ld32(from + 8), __fpga_and(__fpga_regex_prog_flags(__fpga_ld32(from)), 8) > 0) # REGEX_BYTES
    __fpga_regexp_free(__fpga_ld32(__fpga_addr(self) + 12)) # L:D_DATA DATA_PTR(copy)
    __fpga_data_init(self, re, 6) # L:DATA_TYPE_REGEXP
    self
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_match
  def match(str, pos = 0)
    pos = __fpga_as_int(pos) # mrb_get_args "o|i"
    return nil if __fpga_tag(str) == 0 # L:TAG_NIL
    __fpga_match_data_expose(__fpga_regexp_match_at(self, __fpga_regexp_target_str(str), pos, false))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_match_p
  def match?(str, pos = 0)
    pos = __fpga_as_int(pos)
    return false if __fpga_tag(str) == 0 # L:TAG_NIL
    __fpga_regexp_test_at(self, __fpga_regexp_target_str(str), pos)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_eqq
  def ===(obj)
    obj = __fpga_sym_str(__fpga_int(obj)) if __fpga_tag(obj) == 4 # L:TAG_SYM
    return false unless __fpga_tag(obj) == 7 && __fpga_tt(__fpga_addr(obj)) == 18 # L:TAG_OBJ L:TT_STRING
    __fpga_tag(__fpga_regexp_match_at(self, obj, 0, true)) == 0 ? false : true # L:TAG_NIL
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_match_op
  def =~(str)
    return nil if __fpga_tag(str) == 0 # L:TAG_NIL
    __fpga_regexp_index_of(self, __fpga_regexp_target_str(str))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_source
  def source
    __fpga_get_regexp(self)
    __fpga_iv_get(self, __fpga_addr(:@source))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_to_s
  def to_s
    re = __fpga_get_regexp(self)
    result = __fpga_str_new(0, 0)
    __fpga_picorb_rx_to_s_prefix(__fpga_ld32(re + 8), result)
    __fpga_str_cat_str(result, __fpga_iv_get(self, __fpga_addr(:@source)))
    __fpga_str_cat_str(result, ")")
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_inspect
  def inspect
    re = __fpga_get_regexp(self)
    result = __fpga_str_new(0, 0)
    __fpga_str_cat_str(result, "/")
    __fpga_str_cat_str(result, __fpga_iv_get(self, __fpga_addr(:@source)))
    __fpga_str_cat_str(result, "/")
    __fpga_picorb_rx_letters(__fpga_ld32(re + 8), result)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_casefold_p
  def casefold?
    __fpga_and(__fpga_ld32(__fpga_get_regexp(self) + 8), 1) > 0 # PICORB_RX_IGNORECASE
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_options
  def options
    __fpga_ld32(__fpga_get_regexp(self) + 8)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_names
  def names
    re = __fpga_get_regexp(self)
    prog = __fpga_ld32(re)
    n = __fpga_ld32(prog + 4) / 2
    ary = __fpga_obj(__fpga_ary_new_capa(0))
    g = 1
    while g < n
      name = __fpga_regex_group_name(prog, g)
      ary.__fpga_push1(__fpga_str_new(name, __fpga_regex_group_name_len(prog, g))) if name > 0 && __fpga_picorb_rx_name_is_first(prog, g)
      g += 1
    end
    ary
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_named_captures
  def named_captures
    re = __fpga_get_regexp(self)
    prog = __fpga_ld32(re)
    n = __fpga_ld32(prog + 4) / 2
    hash = __fpga_hash_new
    g = 1
    while g < n
      name = __fpga_regex_group_name(prog, g)
      if name > 0
        key = __fpga_str_new(name, __fpga_regex_group_name_len(prog, g))
        list = __fpga_hash_get(hash, key)
        if __fpga_tag(list) == 0 # L:TAG_NIL
          list = __fpga_obj(__fpga_ary_new_capa(0))
          __fpga_hash_set(hash, key, list)
        end
        list.__fpga_push1(g)
      end
      g += 1
    end
    hash
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_bmatch
  def __bmatch(str, bpos)
    __fpga_ensure_string_type(str) # mrb_get_args "Si"
    bpos = __fpga_as_int(bpos)
    re = __fpga_get_regexp(self)
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    r = __fpga_regexp_run_bytes(re, str, bpos, caps, false)
    return nil unless r
    __fpga_match_data_expose(__fpga_match_data_new(self, str, caps, __fpga_ld32(__fpga_ld32(re) + 4), r == 2, false))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_smatch
  def __smatch(str, bpos, anchored, fixed)
    __fpga_ensure_string_type(str) # mrb_get_args "Sibb"
    bpos = __fpga_as_int(bpos)
    re = __fpga_get_regexp(self)
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    return nil if bpos < 0 || bpos > len
    by = __fpga_regexp_bytes_p(re, str)
    off = fixed ? 0 : bpos
    caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
    s = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    unless __fpga_regex_exec_at(__fpga_ld32(re), s + off, len - off, bpos - off, caps, false, by, anchored ? true : false, __fpga_ld32(re + 4))
      __fpga_regexp_check_exec(re)
      return nil
    end
    nsave = __fpga_ld32(__fpga_ld32(re) + 4)
    i = 0
    while i < nsave
      v = __fpga_int32(__fpga_ld32(caps + 4 * i))
      __fpga_st32(caps + 4 * i, v + off) if v >= 0
      i += 1
    end
    __fpga_match_data_expose(__fpga_match_data_new(self, str, caps, nsave, by, false))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_footprint
  def __footprint
    __fpga_ld32(__fpga_get_regexp(self) + 12)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_bytes_p
  def __bytes?
    __fpga_and(__fpga_regex_prog_flags(__fpga_ld32(__fpga_get_regexp(self))), 8) > 0 # REGEX_BYTES
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_regexp_has_high_p
  def __has_high?
    __fpga_and(__fpga_regex_prog_flags(__fpga_ld32(__fpga_get_regexp(self))), 16) > 0 # REGEX_HAS_HIGH
  end
end

# MatchData。物は class MatchData (CDATA) の data object で、data は picorb_match_data の番地 (match_data_type は DATA_TYPE_MATCH_DATA)。
# 凍った文字列は iv の @string、Regexp は @regexp
class MatchData
  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_init_copy
  def initialize_copy(src)
    return self if __fpga_tag(src) == __fpga_tag(self) && __fpga_int(src) == __fpga_int(self) # mrb_obj_equal
    unless __fpga_tag(src) == 7 && __fpga_real(__fpga_addr(__fpga_class_of(src))) == __fpga_real(__fpga_addr(__fpga_class_of(self))) # L:TAG_OBJ mrb_obj_is_instance_of
      __fpga_raise(TypeError, "initialize_copy should take same class object")
    end
    from = __fpga_get_match_data(src)
    __fpga_raise(TypeError, "uninitialized MatchData") if from == 0
    nsave = __fpga_ld32(from + 4)
    caps = __fpga_malloc_simple(4 * nsave)
    md = __fpga_malloc_simple(16)
    if caps == 0 || md == 0
      __fpga_free(caps)
      __fpga_free(md)
      __fpga_raise_nomemory
    end
    __fpga_copy(caps, __fpga_ld32(from), 4 * nsave)
    __fpga_st32(md, caps)
    __fpga_st32(md + 4, nsave)
    __fpga_st32(md + 8, __fpga_ld32(from + 8))
    __fpga_st32(md + 12, 1) # busy
    __fpga_match_data_free(__fpga_ld32(__fpga_addr(self) + 12)) # L:D_DATA DATA_PTR(copy)
    __fpga_data_init(self, md, 7) # L:DATA_TYPE_MATCH_DATA
    self
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_aref
  def [](arg)
    md = __fpga_get_match_data(self)
    idx = __fpga_md_resolve(self, md, arg)
    return nil if idx == false
    __fpga_md_group(self, md, idx)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_to_a
  def to_a
    __fpga_md_groups(self, 0)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_captures
  def captures
    __fpga_md_groups(self, 1)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_length
  def length
    __fpga_ld32(__fpga_get_match_data(self) + 4) / 2
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_length
  def size
    __fpga_ld32(__fpga_get_match_data(self) + 4) / 2
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_string
  def string
    __fpga_get_match_data(self)
    __fpga_md_string(self)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_regexp
  def regexp
    __fpga_get_match_data(self)
    __fpga_md_regexp(self)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_pre_match
  def pre_match
    md = __fpga_get_match_data(self)
    str = __fpga_md_string(self)
    __fpga_str_new(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_ld32(md))) # L:S_PTR
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_post_match
  def post_match
    md = __fpga_get_match_data(self)
    str = __fpga_md_string(self)
    e = __fpga_ld32(__fpga_ld32(md) + 4)
    __fpga_str_new(__fpga_ld32(__fpga_addr(str) + 16) + e, __fpga_ld32(__fpga_addr(str) + 8) - e) # L:S_PTR L:S_LEN
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_begin
  def begin(arg)
    md = __fpga_get_match_data(self)
    idx = __fpga_md_offset_index(self, md, arg)
    b = __fpga_int32(__fpga_ld32(__fpga_ld32(md) + 8 * idx))
    return nil if b < 0
    __fpga_md_char_offset(self, md, b)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_end
  def end(arg)
    md = __fpga_get_match_data(self)
    idx = __fpga_md_offset_index(self, md, arg)
    e = __fpga_int32(__fpga_ld32(__fpga_ld32(md) + 8 * idx + 4))
    return nil if e < 0
    __fpga_md_char_offset(self, md, e)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_to_s
  def to_s
    __fpga_md_group(self, __fpga_get_match_data(self), 0)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_inspect
  def inspect
    md = __fpga_get_match_data(self)
    result = __fpga_str_new(0, 0)
    __fpga_str_cat_str(result, "#<MatchData ")
    __fpga_str_cat_str(result, __fpga_md_group(self, md, 0).inspect)
    n = __fpga_ld32(md + 4) / 2
    i = 1
    while i < n
      __fpga_str_cat_str(result, " ")
      __fpga_str_cat_str(result, __fpga_obj_as_string(i))
      __fpga_str_cat_str(result, ":")
      __fpga_str_cat_str(result, __fpga_md_group(self, md, i).inspect)
      i += 1
    end
    __fpga_str_cat_str(result, ">")
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_bytes_p
  def __bytes?
    __fpga_ld32(__fpga_get_match_data(self) + 8) > 0
  end

  # String の型で合わせ、まだ Regexp を作っていないか
  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_literal_p
  def __literal?
    __fpga_get_match_data(self)
    re = __fpga_iv_get(self, __fpga_addr(:@regexp))
    __fpga_tag(re) == 7 && __fpga_tt(__fpga_addr(re)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_byteoffset
  def byteoffset(arg)
    md = __fpga_get_match_data(self)
    idx = __fpga_md_offset_index(self, md, arg)
    caps = __fpga_ld32(md)
    b = __fpga_int32(__fpga_ld32(caps + 8 * idx))
    return nil if b < 0
    [b, __fpga_int32(__fpga_ld32(caps + 8 * idx + 4))] # mrb_ary_new_from_values
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_group_ref
  def __group(idx)
    idx = __fpga_as_int(idx) # mrb_get_args "i"
    md = __fpga_get_match_data(self)
    idx = __fpga_md_index(md, idx)
    return nil if idx == false
    __fpga_md_group(self, md, idx)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_pre_match
  def __pre_match
    md = __fpga_get_match_data(self)
    str = __fpga_md_string(self)
    __fpga_str_new(__fpga_ld32(__fpga_addr(str) + 16), __fpga_ld32(__fpga_ld32(md))) # L:S_PTR
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_post_match
  def __post_match
    md = __fpga_get_match_data(self)
    str = __fpga_md_string(self)
    e = __fpga_ld32(__fpga_ld32(md) + 4)
    __fpga_str_new(__fpga_ld32(__fpga_addr(str) + 16) + e, __fpga_ld32(__fpga_addr(str) + 8) - e) # L:S_PTR L:S_LEN
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_match_data_last_group
  def __last_group
    md = __fpga_get_match_data(self)
    i = __fpga_ld32(md + 4) / 2 - 1
    while i >= 1
      return __fpga_md_group(self, md, i) if __fpga_int32(__fpga_ld32(__fpga_ld32(md) + 8 * i)) >= 0
      i -= 1
    end
    nil
  end
end
