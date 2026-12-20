`timescale 1ns / 1ps
module chromatic_rite_video #(
  parameter              FONT_FILE = "src/rite/font8x16.hex",
  parameter logic [14:0] FG        = {5'd31, 5'd30, 5'd26},
  parameter logic [14:0] BG        = {5'd9, 5'd2, 5'd1}
) (
  input  logic        pclk,
  input  logic        we,
  input  logic [4:0]  x,
  input  logic [3:0]  y,
  input  logic [7:0]  c,

  input  logic        hclk,
  output logic        gb_lcd_clkena,
  output logic [14:0] gb_lcd_data,
  output logic [1:0]  gb_lcd_mode,
  output logic        gb_lcd_on,
  output logic        gb_lcd_vsync
);
  localparam int DOTS_PER_LINE  = 456;
  localparam int LINES_PER_FRAME = 154;
  localparam int VISIBLE_LINES  = 144;
  localparam int MODE2_END      = 80;
  localparam int FIRST_PIXEL    = 92;
  localparam int PIXELS         = 160;
  localparam int MODE3_END      = 252;
  localparam int VSYNC_DOT      = 451;

  logic [7:0] tiles [0:255];
  logic [7:0] font  [0:2047];
  logic [1:0] phase;
  logic [8:0] dot;
  logic [7:0] line;
  logic [7:0] tile_q;
  logic [7:0] font_q;
  logic       blank_q;
  initial begin
    for (int i = 0; i < 256; i++) tiles[i] = 8'h20;
    $readmemh(FONT_FILE, font);
    phase = 2'd0;
    dot = 9'd0;
    line = 8'd0;
    tile_q = 8'd0;
    font_q = 8'd0;
    blank_q = 1'b1;
    gb_lcd_clkena = 1'b0;
    gb_lcd_data = 15'd0;
    gb_lcd_mode = 2'd0;
    gb_lcd_vsync = 1'b0;
  end

  wire       write_ok = we && x < 5'd20 && y < 4'd9;
  wire [7:0] waddr    = {y, 4'b0000} + {2'b00, y, 2'b00} + {3'b000, x};

  always_ff @(posedge pclk) begin
    if (write_ok) tiles[waddr] <= c;
  end

  assign gb_lcd_on = 1'b1;

  wire       ce       = phase == 2'd3;
  wire [8:0] k        = dot - 9'(FIRST_PIXEL);
  wire       in_pixel = k < 9'(PIXELS) && line < 8'(VISIBLE_LINES);
  wire [3:0] cellrow  = line[7:4];
  wire [7:0] taddr    = {cellrow, 4'b0000} + {2'b00, cellrow, 2'b00} + {3'b000, k[7:3]};

  wire lit = font_q[3'd7 - k[2:0]] && !blank_q;

  always @(posedge hclk) begin
    phase   <= phase + 2'd1;
    tile_q  <= tiles[taddr];
    font_q  <= font[{tile_q[6:0], line[3:0]}];
    blank_q <= tile_q[7];
    gb_lcd_clkena <= 1'b0;
    if (ce) begin
      gb_lcd_clkena <= in_pixel;
      gb_lcd_data   <= lit ? FG : BG;
      if (line >= 8'(VISIBLE_LINES)) gb_lcd_mode <= 2'd1;
      else if (dot < 9'(MODE2_END))  gb_lcd_mode <= 2'd2;
      else if (dot < 9'(MODE3_END))  gb_lcd_mode <= 2'd3;
      else                           gb_lcd_mode <= 2'd0;
      if (line == 8'(LINES_PER_FRAME - 1) && dot == 9'(VSYNC_DOT)) gb_lcd_vsync <= 1'b1;
      else if (line == 8'd0 && dot == 9'(VSYNC_DOT))                gb_lcd_vsync <= 1'b0;
      if (dot == 9'(DOTS_PER_LINE - 1)) begin
        dot  <= 9'd0;
        line <= (line == 8'(LINES_PER_FRAME - 1)) ? 8'd0 : line + 8'd1;
      end else begin
        dot <= dot + 9'd1;
      end
    end
  end
endmodule
