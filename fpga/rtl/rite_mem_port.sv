`timescale 1ns / 1ps
// PSRAM の口: cache の行の読み (命令 32 バイト、データ 16 バイト) と書き戻し (データ 16 バイト) を、上流 (Chromatic の BSP) の MultiPortRamCtrl の口 1 本の burst にする
//
// 上流の約束 (MultiPortRamCtrl.vhd、PSRAMController.vhd):
//   - request は 1 cycle の pulse で覚えられる。RnW、番地、長さは done まで変えない
//   - 読みは dout_valid の cycle に 16 bit ずつ。done は最後の dout_valid と同じ cycle
//   - 書きは din を先に出しておき、write_next の cycle の終わりに次へ進める (最後の 1 つには write_next が来ない)。byte mask は無い
//
// 時計は 2 つ: clk (コア、33.55 MHz) と xclk (PSRAM、その 2 倍)。同じ PLL から出て立ち上がりが揃っているので、同期化の FF は置かず、
// xclk の側の半周期で渡る。clk から xclk へは toggle、xclk から clk へは 32 bit を 2 xclk ごとに (1 clk に 1 語まで)
//
// 書き戻しの置き場 (wbuf) は 1 行。両方が待っている時は書き戻しを先に出す: 読みが古いのは前の書き戻しの間だけで、その間は
// wbuf がふさがっていて新しい書き戻しは来ない。だから両方が待っていれば書き戻しの方が古い (同じ行を読み直しても新しい中身になる)
module rite_mem_port #(
  parameter logic [22:0] BASE = 23'h100000 // 像を置く先頭 (画面の合成が 0 と 0x10000 から使う)
) (
  input  logic        clk,
  input  logic        rst_n,
  // 読み: rd_go の cycle に行の番号。1 本が終わる (rd_done) まで次を出さない
  input  logic        rd_go,
  input  logic [22:4] rd_line,
  input  logic        rd_short,    // 1: 16 バイト、0: 32 バイト
  output logic        rd_valid,
  output logic [2:0]  rd_idx,
  output logic [31:0] rd_data,
  output logic        rd_done, // 最後の rd_valid と同じ cycle
  // 書き戻し: wbuf に 64 bit を 2 つ入れてから wb_go。wb_busy の間は触らない
  input  logic        wb_we,
  input  logic        wb_idx,
  input  logic [63:0] wb_data,
  input  logic        wb_go,
  input  logic [22:4] wb_line,
  output logic        wb_busy,
  // 上流の口
  input  logic        xclk,
  output logic        ram_request,
  output logic        ram_rnw,
  output logic [22:0] ram_addr,
  output logic [10:0] ram_burst,
  output logic [15:0] ram_din,
  input  logic        ram_write_next,
  input  logic        ram_done,
  input  logic        ram_dout_valid,
  input  logic [15:0] ram_dout
);
  // --- clk の側
  logic        rd_tog, wb_tog;           // 要求 (反転で 1 回)
  logic [22:4] rd_line_q, wb_line_q;
  logic        rd_short_q;
  logic        x_word_tog, x_wb_done;    // xclk の側の答え
  logic        word_seen;
  logic [63:0] wbuf [0:1];

  assign wb_busy  = wb_tog != x_wb_done;
  assign rd_valid = x_word_tog != word_seen;
  assign rd_done  = rd_valid && rd_idx == {!rd_short_q, 2'd3};

  always_ff @(posedge clk) if (wb_we) wbuf[wb_idx] <= wb_data;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      rd_tog <= 1'b0; wb_tog <= 1'b0; word_seen <= 1'b0; rd_line_q <= '0; rd_short_q <= 1'b0; wb_line_q <= '0;
    end else begin
      word_seen <= x_word_tog;
      if (rd_go) begin rd_tog <= !rd_tog; rd_line_q <= rd_line; rd_short_q <= rd_short; end
      if (wb_go) begin wb_tog <= !wb_tog; wb_line_q <= wb_line; end
    end

  // --- xclk の側
  typedef enum logic [1:0] {X_IDLE, X_READ, X_WRITE} xstate_t;
  xstate_t     xs;
  logic        rd_seen;                  // 受けた読みの要求
  logic [3:0]  beat;                     // 16 bit の番号
  logic [15:0] hi;
  logic [22:0] line_addr;
  logic        pick_wb;
  logic [63:0] wword;

  assign pick_wb   = wb_tog != x_wb_done;
  assign line_addr = BASE + {pick_wb ? wb_line_q : rd_line_q, 4'd0};
  assign wword     = wbuf[beat[2]];
  assign ram_din   = wword[{~beat[1:0], 4'd0} +: 16]; // 番地の小さい方が上の 16 bit

  always_ff @(posedge xclk or negedge rst_n)
    if (!rst_n) begin
      xs <= X_IDLE; rd_seen <= 1'b0; x_wb_done <= 1'b0; x_word_tog <= 1'b0; beat <= '0; hi <= '0;
      rd_idx <= '0; rd_data <= '0; ram_request <= 1'b0; ram_rnw <= 1'b1; ram_addr <= '0; ram_burst <= 11'd16;
    end else begin
      ram_request <= 1'b0;
      unique case (xs)
        X_IDLE: begin
          beat <= '0;
          if (pick_wb || rd_tog != rd_seen) begin
            ram_request <= 1'b1;
            ram_rnw     <= !pick_wb;
            ram_addr    <= line_addr;
            ram_burst   <= pick_wb || rd_short_q ? 11'd16 : 11'd32;
            xs          <= pick_wb ? X_WRITE : X_READ;
            if (!pick_wb) rd_seen <= rd_tog;
          end
        end
        X_READ: begin
          if (ram_dout_valid) begin
            beat <= beat + 1'b1;
            hi   <= ram_dout;
            if (beat[0]) begin
              rd_data    <= {hi, ram_dout};
              rd_idx     <= beat[3:1];
              x_word_tog <= !x_word_tog;
            end
          end
          if (ram_done) xs <= X_IDLE;
        end
        X_WRITE: begin
          if (ram_write_next) beat <= beat + 1'b1;
          if (ram_done) begin xs <= X_IDLE; x_wb_done <= !x_wb_done; end
        end
        default: xs <= X_IDLE;
      endcase
    end
endmodule
