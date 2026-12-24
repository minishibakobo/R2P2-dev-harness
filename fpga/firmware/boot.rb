# firmware: 起動、.mrb の loader (mruby の src/load.c の read_irep)、シンボル (src/symbol.c の mrb_intern)、
# メソッドの探索の罠 (src/class.c の mrb_method_search_vm)、命令の罠 (src/vm.c の各 OP の遅い道)。
# コアで走る mruby ソースコード。記憶の配置は tools/fpga/v2/layout.rb (数の横の `# L:名前` は firmware_test が layout と照らす)。
class Object
  # 起動 (mruby の mrb_open の後の mrb_load_irep): 像のプログラムを順に読み込み、main で実行する
  # C: src/load.c mrb_load_irep
  def __fpga_boot
    # 各 init の後の __fpga_gc_arena_restore(0) は init.c の mrb_init_core の DONE と、mrb_open の gem の init の後の restore
    __fpga_init_exception # mrb_init_exception の stack_err と nomem_err
    __fpga_gc_arena_restore(0)
    __fpga_init_main # mrb_init_class の top_self の inspect / to_s
    __fpga_gc_arena_restore(0)
    __fpga_init_numeric # mrb_init_core の mrb_init_numeric
    __fpga_gc_arena_restore(0)
    __fpga_init_version # mrb_init_core の mrb_init_version (mrblib の前)
    __fpga_gc_arena_restore(0)
    __fpga_init_errno # mruby-errno の mrb_mruby_errno_gem_init (gem の C の init)
    __fpga_init_task # mruby-task の mrb_mruby_task_gem_init (gem の C の init)
    __fpga_init_require # picoruby-require の mrb_picoruby_require_gem_init (gem の C の init、host の build の gem の順)
    __fpga_init_random # mruby-random の mrb_mruby_random_gem_init (gem の C の init)
    __fpga_init_method # mruby-method の mrb_mruby_method_gem_init (gem の C の init)
    __fpga_init_binding # mruby-binding の mrb_mruby_binding_gem_init (gem の C の init)
    __fpga_init_data # mruby-data の mrb_mruby_data_gem_init (gem の C の init)
    __fpga_init_numeric_ext
    __fpga_init_kernel_ext # mruby-kernel-ext の mrb_mruby_kernel_ext_gem_init (gem の C の init)
    __fpga_init_encoding # mruby-encoding の mrb_mruby_encoding_gem_init (gem の C の init)
    __fpga_init_math # mruby-math の mrb_mruby_math_gem_init (gem の C の init)
    __fpga_init_gpio # picoruby-gpio の mrb_picoruby_gpio_gem_init (gem の C の init)
    __fpga_gc_arena_restore(0)
    lib = __fpga_image(1092) # L:IMG_mrblib mrb_open の mrb_init_mrblib (init.c、gem の前)
    if lib > 0
      ir = __fpga_load(lib)
      if ir == 0
        __fpga_irep_error # load_irep
      else
        __fpga_run(__fpga_proc_new(ir, __fpga_image(5), 0), self) # L:IMG_object_class load.c の mrb_proc_new (target は Object)
      end
      __fpga_print_error if __fpga_ld32(3 * 4) > 0 # L:IMG_exc L:WORD
    end
    __fpga_gc_arena_restore(0)
    __fpga_init_regexp # picoruby-regexp の mrb_picoruby_regexp_gem_init の実行時の所 (core の mrblib の後、D174)
    __fpga_gc_arena_restore(0)
    __fpga_builtin_op_init # mrb_open_core の bootstrapping の後
    __fpga_gc_region_init
    __fpga_st32(1111 * 4, __fpga_image(1113)) if __fpga_image(1113) > 0 # L:IMG_gc_stress L:IMG_gc_stress_programs L:WORD stress を起動の後から (D87)
    # picoruby-bin-picoruby の main: 最後の 1 本の前は -r の library で、root の context で順に走らせる (mrb_lib_run の mrb_top_run)。
    # 最後の 1 本は main の task にし (mrc_create_task)、scheduler を回す (mrb_task_run)。終わったら task の結果の例外を出す
    progs = __fpga_image(1089) # L:IMG_programs
    n = __fpga_image(1090) # L:IMG_nprograms
    i = 0
    while i < n - 1
      ir = __fpga_load(__fpga_ld32(progs + i * 8))
      if ir == 0
        __fpga_irep_error # load_irep
      else
        __fpga_run(__fpga_proc_new(ir, __fpga_image(5), 0), self) # L:IMG_object_class load.c の mrb_proc_new
      end
      __fpga_print_error if __fpga_ld32(3 * 4) > 0 # L:IMG_exc L:WORD 捕まらなかった例外 (mrb_lib_run の picorb_print_error)
      i += 1
    end
    task = nil
    if n > 0
      ir = __fpga_load(__fpga_ld32(progs + (n - 1) * 8))
      if ir == 0
        __fpga_irep_error # load_irep
        __fpga_print_error
      else
        task = __fpga_create_task(__fpga_proc_new(ir, __fpga_image(5), 0), "main", nil, self) # L:IMG_object_class mrc_create_task
      end
    end
    __fpga_task_run
    __fpga_print_error if __fpga_ld32(3 * 4) > 0 # L:IMG_exc L:WORD program_end
    unless __fpga_tag(task) == 0 # L:TAG_NIL
      result = __fpga_task_value(task)
      if __fpga_tag(result) == 7 && __fpga_tt(__fpga_addr(result)) == 14 # L:TAG_OBJ L:TT_EXCEPTION mrb_exception_p
        __fpga_st32(3 * 4, __fpga_addr(result)) # L:IMG_exc L:WORD vm->exc = mrb_obj_ptr(result)
        __fpga_print_error # program_end
      end
    end
    __fpga_halt
  end

  # 版の定数 (version.c、値は include/mruby/version.h と platform.h を展開したもの)。MRUBY_PLATFORM は OS の無い板なので
  # platform.h の決まりのとおり "unknown-none"。MRUBY_REVISION は revision.h の無い build の "HEAD"
  # C: src/version.c mrb_init_version
  def __fpga_init_version
    obj = __fpga_image(5) # L:IMG_object_class
    mruby_version = "4.1.0"
    __fpga_obj_iv_set(obj, __fpga_addr(:RUBY_VERSION), "4.1")
    __fpga_obj_iv_set(obj, __fpga_addr(:RUBY_ENGINE), "mruby")
    __fpga_obj_iv_set(obj, __fpga_addr(:RUBY_ENGINE_VERSION), mruby_version)
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_VERSION), mruby_version)
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_PLATFORM), __fpga_obj_freeze("unknown-none")) # mrb_str_new_lit_frozen
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_RELEASE_NO), 40100)
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_RELEASE_DATE), "2026-12-02")
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_REVISION), __fpga_obj_freeze("HEAD")) # mrb_str_new_lit_frozen
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_DESCRIPTION), "mruby 4.1.0 (2026-12-02)")
    __fpga_obj_iv_set(obj, __fpga_addr(:MRUBY_COPYRIGHT), "mruby - Copyright (c) 2010-2026 mruby developers")
  end

  # --- .mrb の読み込み (load.c の read_irep_record_1)。blob は RITE0400 の先頭の番地。一番外の irep の番地を返す
  # C: src/load.c read_irep
  def __fpga_load(blob)
    cur = __fpga_temp_alloc(8) # C の局所変数 bin を指す番地の代わり (D84)
    __fpga_st32(cur, blob + 32) # 見出し 20 + IREP の section の見出し 12
    irep = __fpga_read_irep(cur)
    return 0 if irep == 0 # mrb_proc_read_irep の NULL
    __fpga_load_sections(blob, irep)
    irep
  end

  # 読めなかった .mrb の load_irep の答え
  # C: src/load.c irep_error
  def __fpga_irep_error
    __fpga_exc_set(__fpga_exc_new_str(ScriptError, "irep load error"))
  end

  # C: include/mruby/dump.h bin_to_uint16
  def __fpga_u16(p)
    __fpga_ld8(p) * 256 + __fpga_ld8(p + 1)
  end

  # (int16_t)PEEK_S: 2 バイトの big endian を符号付きで
  # C: include/mruby/opcode.h PEEK_S
  def __fpga_s16(p)
    v = __fpga_u16(p)
    v >= 32768 ? v - 65536 : v
  end

  # C: include/mruby/dump.h bin_to_uint32
  def __fpga_u32(p)
    __fpga_u16(p) * 65536 + __fpga_u16(p + 2)
  end

  # cur (8 バイトの領域) の番地から irep を1つ読み (子も)、cur を進める
  # C: src/load.c read_irep_record_1
  def __fpga_read_irep(cur)
    ai = __fpga_gc_arena_save # read_irep_record と read_irep_record_1 (同じ所で save する)
    rec = __fpga_ld32(cur)
    nlocals = __fpga_u16(rec + 4)
    nregs = __fpga_u16(rec + 6)
    __fpga_stack_reserve # 入れ子の irep の数だけ再帰する (C は C のスタックで)
    return 0 if nlocals > nregs # frame の register は nregs で、local はその中: 無い frame の record は読まない (FALSE)
    rlen = __fpga_u16(rec + 8)
    clen = __fpga_u16(rec + 10)
    ilen = __fpga_u32(rec + 12)
    iseq = rec + 16
    catch = iseq + ilen
    p = catch + 13 * clen
    plen = __fpga_u16(p)
    p += 2
    pool = __fpga_malloc((plen > 0 ? plen : 1) * 16) # L:VALUE
    k = 0
    while k < plen
      tt = __fpga_ld8(p)
      p += 1
      if tt == 0 || tt == 2 # IREP_TT_STR / SSTR: {TAG_UNDEF, 長さ << 32 | 番地}
        len = __fpga_u16(p)
        __fpga_stv(pool + k * 16, __fpga_mkval(6, len * 4294967296 + p + 2)) # L:TAG_UNDEF
        p += 3 + len
      elsif tt == 1 # INT32
        v = __fpga_u32(p)
        v -= 4294967296 if v >= 2147483648
        __fpga_stv(pool + k * 16, v)
        p += 4
      elsif tt == 3 # INT64
        __fpga_stv(pool + k * 16, __fpga_s64(__fpga_u32(p), __fpga_u32(p + 4)))
        p += 8
      elsif tt == 5 # FLOAT: IEEE 754 の double を little endian で (load.c の str_to_double)
        lo = __fpga_ld8(p) + __fpga_ld8(p + 1) * 256 + __fpga_ld8(p + 2) * 65536 + __fpga_ld8(p + 3) * 16777216
        hi = __fpga_ld8(p + 4) + __fpga_ld8(p + 5) * 256 + __fpga_ld8(p + 6) * 65536 + __fpga_ld8(p + 7) * 16777216
        __fpga_stv(pool + k * 16, __fpga_mkval(5, __fpga_s64(hi, lo))) # L:TAG_FLOAT
        p += 8
      elsif tt == 7
        __fpga_stv(pool + k * 16, __fpga_mkval(6, 0)) # L:TAG_UNDEF
        p += __fpga_ld8(p) + 2
      else
        __fpga_halt
      end
      k += 1
    end
    slen = __fpga_u16(p)
    p += 2
    syms = __fpga_malloc((slen > 0 ? slen : 1) * 4)
    k = 0
    while k < slen
      len = __fpga_u16(p)
      if len == 65535 # MRB_DUMP_NULL_SYM_LEN
        __fpga_st32(syms + k * 4, 4294967295) # L:NULL_SYM
        p += 2
      else
        __fpga_st32(syms + k * 4, __fpga_intern(p + 2, len))
        p += 3 + len
        __fpga_gc_arena_restore(ai)
      end
      k += 1
    end
    ir = __fpga_calloc(1, 56) # L:IREP mrb_add_irep (irep->lv は NULL)
    __fpga_st8(ir + 48 + 1, 1) # L:I_REFCNT (u16 の下のバイト) irep->refcnt = 1
    __fpga_st32(ir + 0, nlocals * 65536 + nregs) # L:I_NLOCALS (u16 nlocals、u16 nregs)
    __fpga_st32(ir + 4, ilen) # L:I_ILEN
    __fpga_st32(ir + 8, iseq) # L:I_ISEQ
    __fpga_st32(ir + 12, pool) # L:I_POOL
    __fpga_st32(ir + 16, plen) # L:I_PLEN
    __fpga_st32(ir + 20, syms) # L:I_SYMS
    __fpga_st32(ir + 24, slen) # L:I_SLEN
    reps = __fpga_malloc((rlen > 0 ? rlen : 1) * 4)
    __fpga_st32(ir + 28, reps) # L:I_REPS
    __fpga_st32(ir + 32, rlen) # L:I_RLEN
    __fpga_st32(ir + 36, catch) # L:I_CATCH
    __fpga_st32(ir + 40, clen) # L:I_CLEN
    __fpga_st32(ir + 44, 0) # L:I_DEBUG
    __fpga_st32(cur, p)
    __fpga_gc_arena_restore(ai) # read_irep_record
    k = 0
    while k < rlen
      child = __fpga_read_irep(cur)
      return 0 if child == 0
      __fpga_st32(reps + k * 4, child)
      __fpga_gc_arena_restore(ai)
      k += 1
    end
    ir
  end

  # 上位・下位 32bit から 64bit の符号付き
  # C: src/load.c read_irep_record_1
  def __fpga_s64(hi, lo)
    hi >= 2147483648 ? (hi - 4294967296) * 4294967296 + lo : hi * 4294967296 + lo
  end

  # --- シンボル (symbol.c)。表は FNV-1a 32bit の開番地法 (image.rb の intern と同じ)。番号 = 行の位置
  # C: src/symbol.c mrb_intern (D07)
  def __fpga_intern(ptr, len)
    h = 2166136261
    k = 0
    while k < len
      h = __fpga_and(__fpga_xor(h, __fpga_ld8(ptr + k)) * 16777619, 4294967295)
      k += 1
    end
    tab = __fpga_image(1076) # L:IMG_symtbl
    mask = __fpga_image(1077) - 1 # L:IMG_symcapa
    i = __fpga_and(h, mask)
    while true
      p = __fpga_ld32(tab + i * 8)
      if p == 0 # 空き: 名前は .mrb の中を指す (mrb_intern_static)
        __fpga_st32(tab + i * 8, ptr)
        __fpga_st32(tab + i * 8 + 4, len)
        return i
      end
      return i if __fpga_ld32(tab + i * 8 + 4) == len && __fpga_memeq(p, ptr, len)
      i = __fpga_and(i + 1, mask)
    end
  end

# String を intern (名前のバイトを写して持つ。mruby の mrb_intern、static でない方)
# C: src/symbol.c mrb_intern_str
def __fpga_intern_str(s)
  a = __fpga_addr(s)
  __fpga_intern_copy(__fpga_ld32(a + 16), __fpga_ld32(a + 8)) # L:S_PTR L:S_LEN
end

# 名前のバイトを写して intern する (mrb_intern。__fpga_intern は名前の番地をそのまま持つ mrb_intern_static)。
# 表に無い時だけ写しを作る (heap の String の中を指したまま表に残さない)
# C: src/symbol.c mrb_intern
def __fpga_intern_copy(ptr, len)
  h = 2166136261
  k = 0
  while k < len
    h = __fpga_and(__fpga_xor(h, __fpga_ld8(ptr + k)) * 16777619, 4294967295)
    k += 1
  end
  tab = __fpga_image(1076) # L:IMG_symtbl
  mask = __fpga_image(1077) - 1 # L:IMG_symcapa
  i = __fpga_and(h, mask)
  while true
    p = __fpga_ld32(tab + i * 8)
    return i if p > 0 && __fpga_ld32(tab + i * 8 + 4) == len && __fpga_memeq(p, ptr, len)
    if p == 0
      buf = __fpga_malloc(len + 1)
      __fpga_copy(buf, ptr, len)
      return __fpga_intern(buf, len)
    end
    i = __fpga_and(i + 1, mask)
  end
end

  # C: none (D17)
  def __fpga_memeq(a, b, n)
    k = 0
    while k < n
      return false unless __fpga_ld8(a + k) == __fpga_ld8(b + k)
      k += 1
    end
    true
  end

  # C: none (D17)
  def __fpga_memcmp(a, b, n)
    k = 0
    while k < n
      x = __fpga_ld8(a + k)
      y = __fpga_ld8(b + k)
      return x - y unless x == y
      k += 1
    end
    0
  end

  # --- メソッドの探索の罠 (class.c の mrb_method_search_vm)。cls から親へ、実行時の表、ROM の表の順に引く。
  # 見つかればメソッド表の値 (Proc の番地 | 可視性) を cache に入れて返す。無いか undef (値 0、mruby の MRB_MT_REMOVED) なら nil
  # (回路が method_missing を引き直す)。
  # 自分がまた罠に入らないよう、中では命令と __fpga_* だけを使う (!= や ! はメソッドの呼び出しになるので使わない)
  # C: src/class.c mrb_method_search_vm (D05)
  def __fpga_trap_lookup(cls, sym)
    c = __fpga_addr(cls)
    s = __fpga_addr(sym)
    while c > 0
      off = 12 # L:C_MT、次は 16 # L:C_ROM
      while off < 20
        t = __fpga_ld32(c + off)
        if t > 0
          capa = __fpga_ld32(t + 4) # L:MT_CAPA
          rows = __fpga_ld32(t + 8) # L:MT_ROWS
          i = __fpga_and(s, capa - 1)
          n = 0
          while n < capa
            e = __fpga_ld32(rows + i * 8) # L:MT_ENTRY
            if e == 4294967295 # L:MT_EMPTY
              n = capa
            elsif e == s
              pr = __fpga_ld32(rows + i * 8 + 4)
              return nil if pr == 0 # undef: 親をたどらずに無い
              if pr == 4 # L:MT_REMOVED remove_method の印: この class の ROM の表は引かずに親へ
                n = capa
                off = 16 # L:C_ROM 下の off += 4 で 20 になり、内の輪を抜ける
                next
              end
              __fpga_mcache_fill(__fpga_addr(cls), s, pr, c) # c は見つかったクラス (mrb_vm_find_method の *cp)
              return pr
            else
              i = __fpga_and(i + 1, capa - 1)
              n += 1
            end
          end
        end
        off += 4
      end
      c = __fpga_ld32(c + 8) # L:C_SUPER
    end
    nil
  end

  # --- メソッド表 (class.c の mt)。開番地法、詰め率 3/4 を超えたら倍の行の並びに写す (見出しは同じ番地のまま)
  # C: src/class.c mt_put (D05)
  def __fpga_mt_set(t, sym, val)
    count = __fpga_ld32(t + 0) # L:MT_COUNT
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    if (count + 1) * 4 > capa * 3
      __fpga_mt_grow(t, capa * 2)
      capa *= 2
    end
    rows = __fpga_ld32(t + 8) # L:MT_ROWS
    i = __fpga_and(sym, capa - 1)
    while true
      e = __fpga_ld32(rows + i * 8)
      if e == 4294967295 || e == sym
        __fpga_st32(t, count + 1) if e == 4294967295
        __fpga_st32(rows + i * 8, sym)
        __fpga_st32(rows + i * 8 + 4, val)
        return val
      end
      i = __fpga_and(i + 1, capa - 1)
    end
  end

  # C: src/class.c mt_grow (D05)
  def __fpga_mt_grow(t, capa)
    old = __fpga_ld32(t + 8)
    ocapa = __fpga_ld32(t + 4)
    rows = __fpga_malloc(capa * 8)
    k = 0
    while k < capa
      __fpga_st32(rows + k * 8, 4294967295)
      k += 1
    end
    __fpga_st32(t + 8, rows)
    __fpga_st32(t + 4, capa)
    __fpga_st32(t, 0)
    k = 0
    while k < ocapa
      e = __fpga_ld32(old + k * 8)
      __fpga_mt_set(t, e, __fpga_ld32(old + k * 8 + 4)) if e < 4294967295
      k += 1
    end
    __fpga_free(old)
  end

  # --- オブジェクトを作る
  # C: src/proc.c mrb_proc_new
  def __fpga_proc_new(irep, target, flags)
    pr = __fpga_slot(__fpga_addr(__fpga_core(10)), 16) # L:CORE_PROC L:TT_PROC
    __fpga_st32(pr + 8, irep) # L:P_BODY
    __fpga_st32(pr + 12, 0)
    __fpga_st32(pr + 16, 0)
    __fpga_st32(pr + 20, target) # L:P_TCLASS
    __fpga_st32(pr + 24, flags) # L:P_FLAGS
    pr
  end

  # 記憶の ptr から len バイトの String (string.c の mrb_str_new)
  # C: src/string.c mrb_str_new
  def __fpga_str_new(ptr, len)
    s = __fpga_slot(__fpga_addr(__fpga_core(9)), 18) # L:CORE_STRING L:TT_STRING
    if len <= 39 # L:S_EMBED
      buf = s + 24 # L:S_EMBED_AT
      __fpga_st32(s + 12, 39) # L:S_CAPA L:S_EMBED
    else
      buf = __fpga_malloc(len + 1)
      __fpga_st32(s + 12, len) # L:S_CAPA
    end
    __fpga_copy(buf, ptr, len)
    __fpga_st8(buf + len, 0)
    __fpga_st32(s + 8, len) # L:S_LEN
    __fpga_st32(s + 16, buf) # L:S_PTR
    __fpga_obj(s)
  end

  # C: include/mruby/irep.h mrb_irep
  def __fpga_irep_sym(ir, k)
    __fpga_ld32(__fpga_ld32(ir + 20) + k * 4) # L:I_SYMS
  end

  # --- 命令の罠 (vm.c の OP_*)。a, b, c は命令の operand、__fpga_reg / __fpga_setreg は罠を起こしたフレームのレジスタ
  # OP_STRING: R[a] = str_dup(Pool[b])
  # C: src/vm.c OP_STRING
  def __fpga_op_STRING(a, b, c)
    v = __fpga_ldv(__fpga_ld32(__fpga_irep + 12) + b * 16) # L:I_POOL
    __fpga_setreg(a, __fpga_str_new(__fpga_lo(v), __fpga_hi(v)))
  end

  # OP_STRCAT: R[a] (String) の後ろに R[a+1] を文字列にして足す (mrb_str_concat)
  # C: src/vm.c OP_STRCAT
  def __fpga_op_STRCAT(a, b, c)
    s = __fpga_ensure_string_type(__fpga_reg(a))
    __fpga_str_cat_str(s, __fpga_obj_as_string(__fpga_reg(a + 1)))
  end

  # OP_TDEF: target_class に Syms[b] を Irep[c] で定義し、R[a] = :名前 (定義はこの時点から効く)。
  # Proc の upper は定義したフレームの Proc (定数の字句の鎖、mruby の mrb_proc_new)。可視性はフレームの既定
  # (一番外は private、private / module_function の後はそれ)
  # C: src/vm.c OP_TDEF
  def __fpga_op_TDEF(a, b, c)
    ir = __fpga_irep
    sym = __fpga_irep_sym(ir, b)
    tc = __fpga_check_target_class
    __fpga_vm_define_method(tc, ir, b, c, __fpga_scope_vis(tc, __fpga_ci)) # MRB_METHOD_VDEFAULT_FL (find_visibility_scope)
    __fpga_setreg(a, __fpga_mkval(4, sym)) # L:TAG_SYM
  end

  # OP_ARYCAT の遅い道 (回路は Array 同士だけ): R[a] が nil なら splat(R[a+1])、そうでなければ R[a] に足す。R[a] が Array でなければ TypeError
  # C: src/vm.c OP_ARYCAT
  def __fpga_op_ARYCAT(a, b, c)
    x = __fpga_reg(a)
    s = __fpga_ary_splat(__fpga_reg(a + 1))
    return __fpga_setreg(a, s) if __fpga_tag(x) == 0
    __fpga_ensure_array_type(x)
    k = 0
    n = __fpga_alen(s)
    while k < n
      x.__fpga_push1(__fpga_aref(s, k))
      k += 1
    end
  end

  # array.c の mrb_ary_splat: Array なら複製、to_a に応じなければ [v]、to_a が nil なら [v]、ほかは to_a の結果の複製
  # C: src/array.c mrb_ary_splat
  def __fpga_ary_splat(v)
    unless __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 17 # L:TAG_OBJ L:TT_ARRAY
      return [v] if __fpga_search(__fpga_addr(__fpga_class_of(v)), __fpga_addr(:to_a)) == 0 # mrb_respond_to
      a = v.to_a
      return [v] if __fpga_tag(a) == 0
      __fpga_ensure_array_type(a)
      v = a
    end
    d = []
    k = 0
    n = __fpga_alen(v)
    while k < n
      d.__fpga_push1(__fpga_aref(v, k))
      k += 1
    end
    d
  end

# OP_GETGV: R[a] = 大域変数 Syms[b] (variable.c の mrb_gv_get、表は mrb_state.globals)
# C: src/vm.c OP_GETGV
def __fpga_op_GETGV(a, b, c)
  __fpga_setreg(a, __fpga_gv_get(__fpga_irep_sym(__fpga_irep, b)))
end

# OP_SETGV: 大域変数 Syms[b] = R[a] (variable.c の mrb_gv_set)
# C: src/vm.c OP_SETGV
def __fpga_op_SETGV(a, b, c)
  __fpga_gv_set(__fpga_irep_sym(__fpga_irep, b), __fpga_reg(a))
end

# C: src/variable.c mrb_gv_get
def __fpga_gv_get(sym)
  row = __fpga_tbl_find(__fpga_image(2), sym) # L:IMG_globals
  return nil if row == 0
  v = __fpga_ldv(row + 4)
  vt = __fpga_gv_virtual_check(v)
  return __fpga_gv_virtual_call_get(__fpga_ld32(vt)) if vt > 0
  v
end

# gv_put: 仮想の名前は上書きせず、set に渡す
# C: src/variable.c mrb_gv_set
def __fpga_gv_set(sym, v)
  row = __fpga_tbl_find(__fpga_image(2), sym) # L:IMG_globals
  if row > 0
    vt = __fpga_gv_virtual_check(__fpga_ldv(row + 4))
    return __fpga_gv_virtual_call_set(__fpga_ld32(vt + 4), v) if vt > 0
  end
  __fpga_tbl_set(__fpga_image(2), sym, v) # L:IMG_globals
end

# 仮想の大域変数の物 (class が 0 の CDATA、gv_virtual_type) なら struct gv_virtual の番地、ほかは 0
# C: src/variable.c gv_virtual_check
def __fpga_gv_virtual_check(v)
  return 0 unless __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 13 # L:TAG_OBJ L:TT_CDATA mrb_data_p
  return 0 unless __fpga_ld32(__fpga_addr(v) + 8) == 8 # L:D_TYPE L:DATA_TYPE_GV_VIRTUAL
  __fpga_ld32(__fpga_addr(v) + 12) # L:D_DATA
end

# struct gv_virtual は {get, set} の関数の番号 (C は関数の番地、D173)。仮想の名前を表に置く
# C: src/variable.c mrb_gv_define_virtual (D173)
def __fpga_gv_define_virtual(sym, get, set)
  d = __fpga_data_object_alloc(0, 0, 8) # L:DATA_TYPE_GV_VIRTUAL classless
  vt = __fpga_malloc(8)
  __fpga_st32(vt, get)
  __fpga_st32(vt + 4, set)
  __fpga_st32(d + 12, vt) # L:D_DATA
  __fpga_tbl_set(__fpga_image(2), sym, __fpga_obj(d)) # L:IMG_globals iv_put
end

# vt->get(mrb) の番号の先 (1 は picoruby-regexp の $~)
# C: none (D173)
def __fpga_gv_virtual_call_get(k)
  return __fpga_backref_gv_get if k == 1
  nil
end

# vt->set(mrb, v) の番号の先
# C: none (D173)
def __fpga_gv_virtual_call_set(k, v)
  __fpga_backref_gv_set(v) if k == 1
end
end
