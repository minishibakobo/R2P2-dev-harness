# firmware: picoruby-require の C の所 (src/mruby/require.c) と、FPGA の port (ports/rp2040/platform.c の形)。
# mrblib (picoruby-require/mrblib/require.rb) はそのまま像に入る (tools/fpga/v2/build.rb)。板に file は無いので、
# 像に入った gem でない require は LoadError になる (D106)
module Kernel
  # 像に入った gem (picogem_init.c の prebuilt_gems) なら false、ほかは nil
  # C: picoruby-require/src/mruby/require.c mrb_extern
  def extern(name, force = false)
    __fpga_ensure_string_type(name) # mrb_get_args の z|b
    gems = __fpga_prebuilt_gems
    i = 0
    while i < __fpga_alen(gems)
      return false if __fpga_str_equal(__fpga_aref(gems, i), name) # strcmp
      i += 1
    end
    nil
  end
end

class Object
  # build の gem の表 (picoruby-require の mrbgem.rake が templates/mruby/picogem_init.c.erb で作る)。像に入る gem を host の
  # build と同じ並びで: picoruby- の gem (名前から picoruby- を除く) の後に mruby- の gem (mruby- を除く)。
  # tools/fpga/v2/build.rb の Build.prebuilt_gems と同じであることを firmware_test が確かめる
  # C: picoruby-require/templates/mruby/picogem_init.c.erb prebuilt_gems
  def __fpga_prebuilt_gems
    ["mruby", "require", "env", "io/console", "machine", "time", "yaml", "random", "base64", "json", "marshal", "logger", "regexp", "picotest", "gpio", "midibase",
     "psg", "midibase-mml", "uri", "picooptparse", "lcd", "errno", "task", "proc-ext", "method", "pack", "random", "random-urandom", "binding", "data", "toplevel-ext", "object-ext", "numeric-ext", "kernel-ext", "string-ext", "encoding", "array-ext", "hash-ext", "sprintf", "objectspace", "metaprog", "math", "fiber", "enum-ext", "enumerator", "enum-lazy"]
  end

  # 定数と $LOADED_FEATURES。版の文字列は picoruby の src/version.c (build の時に作られる) の値で、日付と revision は
  # firmware が写した picoruby の commit のもの (image を作った日ではない、D106)
  # C: picoruby-require/src/mruby/require.c mrb_picoruby_require_gem_init
  def __fpga_init_require
    platform = __fpga_platform_name
    obj = __fpga_image(5) # L:IMG_object_class mrb_define_global_const
    __fpga_obj_iv_set(obj, __fpga_addr(:RITE_VERSION), "RITE0400") # picorb_rite_version
    __fpga_obj_iv_set(obj, __fpga_addr(:PICORUBY_VERSION), "4.1.0") # picorb_version
    __fpga_obj_iv_set(obj, __fpga_addr(:RUBY_PLATFORM), platform)
    description = "picoruby 4.1.0 (2026-12-25 revision 09dbb9d) [" # picorb_description の snprintf
    __fpga_str_cat_str(description, platform)
    __fpga_str_cat_str(description, "]")
    __fpga_obj_iv_set(obj, __fpga_addr(:RUBY_DESCRIPTION), description)
    __fpga_obj_iv_set(obj, __fpga_addr(:RUBY_RELEASE_DATE), "2026-12-25") # picorb_release_date
    loaded_features = []
    __fpga_tbl_set(__fpga_image(2), __fpga_addr(:$LOADED_FEATURES), loaded_features) # L:IMG_globals mrb_gv_set
    gems = __fpga_prebuilt_gems
    i = 0
    while i < __fpga_alen(gems)
      loaded_features.__fpga_push1(__fpga_aref(gems, i)) # mrb_ary_push(mrb_str_new_cstr)
      i += 1
    end
  end

  # 板の名前 (rp2040 の port は MCU の名前)
  # C: picoruby-require/ports/rp2040/platform.c Platform_name (D106)
  def __fpga_platform_name
    "PERIDOT-Air"
  end
end
