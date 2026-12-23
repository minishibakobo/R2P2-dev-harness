# firmware: 板の IO (D150)。クラスと IO.open は picoruby-io-console の C の板の形 (PICORB_PLATFORM_POSIX でない枝: IO.open は
# fd を持たない物を作る)。puts / print / write の本体は host の build の mruby-io (mrbgems/mruby-io/src/io.c) の写しで、
# 書く先は fd に依らず全部コンソール (板の picorb_hal_write、__fpga_putc)。STDIN / STDOUT / STDERR と Kernel#puts / print / p は
# picoruby-machine の mrblib (kernel.rb) がそのまま作る
class IO
  # C: picoruby-io-console/src/mruby/io-console.c mrb_io_s_open
  def self.open(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_ARG(1, 1)
    o = __fpga_instance_alloc(self) # mrb_obj_new(mrb, klass, 0, NULL)
    __fpga_sendv(o, :initialize, [], nil, true)
    o
  end

  # 書いたバイトの数
  # C: mrbgems/mruby-io/src/io.c io_write (D150)
  def write(*args)
    len = 0
    i = 0
    while i < __fpga_alen(args)
      len += __fpga_io_write_obj(__fpga_aref(args, i))
      i += 1
    end
    len
  end

  # 引数が無ければ改行。Array は要素ごと (入れ子も)、ほかは to_s して、改行で終わらなければ改行を足す
  # C: mrbgems/mruby-io/src/io.c io_puts (D150)
  def puts(*args)
    argc = __fpga_alen(args)
    if argc == 0
      __fpga_putc(10) # FD_WRITE_LIT "\n"
      return nil
    end
    i = 0
    while i < argc
      arg = __fpga_aref(args, i)
      if __fpga_tag(arg) == 7 && __fpga_tt(__fpga_addr(arg)) == 17 # L:TAG_OBJ L:TT_ARRAY mrb_array_p
        __fpga_io_puts_ary(arg, 0)
      else
        __fpga_io_puts_str(arg)
      end
      i += 1
    end
    nil
  end

  # C: mrbgems/mruby-io/src/io.c io_print (D150)
  def print(*args)
    i = 0
    while i < __fpga_alen(args)
      __fpga_io_write_obj(__fpga_aref(args, i))
      i += 1
    end
    nil
  end
end

class Object
  # to_s した物のバイトをコンソールに書き、その数を返す
  # C: mrbgems/mruby-io/src/io.c io_write_obj (D150)
  def __fpga_io_write_obj(obj)
    str = __fpga_obj_as_string(obj)
    __fpga_write_str(str)
    __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN fd_write_buf
  end

  # C: mrbgems/mruby-io/src/io.c io_puts_str (D150)
  def __fpga_io_puts_str(str)
    str = __fpga_obj_as_string(str)
    __fpga_write_str(str)
    len = __fpga_ld32(__fpga_addr(str) + 8) # L:S_LEN
    __fpga_putc(10) if len == 0 || (__fpga_ld8(__fpga_ld32(__fpga_addr(str) + 16) + len - 1) == 10) == false # L:S_PTR '\n'
  end

  # 入れ子の深さは IO_PUTS_MAX_DEPTH (16) まで (循環と深すぎる Array の印は "[...]")
  # C: mrbgems/mruby-io/src/io.c io_puts_ary (D150)
  def __fpga_io_puts_ary(ary, depth)
    __fpga_stack_reserve # 入れ子の Array の分だけ再帰する (C は C のスタックで)
    if depth >= 16 # IO_PUTS_MAX_DEPTH
      __fpga_write_str("[...]\n")
      return
    end
    len = __fpga_alen(ary)
    if len == 0
      __fpga_putc(10) # 空の Array は改行 1 つ
      return
    end
    # 要素の to_s が ary を短くしても、今の長さで調べる (長くなった分は歩かない)
    i = 0
    while i < len && i < __fpga_alen(ary)
      elem = __fpga_aref(ary, i)
      if __fpga_tag(elem) == 7 && __fpga_tt(__fpga_addr(elem)) == 17 # L:TAG_OBJ L:TT_ARRAY
        ai = __fpga_gc_arena_save
        __fpga_gc_protect_value(elem)
        __fpga_io_puts_ary(elem, depth + 1)
        __fpga_gc_arena_restore(ai)
      else
        __fpga_io_puts_str(elem)
      end
      i += 1
    end
  end
end
