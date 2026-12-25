# firmware: mruby-pack の C (mrbgems/mruby-pack/src/pack.c: Array#pack、String#unpack、String#unpack1)。
# 写す build は host と同じ MRB_INT64 で MRB_USE_BIGINT 無し (pack_int_bits と unpack_long / unpack_quad の BIGINT の枝は無い)。
# littleendian (mruby/endian.h) は 1: R2P2 の build (RP2350) と host の byte の並び。pack は 1 バイトずつ書くので、
# 回路の記憶の向き (D01) は見えない。sizeof(int) は 4、sizeof(intptr_t) は 4 (D02、host は 8)。
# 結果の文字列は C と同じく BINARY の印を持つ (mrb_pack_pack の binary、unpacked_binary)。
# 定数: pack_dir は C の enum の順 (CHAR 0、SHORT 1、LONG 2、QUAD 3、BER 4、UTF8 5、DOUBLE 6、FLOAT 7、STR 8、HEX 9、BSTR 10、
# BASE64 11、UU 12、QENC 13、NUL 14、BACK 15、ABS 16、NONE 17)、pack_type (INTEGER 0、FLOAT 1、STRING 2、NONE 3)、
# PACK_FLAG_* (s 1、a 2、Z 4、SIGNED 8、GT 16、LT 32、WIDTH 64、LSB 128、COUNT2 256、LITTLEENDIAN 512)
class Array
  # C: mrbgems/mruby-pack/src/pack.c mrb_pack_pack
  def pack(fmt)
    tmpl = __fpga_pack_prepare_tmpl(fmt)
    # str_len_ensure を見る: 長さは書ける所で、directive が書くまで NUL
    result = __fpga_str_new_capa(128) # mrb_str_new(mrb, NULL, 128)
    __fpga_st32(__fpga_addr(result) + 8, 128) # L:S_LEN
    __fpga_fill(__fpga_ld32(__fpga_addr(result) + 16), 0, 128) # L:S_PTR memset
    aidx = 0
    ridx = 0
    # CRuby と同じく U m M u のほかの directive を使えば結果はバイト (ASCII-8BIT)、それだけなら文字
    binary = false
    while __fpga_pack_has_tmpl(tmpl)
      t = __fpga_pack_read_tmpl(tmpl)
      dir = __fpga_aref(t, 0)
      type = __fpga_aref(t, 1)
      count = __fpga_aref(t, 3)
      flags = __fpga_aref(t, 4)

      break if dir == 17 # PACK_DIR_NONE
      binary = true unless dir == 5 || dir == 11 || dir == 13 || dir == 12 # PACK_DIR_UTF8 BASE64 QENC UU
      grow = dir == 14 # PACK_DIR_NUL
      if dir == 15 # PACK_DIR_BACK
        __fpga_pack_check_x(ridx, count, "X")
        ridx -= count
        next
      elsif dir == 16 # PACK_DIR_ABS
        count -= ridx
        if count > 0
          grow = true # goto grow
        else
          count = 0 - count
          __fpga_pack_check_x(ridx, count, "@")
          ridx -= count
          next
        end
      end
      if grow
        __fpga_raise(RangeError, "negative (or overflowed) template size") if ridx > 2147483647 - count # INT_MAX goto overflow
        ridx += __fpga_pack_nul(result, ridx, count)
        next
      end

      __fpga_raise(ArgumentError, "too few arguments") if __fpga_and(flags, 64) > 0 && aidx >= __fpga_alen(self) # PACK_FLAG_WIDTH
      while aidx < __fpga_alen(self)
        break if count == 0 && __fpga_and(flags, 64) == 0 # PACK_FLAG_WIDTH

        # 1 つの要素を変えて詰める間に作った物 (Float から作った値など) は要素の後に要らないので、arena を要素ごとに返す
        ai = __fpga_gc_arena_save
        o = __fpga_aref(self, aidx)
        if type == 0 # PACK_TYPE_INTEGER
          o = __fpga_as_int(o) # mrb_ensure_integer_type
        elsif type == 1 # PACK_TYPE_FLOAT
          o = __fpga_mkval(5, __fpga_as_float(o)) unless __fpga_tag(o) == 5 # L:TAG_FLOAT mrb_ensure_float_type
        elsif type == 2 # PACK_TYPE_STRING
          __fpga_raisef(TypeError, "can't convert %T into String", [o]) unless __fpga_tag(o) == 7 && __fpga_tt(__fpga_addr(o)) == 18 # L:TAG_OBJ L:TT_STRING mrb_string_p
        end

        if dir == 0 # PACK_DIR_CHAR
          ridx += __fpga_pack_char(o, result, ridx, flags)
        elsif dir == 1 # PACK_DIR_SHORT
          ridx += __fpga_pack_short(o, result, ridx, flags)
        elsif dir == 2 # PACK_DIR_LONG
          ridx += __fpga_pack_long(o, result, ridx, flags)
        elsif dir == 3 # PACK_DIR_QUAD
          ridx += __fpga_pack_quad(o, result, ridx, flags)
        elsif dir == 4 # PACK_DIR_BER
          ridx += __fpga_pack_BER(o, result, ridx, flags)
        elsif dir == 6 # PACK_DIR_DOUBLE
          ridx += __fpga_pack_double(o, result, ridx, flags)
        elsif dir == 7 # PACK_DIR_FLOAT
          ridx += __fpga_pack_float(o, result, ridx, flags)
        elsif dir == 9 # PACK_DIR_HEX
          ridx += __fpga_pack_hex(o, result, ridx, count, flags)
        elsif dir == 10 # PACK_DIR_BSTR
          ridx += __fpga_pack_bstr(o, result, ridx, count, flags)
        elsif dir == 8 # PACK_DIR_STR
          ridx += __fpga_pack_str(o, result, ridx, count, flags)
        elsif dir == 11 # PACK_DIR_BASE64
          ridx += __fpga_pack_base64(o, result, ridx, count)
        elsif dir == 12 # PACK_DIR_UU
          ridx += __fpga_pack_uu(o, result, ridx, count)
        elsif dir == 13 # PACK_DIR_QENC
          ridx += __fpga_pack_qenc(o, result, ridx, count)
        elsif dir == 5 # PACK_DIR_UTF8
          ridx += __fpga_pack_utf8(o, result, ridx, count, flags)
        end
        __fpga_gc_arena_restore(ai)
        if __fpga_and(flags, 256) > 0 # PACK_FLAG_COUNT2
          # always consumes 1 entry
          aidx += 1
          break
        end
        count -= 1 if count > 0
        aidx += 1
      end
      __fpga_raise(RangeError, "negative (or overflowed) template size") if ridx < 0 # overflow:
    end

    __fpga_str_resize(result, ridx)
    __fpga_str_encoding_set(result, true) if binary
    result
  end
end

class String
  # C: mrbgems/mruby-pack/src/pack.c mrb_pack_unpack
  def unpack(fmt)
    __fpga_pack_unpack(self, fmt, false)
  end

  # C: mrbgems/mruby-pack/src/pack.c mrb_pack_unpack1
  def unpack1(fmt)
    __fpga_pack_unpack(self, fmt, true)
  end
end

class Object
  # a A Z m M u が積んだばかりの文字列はバイト (CRuby の ASCII-8BIT と同じ): 文字でなくバイトで数える
  # C: mrbgems/mruby-pack/src/pack.c unpacked_binary
  def __fpga_pack_unpacked_binary(ary)
    n = __fpga_alen(ary)
    return if n == 0 # mrb_ary_entry(ary, -1) は nil
    s = __fpga_aref(ary, n - 1)
    __fpga_str_encoding_set(s, true) if __fpga_tag(s) == 7 && __fpga_tt(__fpga_addr(s)) == 18 # L:TAG_OBJ L:TT_STRING
  end

  # 整数の要素のビット (BIGINT が無いので mrb_integer そのまま)
  # C: mrbgems/mruby-pack/src/pack.c pack_int_bits
  def __fpga_pack_int_bits(o)
    o
  end

  # C: mrbgems/mruby-pack/src/pack.c base64chars
  def __fpga_pack_base64chars(i)
    i < 26 ? 65 + i : (i < 52 ? 71 + i : (i < 62 ? i - 4 : (i == 62 ? 43 : 47)))
  end

  # c < 128。IGN は 255、PAD は 254
  # C: mrbgems/mruby-pack/src/pack.c base64_dec_tab
  def __fpga_pack_base64_dec_tab(c)
    if c >= 65 && c <= 90 # 'A'..'Z'
      c - 65
    elsif c >= 97 && c <= 122 # 'a'..'z'
      c - 71
    elsif c >= 48 && c <= 57 # '0'..'9'
      c + 4
    elsif c == 43 # '+'
      62
    elsif c == 47 # '/'
      63
    elsif c == 61 # '=' PAD
      254
    else
      255 # IGN
    end
  end

  # C: mrbgems/mruby-pack/src/pack.c hex_lookup
  def __fpga_pack_hex_lookup(c)
    if c >= 48 && c <= 57 # '0'..'9'
      c - 48
    elsif c >= 65 && c <= 70 # 'A'..'F'
      c - 55
    elsif c >= 97 && c <= 102 # 'a'..'f'
      c - 87
    else
      -1
    end
  end

  # C: mrbgems/mruby-pack/src/pack.c char_to_bit
  def __fpga_pack_char_to_bit(c)
    c == 49 ? 1 : 0 # '1'
  end

  # C: mrbgems/mruby-pack/src/pack.c bit_to_char
  def __fpga_pack_bit_to_char(b)
    48 + b # '0' '1'
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_8_bits_msb
  def __fpga_pack_8_bits_msb(src)
    result = 0
    k = 0
    while k < 8
      result = __fpga_or(result, __fpga_shl(__fpga_pack_char_to_bit(__fpga_ld8(src + k)), 7 - k))
      k += 1
    end
    result
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_8_bits_lsb
  def __fpga_pack_8_bits_lsb(src)
    result = 0
    k = 0
    while k < 8
      result = __fpga_or(result, __fpga_shl(__fpga_pack_char_to_bit(__fpga_ld8(src + k)), k))
      k += 1
    end
    result
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_8_bits_msb
  def __fpga_pack_unpack_8_bits_msb(byte, dst)
    k = 0
    while k < 8
      __fpga_st8(dst + k, __fpga_pack_bit_to_char(__fpga_and(__fpga_shr(byte, 7 - k), 1)))
      k += 1
    end
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_8_bits_lsb
  def __fpga_pack_unpack_8_bits_lsb(byte, dst)
    k = 0
    while k < 8
      __fpga_st8(dst + k, __fpga_pack_bit_to_char(__fpga_and(__fpga_shr(byte, k), 1)))
      k += 1
    end
  end

  # CHAR_NULL 1、CHAR_SPACE 2
  # C: mrbgems/mruby-pack/src/pack.c char_class
  def __fpga_pack_char_class(c)
    return 1 if c == 0 # '\0'
    return 2 if c == 32 || (c >= 9 && c <= 13) # ' ' '\t' '\n' '\v' '\f' '\r'
    0
  end

  # 0 はそのまま、1 は =XX、2 は改行
  # C: mrbgems/mruby-pack/src/pack.c qprint_encode_type
  def __fpga_pack_qprint_encode_type(c)
    return 0 if c == 9 # '\t'
    return 2 if c == 10 # '\n'
    return 1 if c < 32 || c == 61 || c >= 127 # 制御文字、'='、DEL と上位のバイト
    0
  end

  # C: mrbgems/mruby-pack/src/pack.c uu_encode_table
  def __fpga_pack_uu_encode_table(i)
    i == 0 ? 96 : 32 + i # '`'
  end

  # c - 32 (0〜95) の値。-1 は UU の文字でない
  # C: mrbgems/mruby-pack/src/pack.c uu_decode_table
  def __fpga_pack_uu_decode_table(i)
    return i if i < 64
    i == 64 ? 0 : -1 # '`'
  end

  # [dir, type, size, base_flags] (format_info_t)
  # C: mrbgems/mruby-pack/src/pack.c pack_format_info
  def __fpga_pack_format_info(c)
    if c == 65 # 'A'
      [8, 2, 0, 320] # STR STRING WIDTH|COUNT2
    elsif c == 97 # 'a'
      [8, 2, 0, 322] # STR STRING WIDTH|COUNT2|a
    elsif c == 66 # 'B'
      [10, 2, 0, 256] # BSTR STRING COUNT2
    elsif c == 98 # 'b'
      [10, 2, 0, 384] # BSTR STRING COUNT2|LSB
    elsif c == 67 # 'C'
      [0, 0, 1, 0] # CHAR INTEGER
    elsif c == 99 # 'c'
      [0, 0, 1, 8] # CHAR INTEGER SIGNED
    elsif c == 68 || c == 100 # 'D' 'd'
      [6, 1, 8, 8] # DOUBLE FLOAT SIGNED
    elsif c == 69 # 'E'
      [6, 1, 8, 40] # DOUBLE FLOAT SIGNED|LT
    elsif c == 101 # 'e'
      [7, 1, 4, 40] # FLOAT FLOAT SIGNED|LT
    elsif c == 70 || c == 102 # 'F' 'f'
      [7, 1, 4, 8] # FLOAT FLOAT SIGNED
    elsif c == 71 # 'G'
      [6, 1, 8, 24] # DOUBLE FLOAT SIGNED|GT
    elsif c == 103 # 'g'
      [7, 1, 4, 24] # FLOAT FLOAT SIGNED|GT
    elsif c == 72 # 'H'
      [9, 2, 0, 256] # HEX STRING COUNT2
    elsif c == 104 # 'h'
      [9, 2, 0, 384] # HEX STRING COUNT2|LSB
    elsif c == 76 # 'L'
      [2, 0, 4, 0] # LONG INTEGER
    elsif c == 108 # 'l'
      [2, 0, 4, 8] # LONG INTEGER SIGNED
    elsif c == 77 # 'M'
      [13, 2, 0, 320] # QENC STRING WIDTH|COUNT2
    elsif c == 109 # 'm'
      [11, 2, 0, 320] # BASE64 STRING WIDTH|COUNT2
    elsif c == 78 # 'N'
      [2, 0, 4, 16] # LONG INTEGER GT
    elsif c == 110 # 'n'
      [1, 0, 2, 16] # SHORT INTEGER GT
    elsif c == 81 # 'Q'
      [3, 0, 8, 0] # QUAD INTEGER
    elsif c == 113 # 'q'
      [3, 0, 8, 8] # QUAD INTEGER SIGNED
    elsif c == 83 # 'S'
      [1, 0, 2, 0] # SHORT INTEGER
    elsif c == 115 # 's'
      [1, 0, 2, 8] # SHORT INTEGER SIGNED
    elsif c == 117 # 'u'
      [12, 2, 0, 320] # UU STRING WIDTH|COUNT2
    elsif c == 85 # 'U'
      [5, 0, 0, 0] # UTF8 INTEGER
    elsif c == 86 # 'V'
      [2, 0, 4, 32] # LONG INTEGER LT
    elsif c == 118 # 'v'
      [1, 0, 2, 32] # SHORT INTEGER LT
    elsif c == 119 # 'w'
      [4, 0, 0, 8] # BER INTEGER SIGNED
    elsif c == 120 # 'x'
      [14, 3, 0, 0] # NUL NONE
    elsif c == 88 # 'X'
      [15, 3, 0, 0] # BACK NONE
    elsif c == 64 # '@'
      [16, 3, 0, 0] # ABS NONE
    elsif c == 90 # 'Z'
      [8, 2, 0, 324] # STR STRING WIDTH|COUNT2|Z
    else
      [17, 3, 0, 0] # NONE NONE
    end
  end

  # C: mrbgems/mruby-pack/src/pack.c hex2int
  def __fpga_pack_hex2int(ch)
    __fpga_pack_hex_lookup(ch)
  end

  # pack() が埋める文字列は、長さが書いた所でなく書ける所 (mrb_pack_pack が最後に書いた所で切る)。その間の書ける所は
  # 生きた String の中身なので、確保の返したままでなく NUL で埋める
  # C: mrbgems/mruby-pack/src/pack.c str_len_ensure
  def __fpga_pack_str_len_ensure(str, len)
    n = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN RSTRING_LEN
    __fpga_raise(RangeError, "negative (or overflowed) integer") if len < 0
    if len > n
      was = n
      while len > n
        if n <= 0 || n > 4611686018427387903 # MRB_INT_MAX / 2 (doubling would not get there)
          n = len
          break
        end
        n *= 2
      end
      str = __fpga_str_resize(str, n)
      __fpga_fill(__fpga_ld32(__fpga_addr(str) + 16) + was, 0, n - was) # L:S_PTR memset
    end
    str
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_char
  def __fpga_pack_char(o, str, sidx, flags)
    str = __fpga_pack_str_len_ensure(str, sidx + 1)
    __fpga_st8(__fpga_ld32(__fpga_addr(str) + 16) + sidx, __fpga_and(__fpga_pack_int_bits(o), 255)) # L:S_PTR (char)
    1
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_char
  def __fpga_pack_unpack_char(src, srclen, ary, flags)
    c = __fpga_ld8(src)
    if __fpga_and(flags, 8) > 0 # PACK_FLAG_SIGNED
      ary.__fpga_push1(c >= 128 ? c - 256 : c) # *(signed char*)src
    else
      ary.__fpga_push1(c) # *(unsigned char*)src
    end
    1
  end

  # le_idx16 は {0, 1}、be_idx16 は {1, 0}
  # C: mrbgems/mruby-pack/src/pack.c pack_short
  def __fpga_pack_short(o, str, sidx, flags)
    str = __fpga_pack_str_len_ensure(str, sidx + 2)
    n = __fpga_and(__fpga_pack_int_bits(o), 65535) # (uint16_t)
    dptr = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    __fpga_st8(dptr + (le ? 0 : 1), __fpga_and(n, 255))
    __fpga_st8(dptr + (le ? 1 : 0), __fpga_shr(n, 8))
    2
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_short
  def __fpga_pack_unpack_short(src, srclen, ary, flags)
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    n = __fpga_or(__fpga_shl(__fpga_ld8(src + (le ? 1 : 0)), 8), __fpga_ld8(src + (le ? 0 : 1)))
    n -= 65536 if __fpga_and(flags, 8) > 0 && n >= 32768 # PACK_FLAG_SIGNED
    ary.__fpga_push1(n)
    2
  end

  # le_idx32 は {0, 1, 2, 3}、be_idx32 は {3, 2, 1, 0}
  # C: mrbgems/mruby-pack/src/pack.c pack_long
  def __fpga_pack_long(o, str, sidx, flags)
    str = __fpga_pack_str_len_ensure(str, sidx + 4)
    n = __fpga_and(__fpga_pack_int_bits(o), 4294967295) # (uint32_t)
    dptr = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    k = 0
    while k < 4
      __fpga_st8(dptr + (le ? k : 3 - k), __fpga_and(__fpga_shr(n, k * 8), 255))
      k += 1
    end
    4
  end

  # MRB_INT64 なので uint32_t はどれも mrb_int に入る (UINT_OVERFLOW_P と u32tostr の枝は無い)
  # C: mrbgems/mruby-pack/src/pack.c unpack_long
  def __fpga_pack_unpack_long(src, srclen, ary, flags)
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    ul = 0
    k = 3
    while k >= 0
      ul = __fpga_or(__fpga_shl(ul, 8), __fpga_ld8(src + (le ? k : 3 - k)))
      k -= 1
    end
    if __fpga_and(flags, 8) > 0 # PACK_FLAG_SIGNED
      n = ul >= 2147483648 ? ul - 4294967296 : ul # (int32_t)ul
    else
      n = ul
    end
    ary.__fpga_push1(n)
    4
  end

  # le_idx64 は {0, 1, ... 7}、be_idx64 は {7, 6, ... 0}
  # C: mrbgems/mruby-pack/src/pack.c pack_quad
  def __fpga_pack_quad(o, str, sidx, flags)
    str = __fpga_pack_str_len_ensure(str, sidx + 8)
    n = __fpga_pack_int_bits(o)
    dptr = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    k = 0
    while k < 8
      __fpga_st8(dptr + (le ? k : 7 - k), __fpga_and(__fpga_shr(n, k * 8), 255))
      k += 1
    end
    8
  end

  # uint64_t の n (2 の補数の Integer) を 10 進の文字列に (snprintf の "%" PRIu64、MRB_NO_STDIO の枝の割り算の並び)。
  # 最初の 1 桁は n >> 1 を 5 で割って符号の無い割り算にする (D104)
  # C: mrbgems/mruby-pack/src/pack.c u64tostr
  def __fpga_pack_u64tostr(n)
    buf = __fpga_temp_alloc(60) # char msg[60] (D84)
    if n >= 0 && n < 10
      __fpga_st8(buf, 48 + n) # buf[0] = '0' + n
      return __fpga_str_new(buf, 1)
    end
    p = 60
    until n == 0
      if n < 0 # uint64_t の n / 10 と n % 10
        h = __fpga_and(__fpga_shr(n, 1), 9223372036854775807)
        q = h / 5
        d = 2 * (h - q * 5) + __fpga_and(n, 1)
      else
        q = n / 10
        d = __fpga_rem(n, 10)
      end
      p -= 1
      __fpga_st8(buf + p, 48 + d) # '0' + (n % 10)
      n = q
    end
    __fpga_str_new(buf + p, 60 - p)
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_quad
  def __fpga_pack_unpack_quad(src, srclen, ary, flags)
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    ull = 0
    k = 7
    while k >= 0
      ull = __fpga_or(__fpga_shl(ull, 8), __fpga_ld8(src + (le ? k : 7 - k)))
      k -= 1
    end
    if __fpga_and(flags, 8) > 0 # PACK_FLAG_SIGNED
      n = ull # int64_t sll (MRB_INT64 なので INT_OVERFLOW_P の枝は無い)
    else
      __fpga_raisef(RangeError, "cannot unpack to Integer: %s", [__fpga_pack_u64tostr(ull)]) if ull < 0 # UINT_OVERFLOW_P (ull > MRB_INT_MAX)
      n = ull
    end
    ary.__fpga_push1(n)
    8
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_BER
  def __fpga_pack_BER(o, str, sidx, flags)
    n = __fpga_as_int(o) # mrb_integer(mrb_ensure_int_type(mrb, o))
    __fpga_raise(ArgumentError, "can't compress negative numbers") if n < 0
    # fast path for 1-byte values (0-127)
    if n < 128
      str = __fpga_pack_str_len_ensure(str, sidx + 1)
      __fpga_st8(__fpga_ld32(__fpga_addr(str) + 16) + sidx, n) # L:S_PTR
      return 1
    end
    # fast path for 2-byte values (128-16383)
    if n < 16384
      str = __fpga_pack_str_len_ensure(str, sidx + 2)
      p = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
      __fpga_st8(p, __fpga_or(__fpga_shr(n, 7), 128))
      __fpga_st8(p + 1, __fpga_and(n, 127))
      return 2
    end
    # original algorithm for larger values
    i = 1
    while i < 9 # (int)sizeof(mrb_int) + 1
      mask = __fpga_xor(__fpga_shl(1, 7 * i) - 1, -1) # ~(((mrb_int)1 << (7 * i)) - 1)
      break if __fpga_and(n, mask) == 0
      i += 1
    end
    str = __fpga_pack_str_len_ensure(str, sidx + i)
    p = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    j = i
    while j > 0
      x = __fpga_and(__fpga_shr(n, 7 * (j - 1)), 127)
      x = __fpga_or(x, 128) if j > 1
      __fpga_st8(p, x)
      p += 1
      j -= 1
    end
    i
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_BER
  def __fpga_pack_unpack_BER(src, srclen, ary, flags)
    n = 0
    p = src
    e = p + srclen
    return 0 if srclen == 0
    i = 1
    while p < e
      # 次の << 7 であふれるか
      __fpga_raise(RangeError, "BER unpacking 'w' overflow") if n > 72057594037927935 # MRB_INT_MAX >> 7
      n = __fpga_shl(n, 7)
      n = __fpga_or(n, __fpga_and(__fpga_ld8(p), 127))
      break if __fpga_and(__fpga_ld8(p), 128) == 0
      p += 1
      i += 1
    end
    ary.__fpga_push1(n)
    i
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_double
  def __fpga_pack_double(o, str, sidx, flags)
    str = __fpga_pack_str_len_ensure(str, sidx + 8)
    n = __fpga_int(o) # converter.d = mrb_float(o) の converter.u
    dptr = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    k = 0
    while k < 8
      __fpga_st8(dptr + (le ? k : 7 - k), __fpga_and(__fpga_shr(n, k * 8), 255))
      k += 1
    end
    8
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_double
  def __fpga_pack_unpack_double(src, srclen, ary, flags)
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    u = 0
    k = 7
    while k >= 0
      u = __fpga_or(__fpga_shl(u, 8), __fpga_ld8(src + (le ? k : 7 - k)))
      k -= 1
    end
    ary.__fpga_push1(__fpga_float_value(u)) # mrb_float_value(mrb, converter.d)
    8
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_float
  def __fpga_pack_float(o, str, sidx, flags)
    str = __fpga_pack_str_len_ensure(str, sidx + 4)
    n = __fpga_f64_to_f32(__fpga_int(o)) # converter.f = (float)mrb_float(o) の converter.u (D50)
    dptr = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    k = 0
    while k < 4
      __fpga_st8(dptr + (le ? k : 3 - k), __fpga_and(__fpga_shr(n, k * 8), 255))
      k += 1
    end
    4
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_float
  def __fpga_pack_unpack_float(src, srclen, ary, flags)
    le = __fpga_and(flags, 512) > 0 # PACK_FLAG_LITTLEENDIAN
    u = 0
    k = 3
    while k >= 0
      u = __fpga_or(__fpga_shl(u, 8), __fpga_ld8(src + (le ? k : 3 - k)))
      k -= 1
    end
    ary.__fpga_push1(__fpga_float_value(__fpga_f32_to_f64(u))) # mrb_float_value(mrb, converter.f) (D50)
    4
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_utf8
  def __fpga_pack_utf8(o, str, sidx, count, flags)
    c = __fpga_as_int(o) # mrb_integer(mrb_ensure_int_type(mrb, o))
    # 0x7FFFFFFF までの値はどれも 6 バイトまでで綴る。負の値は (mrb_uint) で上限を越える
    __fpga_raise(RangeError, "pack(U): value out of range") if c < 0 || c > 2147483647
    uv = c
    len = uv < 128 ? 1 : (uv < 2048 ? 2 : (uv < 65536 ? 3 : (uv < 2097152 ? 4 : (uv < 67108864 ? 5 : 6))))
    # the bytes go straight into the string, from the last one back
    str = __fpga_pack_str_len_ensure(str, sidx + len)
    p = __fpga_ld32(__fpga_addr(str) + 16) + sidx # L:S_PTR
    if len == 1
      __fpga_st8(p, uv)
      return 1
    end
    i = len - 1
    while i > 0
      __fpga_st8(p + i, __fpga_or(128, __fpga_and(uv, 63)))
      uv = __fpga_shr(uv, 6)
      i -= 1
    end
    # the lead byte carries len high bits set
    __fpga_st8(p, __fpga_and(__fpga_or(__fpga_shr(65280, len), uv), 255)) # (char)((0xFF00 >> len) | uv)
    len
  end

  # 先頭のバイト lead (0xC0〜0xFF) の 2 バイト目の下限 (hi が真なら上限)
  # C: mrbgems/mruby-pack/src/pack.c unpack_utf8_bounds
  def __fpga_pack_unpack_utf8_bounds(lead, hi)
    return (lead >= 254 ? 127 : 191) if hi # FE FF は R(80,7F)、ほかは 0xBF
    return 192 if lead <= 193 # C0 C1
    return 160 if lead == 224 # E0
    return 144 if lead == 240 # F0
    return 136 if lead == 248 # F8
    return 132 if lead == 252 # FC
    128
  end

  # [n, uv] (C は n を返し uv に書く)。bounds は mruby-pack の unpack_utf8_bounds (firmware でこの scan を読むのは pack だけ)
  # C: include/mruby/internal.h mrb_utf8_scan
  def __fpga_utf8_scan(p, e)
    c = __fpga_ld8(p)
    # lead[c >> 3]
    n = c < 128 ? 1 : (c < 192 ? 0 : (c < 224 ? 2 : (c < 240 ? 3 : (c < 248 ? 4 : 0))))
    if n <= 1
      return [1, c] if n == 1
      # a continuation byte leads nothing; 0xF8-0xFD claim five or six
      return [(c < 248 || c >= 254) ? -1 : -5, 0] # MRB_UTF8_MALFORMED MRB_UTF8_LONG
    end
    return [-2, 0] if n > e - p # MRB_UTF8_TRUNCATED
    q1 = __fpga_ld8(p + 1)
    if q1 < __fpga_pack_unpack_utf8_bounds(c, false) || q1 > __fpga_pack_unpack_utf8_bounds(c, true)
      i = 1
      while i < n
        return [-1, 0] if (__fpga_and(__fpga_ld8(p + i), 192) == 128) == false # (signed char)q[i] >= -0x40 MRB_UTF8_MALFORMED
        i += 1
      end
      return [q1 < __fpga_pack_unpack_utf8_bounds(c, false) ? -3 : -4, 0] # MRB_UTF8_REDUNDANT MRB_UTF8_EXCLUDED
    end
    v = __fpga_or(__fpga_shl(__fpga_and(c, __fpga_shr(127, n)), 6), __fpga_and(q1, 63))
    if n > 2
      return [-1, 0] if (__fpga_and(__fpga_ld8(p + 2), 192) == 128) == false # MRB_UTF8_MALFORMED
      v = __fpga_or(__fpga_shl(v, 6), __fpga_and(__fpga_ld8(p + 2), 63))
      if n > 3
        return [-1, 0] if (__fpga_and(__fpga_ld8(p + 3), 192) == 128) == false # MRB_UTF8_MALFORMED
        v = __fpga_or(__fpga_shl(v, 6), __fpga_and(__fpga_ld8(p + 3), 63))
      end
    end
    [n, v]
  end

  # 5 バイトと 6 バイトの長さ (mrb_utf8_scan が読まずに返すもの)。[n, uv]
  # C: mrbgems/mruby-pack/src/pack.c unpack_utf8_long
  def __fpga_pack_unpack_utf8_long(q, len)
    q0 = __fpga_ld8(q)
    n = q0 < 252 ? 5 : 6
    return [-2, 0] if n > len # MRB_UTF8_TRUNCATED
    v = __fpga_and(q0, __fpga_shr(127, n))
    i = 1
    while i < n
      return [-1, 0] unless __fpga_and(__fpga_ld8(q + i), 192) == 128 # MRB_UTF8_MALFORMED
      v = __fpga_or(__fpga_shl(v, 6), __fpga_and(__fpga_ld8(q + i), 63))
      i += 1
    end
    q1 = __fpga_ld8(q + 1)
    return [-3, 0] if q1 < __fpga_pack_unpack_utf8_bounds(q0, false) # MRB_UTF8_REDUNDANT
    return [-4, 0] if q1 > __fpga_pack_unpack_utf8_bounds(q0, true) # MRB_UTF8_EXCLUDED
    [n, v]
  end

  # count 文字まで (-1 は全部) 読み、読んだバイトの数を返す
  # C: mrbgems/mruby-pack/src/pack.c unpack_utf8
  def __fpga_pack_unpack_utf8(src, srclen, ary, count)
    p = src
    e = src + srclen
    while (count == 0) == false && p < e
      c = __fpga_ld8(p)
      if c < 128
        ary.__fpga_push1(c)
        p += 1
        count -= 1
        next
      end
      # A shorter spelling of a value is reported apart from bytes that spell nothing, as CRuby reports it.
      r = __fpga_utf8_scan(p, e)
      r = __fpga_pack_unpack_utf8_long(p, e - p) if __fpga_aref(r, 0) == -5 # MRB_UTF8_LONG
      n = __fpga_aref(r, 0)
      __fpga_raise(ArgumentError, "redundant UTF-8 sequence") if n == -3 # MRB_UTF8_REDUNDANT
      if n == -2 # MRB_UTF8_TRUNCATED
        want = c < 224 ? 2 : (c < 240 ? 3 : (c < 248 ? 4 : (c < 252 ? 5 : 6)))
        __fpga_raisef(ArgumentError, "malformed UTF-8 character (expected %i bytes, given %i bytes)", [want, e - p])
      end
      __fpga_raise(ArgumentError, "malformed UTF-8 character") if n < 0
      ary.__fpga_push1(__fpga_aref(r, 1)) # MRB_FIXNUM_MAX は 0x7FFFFFFF より大きい (mrb_fixnum_value)
      p += n
      count -= 1
    end
    p - src
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_str
  def __fpga_pack_str(src, dst, didx, count, flags)
    sptr = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    slen = __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    # determine padding character based on format
    pad = __fpga_and(flags, 6) > 0 ? 0 : 32 # PACK_FLAG_a PACK_FLAG_Z: '\0'、ほかは ' '
    if count == 0
      return 0
    elsif count == -1
      copylen = slen
      padlen = __fpga_and(flags, 4) > 0 ? 1 : 0 # PACK_FLAG_Z
    elsif count < slen
      copylen = count
      padlen = 0
    else
      copylen = slen
      padlen = count - slen
    end
    # pre-allocate exact buffer size
    dst = __fpga_pack_str_len_ensure(dst, didx + copylen + padlen)
    dptr = __fpga_ld32(__fpga_addr(dst) + 16) + didx # L:S_PTR
    dptr0 = dptr
    if copylen > 0
      __fpga_copy(dptr, sptr, copylen) # memcpy
      dptr += copylen
    end
    if padlen > 0
      __fpga_fill(dptr, pad, padlen) # memset
      dptr += padlen
    end
    dptr - dptr0
  end

  # 中身の無い文字列を積んで 0 を返すなら真 (呼ぶ側が return 0)
  # C: mrbgems/mruby-pack/src/pack.c CHECK_UNPACK_LEN
  def __fpga_pack_check_unpack_len(slen, ary)
    return false if slen > 0
    ary.__fpga_push1(__fpga_str_new(0, 0))
    true
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_str
  def __fpga_pack_unpack_str(src, slen, ary, count, flags)
    return 0 if __fpga_pack_check_unpack_len(slen, ary)
    sptr = src
    slen = count if (count == -1) == false && count < slen
    copylen = slen
    if slen >= 0 && __fpga_and(flags, 4) > 0 # "Z" format
      cp = 0 # memchr(sptr, '\0', slen)
      k = 0
      while k < slen
        if __fpga_ld8(sptr + k) == 0
          cp = sptr + k
          break
        end
        k += 1
      end
      if cp > 0
        copylen = cp - sptr
        slen = copylen + 1 if count == -1
      end
    elsif __fpga_and(flags, 2) == 0 # "A" format - trim spaces and nulls
      copylen -= 1 while copylen > 0 && __fpga_and(__fpga_pack_char_class(__fpga_ld8(sptr + copylen - 1)), 3) > 0 # IS_PADDING_CHAR_A
    end
    # "a" format does no trimming
    copylen = 0 if copylen < 0
    ary.__fpga_push1(__fpga_str_new(sptr, copylen))
    slen
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_hex
  def __fpga_pack_hex(src, dst, didx, count, flags)
    sptr = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    slen = __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    if __fpga_and(flags, 128) > 0 # PACK_FLAG_LSB
      ashift = 0
      bshift = 4
    else
      ashift = 4
      bshift = 0
    end
    nchars = count
    if count == -1
      nchars = slen
    elsif slen > count
      slen = count
    end
    # one byte per two hex chars (nchars/2 + (nchars&1))
    output_bytes = nchars / 2 + __fpga_and(nchars, 1)
    dst = __fpga_pack_str_len_ensure(dst, didx + output_bytes)
    dptr = __fpga_ld32(__fpga_addr(dst) + 16) + didx # L:S_PTR
    dptr0 = dptr
    # process pairs of hex characters
    while slen >= 2
      a = __fpga_pack_hex2int(__fpga_ld8(sptr))
      sptr += 1
      break if a < 0
      b = __fpga_pack_hex2int(__fpga_ld8(sptr))
      sptr += 1
      break if b < 0
      __fpga_st8(dptr, __fpga_and(__fpga_shl(a, ashift) + __fpga_shl(b, bshift), 255))
      dptr += 1
      slen -= 2
    end
    # handle odd remaining character
    if slen > 0
      a = __fpga_pack_hex2int(__fpga_ld8(sptr))
      if a >= 0
        __fpga_st8(dptr, __fpga_and(__fpga_shl(a, ashift), 255))
        dptr += 1
      end
    end
    dptr - dptr0
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_hex
  def __fpga_pack_unpack_hex(src, slen, ary, count, flags)
    return 0 if __fpga_pack_check_unpack_len(slen, ary)
    if __fpga_and(flags, 128) > 0 # PACK_FLAG_LSB
      ashift = 0
      bshift = 4
    else
      ashift = 4
      bshift = 0
    end
    sptr = src
    sptr0 = sptr
    nchars = count == -1 ? slen * 2 : count
    dst = __fpga_str_new_capa(nchars) # mrb_str_new(mrb, NULL, nchars)
    __fpga_st32(__fpga_addr(dst) + 8, nchars) # L:S_LEN
    dptr = __fpga_ld32(__fpga_addr(dst) + 16) # L:S_PTR
    dptr0 = dptr
    # process full bytes when we need pairs of hex characters
    while slen > 0 && nchars >= 2
      byte = __fpga_ld8(sptr)
      sptr += 1
      slen -= 1
      __fpga_st8(dptr, __fpga_pack_hexadecimal(__fpga_and(__fpga_shr(byte, ashift), 15)))
      __fpga_st8(dptr + 1, __fpga_pack_hexadecimal(__fpga_and(__fpga_shr(byte, bshift), 15)))
      dptr += 2
      nchars -= 2
    end
    # handle remaining single character if count is odd
    if slen > 0 && nchars > 0
      byte = __fpga_ld8(sptr)
      sptr += 1
      __fpga_st8(dptr, __fpga_pack_hexadecimal(__fpga_and(__fpga_shr(byte, ashift), 15)))
      dptr += 1
    end
    dst = __fpga_str_resize(dst, dptr - dptr0)
    ary.__fpga_push1(dst)
    sptr - sptr0
  end

  # unpack_hex の const char hexadecimal[] = "0123456789abcdef"
  # C: mrbgems/mruby-pack/src/pack.c unpack_hex
  def __fpga_pack_hexadecimal(d)
    d < 10 ? 48 + d : 87 + d
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_bstr
  def __fpga_pack_bstr(src, dst, didx, count, flags)
    sptr = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    slen = __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    slen = count if (count == -1) == false && slen > count
    # calculate exact output size: (slen + 7) / 8
    output_bytes = (slen + 7) / 8
    dst = __fpga_pack_str_len_ensure(dst, didx + output_bytes)
    dptr = __fpga_ld32(__fpga_addr(dst) + 16) + didx # L:S_PTR
    dptr0 = dptr
    lsb = __fpga_and(flags, 128) > 0 # PACK_FLAG_LSB: pack_8_bits_lsb、ほかは pack_8_bits_msb
    # process 8 characters at a time
    full_bytes = slen / 8
    i = 0
    while i < full_bytes
      __fpga_st8(dptr, lsb ? __fpga_pack_8_bits_lsb(sptr) : __fpga_pack_8_bits_msb(sptr))
      dptr += 1
      sptr += 8
      i += 1
    end
    # handle remaining bits (partial byte)
    remaining_bits = __fpga_and(slen, 7) # slen % 8
    if remaining_bits > 0
      temp_chars = __fpga_temp_alloc(8) # char temp_chars[8] (D84)
      __fpga_fill(temp_chars, 48, 8) # {'0', ... '0'}
      __fpga_copy(temp_chars, sptr, remaining_bits) # copy remaining characters, padding with '0'
      __fpga_st8(dptr, lsb ? __fpga_pack_8_bits_lsb(temp_chars) : __fpga_pack_8_bits_msb(temp_chars))
      dptr += 1
    end
    dptr - dptr0
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_bstr
  def __fpga_pack_unpack_bstr(src, slen, ary, count, flags)
    return 0 if __fpga_pack_check_unpack_len(slen, ary)
    sptr0 = src
    sptr = sptr0
    nbits = count
    nbits = slen * 8 if count == -1 || count > slen * 8
    # pre-allocate exact output size
    dst = __fpga_str_new_capa(nbits) # mrb_str_new(mrb, NULL, nbits)
    __fpga_st32(__fpga_addr(dst) + 8, nbits) # L:S_LEN
    dptr = __fpga_ld32(__fpga_addr(dst) + 16) # L:S_PTR
    dptr0 = dptr
    lsb = __fpga_and(flags, 128) > 0 # PACK_FLAG_LSB: unpack_8_bits_lsb、ほかは unpack_8_bits_msb
    # process 8 bits (1 byte) at a time
    full_bytes = nbits / 8
    i = 0
    while i < full_bytes
      if lsb
        __fpga_pack_unpack_8_bits_lsb(__fpga_ld8(sptr), dptr)
      else
        __fpga_pack_unpack_8_bits_msb(__fpga_ld8(sptr), dptr)
      end
      sptr += 1
      dptr += 8
      i += 1
    end
    # handle remaining bits (partial byte)
    remaining_bits = __fpga_and(nbits, 7) # nbits % 8
    if remaining_bits > 0
      temp_chars = __fpga_temp_alloc(8) # char temp_chars[8] (D84)
      if lsb
        __fpga_pack_unpack_8_bits_lsb(__fpga_ld8(sptr), temp_chars)
      else
        __fpga_pack_unpack_8_bits_msb(__fpga_ld8(sptr), temp_chars)
      end
      sptr += 1
      # copy only the required number of characters
      __fpga_copy(dptr, temp_chars, remaining_bits)
      dptr += remaining_bits
    end
    dst = __fpga_str_resize(dst, dptr - dptr0)
    ary.__fpga_push1(dst)
    sptr - sptr0
  end

  # 3 バイトを 4 文字に (pack_base64 の各所の l の並び)。n は 1〜3 (足りない所は '=')
  # C: mrbgems/mruby-pack/src/pack.c pack_base64
  def __fpga_pack_base64_group(srcptr, n, dstptr)
    l = __fpga_shl(__fpga_ld8(srcptr), 16)
    l += __fpga_shl(__fpga_ld8(srcptr + 1), 8) if n > 1
    l += __fpga_ld8(srcptr + 2) if n > 2
    __fpga_st8(dstptr, __fpga_pack_base64chars(__fpga_and(__fpga_shr(l, 18), 63)))
    __fpga_st8(dstptr + 1, __fpga_pack_base64chars(__fpga_and(__fpga_shr(l, 12), 63)))
    __fpga_st8(dstptr + 2, n > 1 ? __fpga_pack_base64chars(__fpga_and(__fpga_shr(l, 6), 63)) : 61) # '='
    __fpga_st8(dstptr + 3, n > 2 ? __fpga_pack_base64chars(__fpga_and(l, 63)) : 61) # '='
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_base64
  def __fpga_pack_base64(src, dst, didx, count)
    srcptr = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    srclen = __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    return 0 if srclen == 0
    if (count == 0) == false && count < 3
      count = 45
    elsif count >= 3
      count -= __fpga_rem(count, 3)
    end
    # precise memory allocation
    dstlen = (srclen + 2) / 3 * 4
    dstlen += (srclen / count) + (__fpga_rem(srclen, count) == 0 ? 0 : 1) if count > 0
    dst = __fpga_pack_str_len_ensure(dst, didx + dstlen)
    dstptr = __fpga_ld32(__fpga_addr(dst) + 16) + didx # L:S_PTR
    dstptr0 = dstptr
    if count == 0
      # fast path: no line wrapping
      while srclen >= 3
        __fpga_pack_base64_group(srcptr, 3, dstptr)
        srcptr += 3
        srclen -= 3
        dstptr += 4
      end
    else
      # line wrapping path
      column = 0
      while srclen >= 3
        __fpga_pack_base64_group(srcptr, 3, dstptr)
        srcptr += 3
        srclen -= 3
        dstptr += 4
        column += 3
        if column == count
          __fpga_st8(dstptr, 10) # '\n'
          dstptr += 1
          column = 0
        end
      end
      # handle remaining 1-2 bytes
      if srclen == 1 || srclen == 2
        __fpga_pack_base64_group(srcptr, srclen, dstptr)
        dstptr += 4
        column += 3
      end
      if column > 0
        __fpga_st8(dstptr, 10) # '\n'
        dstptr += 1
      end
      return dstptr - dstptr0
    end
    # handle remaining 1-2 bytes for fast path
    if srclen == 1 || srclen == 2
      __fpga_pack_base64_group(srcptr, srclen, dstptr)
      dstptr += 4
    end
    dstptr - dstptr0
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_base64
  def __fpga_pack_unpack_base64(src, slen, ary)
    return 0 if __fpga_pack_check_unpack_len(slen, ary)
    sptr0 = src
    sptr = sptr0
    # estimate buffer size - may be shorter due to padding/whitespace
    dlen = (slen / 4 + 1) * 3
    dst = __fpga_str_new_capa(dlen) # mrb_str_new(mrb, NULL, dlen)
    __fpga_st32(__fpga_addr(dst) + 8, dlen) # L:S_LEN
    dptr0 = __fpga_ld32(__fpga_addr(dst) + 16) # L:S_PTR
    dptr = dptr0
    padding = 0
    i = 0
    ch = __fpga_temp_alloc(4) # unsigned char ch[4] (D84)
    partial = false
    while slen > 0
      # collect 4 valid base64 characters
      padding = 0
      i = 0
      while i < 4
        while true # do { ... } while (c >= sizeof(base64_dec_tab) || ch[i] == PACK_BASE64_IGNORE)
          if slen == 0
            slen -= 1
            partial = true # goto partial
            break
          end
          slen -= 1
          c = __fpga_ld8(sptr)
          sptr += 1
          next if c >= 128 # sizeof(base64_dec_tab)
          __fpga_st8(ch + i, __fpga_pack_base64_dec_tab(c))
          if __fpga_ld8(ch + i) == 254 # PACK_BASE64_PADDING
            __fpga_st8(ch + i, 0)
            padding += 1
          end
          break unless __fpga_ld8(ch + i) == 255 # PACK_BASE64_IGNORE
        end
        break if partial
        i += 1
      end
      break if partial
      # decode 4 characters to 3 bytes
      l = __fpga_shl(__fpga_ld8(ch), 18) + __fpga_shl(__fpga_ld8(ch + 1), 12) + __fpga_shl(__fpga_ld8(ch + 2), 6) + __fpga_ld8(ch + 3)
      __fpga_st8(dptr, __fpga_and(__fpga_shr(l, 16), 255))
      dptr += 1
      if padding == 0
        __fpga_st8(dptr, __fpga_and(__fpga_shr(l, 8), 255))
        __fpga_st8(dptr + 1, __fpga_and(l, 255))
        dptr += 2
      elsif padding == 1
        __fpga_st8(dptr, __fpga_and(__fpga_shr(l, 8), 255))
        dptr += 1
        break
      else
        break
      end
    end
    if partial
      # input ended inside a group: keep the bytes its leading characters hold
      if i - padding >= 2
        l = __fpga_shl(__fpga_ld8(ch), 18) + __fpga_shl(__fpga_ld8(ch + 1), 12) + (i - padding > 2 ? __fpga_shl(__fpga_ld8(ch + 2), 6) : 0)
        __fpga_st8(dptr, __fpga_and(__fpga_shr(l, 16), 255))
        dptr += 1
        if i - padding > 2
          __fpga_st8(dptr, __fpga_and(__fpga_shr(l, 8), 255))
          dptr += 1
        end
      end
    end
    # done:
    dst = __fpga_str_resize(dst, dptr - dptr0)
    ary.__fpga_push1(dst)
    sptr - sptr0
  end

  # =XX (hex_table は "0123456789ABCDEF")
  # C: mrbgems/mruby-pack/src/pack.c pack_qenc
  def __fpga_pack_qenc_hex(buff, i, byte)
    __fpga_st8(buff + i, 61) # '='
    h = __fpga_shr(__fpga_and(byte, 240), 4)
    __fpga_st8(buff + i + 1, h < 10 ? 48 + h : 55 + h)
    h = __fpga_and(byte, 15)
    __fpga_st8(buff + i + 2, h < 10 ? 48 + h : 55 + h)
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_qenc
  def __fpga_pack_qenc(src, dst, didx, count)
    buff = __fpga_temp_alloc(1024) # char buff[1024] (D84)
    s = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    send = s + __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    i = 0
    n = 0
    prev = -1 # EOF
    dlen = 0
    count = 72 if count <= 1
    while s < send
      byte = __fpga_ld8(s)
      encode_type = __fpga_pack_qprint_encode_type(byte)
      if encode_type == 0
        # ASCII printable fast path - most common case
        if (byte == 32 || byte == 9) && s + 1 < send && __fpga_ld8(s + 1) == 10 # ' ' '\t' の後に '\n'
          # Space/tab before newline needs encoding
          __fpga_pack_qenc_hex(buff, i, byte)
          i += 3
          n += 3
          prev = -1 # EOF
        else
          # Regular printable character - direct copy
          __fpga_st8(buff + i, byte)
          i += 1
          n += 1
          prev = byte
        end
      elsif encode_type == 2
        # Newline special handling
        if prev == 32 || prev == 9 # ' ' '\t'
          __fpga_st8(buff + i, 61) # '='
          __fpga_st8(buff + i + 1, byte)
          i += 2
        end
        __fpga_st8(buff + i, byte)
        i += 1
        n = 0
        prev = byte
      else
        # Character needs encoding
        __fpga_pack_qenc_hex(buff, i, byte)
        i += 3
        n += 3
        prev = -1 # EOF
      end
      # Check line length limit
      if n > count
        __fpga_st8(buff + i, 61) # '='
        __fpga_st8(buff + i + 1, 10) # '\n'
        i += 2
        n = 0
        prev = 10 # '\n'
      end
      # Flush buffer if getting full
      if i > 1019 # 1024 - 5
        __fpga_pack_str_len_ensure(dst, didx + dlen + i)
        __fpga_copy(__fpga_ld32(__fpga_addr(dst) + 16) + didx + dlen, buff, i) # L:S_PTR memcpy
        dlen += i
        i = 0
      end
      s += 1
    end
    # Add final soft line break if needed
    if n > 0
      __fpga_st8(buff + i, 61) # '='
      __fpga_st8(buff + i + 1, 10) # '\n'
      i += 2
    end
    # Flush remaining buffer
    if i > 0
      __fpga_pack_str_len_ensure(dst, didx + dlen + i)
      __fpga_copy(__fpga_ld32(__fpga_addr(dst) + 16) + didx + dlen, buff, i) # L:S_PTR memcpy
      dlen += i
    end
    dlen
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_qenc
  def __fpga_pack_unpack_qenc(src, slen, ary)
    return 0 if __fpga_pack_check_unpack_len(slen, ary)
    buf = __fpga_str_new_capa(slen) # mrb_str_new(mrb, 0, slen)
    __fpga_st32(__fpga_addr(buf) + 8, slen) # L:S_LEN
    s = src
    send = s + slen
    ptr = __fpga_ld32(__fpga_addr(buf) + 16) # L:S_PTR
    ptr0 = ptr
    rest = 0 # goto rest の ss
    while s < send
      # Fast path for non-encoded characters - most common case
      unless __fpga_ld8(s) == 61 # '='
        __fpga_st8(ptr, __fpga_ld8(s))
        ptr += 1
        s += 1
        next
      end
      # Handle =XX encoded sequences
      ss = s # この = から先を、読めない時にそのまま写す
      s += 1
      if s == send
        rest = ss
        break
      end
      # Handle soft line breaks: =\r\n or =\n
      if s + 1 < send && __fpga_ld8(s) == 13 && __fpga_ld8(s + 1) == 10 # '\r' '\n'
        s += 2 # Skip \r\n
        next
      end
      if __fpga_ld8(s) == 10 # '\n'
        s += 1 # Skip \n
        next
      end
      # Decode =XX hex sequence
      c1 = __fpga_pack_hex2int(__fpga_ld8(s))
      s += 1
      c2 = c1 == -1 || s == send ? -1 : __fpga_pack_hex2int(__fpga_ld8(s))
      if c2 == -1
        rest = ss
        break
      end
      __fpga_st8(ptr, __fpga_or(__fpga_shl(c1, 4), c2))
      ptr += 1
      s += 1
    end
    if rest > 0
      __fpga_copy(ptr, rest, send - rest)
      ptr += send - rest
    end
    buf = __fpga_str_resize(buf, ptr - ptr0)
    ary.__fpga_push1(buf)
    slen
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_uu
  def __fpga_pack_uu(src, dst, didx, count)
    s = __fpga_ld32(__fpga_addr(src) + 16) # L:S_PTR
    slen = __fpga_ld32(__fpga_addr(src) + 8) # L:S_LEN
    dlen = 0
    # The leading length character holds `count` in six bits, so a line can carry at most 63 bytes,
    # and encoding works on whole 3-byte groups.
    if count <= 2
      count = 45 # default line length for UU-encoding
    elsif count > 63
      count = 63
    end
    count -= __fpga_rem(count, 3)
    # Calculate buffer size by accounting for per-line encoding
    num_lines = slen / count + (__fpga_rem(slen, count) > 0 ? 1 : 0) # Number of lines
    total_encoded = 0
    temp_slen = slen
    # Calculate actual encoded size line by line
    while temp_slen > 0
      line_len = temp_slen > count ? count : temp_slen
      total_encoded += ((line_len + 2) / 3) * 4 # Each line's encoded size
      temp_slen -= line_len
    end
    # Total buffer = encoded data + (length char + newline) per line
    buffer_size = total_encoded + num_lines * 2
    __fpga_pack_str_len_ensure(dst, didx + buffer_size)
    dptr = __fpga_ld32(__fpga_addr(dst) + 16) + didx # L:S_PTR
    while slen > 0
      line_len = slen > count ? count : slen
      # Write line length character
      __fpga_st8(dptr, __fpga_pack_uu_encode_table(__fpga_and(line_len, 63)))
      dptr += 1
      dlen += 1
      processed = 0
      while processed < line_len
        # Process groups of 3 bytes -> 4 characters
        group = 0
        bytes_in_group = 0
        # Read up to 3 bytes
        k = 0
        while k < 3 && processed < line_len
          group = __fpga_or(__fpga_shl(group, 8), __fpga_ld8(s + processed))
          processed += 1
          bytes_in_group += 1
          k += 1
        end
        # Pad incomplete group with zeros
        group = __fpga_shl(group, (3 - bytes_in_group) * 8)
        # Extract 4 groups of 6 bits and encode
        __fpga_st8(dptr, __fpga_pack_uu_encode_table(__fpga_and(__fpga_shr(group, 18), 63)))
        __fpga_st8(dptr + 1, __fpga_pack_uu_encode_table(__fpga_and(__fpga_shr(group, 12), 63)))
        __fpga_st8(dptr + 2, __fpga_pack_uu_encode_table(__fpga_and(__fpga_shr(group, 6), 63)))
        __fpga_st8(dptr + 3, __fpga_pack_uu_encode_table(__fpga_and(group, 63)))
        dptr += 4
        dlen += 4
      end
      # Add newline
      __fpga_st8(dptr, 10) # '\n'
      dptr += 1
      dlen += 1
      s += line_len
      slen -= line_len
    end
    dlen
  end

  # 32〜127 の UU の文字の値。ほかは -1 (C の `*s >= 32 && *s < 128 && uu_decode_table[*s - 32] >= 0`)
  # C: mrbgems/mruby-pack/src/pack.c unpack_uu
  def __fpga_pack_uu_value(c)
    return -1 if c < 32 || c >= 128
    __fpga_pack_uu_decode_table(c - 32)
  end

  # C: mrbgems/mruby-pack/src/pack.c unpack_uu
  def __fpga_pack_unpack_uu(src, slen, ary)
    s = src
    send = s + slen
    est = slen * 3 / 4 # estimate result size
    result = __fpga_str_new_capa(est) # mrb_str_new(mrb, 0, slen * 3 / 4)
    __fpga_st32(__fpga_addr(result) + 8, est) # L:S_LEN
    dptr = __fpga_ld32(__fpga_addr(result) + 16) # L:S_PTR
    dptr_start = dptr
    while s < send
      # Skip empty lines and whitespace
      while s < send && (__fpga_ld8(s) == 10 || __fpga_ld8(s) == 13 || __fpga_ld8(s) == 32 || __fpga_ld8(s) == 9)
        s += 1
      end
      break if s >= send
      # Read line length
      line_len = __fpga_pack_uu_value(__fpga_ld8(s))
      break if line_len < 0 # Invalid length character
      s += 1
      # Empty line indicates end
      break if line_len == 0
      # Decode line data
      bytes_decoded = 0
      while bytes_decoded < line_len && s + 3 < send
        # Decode 4 characters to 3 bytes
        group = 0
        valid = true
        k = 0
        while k < 4
          v = s >= send ? -1 : __fpga_pack_uu_value(__fpga_ld8(s))
          if v < 0
            valid = false
            break
          end
          group = __fpga_or(__fpga_shl(group, 6), v) # (c[0] << 18) | (c[1] << 12) | (c[2] << 6) | c[3]
          s += 1
          k += 1
        end
        break unless valid
        # Extract up to 3 bytes, don't exceed line length
        bytes_to_extract = line_len - bytes_decoded > 3 ? 3 : line_len - bytes_decoded
        k = 0
        while k < bytes_to_extract
          __fpga_st8(dptr, __fpga_and(__fpga_shr(group, 16 - k * 8), 255))
          dptr += 1
          bytes_decoded += 1
          k += 1
        end
      end
      # Skip to end of line
      s += 1 while s < send && (__fpga_ld8(s) == 10) == false && (__fpga_ld8(s) == 13) == false
    end
    result = __fpga_str_resize(result, dptr - dptr_start)
    ary.__fpga_push1(result)
    slen
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_nul
  def __fpga_pack_nul(dst, didx, count)
    dst = __fpga_pack_str_len_ensure(dst, didx + count)
    __fpga_fill(__fpga_ld32(__fpga_addr(dst) + 16) + didx, 0, count) if count > 0 # L:S_PTR RSTRING_PTR(dst)[didx + i] = '\0'
    count
  end

  # c は 1 文字の String (mrb_vformat の %c の char)
  # C: mrbgems/mruby-pack/src/pack.c check_x
  def __fpga_pack_check_x(a, count, c)
    __fpga_raisef(ArgumentError, "%c outside of string", [c]) if a < count
  end

  # struct tmpl: {str (値、16 バイト), idx (4 バイト)} を C の局所変数の置き場に (D84)
  # C: mrbgems/mruby-pack/src/pack.c prepare_tmpl
  def __fpga_pack_prepare_tmpl(fmt)
    tmpl = __fpga_temp_alloc(20)
    __fpga_stv(tmpl, __fpga_ensure_string_type(fmt)) # mrb_get_args(mrb, "S", &tmpl->str)
    __fpga_st32(tmpl + 16, 0) # tmpl->idx = 0
    tmpl
  end

  # C: mrbgems/mruby-pack/src/pack.c has_tmpl
  def __fpga_pack_has_tmpl(tmpl)
    __fpga_ld32(tmpl + 16) < __fpga_ld32(__fpga_addr(__fpga_ldv(tmpl)) + 8) # L:S_LEN tmpl->idx < RSTRING_LEN(tmpl->str)
  end

  # [ok, endp, n] (C は TRUE / FALSE を返し、*endp と *np に書く)
  # C: src/readint.c mrb_read_int
  def __fpga_read_int(p, e)
    n = 0
    while (e == 0 || p < e) && __fpga_isdigit(__fpga_ld8(p))
      ch = __fpga_ld8(p) - 48
      return [false, p, n] if n > (9223372036854775807 - ch) / 10 # mrb_int_mul_overflow || mrb_int_add_overflow
      n = n * 10 + ch
      p += 1
    end
    [true, p, n]
  end

  # [dir, type, size, count, flags] (C は dir を返し、*typep *sizep *countp *flagsp に書く)
  # C: mrbgems/mruby-pack/src/pack.c read_tmpl
  def __fpga_pack_read_tmpl(tmpl)
    size = 0
    count = 1
    flags = 0
    dir = 17 # PACK_DIR_NONE
    type = 3 # PACK_TYPE_NONE
    str = __fpga_ldv(tmpl)
    tptr = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    tlen = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    while true # restart:
      idx = __fpga_ld32(tmpl + 16)
      return [17, type, size, count, flags] if idx >= tlen # PACK_DIR_NONE
      t = __fpga_ld8(tptr + idx)
      __fpga_st32(tmpl + 16, idx + 1)
      # alias:
      # Handle whitespace - skip and restart
      next if __fpga_isspace(t)
      # Special handling for runtime-dependent formats and special characters (sizeof(int) は 4、sizeof(intptr_t) は 4 (D02))
      if t == 73 || t == 74 # 'I' 'J'
        t = 76 # 'L'
      elsif t == 105 || t == 106 # 'i' 'j'
        t = 108 # 'l'
      elsif t == 35 # '#'
        idx = __fpga_ld32(tmpl + 16) + 1
        idx += 1 while idx < tlen && (__fpga_ld8(tptr + idx) == 10) == false # ++tmpl->idx < tlen && tptr[tmpl->idx] != '\n'
        __fpga_st32(tmpl + 16, idx)
        next # goto restart
      elsif t == 112 || t == 80 || t == 37 # 'p' 'P' '%'
        __fpga_raisef(ArgumentError, "%c is not supported", [__fpga_str_new(tptr + idx, 1)])
      end
      # Use O(1) lookup table for standard format characters
      info = __fpga_pack_format_info(t)
      if (__fpga_aref(info, 0) == 17) == false # PACK_DIR_NONE
        dir = __fpga_aref(info, 0)
        type = __fpga_aref(info, 1)
        size = __fpga_aref(info, 2)
        flags = __fpga_aref(info, 3)
        break
      end
      # Handle invalid characters
      c = __fpga_temp_alloc(1) # char c = (char)t
      __fpga_st8(c, t)
      __fpga_raisef(ArgumentError, "unknown unpack directive %!v", [__fpga_str_new(c, 1)])
    end
    # read suffix [0-9*_!<>]
    idx = __fpga_ld32(tmpl + 16)
    while idx < tlen
      ch = __fpga_ld8(tptr + idx)
      if __fpga_isdigit(ch)
        r = __fpga_read_int(tptr + idx, tptr + tlen)
        __fpga_raise(RuntimeError, "too big template length") if __fpga_aref(r, 0) == false || __fpga_aref(r, 2) > 2147483647 # INT_MAX
        count = __fpga_aref(r, 2)
        idx = __fpga_aref(r, 1) - tptr
        next
      elsif ch == 42 # '*'
        count = type == 3 ? 0 : -1 # PACK_TYPE_NONE
      elsif ch == 95 || ch == 33 || ch == 60 || ch == 62 # '_' '!' '<' '>'
        unless t == 115 || t == 83 || t == 105 || t == 73 || t == 108 || t == 76 || t == 113 || t == 81 # strchr("sSiIlLqQ", t)
          __fpga_raisef(ArgumentError, "'%c' allowed only after types sSiIlLqQ", [__fpga_str_new(tptr + idx, 1)])
        end
        if ch == 95 || ch == 33 # '_' '!'
          flags = __fpga_or(flags, 1) # PACK_FLAG_s
        elsif ch == 60 # '<'
          flags = __fpga_or(flags, 32) # PACK_FLAG_LT
        elsif ch == 62 # '>'
          flags = __fpga_or(flags, 16) # PACK_FLAG_GT
        end
      else
        break
      end
      idx += 1
    end
    __fpga_st32(tmpl + 16, idx)
    # littleendian は 1
    flags = __fpga_or(flags, 512) if __fpga_and(flags, 32) > 0 || __fpga_and(flags, 16) == 0 # PACK_FLAG_LT PACK_FLAG_GT PACK_FLAG_LITTLEENDIAN
    [dir, type, size, count, flags]
  end

  # C: mrbgems/mruby-pack/src/pack.c pack_unpack
  def __fpga_pack_unpack(str, fmt, single)
    tmpl = __fpga_pack_prepare_tmpl(fmt)
    srcidx = 0
    srclen = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    base = __fpga_ld32(__fpga_addr(str) + 16) # L:S_PTR
    result = []
    while __fpga_pack_has_tmpl(tmpl)
      t = __fpga_pack_read_tmpl(tmpl)
      dir = __fpga_aref(t, 0)
      size = __fpga_aref(t, 2)
      count = __fpga_aref(t, 3)
      flags = __fpga_aref(t, 4)

      break if dir == 17 # PACK_DIR_NONE
      if dir == 14 # PACK_DIR_NUL
        __fpga_pack_check_x(srclen - srcidx, count, "x")
        srcidx += count
        next
      elsif dir == 15 # PACK_DIR_BACK
        __fpga_pack_check_x(srcidx, count, "X")
        srcidx -= count
        next
      elsif dir == 16 # PACK_DIR_ABS
        __fpga_pack_check_x(srclen, count, "@")
        srcidx = count
        next
      end

      # unpack1 reads one element, so nothing after its first value can raise
      n = single && (count == 0) == false ? 1 : count
      sptr = base + srcidx
      if dir == 9 # PACK_DIR_HEX
        srcidx += __fpga_pack_unpack_hex(sptr, srclen - srcidx, result, count, flags)
        break if single # goto single_return
        next
      elsif dir == 10 # PACK_DIR_BSTR
        srcidx += __fpga_pack_unpack_bstr(sptr, srclen - srcidx, result, count, flags)
        break if single
        next
      elsif dir == 8 # PACK_DIR_STR
        srcidx += __fpga_pack_unpack_str(sptr, srclen - srcidx, result, count, flags)
        __fpga_pack_unpacked_binary(result)
        break if single
        next
      elsif dir == 11 # PACK_DIR_BASE64
        srcidx += __fpga_pack_unpack_base64(sptr, srclen - srcidx, result)
        __fpga_pack_unpacked_binary(result)
        break if single
        next
      elsif dir == 12 # PACK_DIR_UU
        srcidx += __fpga_pack_unpack_uu(sptr, srclen - srcidx, result)
        __fpga_pack_unpacked_binary(result)
        break if single
        next
      elsif dir == 13 # PACK_DIR_QENC
        srcidx += __fpga_pack_unpack_qenc(sptr, srclen - srcidx, result)
        __fpga_pack_unpacked_binary(result)
        break if single
        next
      elsif dir == 5 # PACK_DIR_UTF8 (reads its whole count in one call)
        srcidx += __fpga_pack_unpack_utf8(sptr, srclen - srcidx, result, n)
        if single # goto elements_end
          return __fpga_aref(result, 0) if __fpga_alen(result) > 0
        end
        next
      end

      # The elements to read: the count, cut to what the bytes left hold for a fixed size directive and to the bytes left for w,
      # whose elements take a byte at least.
      if size > 0
        fit = srcidx < srclen ? (srclen - srcidx) / size : 0
        n = fit if n < 0 || n > fit
      elsif n < 0 || n > srclen - srcidx
        n = srclen - srcidx
      end
      i = n
      while i > 0
        sptr = base + srcidx
        if dir == 0 # PACK_DIR_CHAR
          srcidx += __fpga_pack_unpack_char(sptr, srclen - srcidx, result, flags)
        elsif dir == 1 # PACK_DIR_SHORT
          srcidx += __fpga_pack_unpack_short(sptr, srclen - srcidx, result, flags)
        elsif dir == 2 # PACK_DIR_LONG
          srcidx += __fpga_pack_unpack_long(sptr, srclen - srcidx, result, flags)
        elsif dir == 3 # PACK_DIR_QUAD
          srcidx += __fpga_pack_unpack_quad(sptr, srclen - srcidx, result, flags)
        elsif dir == 4 # PACK_DIR_BER
          break if srcidx >= srclen # goto elements_end
          srcidx += __fpga_pack_unpack_BER(sptr, srclen - srcidx, result, flags)
        elsif dir == 7 # PACK_DIR_FLOAT
          srcidx += __fpga_pack_unpack_float(sptr, srclen - srcidx, result, flags)
        elsif dir == 6 # PACK_DIR_DOUBLE
          srcidx += __fpga_pack_unpack_double(sptr, srclen - srcidx, result, flags)
        else
          __fpga_raise(RuntimeError, "mruby-pack's bug")
        end
        i -= 1
      end
      # elements_end:
      if single
        # a directive short of bytes gives unpack1 no nil, and it goes on
        return __fpga_aref(result, 0) if __fpga_alen(result) > 0
        next
      end
      # A fixed size directive short of bytes answers nil for each element its count still asks for, as CRuby does,
      # whether a piece of one is left or nothing is.
      if size > 0
        while count > n
          result.__fpga_push1(nil)
          count -= 1
        end
      end
    end
    if single
      # single_return:
      return __fpga_aref(result, 0) if __fpga_alen(result) > 0
      return nil
    end
    result
  end
end
