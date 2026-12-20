`timescale 1ns / 1ps
module chromatic_rite_emu #(
  parameter int ROM_BYTES = 16384,
  parameter     ROM_FILE  = "src/rite/rom.hex",
  parameter     FONT_FILE = "src/rite/font8x16.hex",
  parameter int MS_CYCLES = 33_554,
  parameter int PCLK_HZ   = 33_554_432,   // pClk (exclk = 33.554432 MHz、evt1_x2.sdc)。音源の 22,050 Hz の標本の時計
  parameter int LED_PIN   = 28
) (
  input  wire        hclk,
  input  wire        pclk,
  input  wire        fclk,
  input  wire        xclk,
  input  wire        reset_n,
  input  wire        POWER_GOOD,

  input  wire        customPaletteEna,
  input  wire [63:0] paletteBGIn,
  input  wire [63:0] paletteOBJ0In,
  input  wire [63:0] paletteOBJ1In,
  input  wire [2:0]  gbc_color_temp,
  input  wire        paletteOff,
  output wire        gbc_mode,
  output wire [63:0] gpd,

  input  wire        BTN_NODIAGONAL,
  input  wire        BTN_A,
  input  wire        BTN_B,
  input  wire        BTN_DPAD_DOWN,
  input  wire        BTN_DPAD_LEFT,
  input  wire        BTN_DPAD_RIGHT,
  input  wire        BTN_DPAD_UP,
  input  wire        BTN_MENU,
  input  wire        BTN_SEL,
  input  wire        BTN_START,
  input  wire        MENU_CLOSED,
  output wire        boot_rom_enabled,
  output wire [15:0] CART_A,
  output wire        CART_CLK,
  output wire        CART_CS,
  input  wire [7:0]  CART_D_IN,
  output wire [7:0]  CART_D_OUT,
  output wire        CART_RD,
  output wire        CART_WR,
  output wire        CART_DATA_DIR_E,

  input  wire        IR_RX,
  output wire        IR_LED,

  inout  wire        LINK_CLK,
  output wire        LINK_CLK_DIR_LV,
  input  wire        LINK_IN,
  output wire        LINK_OUT,

  output wire [15:0] left,
  output wire [15:0] right,

  output wire        lcd_on_int,
  output wire        lcd_off_overwrite,

  input  wire        LCD_INIT_DONE,
  output wire        gb_lcd_clkena,
  output wire [14:0] gb_lcd_data,
  output wire [1:0]  gb_lcd_mode,
  output wire        gb_lcd_on,
  output wire        gb_lcd_vsync,

  input  wire        latched_cart_rst_n,
  output wire        o_emulator_reset,

  output wire [2:0]  rite_led
);
  logic power_good_q;
  always_ff @(posedge pclk) power_good_q <= POWER_GOOD;

  /* verilator lint_off SYNCASYNCNET */
  logic [1:0] rst_sync;
  always_ff @(posedge pclk or negedge power_good_q)
    if (!power_good_q) rst_sync <= 2'b00;
    else               rst_sync <= {rst_sync[0], 1'b1};
  /* verilator lint_on SYNCASYNCNET */

  logic [8:0] btn_meta, btn_q;
  always_ff @(posedge pclk) begin
    btn_meta <= {BTN_MENU, BTN_DPAD_RIGHT, BTN_DPAD_LEFT, BTN_DPAD_DOWN, BTN_DPAD_UP, BTN_START, BTN_SEL, BTN_B, BTN_A};
    btn_q    <= btn_meta;
  end

  logic [31:0] pins, ms_now, io_addr, io_wdata, io_rdata;
  logic        io_we;
  logic        halted, error;
  logic [7:0]  error_op;
  logic [15:0] error_pc;
  rite_core #(.ROM_BYTES(ROM_BYTES), .ROM_FILE(ROM_FILE), .MS_CYCLES(MS_CYCLES)) core (
    .clk(pclk), .rst_n(rst_sync[1]), .io_addr, .io_wdata, .io_we, .io_rdata,
    .ms_now, .halted, .error, .error_op, .error_pc
  );

  // 装置の番地 (docs/spec.md §10「Chromatic の装置の番地」) で GPIO・文字の表・音源に振る
  logic        lcd_we, psg_we;
  logic [4:0]  lcd_x;
  logic [3:0]  lcd_y;
  logic [7:0]  lcd_c, psg_a, psg_v;
  logic [1:0]  psg_op;
  rite_mmio mmio (
    .clk(pclk), .rst_n(rst_sync[1]), .io_addr, .io_wdata, .io_we, .io_rdata,
    .ext_drive(32'h0000_01ff), .ext_level({23'd0, btn_q}), .pins,
    .lcd_we, .lcd_x, .lcd_y, .lcd_c, .psg_we, .psg_op, .psg_a, .psg_v
  );

  // 音源: picoruby-psg の PSG_calc_sample を 22,050 Hz で同じ値に計算し、12 bit を 3 bit 上げて EMU の left / right (16 bit) に出す。
  // left / right は pClk の register で、公式の aud_system_top が gClk で標本にする (値は 22,050 Hz でしか変わらない)
  logic [11:0] sample_l, sample_r;
  chromatic_rite_psg #(.CLK_HZ(PCLK_HZ)) psg (
    .clk(pclk), .rst_n(rst_sync[1]), .we(psg_we), .op(psg_op), .a(psg_a), .v(psg_v),
    .sample_l, .sample_r, .left, .right
  );

  chromatic_rite_video #(.FONT_FILE(FONT_FILE)) video (
    .pclk, .we(lcd_we), .x(lcd_x), .y(lcd_y), .c(lcd_c),
    .hclk, .gb_lcd_clkena, .gb_lcd_data, .gb_lcd_mode, .gb_lcd_on, .gb_lcd_vsync
  );

  assign rite_led = {~error, ~(pins[LED_PIN] & rst_sync[1]), rst_sync[1]};

  assign gbc_mode          = 1'b1;
  assign gpd               = 64'd0;
  assign boot_rom_enabled  = 1'b0;
  assign CART_A            = 16'd0;
  assign CART_CLK          = 1'b0;
  assign CART_CS           = 1'b1;
  assign CART_D_OUT        = 8'd0;
  assign CART_RD           = 1'b1;
  assign CART_WR           = 1'b1;
  assign CART_DATA_DIR_E   = 1'b1;
  assign IR_LED            = 1'b0;
  assign LINK_CLK          = 1'bz;
  assign LINK_CLK_DIR_LV   = 1'b0;
  assign LINK_OUT          = 1'b0;
  assign lcd_on_int        = 1'b0;
  assign lcd_off_overwrite = 1'b0;
  assign o_emulator_reset  = ~rst_sync[1];

  /* verilator lint_off UNUSEDSIGNAL */
  wire unused = &{1'b0, fclk, xclk, reset_n, customPaletteEna, paletteBGIn, paletteOBJ0In, paletteOBJ1In, gbc_color_temp,
                  paletteOff, BTN_NODIAGONAL, MENU_CLOSED, CART_D_IN, IR_RX, LINK_IN, LCD_INIT_DONE, latched_cart_rst_n,
                  ms_now, halted, error_op, error_pc, sample_l, sample_r};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
