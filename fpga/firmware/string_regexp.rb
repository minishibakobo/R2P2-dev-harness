# firmware: picoruby-regexp の String と Symbol のメソッド (src/mruby/regexp.c の mrb_picoruby_regexp_gem_init の string_class と
# symbol_class の所)。index、rindex、[]、slice、slice! は Regexp を取り、ほかの pattern は VM の元の版 (keep_original で別の名前に
# 残したもの) に渡す。元の版は string.rb の def なので、この file は string.rb の後に読まれる名前にしてある
class String
  # keep_original: VM の版を別の名前に
  alias __index_str index
  alias __rindex_str rindex
  alias __aref_str []
  alias __slice_str slice
  alias __slice_bang_str slice!

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_match
  def match(pattern, pos = 0)
    pos = __fpga_as_int(pos) # mrb_get_args "o|i"
    __fpga_match_data_expose(__fpga_regexp_match_at(__fpga_ensure_regexp(pattern), self, pos, false))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_match_p
  def match?(pattern, pos = 0)
    pos = __fpga_as_int(pos)
    __fpga_regexp_test_at(__fpga_ensure_regexp(pattern), self, pos)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_match_op
  def =~(pattern)
    __fpga_regexp_index_of(__fpga_ensure_regexp(pattern), self)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_sub
  def sub(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    __fpga_sub_common(self, args, blk, false, false)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_gsub
  def gsub(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    __fpga_sub_common(self, args, blk, true, false)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_sub_bang
  def sub!(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    __fpga_sub_common(self, args, blk, false, true)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_gsub_bang
  def gsub!(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    __fpga_sub_common(self, args, blk, true, true)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_start_with
  def start_with?(*prefixes)
    argc = __fpga_alen(prefixes)
    i = 0
    while i < argc
      pre = __fpga_aref(prefixes, i)
      if __fpga_regexp_p(pre)
        re = __fpga_get_regexp(pre)
        caps = __fpga_temp_alloc(128) # int32_t caps[PICORB_RX_MAX_NSAVE] (D84)
        md = nil
        r = __fpga_regexp_run_bytes(re, self, 0, caps, false)
        md = __fpga_match_data_new(pre, self, caps, __fpga_ld32(__fpga_ld32(re) + 4), r == 2, true) if r && __fpga_ld32(caps) == 0
        __fpga_set_last_match(md)
        return true unless __fpga_tag(md) == 0 # L:TAG_NIL
      elsif __fpga_tag(pre) == 7 && __fpga_tt(__fpga_addr(pre)) == 18 # L:TAG_OBJ L:TT_STRING
        n = __fpga_ld32(__fpga_addr(pre) + 8) # L:S_LEN
        if n <= __fpga_ld32(__fpga_addr(self) + 8) && __fpga_memcmp(__fpga_ld32(__fpga_addr(self) + 16), __fpga_ld32(__fpga_addr(pre) + 16), n) == 0 # L:S_LEN L:S_PTR L:S_PTR
          return true
        end
      else
        __fpga_raisef(TypeError, "no implicit conversion of %C into String", [__fpga_obj_class(pre)])
      end
      i += 1
    end
    false
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_scan
  def scan(pattern, &blk)
    re_obj = __fpga_pattern_regexp(pattern)
    return __fpga_scan_all(self, re_obj) if __fpga_tag(blk) == 0 # L:TAG_NIL
    __fpga_exec_ruby_loop(self, __fpga_addr(:__scan_loop), [re_obj], blk) # with a block: String#__scan_loop in mrblib, run on this frame
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_binary_p
  def __binary?
    __fpga_str_binary_p(self)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_has_high_p
  def __has_high?
    __fpga_regexp_str_has_high(self)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_sub_c
  def __sub(re_obj, repl, global)
    __fpga_ensure_string_type(repl) # mrb_get_args "oSb"
    __fpga_sub_string(self, re_obj, repl, global ? true : false)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_scan_c
  def __scan(re_obj)
    __fpga_scan_all(self, re_obj)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_split_c
  def __split(re_obj, limit)
    limit = __fpga_as_int(limit) # mrb_get_args "oi"
    re = __fpga_get_regexp(re_obj)
    bytes = __fpga_regexp_bytes_p(re, self)
    out = __fpga_obj(__fpga_ary_new_capa(0))
    __fpga_picorb_rx_split(__fpga_ld32(re), __fpga_ld32(re + 4), __fpga_ld32(__fpga_addr(self) + 16), __fpga_ld32(__fpga_addr(self) + 8), limit, bytes, out, self) # L:S_PTR L:S_LEN
    __fpga_regexp_check_exec(re)
    if limit == 0 # trailing empty pieces go, as in CRuby
      while __fpga_alen(out) > 0 && __fpga_ld32(__fpga_addr(__fpga_aref(out, __fpga_alen(out) - 1)) + 8) == 0 # L:S_LEN
        __fpga_ary_pop(out)
      end
    end
    out
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_index
  def index(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    re = __fpga_regexp_first(args)
    return __fpga_regexp_fallback(self, :__index_str, args, blk) if re == nil
    pos = __fpga_alen(args) > 1 ? __fpga_as_int(__fpga_aref(args, 1)) : 0 # mrb_get_args "o|i"
    md = __fpga_regexp_match_at(re, self, pos, true)
    return md if __fpga_tag(md) == 0 # L:TAG_NIL
    __fpga_regexp_match_start(self, md)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_rindex
  def rindex(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    re = __fpga_regexp_first(args)
    return __fpga_regexp_fallback(self, :__rindex_str, args, blk) if re == nil
    pos = __fpga_alen(args) > 1 ? __fpga_as_int(__fpga_aref(args, 1)) : __fpga_ld32(__fpga_addr(self) + 8) # L:S_LEN mrb_get_args "o|i"
    md = __fpga_regexp_rmatch_at(re, self, pos)
    return md if __fpga_tag(md) == 0 # L:TAG_NIL
    __fpga_regexp_match_start(self, md)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_aref
  def [](*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    __fpga_regexp_aref_common(self, args, blk, :__aref_str)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_slice
  def slice(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    __fpga_regexp_aref_common(self, args, blk, :__slice_str)
  end

  # slice!(re, capture = 0) は最初の合い (かその group) を取り除いて返す。ほかの形は VM の slice!
  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_slice_bang
  def slice!(*args, &blk)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    re = __fpga_regexp_first(args)
    return __fpga_regexp_fallback(self, :__slice_bang_str, args, blk) if re == nil
    cap = __fpga_alen(args) > 1 ? __fpga_aref(args, 1) : nil # mrb_get_args "o|o"
    __fpga_check_frozen(__fpga_addr(self)) # mrb_check_frozen_value
    md = __fpga_regexp_match_at(re, self, 0, true)
    return md if __fpga_tag(md) == 0 # L:TAG_NIL
    m = __fpga_get_match_data(md)
    idx = 0
    unless __fpga_tag(cap) == 0 # L:TAG_NIL
      idx = __fpga_md_resolve(md, m, cap)
      return nil if idx == false
    end
    caps = __fpga_ld32(m)
    b = __fpga_int32(__fpga_ld32(caps + 8 * idx))
    return nil if b < 0
    e = __fpga_ld32(caps + 8 * idx + 4)
    s = __fpga_ld32(__fpga_addr(self) + 16) # L:S_PTR
    removed = __fpga_str_new(s + b, e - b)
    rest = __fpga_str_new(s, b)
    __fpga_str_cat(rest, __fpga_ld32(__fpga_addr(self) + 16) + e, __fpga_ld32(__fpga_addr(self) + 8) - e) # L:S_PTR L:S_LEN
    replace(rest) # mrb_funcall_argv(replace)
    removed
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_partition
  def partition(pat)
    __fpga_partition_common(self, pat, false)
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_string_rpartition
  def rpartition(pat)
    __fpga_partition_common(self, pat, true)
  end
end

class Object
  # every match of re in self: the text, or the Array of groups when the pattern has any; $~ follows
  # C: picoruby-regexp/src/mruby/regexp.c scan_all
  def __fpga_scan_all(self_, re_obj)
    re = __fpga_get_regexp(re_obj)
    bytes = __fpga_regexp_bytes_p(re, self_)
    out = __fpga_obj(__fpga_ary_new_capa(0))
    last = __fpga_temp_alloc(128) # int32_t last[PICORB_RX_MAX_NSAVE] (D84)
    n = __fpga_picorb_rx_scan(__fpga_ld32(re), __fpga_ld32(re + 4), __fpga_ld32(__fpga_addr(self_) + 16), __fpga_ld32(__fpga_addr(self_) + 8), # L:S_PTR L:S_LEN
                              bytes, last, out, self_)
    __fpga_regexp_check_exec(re)
    __fpga_set_last_match(n > 0 ? __fpga_match_data_new(re_obj, self_, last, __fpga_ld32(__fpga_ld32(re) + 4), bytes, true) : nil)
    out
  end
end

class Symbol
  # C: picoruby-regexp/src/mruby/regexp.c mrb_symbol_match_op
  def =~(pattern)
    __fpga_regexp_index_of(__fpga_ensure_regexp(pattern), __fpga_sym_str(__fpga_int(self))) # sym_str
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_symbol_match
  def match(pattern, pos = 0)
    pos = __fpga_as_int(pos) # mrb_get_args "o|i"
    __fpga_match_data_expose(__fpga_regexp_match_at(__fpga_ensure_regexp(pattern), __fpga_sym_str(__fpga_int(self)), pos, false))
  end

  # C: picoruby-regexp/src/mruby/regexp.c mrb_symbol_match_p
  def match?(pattern, pos = 0)
    pos = __fpga_as_int(pos)
    __fpga_regexp_test_at(__fpga_ensure_regexp(pattern), __fpga_sym_str(__fpga_int(self)), pos)
  end
end
