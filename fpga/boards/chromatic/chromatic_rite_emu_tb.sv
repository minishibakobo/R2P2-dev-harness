`timescale 1ns / 1ps
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off BLKSEQ */
module chromatic_rite_emu_tb;
  localparam int MS_CYCLES = 33_554;
  localparam int FRAME_PCLK = 154 * 456 * 8;
  localparam int PIXELS = 160 * 144;
  logic pclk = 1'b0;
  logic hclk = 1'b0;
  logic power_good = 1'b0;
  logic [8:0] btn = '0;
  always #5 pclk = ~pclk;
  always #10 hclk = ~hclk;

  wire        gbc_mode, boot_rom_enabled, CART_CLK, CART_CS, CART_RD, CART_WR, CART_DATA_DIR_E, IR_LED, LINK_CLK;
  wire        LINK_CLK_DIR_LV, LINK_OUT, lcd_on_int, lcd_off_overwrite, gb_lcd_clkena, gb_lcd_on, gb_lcd_vsync, o_emulator_reset;
  wire [63:0] gpd;
  wire [15:0] CART_A, left, right;
  wire [7:0]  CART_D_OUT;
  wire [14:0] gb_lcd_data;
  wire [1:0]  gb_lcd_mode;
  wire [2:0]  rite_led;

  chromatic_rite_emu #(.ROM_BYTES(16384), .ROM_FILE("fpga/rite/lcd.hex"), .FONT_FILE("fpga/boards/chromatic/font8x16.hex"), .MS_CYCLES(MS_CYCLES)) dut (
    .hclk, .pclk, .fclk(1'b0), .xclk(1'b0), .reset_n(1'b1), .POWER_GOOD(power_good),
    .customPaletteEna(1'b0), .paletteBGIn(64'd0), .paletteOBJ0In(64'd0), .paletteOBJ1In(64'd0), .gbc_color_temp(3'd0),
    .paletteOff(1'b0), .gbc_mode, .gpd,
    .BTN_NODIAGONAL(1'b0), .BTN_A(btn[0]), .BTN_B(btn[1]), .BTN_SEL(btn[2]), .BTN_START(btn[3]), .BTN_DPAD_UP(btn[4]),
    .BTN_DPAD_DOWN(btn[5]), .BTN_DPAD_LEFT(btn[6]), .BTN_DPAD_RIGHT(btn[7]), .BTN_MENU(btn[8]), .MENU_CLOSED(1'b0),
    .boot_rom_enabled,
    .CART_A, .CART_CLK, .CART_CS, .CART_D_IN(8'hff), .CART_D_OUT, .CART_RD, .CART_WR, .CART_DATA_DIR_E,
    .IR_RX(1'b0), .IR_LED, .LINK_CLK, .LINK_CLK_DIR_LV, .LINK_IN(1'b0), .LINK_OUT, .left, .right,
    .lcd_on_int, .lcd_off_overwrite, .LCD_INIT_DONE(1'b0), .gb_lcd_clkena, .gb_lcd_data, .gb_lcd_mode, .gb_lcd_on, .gb_lcd_vsync,
    .latched_cart_rst_n(1'b1), .o_emulator_reset, .rite_led
  );

  wire [15:0] quiet = {CART_A == 16'd0, CART_CLK == 1'b0, CART_CS, CART_RD, CART_WR, CART_DATA_DIR_E,
                       CART_D_OUT == 8'd0, IR_LED == 1'b0, left == 16'd0, right == 16'd0, LINK_OUT == 1'b0,
                       LINK_CLK_DIR_LV == 1'b0, LINK_CLK === 1'bz, boot_rom_enabled == 1'b0, gb_lcd_on, lcd_on_int == 1'b0};

  logic bad = 1'b0;
  logic led_bad = 1'b0;
  logic quiet_bad = 1'b0;
  integer n_green = 0;
  integer boot = 0;
  logic [2:0] last_led = 3'b111;
  logic reset_bad = 1'b0;

  logic [14:0] frame [0:PIXELS-1];
  integer row_ms [0:8];
  integer hcyc = 0;
  integer cap_start = 0;
  integer cap_n = 0;
  integer cap_c = 0;
  logic cap_on = 1'b0;
  logic cap_done = 1'b0;
  logic cap_bad = 1'b0;

  always @(posedge hclk) begin
    hcyc <= hcyc + 1;
    if (cap_on && gb_lcd_clkena) begin
      if (cap_n == 0) begin
        cap_c = hcyc - cap_start - 92 * 4;
        if (cap_c < 16 || cap_c > 24) cap_bad <= 1'b1;
      end
      if (hcyc - cap_start !== (cap_n / 160) * 456 * 4 + (92 + cap_n % 160) * 4 + cap_c) cap_bad <= 1'b1;
      if (cap_n % 2560 == 0) row_ms[cap_n / 2560] = dut.core.ms_now;
      frame[cap_n] = gb_lcd_data;
      cap_n = cap_n + 1;
      if (cap_n == PIXELS) begin
        cap_on <= 1'b0;
        cap_done <= 1'b1;
      end
    end
  end

  always @(posedge pclk) begin
    if (quiet !== 16'hffff) quiet_bad <= 1'b1;
    if (o_emulator_reset !== ~dut.rst_sync[1]) reset_bad <= 1'b1;
    if (rite_led[0] !== dut.rst_sync[1]) led_bad <= 1'b1;
    if (!dut.rst_sync[1] && rite_led[1] !== 1'b1) led_bad <= 1'b1;
    if (rite_led !== last_led) begin
      if (rite_led[2] !== last_led[2]) led_bad <= 1'b1;
      if (rite_led[1] !== last_led[1] && power_good && dut.core.ms_now >= 1) begin
        $display("green %0d %0d", dut.core.ms_now, rite_led[1]);
        n_green++;
      end
      last_led <= rite_led;
    end
  end

  task automatic fail(input string msg);
    $display("FAIL %s", msg);
    bad = 1'b1;
  endtask

  task automatic run_to_ms(input int ms);
    while (dut.core.ms_now < ms && !dut.core.error) @(posedge pclk);
  endtask

  initial begin
    repeat (30_000) @(posedge pclk);
    if (dut.core.ms_now !== 32'd0) fail("rite_core runs while POWER_GOOD is low");
    if (dut.core.in_exec) fail("rite_core executes while POWER_GOOD is low");
    if (rite_led !== 3'b110) fail("LED is not blue only (red off, green off, blue on) in reset");
    if (o_emulator_reset !== 1'b1) fail("o_emulator_reset is not 1 while rite_core is in reset");
    if (boot_rom_enabled !== 1'b0) fail("boot_rom_enabled is not 0");

    for (int i = 0; i < 9; i++) begin
      btn = 9'(1 << i);
      repeat (3) @(posedge pclk);
      if (dut.mmio.pins[8:0] !== btn) fail($sformatf("button %0d does not reach pin %0d", i, i));
    end
    btn = '0;
    repeat (3) @(posedge pclk);
    if (dut.mmio.pins[8:0] !== 9'd0) fail("released buttons do not read 0");
    if (dut.mmio.pins[31:9] !== '1) fail("pins above the buttons are not undriven inputs (1)");

    @(posedge pclk) power_good = 1'b1;
    while (!dut.core.ms_run && !dut.core.error) begin
      @(posedge pclk);
      boot++;
    end
    if (dut.core.error) fail("rite_core stopped before the app started");
    @(posedge pclk) power_good = 1'b0;
    repeat (4) @(posedge pclk);
    @(posedge gb_lcd_vsync);
    repeat (FRAME_PCLK - boot - 40_000) @(posedge pclk);
    @(posedge pclk) power_good = 1'b1;
    @(posedge gb_lcd_vsync);
    cap_start = hcyc;
    cap_on = 1'b1;
    if (dut.core.ms_now < 1) fail("the frame starts before the first ms");
    wait (cap_done);
    if (cap_bad) fail("the pixel stream is not 160 pixels per line, 144 lines at 4 hclk per dot");
    if (cap_n != PIXELS) fail("the frame does not hold 160x144 pixels");
    for (int r = 0; r < 9; r++) $display("ROW %0d %0d", r, row_ms[r]);
    for (int l = 0; l < 144; l++) begin
      $write("LINE %0d ", l);
      for (int p = 0; p < 160; p++) $write("%04h", frame[l * 160 + p]);
      $write("\n");
    end
    run_to_ms(100);
    if (o_emulator_reset !== 1'b0) fail("o_emulator_reset is not 0 after the reset is released");
    if (rite_led !== 3'b101) fail("green is not on at 100 ms with A released");
    btn[0] = 1'b1;
    run_to_ms(150);
    if (rite_led !== 3'b111) fail("green is not off 50 ms after A was pressed");
    btn[0] = 1'b0;
    run_to_ms(200);
    if (rite_led !== 3'b101) fail("green is not on 50 ms after A was released");
    if (dut.core.error) fail("rite_core error");
    if (n_green != 3) fail($sformatf("green changed %0d times, expected 3 (on at start, off with A, on after release)", n_green));

    @(posedge pclk) power_good = 1'b0;
    repeat (4) @(posedge pclk);
    if (dut.core.ms_now !== 32'd0) fail("POWER_GOOD low did not reset rite_core");
    if (dut.core.in_exec) fail("rite_core executes after POWER_GOOD went low");
    if (rite_led !== 3'b110) fail("LED is not back to blue only");
    if (o_emulator_reset !== 1'b1) fail("o_emulator_reset is not back to 1 in reset");

    if (quiet_bad) fail("a tied-off output moved");
    if (reset_bad) fail("o_emulator_reset is not the inverse of the reset");
    if (led_bad) fail("red moved, blue did not follow reset, or green was on in reset");
    if (bad) $fatal(1, "FAIL chromatic_rite_emu_tb");
    $display("PASS chromatic_rite_emu_tb");
    $finish;
  end
endmodule
