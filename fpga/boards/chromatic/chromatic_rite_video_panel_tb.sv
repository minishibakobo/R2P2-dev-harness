`timescale 1ns / 1ps
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PROCASSINIT */
/* verilator lint_off BLKSEQ */
module chromatic_rite_video_panel_tb;
  logic pclk = 1'b0;
  logic hclk = 1'b0;
  logic gclk = 1'b0;
  always #5 pclk = ~pclk;
  always #10 hclk = ~hclk;
  always #20 gclk = ~gclk;

  logic       we = 1'b0;
  logic [4:0] x = '0;
  logic [3:0] y = '0;
  logic [7:0] c = '0;
  wire        gb_lcd_clkena, gb_lcd_on, gb_lcd_vsync;
  wire [14:0] gb_lcd_data;
  wire [1:0]  gb_lcd_mode;

  chromatic_rite_video #(.FONT_FILE("fpga/boards/chromatic/font8x16.hex")) video (
    .pclk, .we, .x, .y, .c, .hclk, .gb_lcd_clkena, .gb_lcd_data, .gb_lcd_mode, .gb_lcd_on, .gb_lcd_vsync
  );

  logic        h_valid = 1'b0;
  logic        h_hsync = 1'b0;
  logic        h_vsync = 1'b0;
  logic [17:0] h_pixel = '0;
  always @(posedge hclk) begin
    h_valid <= gb_lcd_clkena;
    h_hsync <= gb_lcd_mode[1];
    h_vsync <= gb_lcd_vsync;
    h_pixel <= {gb_lcd_data[14:10], 1'b0, gb_lcd_data[9:5], 1'b0, gb_lcd_data[4:0], 1'b0};
  end

  logic init_done = 1'b0;
  wire        lcd_de, lcd_hsync, lcd_vsync, lcd_genlock;
  wire [5:0]  lcd_db;

  ST7785_panel_master panel (
    .appear_off(1'b0), .gClk(gclk), .nRST(init_done), .hClk(hclk), .hColorPixel(h_pixel), .lcd_on(gb_lcd_on),
    .hVsync(h_vsync), .hHsync(h_hsync), .hValid(h_valid), .LCD_EN(1'b1),
    .LCD_DE(lcd_de), .LCD_HSYNC(lcd_hsync), .LCD_VSYNC(lcd_vsync), .LCD_GENLOCK(lcd_genlock), .LCD_DB(lcd_db)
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

  task automatic put(input int px, input int py, input logic [7:0] code);
    @(posedge pclk);
    x <= 5'(px);
    y <= 4'(py);
    c <= code;
    we <= 1'b1;
    @(posedge pclk);
    we <= 1'b0;
  endtask

  logic bad = 1'b0;
  task automatic fail(input string msg);
    $display("FAIL %s", msg);
    bad = 1'b1;
  endtask

  initial begin
    for (int i = 0; i < 180; i++) put(i % 20, i / 20, code_at(i));
    repeat (100) @(posedge gclk);
    init_done = 1'b1;
  end

  localparam int DUMP_FRAME = 3;
  localparam int LAST_FRAME = 4;
  integer frames = 0;
  integer row = 0;
  integer fd_lb, fd_lcd;
  string lb_path, lcd_path;
  logic [9:0] base;
  logic [7:0] wr_prev = '0;
  logic vs_prev = 1'b0;
  integer lines_ok = 0;
  integer hsyncs = 0;
  integer bad_wa = 0;

  initial begin
    if (!$value$plusargs("linebuf=%s", lb_path)) lb_path = "tmp/chromatic_rite_video_linebuf.hex";
    if (!$value$plusargs("lcd=%s", lcd_path)) lcd_path = "tmp/chromatic_rite_video_lcd.hex";
    fd_lb = $fopen(lb_path, "w");
    fd_lcd = $fopen(lcd_path, "w");
  end

  always @(posedge hclk) begin
    vs_prev <= h_vsync;
    if (h_vsync && !vs_prev) begin
      if (frames > 0 && lines_ok !== 144) fail($sformatf("frame %0d: line buffer filled %0d lines, expected 144", frames, lines_ok));
      if (frames > 0 && hsyncs !== 144) fail($sformatf("frame %0d: panel master saw %0d line ends, expected 144", frames, hsyncs));
      frames <= frames + 1;
      lines_ok <= 0;
      hsyncs <= 0;
    end
    if (panel.gbhsync) begin
      hsyncs <= hsyncs + 1;
      if (panel.lineBuffer_wrCount !== 8'd160) fail($sformatf("line end with wrCount %0d, expected 160", panel.lineBuffer_wrCount));
    end
    wr_prev <= panel.lineBuffer_wrCount;
    if (panel.lineBuffer_wrCount == 8'd160 && wr_prev != 8'd160 && frames > 0) begin
      if (panel.lineBuffer_wa !== 10'((lines_ok + 1) * 160)) fail($sformatf("write pointer %0d after line %0d, expected %0d", panel.lineBuffer_wa, lines_ok, (lines_ok + 1) * 160 % 1024));
      if (frames == DUMP_FRAME) begin
        base = panel.lineBuffer_wa - 10'd160;
        for (int q = 0; q < 160; q++) $fwrite(fd_lb, "%05x\n", panel.lineBuffer[10'(base + 10'(q))]);
      end
      lines_ok <= lines_ok + 1;
    end
  end

  logic de_prev = 1'b0;
  integer lcd_rows = 0;
  integer lcd_frame_rows = 0;
  logic lv_prev = 1'b1;
  always @(posedge gclk) begin
    de_prev <= lcd_de;
    lv_prev <= lcd_vsync;
    if (!lcd_vsync && lv_prev) lcd_frame_rows <= 0;
    if (frames == DUMP_FRAME && lcd_de) $fwrite(fd_lcd, "%0d %02x\n", lcd_frame_rows, lcd_db);
    if (!lcd_de && de_prev) lcd_frame_rows <= lcd_frame_rows + 1;
  end

  initial begin
    wait (frames == LAST_FRAME);
    repeat (400000) @(posedge hclk);
    $fclose(fd_lb);
    $fclose(fd_lcd);
    if (bad) $fatal(1, "FAIL chromatic_rite_video_panel_tb");
    $display("PASS chromatic_rite_video_panel_tb");
    $finish;
  end

  initial begin
    #(40_000_000);
    $fatal(1, "FAIL chromatic_rite_video_panel_tb timeout");
  end
endmodule
