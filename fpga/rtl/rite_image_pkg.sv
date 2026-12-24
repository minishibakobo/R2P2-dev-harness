// 道具 (tools/fpga/rite_image.rb) が作る起動の像の番号。手で直さない (rake fpga:rite:hex で作り直す)
`timescale 1ns / 1ps
// 表として全部並べる (回路が使わない番号もある)
/* verilator lint_off UNUSEDPARAM */
package rite_image_pkg;
  localparam int SW = 8;  // sym の番号の幅
  localparam int CW = 6;  // クラスの番号の幅
  localparam int FW = 5;  // C の関数の番号の幅
  // presym (sym の番号。0 は名前の無い sym)
  localparam logic [SW-1:0] N_GPIO = SW'(1);  // GPIO
  localparam logic [SW-1:0] N_KERNEL = SW'(2);  // Kernel
  localparam logic [SW-1:0] N_OBJECT = SW'(3);  // Object
  localparam logic [SW-1:0] N_IN = SW'(4);  // IN
  localparam logic [SW-1:0] N_OUT = SW'(5);  // OUT
  localparam logic [SW-1:0] N_HIGH_Z = SW'(6);  // HIGH_Z
  localparam logic [SW-1:0] N_PULL_UP = SW'(7);  // PULL_UP
  localparam logic [SW-1:0] N_PULL_DOWN = SW'(8);  // PULL_DOWN
  localparam logic [SW-1:0] N_OPEN_DRAIN = SW'(9);  // OPEN_DRAIN
  localparam logic [SW-1:0] N_ALT = SW'(10);  // ALT
  localparam logic [SW-1:0] N_NEW = SW'(11);  // new
  localparam logic [SW-1:0] N_INITIALIZE = SW'(12);  // initialize
  localparam logic [SW-1:0] N_AT_PIN = SW'(13);  // @pin
  localparam logic [SW-1:0] N_UINIT = SW'(14);  // _init
  localparam logic [SW-1:0] N_SET_DIR_AT = SW'(15);  // set_dir_at
  localparam logic [SW-1:0] N_WRITE = SW'(16);  // write
  localparam logic [SW-1:0] N_SLEEP_MS = SW'(17);  // sleep_ms
  localparam logic [SW-1:0] N_MODULE_FUNCTION = SW'(18);  // module_function
  localparam logic [SW-1:0] N_ATTR_READER = SW'(19);  // attr_reader
  localparam logic [SW-1:0] N_AND = SW'(20);  // &
  localparam logic [SW-1:0] N_OR = SW'(21);  // |
  localparam logic [SW-1:0] N_RSHIFT = SW'(22);  // >>
  localparam logic [SW-1:0] N_EQQ = SW'(23);  // ===
  localparam logic [SW-1:0] N_NOT = SW'(24);  // !
  localparam logic [SW-1:0] N_READ = SW'(25);  // read
  localparam logic [SW-1:0] N_LCD = SW'(26);  // LCD
  localparam logic [SW-1:0] N_PUT = SW'(27);  // put
  localparam logic [SW-1:0] N_PSG = SW'(28);  // PSG
  localparam logic [SW-1:0] N_DRIVER = SW'(29);  // Driver
  localparam logic [SW-1:0] N_HASH = SW'(30);  // Hash
  localparam logic [SW-1:0] N_DRUM_CHANNEL = SW'(31);  // DRUM_CHANNEL
  localparam logic [SW-1:0] N_CHIP_CLOCK = SW'(32);  // CHIP_CLOCK
  localparam logic [SW-1:0] N_SAMPLE_RATE = SW'(33);  // SAMPLE_RATE
  localparam logic [SW-1:0] N_SELECT_PWM = SW'(34);  // select_pwm
  localparam logic [SW-1:0] N_SEND_REG = SW'(35);  // send_reg
  localparam logic [SW-1:0] N_MUTE = SW'(36);  // mute
  localparam logic [SW-1:0] N_NIL_P = SW'(37);  // nil?
  localparam logic [SW-1:0] N_MOD = SW'(38);  // %
  localparam logic [SW-1:0] N_XOR = SW'(39);  // ^
  localparam logic [SW-1:0] N_REV = SW'(40);  // ~
  localparam logic [SW-1:0] N_LSHIFT = SW'(41);  // <<
  localparam logic [SW-1:0] N_NEQ = SW'(42);  // !=
  // クラス (0 は無い)
  localparam logic [CW-1:0] C_BASIC = CW'(1);
  localparam logic [CW-1:0] C_OBJECT = CW'(2);
  localparam logic [CW-1:0] C_MODULE = CW'(3);
  localparam logic [CW-1:0] C_CLASS = CW'(4);
  localparam logic [CW-1:0] C_KERNEL = CW'(5);
  localparam logic [CW-1:0] C_I_KERNEL = CW'(6);
  localparam logic [CW-1:0] C_INTEGER = CW'(7);
  localparam logic [CW-1:0] C_NIL = CW'(8);
  localparam logic [CW-1:0] C_TRUE = CW'(9);
  localparam logic [CW-1:0] C_FALSE = CW'(10);
  localparam logic [CW-1:0] C_SYMBOL = CW'(11);
  localparam logic [CW-1:0] C_PROC = CW'(12);
  localparam logic [CW-1:0] C_GPIO = CW'(13);
  localparam logic [CW-1:0] C_LCD = CW'(14);
  localparam logic [CW-1:0] C_PSG = CW'(15);
  localparam logic [CW-1:0] C_DRIVER = CW'(16);
  localparam logic [CW-1:0] C_HASH = CW'(17);
  localparam logic [CW-1:0] C_S_BASIC = CW'(18);
  localparam logic [CW-1:0] C_S_OBJECT = CW'(19);
  localparam logic [CW-1:0] C_S_KERNEL = CW'(20);
  localparam logic [CW-1:0] C_S_GPIO = CW'(21);
  localparam logic [CW-1:0] C_S_LCD = CW'(22);
  localparam logic [CW-1:0] C_S_DRIVER = CW'(23);
  // C の関数
  localparam logic [FW-1:0] F_NEW = FW'(0);  // class.c mrb_instance_new
  localparam logic [FW-1:0] F_DO_NOTHING = FW'(1);  // class.c mrb_do_nothing
  localparam logic [FW-1:0] F_UINIT = FW'(2);  // picoruby-gpio gpio.c mrb__init
  localparam logic [FW-1:0] F_SET_DIR_AT = FW'(3);  // picoruby-gpio gpio.c mrb_s_set_dir_at
  localparam logic [FW-1:0] F_WRITE = FW'(4);  // picoruby-gpio gpio.c mrb_write
  localparam logic [FW-1:0] F_SLEEP_MS = FW'(5);  // mruby-task task.c mrb_f_sleep_ms
  localparam logic [FW-1:0] F_MODFUNC = FW'(6);  // class.c mrb_mod_module_function
  localparam logic [FW-1:0] F_ATTR_READER = FW'(7);  // class.c mrb_mod_attr_reader
  localparam logic [FW-1:0] F_AND = FW'(8);  // numeric.c int_and
  localparam logic [FW-1:0] F_OR = FW'(9);  // numeric.c int_or
  localparam logic [FW-1:0] F_RSHIFT = FW'(10);  // numeric.c int_rshift
  localparam logic [FW-1:0] F_EQQ = FW'(11);  // kernel.c mrb_eqq_m
  localparam logic [FW-1:0] F_NOT = FW'(12);  // class.c mrb_bob_not
  localparam logic [FW-1:0] F_READ = FW'(13);  // picoruby-gpio gpio.c mrb_read
  localparam logic [FW-1:0] F_LCD_PUT = FW'(14);  // picoruby-lcd lcd.c mrb_s_put
  localparam logic [FW-1:0] F_SELECT_PWM = FW'(15);  // picoruby-psg src/mruby/psg.c mrb_driver_s_select_pwm
  localparam logic [FW-1:0] F_SEND_REG = FW'(16);  // picoruby-psg src/mruby/psg.c mrb_driver_send_reg
  localparam logic [FW-1:0] F_MUTE = FW'(17);  // picoruby-psg src/mruby/psg.c mrb_driver_mute
  localparam logic [FW-1:0] F_NIL_P_FALSE = FW'(18);  // kernel.c mrb_false (Kernel#nil?)
  localparam logic [FW-1:0] F_NIL_P_TRUE = FW'(19);  // object.c mrb_true (NilClass#nil?)
  localparam logic [FW-1:0] F_MOD = FW'(20);  // numeric.c int_mod
  localparam logic [FW-1:0] F_XOR = FW'(21);  // numeric.c int_xor
  localparam logic [FW-1:0] F_REV = FW'(22);  // numeric.c int_rev (Integer#~)
  localparam logic [FW-1:0] F_LSHIFT = FW'(23);  // numeric.c int_lshift
  localparam logic [FW-1:0] F_NEQ = FW'(24);  // class.c neq_proc (BasicObject#!=、mruby では EQ と ! のバイトコード)
endpackage
/* verilator lint_on UNUSEDPARAM */
