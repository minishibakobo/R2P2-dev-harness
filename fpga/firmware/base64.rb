# firmware: picoruby-base64 の C (src/base64.c の符号器と復号器、src/mruby/base64.c)。mrblib (urlsafe の 2 つ) はそのまま像に入る。
# mrb_define_module_function_id なので、特異メソッドと private のインスタンスメソッドの両方 (可視性は像が棚卸しから付ける)
module Base64
  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_encode64
  def self.encode64(input)
    __fpga_base64_encode_value(input, 60) # BASE64_LINE_LEN
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_strict_encode64
  def self.strict_encode64(input)
    __fpga_base64_encode_value(input, 0)
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_decode64
  def self.decode64(input)
    __fpga_base64_decode_value(input, false)
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_strict_decode64
  def self.strict_decode64(input)
    __fpga_base64_decode_value(input, true)
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_encode64
  def encode64(input)
    __fpga_base64_encode_value(input, 60) # BASE64_LINE_LEN
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_strict_encode64
  def strict_encode64(input)
    __fpga_base64_encode_value(input, 0)
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_decode64
  def decode64(input)
    __fpga_base64_decode_value(input, false)
  end

  # C: picoruby-base64/src/mruby/base64.c mrb_base64_s_strict_decode64
  def strict_decode64(input)
    __fpga_base64_decode_value(input, true)
  end
end

class Object
  # C: picoruby-base64/src/mruby/base64.c base64_encode_value
  def __fpga_base64_encode_value(input, line_len)
    __fpga_ensure_string_type(input) # mrb_get_args の S
    len = __fpga_ld32(__fpga_addr(input) + 8) # L:S_LEN
    output = __fpga_str_new_capa(__fpga_base64_encoded_size(len, line_len))
    size = __fpga_base64_encode(__fpga_ld32(__fpga_addr(input) + 16), len, __fpga_ld32(__fpga_addr(output) + 16), line_len) # L:S_PTR
    __fpga_str_resize(output, size)
    output
  end

  # 復号した物は BINARY の文字列 (CRuby の ASCII-8BIT と同じく、添字はバイトを数える)
  # C: picoruby-base64/src/mruby/base64.c base64_decode_value
  def __fpga_base64_decode_value(input, strict)
    __fpga_ensure_string_type(input) # mrb_get_args の S
    len = __fpga_ld32(__fpga_addr(input) + 8) # L:S_LEN
    output = __fpga_str_new_capa(__fpga_base64_decoded_capa(len) - 1) # capa は NUL の分を持つ
    size = __fpga_base64_decode(__fpga_ld32(__fpga_addr(input) + 16), len, __fpga_ld32(__fpga_addr(output) + 16), strict) # L:S_PTR
    __fpga_raise(ArgumentError, "invalid base64") if size < 0
    __fpga_str_resize(output, size)
    __fpga_str_encoding_set(output, true)
    output
  end

  # C: picoruby-base64/src/base64.c base64_convert
  def __fpga_base64_convert(n)
    if n >= 48 && n <= 57 # '0'..'9'
      n + 4
    elsif n >= 65 && n <= 90 # 'A'..'Z'
      n - 65
    elsif n >= 97 && n <= 122 # 'a'..'z'
      n - 71
    elsif n == 43 # '+'
      62
    elsif n == 47 # '/'
      63
    else
      255
    end
  end

  # C: picoruby-base64/src/base64.c base64chars
  def __fpga_base64_char(i)
    i < 26 ? 65 + i : (i < 52 ? 71 + i : (i < 62 ? i - 4 : (i == 62 ? 43 : 47)))
  end

  # C: picoruby-base64/src/base64.c base64_encoded_size
  def __fpga_base64_encoded_size(len, line_len)
    chars = (len + 2) / 3 * 4
    return chars if line_len == 0 || chars == 0
    chars + (chars + line_len - 1) / line_len
  end

  # C: picoruby-base64/src/base64.c base64_encode
  def __fpga_base64_encode(inp, len, out, line_len)
    o = 0
    col = 0
    i = 0
    while i < len
      n = __fpga_shl(__fpga_ld8(inp + i), 16)
      n = __fpga_or(n, __fpga_shl(__fpga_ld8(inp + i + 1), 8)) if i + 1 < len
      n = __fpga_or(n, __fpga_ld8(inp + i + 2)) if i + 2 < len
      __fpga_st8(out + o, __fpga_base64_char(__fpga_and(__fpga_shr(n, 18), 63)))
      __fpga_st8(out + o + 1, __fpga_base64_char(__fpga_and(__fpga_shr(n, 12), 63)))
      __fpga_st8(out + o + 2, i + 1 < len ? __fpga_base64_char(__fpga_and(__fpga_shr(n, 6), 63)) : 61) # '='
      __fpga_st8(out + o + 3, i + 2 < len ? __fpga_base64_char(__fpga_and(n, 63)) : 61) # '='
      o += 4
      if line_len > 0
        col += 4
        if line_len <= col
          __fpga_st8(out + o, 10)
          o += 1
          col = 0
        end
      end
      i += 3
    end
    if line_len > 0 && 0 < col
      __fpga_st8(out + o, 10)
      o += 1
    end
    __fpga_st8(out + o, 0)
    o
  end

  # C: picoruby-base64/src/base64.c base64_decoded_capa
  def __fpga_base64_decoded_capa(len)
    (len + 3) / 4 * 3 + 1
  end

  # 大きさか、strict が受けない入力なら -1 (C は 0 と *out_len か -1)
  # C: picoruby-base64/src/base64.c base64_decode
  def __fpga_base64_decode(inp, len, out, strict)
    o = 0
    s = 0
    if strict
      return -1 unless __fpga_and(len, 3) == 0 # len % 4
      while s < len
        a = __fpga_base64_convert(__fpga_ld8(inp + s))
        b = __fpga_base64_convert(__fpga_ld8(inp + s + 1))
        return -1 if a == 255 || b == 255
        __fpga_st8(out + o, __fpga_and(__fpga_or(__fpga_shl(a, 2), __fpga_shr(b, 4)), 255))
        o += 1
        if __fpga_ld8(inp + s + 2) == 61 # '='
          return -1 if (s + 4 == len) == false || (__fpga_ld8(inp + s + 3) == 61) == false || __fpga_and(b, 15) > 0
          break
        end
        c = __fpga_base64_convert(__fpga_ld8(inp + s + 2))
        return -1 if c == 255
        __fpga_st8(out + o, __fpga_and(__fpga_or(__fpga_shl(b, 4), __fpga_shr(c, 2)), 255))
        o += 1
        if __fpga_ld8(inp + s + 3) == 61 # '='
          return -1 if (s + 4 == len) == false || __fpga_and(c, 3) > 0
          break
        end
        d = __fpga_base64_convert(__fpga_ld8(inp + s + 3))
        return -1 if d == 255
        __fpga_st8(out + o, __fpga_and(__fpga_or(__fpga_shl(c, 6), d), 255))
        o += 1
        s += 4
      end
    else
      a = 255
      b = 255
      c = 255
      while s < len
        a = 255
        b = 255
        c = 255
        d = 255
        s += 1 while s < len && (a = __fpga_base64_convert(__fpga_ld8(inp + s))) == 255
        break if len <= s
        s += 1
        s += 1 while s < len && (b = __fpga_base64_convert(__fpga_ld8(inp + s))) == 255
        break if len <= s
        s += 1
        while s < len && (c = __fpga_base64_convert(__fpga_ld8(inp + s))) == 255
          break if __fpga_ld8(inp + s) == 61 # '='
          s += 1
        end
        break if len <= s || __fpga_ld8(inp + s) == 61
        s += 1
        while s < len && (d = __fpga_base64_convert(__fpga_ld8(inp + s))) == 255
          break if __fpga_ld8(inp + s) == 61 # '='
          s += 1
        end
        break if len <= s || __fpga_ld8(inp + s) == 61
        s += 1
        __fpga_st8(out + o, __fpga_and(__fpga_or(__fpga_shl(a, 2), __fpga_shr(b, 4)), 255))
        __fpga_st8(out + o + 1, __fpga_and(__fpga_or(__fpga_shl(b, 4), __fpga_shr(c, 2)), 255))
        __fpga_st8(out + o + 2, __fpga_and(__fpga_or(__fpga_shl(c, 6), d), 255))
        o += 3
        a = 255
      end
      if (a == 255) == false && (b == 255) == false
        __fpga_st8(out + o, __fpga_and(__fpga_or(__fpga_shl(a, 2), __fpga_shr(b, 4)), 255))
        o += 1
        if (c == 255) == false
          __fpga_st8(out + o, __fpga_and(__fpga_or(__fpga_shl(b, 4), __fpga_shr(c, 2)), 255))
          o += 1
        end
      end
    end
    __fpga_st8(out + o, 0)
    o
  end
end
