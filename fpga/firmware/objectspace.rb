# mruby-objectspace (src/mruby_objectspace.c) と、それが呼ぶ gc.c の mrb_objspace_each_objects。
# C の callback (関数ポインタ) は D93 のとおり名前で分けず、heap page の辿り方を各 method の中に写す (yield が method の block を使うため)

class Object
  # 全数 GC の後、heap を page の順に辿る。iterating を立てている間は GC が走らない (mrb_full_gc と gc 起動の条件)。
  # 入れ子 (iterating が立っている) なら立て直さずに辿る。例外が抜ける時は iterating を戻して投げ直す (MRB_TRY / MRB_CATCH)
  # mrb_objspace_each_objects の callback は count (os_count_object_type) と each (os_each_object_cb) の 2 つで、method ごとに写す
  # C: src/gc.c mrb_objspace_each_objects
  def __fpga_objspace_begin
    __fpga_full_gc
    return false if __fpga_image(1060) > 0 # L:IMG_gc_iterating
    __fpga_st32(1060 * 4, 1) # L:IMG_gc_iterating L:WORD
    true
  end

  # C: src/gc.c mrb_objspace_each_objects
  def __fpga_objspace_end(own)
    __fpga_st32(1060 * 4, 0) if own # L:IMG_gc_iterating L:WORD
  end

  # count_objects の hash の key: COUNT_TYPE の並びにある型は :T_<名前>、無い型は番号
  # C: mrbgems/mruby-objectspace/src/mruby_objectspace.c os_count_objects
  def __fpga_os_type_key(i)
    return :T_FLOAT if i == 5 # L:TT_FLOAT
    return :T_INTEGER if i == 6 # L:TT_INTEGER
    return :T_CPTR if i == 7 # L:TT_CPTR
    return :T_OBJECT if i == 8 # L:TT_OBJECT
    return :T_CLASS if i == 9 # L:TT_CLASS
    return :T_MODULE if i == 10 # L:TT_MODULE
    return :T_SCLASS if i == 11 # L:TT_SCLASS
    return :T_HASH if i == 12 # L:TT_HASH
    return :T_DATA if i == 13 # L:TT_CDATA
    return :T_EXCEPTION if i == 14 # L:TT_EXCEPTION
    return :T_ICLASS if i == 15 # L:TT_ICLASS
    return :T_PROC if i == 16 # L:TT_PROC
    return :T_ARRAY if i == 17 # L:TT_ARRAY
    return :T_STRING if i == 18 # L:TT_STRING
    return :T_RANGE if i == 19 # L:TT_RANGE
    return :T_ENV if i == 20 # L:TT_ENV
    return :T_FIBER if i == 21 # L:TT_FIBER
    return :T_STRUCT if i == 22 # L:TT_STRUCT
    return :T_ISTRUCT if i == 23 # L:TT_ISTRUCT
    return :T_BREAK if i == 24 # L:TT_BREAK
    return :T_COMPLEX if i == 25 # L:TT_COMPLEX
    return :T_RATIONAL if i == 26 # L:TT_RATIONAL
    return :T_BIGINT if i == 27 # L:TT_BIGINT
    i
  end
end

module ObjectSpace
  # counts[] (struct os_count_struct) は temp_alloc に置く (D84)
  # C: mrbgems/mruby-objectspace/src/mruby_objectspace.c os_count_objects
  def self.count_objects(*args)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    if __fpga_alen(args) == 0
      hash = __fpga_hash_new
    else
      hash = __fpga_ensure_hash_type(__fpga_aref(args, 0)) # mrb_get_args の H
    end
    unless __fpga_h_size(__fpga_addr(hash)) == 0 # mrb_hash_empty_p
      __fpga_hash_modify(hash) # mrb_hash_clear
      __fpga_h_clear(__fpga_addr(hash))
    end
    counts = __fpga_temp_alloc(128) # mrb_int counts[MRB_TT_MAXDEFINE+1] (32 の型を 4 バイトずつ)
    i = 0
    while i < 32 # MRB_TT_MAXDEFINE + 1 (31 の型と MAXDEFINE)
      __fpga_st32(counts + i * 4, 0)
      i += 1
    end
    total = 0
    freed = 0
    own = __fpga_objspace_begin
    page = __fpga_image(21) # L:IMG_gc_heaps
    while page > 0 # gc_each_objects
      k = 0
      while k < 128 # L:MRB_HEAP_PAGE_SIZE
        p = page + 16 + k * 64 # L:HP_OBJECTS L:SLOT
        total += 1 # os_count_object_type
        if __fpga_object_dead_p(p)
          freed += 1
        else
          c = counts + __fpga_tt(p) * 4
          __fpga_st32(c, __fpga_ld32(c) + 1)
        end
        k += 1
      end
      page = __fpga_ld32(page + 4) # L:HP_NEXT
    end
    __fpga_objspace_end(own)
    __fpga_hash_set(hash, :TOTAL, total)
    __fpga_hash_set(hash, :FREE, freed)
    i = 0
    while i < 31 # i = MRB_TT_FALSE .. MRB_TT_MAXDEFINE - 1 (MAXDEFINE は 31)
      n = __fpga_ld32(counts + i * 4)
      __fpga_hash_set(hash, __fpga_os_type_key(i), n) if n > 0
      i += 1
    end
    hash
  end

  # 死んだ物、内部の物 (FREE、ENV、BREAK、ICLASS)、クラスの無い (作りかけ) 物は渡さない
  # C: mrbgems/mruby-objectspace/src/mruby_objectspace.c os_each_object
  def self.each_object(*args, &blk)
    __fpga_check_argc(args, 0, 1) # MRB_ARGS_OPT(1)
    __fpga_raise(ArgumentError, "no block given") if __fpga_tag(blk) == 0 # L:TAG_NIL mrb_get_args の &!
    target = nil
    if __fpga_alen(args) > 0
      target = __fpga_aref(args, 0)
      t = __fpga_tag(target) == 7 ? __fpga_tt(__fpga_addr(target)) : 0 # L:TAG_OBJ
      __fpga_raisef(TypeError, "%v is not class/module", [target]) unless t == 9 || t == 10 || t == 11 # L:TT_CLASS L:TT_MODULE L:TT_SCLASS mrb_get_args の c (ensure_class_type)
    end
    count = 0
    own = __fpga_objspace_begin
    begin
      page = __fpga_image(21) # L:IMG_gc_heaps
      while page > 0 # gc_each_objects
        k = 0
        while k < 128 # L:MRB_HEAP_PAGE_SIZE
          p = page + 16 + k * 64 # L:HP_OBJECTS L:SLOT
          if __fpga_os_each_object_p(p, target) # os_each_object_cb
            yield __fpga_obj(p) # mrb_yield
            count += 1
          end
          k += 1
        end
        page = __fpga_ld32(page + 4) # L:HP_NEXT
      end
    rescue Exception => exc
      __fpga_objspace_end(own)
      __fpga_exc_raise(exc)
    end
    __fpga_objspace_end(own)
    count
  end
end

class Object
  # os_each_object_cb の篩 (yield の前まで)
  # C: mrbgems/mruby-objectspace/src/mruby_objectspace.c os_each_object_cb
  def __fpga_os_each_object_p(p, target)
    return false if __fpga_is_dead(p) # mrb_object_dead_p。p はページの枠なので、全部のページを見る heap_p はいつも真で省く
    t = __fpga_tt(p)
    return false if t == 4 || t == 20 || t == 24 || t == 15 # L:TT_FREE L:TT_ENV L:TT_BREAK L:TT_ICLASS
    return false if __fpga_ld32(p + 0) == 0 # L:H_CLASS
    return false if __fpga_tag(target) > 0 && __fpga_kind_of(__fpga_obj(p), target) == false # L:TAG_NIL
    true
  end
end
