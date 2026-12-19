`timescale 1ns / 1ps
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PROCASSINIT */
/* verilator lint_off SYNCASYNCNET */
/* verilator lint_off BLKSEQ */
module chromatic_rite_emu_tb;
  localparam int MS_CYCLES = 20_000;
  logic pclk = 1'b0;
  logic power_good = 1'b0;
  logic [8:0] btn = '0;
  always #5 pclk = ~pclk;

  wire        gbc_mode, boot_rom_enabled, CART_CLK, CART_CS, CART_RD, CART_WR, CART_DATA_DIR_E, IR_LED, LINK_CLK;
  wire        LINK_CLK_DIR_LV, LINK_OUT, lcd_on_int, lcd_off_overwrite, gb_lcd_clkena, gb_lcd_on, gb_lcd_vsync, o_emulator_reset;
  wire [63:0] gpd;
  wire [15:0] CART_A, left, right;
  wire [7:0]  CART_D_OUT;
  wire [14:0] gb_lcd_data;
  wire [1:0]  gb_lcd_mode;
  wire [2:0]  rite_led;

  chromatic_rite_emu #(.ROM_BYTES(4096), .ROM_FILE("fpga/rite/button.hex"), .MS_CYCLES(MS_CYCLES)) dut (
    .hclk(1'b0), .pclk, .fclk(1'b0), .xclk(1'b0), .reset_n(1'b1), .POWER_GOOD(power_good),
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
                       LINK_CLK_DIR_LV == 1'b0, LINK_CLK === 1'bz, o_emulator_reset, 2'b11};

  logic bad = 1'b0;
  logic led_bad = 1'b0;
  logic quiet_bad = 1'b0;
  integer n_green = 0;
  logic [2:0] last_led = 3'b111;

  always @(posedge pclk) begin
    if (quiet !== 16'hffff) quiet_bad <= 1'b1;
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

    for (int i = 0; i < 9; i++) begin
      btn = 9'(1 << i);
      repeat (3) @(posedge pclk);
      if (dut.core.pins[8:0] !== btn) fail($sformatf("button %0d does not reach pin %0d", i, i));
    end
    btn = '0;
    repeat (3) @(posedge pclk);
    if (dut.core.pins[8:0] !== 9'd0) fail("released buttons do not read 0");
    if (dut.core.pins[31:9] !== '1) fail("pins above the buttons are not undriven inputs (1)");

    @(posedge pclk) power_good = 1'b1;
    run_to_ms(100);
    if (rite_led !== 3'b111) fail("green is not off at 100 ms with A released");
    btn[0] = 1'b1;
    run_to_ms(150);
    if (rite_led !== 3'b101) fail("green is not on 50 ms after A was pressed");
    btn[0] = 1'b0;
    run_to_ms(200);
    if (rite_led !== 3'b111) fail("green is not off 50 ms after A was released");
    if (dut.core.error) fail("rite_core error");
    if (n_green != 2) fail($sformatf("green changed %0d times, expected 2 (on with A, off without)", n_green));

    @(posedge pclk) power_good = 1'b0;
    repeat (4) @(posedge pclk);
    if (dut.core.ms_now !== 32'd0) fail("POWER_GOOD low did not reset rite_core");
    if (dut.core.in_exec) fail("rite_core executes after POWER_GOOD went low");
    if (rite_led !== 3'b110) fail("LED is not back to blue only");

    if (quiet_bad) fail("a tied-off output moved");
    if (led_bad) fail("red moved, blue did not follow reset, or green was on in reset");
    if (bad) $fatal(1, "FAIL chromatic_rite_emu_tb");
    $display("PASS chromatic_rite_emu_tb");
    $finish;
  end
endmodule
