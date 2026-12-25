# firmware: mruby-encoding の C (mrbgems/mruby-encoding/src/encoding.c)。文字列の encoding の印 (BINARY か既定の UTF-8) は
# 見出しの flags に持つ (layout.rb の STR_BINARY、include/mruby/string.h の MRB_STR_ENCODING_*)。Encoding は module で、
# 各 encoding は名前の frozen な String (C の「Poorman's Encoding」と同じ)
class String
  # C: mrbgems/mruby-encoding/src/encoding.c str_valid_enc_p
  def valid_encoding?
    __fpga_str_valid_encoding_p(self)
  end

  # C: mrbgems/mruby-encoding/src/encoding.c str_encoding
  def encoding
    return __fpga_enc_get(__fpga_addr(:BINARY)) if __fpga_str_binary_p(self)
    __fpga_enc_get(__fpga_addr(:UTF_8))
  end

  # core の mrb_str_init を置き換える
  # C: mrbgems/mruby-encoding/src/encoding.c str_init
  def initialize(*args, encoding: __fpga_undef, capacity: __fpga_undef)
    __fpga_check_argc(args, 0, 1) # mrb_get_args の |S:
    orig = __fpga_alen(args) == 0 ? __fpga_undef : __fpga_ensure_string_type(__fpga_aref(args, 0))
    __fpga_str_initialize(self, orig, capacity)
    unless __fpga_tag(encoding) == 6 # L:TAG_UNDEF
      __fpga_ensure_string_type(encoding)
      __fpga_str_set_encoding(self, encoding)
    end
    self
  end

  # その場で印を変えて self を返す
  # C: mrbgems/mruby-encoding/src/encoding.c str_force_encoding
  def force_encoding(enc)
    __fpga_ensure_string_type(enc) # mrb_get_args の S
    __fpga_check_frozen(__fpga_addr(self)) # mrb_check_frozen_value
    __fpga_str_set_encoding(self, enc)
    self
  end
end

class Symbol
  # 名前が全部 ASCII なら US-ASCII、正しい UTF-8 なら UTF-8、ほかは ASCII-8BIT (BINARY)
  # C: mrbgems/mruby-encoding/src/encoding.c sym_encoding
  def encoding
    tab = __fpga_image(1076) # L:IMG_symtbl
    i = __fpga_addr(self)
    p = __fpga_ld32(tab + i * 8)
    len = __fpga_ld32(tab + i * 8 + 4)
    k = 0
    while k < len
      if __fpga_ld8(p + k) >= 128 # 0x80
        str = __fpga_str_new(p, len)
        return __fpga_enc_get(__fpga_str_valid_encoding_p(str) ? __fpga_addr(:UTF_8) : __fpga_addr(:BINARY))
      end
      k += 1
    end
    __fpga_enc_get(__fpga_addr(:US_ASCII))
  end
end

module Encoding
  # 名前 (大文字小文字を見ない) の encoding。CRuby の既定の名前の "locale"、"filesystem"、"external" は UTF-8、"internal" は nil
  # C: mrbgems/mruby-encoding/src/encoding.c enc_s_find
  def self.find(name)
    __fpga_enc_s_find(name)
  end

  # mrb_define_module_function_id のインスタンスメソッドの側 (private、可視性は像が棚卸しから付ける)
  # C: mrbgems/mruby-encoding/src/encoding.c enc_s_find
  def find(name)
    __fpga_enc_s_find(name)
  end
end

class Object
  # C: mrbgems/mruby-encoding/src/encoding.c enc_s_find
  def __fpga_enc_s_find(name)
    __fpga_ensure_string_type(name) # mrb_get_args の S
    if __fpga_str_casecmp_p(name, "locale") || __fpga_str_casecmp_p(name, "filesystem") || __fpga_str_casecmp_p(name, "external")
      return __fpga_enc_get(__fpga_addr(:UTF_8))
    end
    return nil if __fpga_str_casecmp_p(name, "internal")
    sym = __fpga_enc_name_to_sym(name)
    __fpga_raisef(ArgumentError, "unknown encoding name - %v", [name]) if sym == 0
    __fpga_enc_get(sym)
  end

  # US-ASCII (ASCII) は CRuby が 1 バイトずつ読むので ASCII-8BIT と同じ
  # C: mrbgems/mruby-encoding/src/encoding.c str_set_encoding
  def __fpga_str_set_encoding(str, enc)
    sym = __fpga_enc_name_to_sym(enc)
    if sym == __fpga_addr(:UTF_8)
      __fpga_str_encoding_set(str, false) # MRB_STR_ENCODING_UTF8
    elsif sym == __fpga_addr(:ASCII_8BIT) || sym == __fpga_addr(:US_ASCII)
      __fpga_str_encoding_set(str, true) # MRB_STR_ENCODING_BINARY
    else
      __fpga_raisef(ArgumentError, "unknown encoding name - %v", [enc])
    end
  end

  # Encoding の定数 (名前の String)
  # C: mrbgems/mruby-encoding/src/encoding.c get_encoding
  def __fpga_enc_get(sym)
    __fpga_const_get(Encoding, sym)
  end

  # encoding の名前 (大文字小文字を見ない) の定数のシンボル: UTF_8、ASCII_8BIT、US_ASCII。知らない名前は 0
  # C: mrbgems/mruby-encoding/src/encoding.c enc_name_to_sym
  def __fpga_enc_name_to_sym(name)
    return __fpga_addr(:UTF_8) if __fpga_str_casecmp_p(name, "UTF-8")
    return __fpga_addr(:ASCII_8BIT) if __fpga_str_casecmp_p(name, "ASCII-8BIT") || __fpga_str_casecmp_p(name, "BINARY")
    return __fpga_addr(:US_ASCII) if __fpga_str_casecmp_p(name, "US-ASCII") || __fpga_str_casecmp_p(name, "ASCII")
    0
  end

  # 定数 (BINARY は ASCII_8BIT と、ASCII は US_ASCII と同じ物)
  # C: mrbgems/mruby-encoding/src/encoding.c mrb_mruby_encoding_gem_init
  def __fpga_init_encoding
    e = __fpga_addr(Encoding) # mrb_define_const_id の mrb_obj_iv_set
    b = __fpga_obj_freeze("ASCII-8BIT") # mrb_str_new_lit_frozen
    __fpga_obj_iv_set(e, __fpga_addr(:ASCII_8BIT), b)
    __fpga_obj_iv_set(e, __fpga_addr(:BINARY), b)
    __fpga_obj_iv_set(e, __fpga_addr(:UTF_8), __fpga_obj_freeze("UTF-8"))
    ascii = __fpga_obj_freeze("US-ASCII")
    __fpga_obj_iv_set(e, __fpga_addr(:US_ASCII), ascii)
    __fpga_obj_iv_set(e, __fpga_addr(:ASCII), ascii)
  end
end
