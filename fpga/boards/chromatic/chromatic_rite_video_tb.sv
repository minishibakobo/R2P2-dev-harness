`timescale 1ns / 1ps
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off BLKSEQ */
module chromatic_rite_video_tb;
  localparam int DOT_HCLK     = 4;
  localparam int FRAME_HCLK   = 70224 * DOT_HCLK;
  localparam int LINE_HCLK    = 456 * DOT_HCLK;
  localparam int DUMP_FRAME   = 2;
  localparam int LAST_FRAME   = 3;

  logic pclk = 1'b0;
  logic hclk = 1'b0;
  always #5 pclk = ~pclk;
  always #10 hclk = ~hclk;

  logic       we = 1'b0;
  logic [4:0] x = '0;
  logic [3:0] y = '0;
  logic [7:0] c = '0;
  wire        gb_lcd_clkena, gb_lcd_on, gb_lcd_vsync;
  wire [14:0] gb_lcd_data;
  wire [1:0]  gb_lcd_mode;

  chromatic_rite_video #(.FONT_FILE("fpga/boards/chromatic/font8x16.hex")) dut (
    .pclk, .we, .x, .y, .c, .hclk, .gb_lcd_clkena, .gb_lcd_data, .gb_lcd_mode, .gb_lcd_on, .gb_lcd_vsync
  );

  function automatic logic [7:0] code_at(input int i);
    case (i)
      174: return 8'h00;
      175: return 8'h1f;
      176: return 8'h7f;
      177: return 8'h80;
      178: return 8'ha0;
      179: return 8'hff;
      default: return 8'(8'h20 + (i % 95));
    endcase
  endfunction

  // negedge で置き、次の posedge で DUT が取る (initial の中の <= は古い Verilator で blocking になり DUT と競る)
  task automatic put(input int px, input int py, input logic [7:0] code, input logic enable);
    @(negedge pclk);
    x = 5'(px);
    y = 4'(py);
    c = code;
    we = enable;
    @(negedge pclk);
    we = 1'b0;
  endtask

  logic bad = 1'b0;
  task automatic fail(input string msg);
    $display("FAIL %s", msg);
    bad = 1'b1;
  endtask

  initial begin
    for (int i = 0; i < 180; i++) put(i % 20, i / 20, code_at(i), 1'b1);
    put(20, 0, "X", 1'b1);
    put(31, 1, "Y", 1'b1);
    put(0, 9, "Z", 1'b1);
    put(3, 15, "W", 1'b1);
    put(0, 0, "Q", 1'b0);
    put(19, 8, code_at(179), 1'b1);
  end

  logic [14:0] frame [0:143][0:159];
  integer line = 0;
  integer px = 0;
  integer tcount = 0;
  integer frames = 0;
  integer rise_t = 0;
  integer last_clk_t = -100;
  integer first_clk_dt = -1;
  integer mode_hclk [0:3];
  integer frame_lines = 0;
  logic in_frame = 1'b0;
  logic vs_prev = 1'b0;
  logic m1_prev = 1'b0;
  logic clk_prev = 1'b0;
  integer fd;
  string dump_path;

  initial begin
    if (!$value$plusargs("frame=%s", dump_path)) dump_path = "tmp/chromatic_rite_video_frame.hex";
    for (int i = 0; i < 4; i++) mode_hclk[i] = 0;
  end

  task automatic finish_frame;
    if (in_frame) begin
      if (frame_lines !== 144) fail($sformatf("frame %0d has %0d lines, expected 144", frames, frame_lines));
      if (tcount - rise_t !== FRAME_HCLK) fail($sformatf("frame %0d period %0d hclk, expected %0d", frames, tcount - rise_t, FRAME_HCLK));
      if (mode_hclk[2] !== 144 * 80 * DOT_HCLK) fail($sformatf("mode 2 lasts %0d hclk per frame", mode_hclk[2]));
      if (mode_hclk[3] !== 144 * 172 * DOT_HCLK) fail($sformatf("mode 3 lasts %0d hclk per frame", mode_hclk[3]));
      if (mode_hclk[0] !== 144 * 204 * DOT_HCLK) fail($sformatf("mode 0 lasts %0d hclk per frame", mode_hclk[0]));
      if (mode_hclk[1] !== 10 * LINE_HCLK) fail($sformatf("mode 1 lasts %0d hclk per frame", mode_hclk[1]));
      if (frames == DUMP_FRAME) begin
        fd = $fopen(dump_path, "w");
        for (int r = 0; r < 144; r++) for (int q = 0; q < 160; q++) $fwrite(fd, "%04x\n", frame[r][q]);
        $fclose(fd);
      end
      $display("frame %0d: %0d lines, period %0d hclk, first pixel %0d hclk after vsync rise", frames, frame_lines, tcount - rise_t, first_clk_dt);
    end
  endtask

  always @(posedge hclk) begin
    tcount <= tcount + 1;
    if (gb_lcd_on !== 1'b1) fail("gb_lcd_on is not 1");
    if (gb_lcd_vsync && !vs_prev) begin
      finish_frame();
      if (gb_lcd_mode !== 2'd1) fail($sformatf("vsync rises in mode %0d, expected vblank (mode 1) before line 0's mode[1] rise", gb_lcd_mode));
      frames <= frames + 1;
      in_frame <= 1'b1;
      rise_t <= tcount;
      line <= 0;
      px <= 0;
      frame_lines <= 0;
      first_clk_dt <= -1;
      for (int i = 0; i < 4; i++) mode_hclk[i] <= 0;
      mode_hclk[gb_lcd_mode] <= 1;
    end else if (in_frame) begin
      mode_hclk[gb_lcd_mode] <= mode_hclk[gb_lcd_mode] + 1;
    end
    if (!gb_lcd_vsync && vs_prev && tcount - rise_t !== LINE_HCLK)
      fail($sformatf("vsync is high for %0d hclk, expected %0d", tcount - rise_t, LINE_HCLK));
    if (in_frame && m1_prev && !gb_lcd_mode[1]) begin
      if (line < 144 && px !== 160) fail($sformatf("line %0d has %0d clkena, expected 160", line, px));
      if (line < 144) frame_lines <= frame_lines + 1;
      line <= line + 1;
      px <= 0;
    end
    if (in_frame && gb_lcd_clkena) begin
      if (clk_prev) fail("clkena is wider than one hclk");
      if (px > 0 && tcount - last_clk_t !== DOT_HCLK) fail($sformatf("clkena spacing %0d hclk", tcount - last_clk_t));
      if (line >= 144 || px >= 160) fail($sformatf("clkena outside the picture (line %0d, pixel %0d)", line, px));
      else frame[line][px] <= gb_lcd_data;
      if (first_clk_dt < 0 && line == 0) first_clk_dt <= tcount - rise_t;
      if (first_clk_dt >= 0 && first_clk_dt < 3) fail("first clkena is less than 3 hclk after the vsync rise");
      last_clk_t <= tcount;
      px <= px + 1;
    end
    if (in_frame && gb_lcd_mode[1] && gb_lcd_mode === 2'b11 && line >= 144) fail("mode 3 in vblank");
    vs_prev <= gb_lcd_vsync;
    m1_prev <= gb_lcd_mode[1];
    clk_prev <= gb_lcd_clkena;
  end

  initial begin
    wait (frames == LAST_FRAME + 1);
    repeat (4) @(posedge hclk);
    if (frames < LAST_FRAME + 1) fail("too few frames");
    if (bad) $fatal(1, "FAIL chromatic_rite_video_tb");
    $display("PASS chromatic_rite_video_tb");
    $finish;
  end

  initial begin
    #(30_000_000);
    $fatal(1, "FAIL chromatic_rite_video_tb timeout");
  end
endmodule
