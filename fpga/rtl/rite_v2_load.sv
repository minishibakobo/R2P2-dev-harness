`timescale 1ns / 1ps
// 像の積み込み: 1 bit ずつ来る列 (JTAG の user のレジスタなど) を 64 bit の語にして、rite_v2_sys の load_* へ書く
//
// 列 (tools/fpga/v2/board_image.rb が作る。どの語も上の bit から):
//   始めの語 MAGIC、その後に区間 {番地 (バイト) 32 bit、語の数 32 bit} と中身の語、を 1 つ以上、
//   終わりに語の数 0 の見出しで、番地の所は中身の語の和 sum (sum = rotl(sum, 1) + 上の 32 bit + 下の 32 bit)
// 和が合えば done、MAGIC か和が違うか、受けきれなければ bad。
// 列に 0 だけの所は無いので、始め (リセットの後と start) に、記憶の WORDS 語を 0 で埋める (7 MB で 1 秒ほど)。ready が立ってから送る
//
// bit は sclk で来る。clk とは関係の無い時計でよい。語は 16 段の列で clk へ渡す: 記憶は画面や ESP32 の長い burst の間 (約 8 us) 待たせるため
module rite_v2_load #(
  parameter logic [63:0] MAGIC = 64'h5249_5445_5632_494D, // "RITEV2IM"
  parameter int          WORDS = 7 << 17                  // 7 MB
) (
  input  logic        sclk,
  input  logic        sbit,
  input  logic        svalid,
  input  logic        clk,
  input  logic        rst_n,
  input  logic        start,       // clk で 1 cycle。sclk が止まっている間に
  output logic        load_we,
  output logic [22:3] load_addr,
  output logic [63:0] load_data,
  input  logic        load_ready,
  output logic        ready,       // 送ってよい
  output logic        done,
  output logic        bad
);
  // --- sclk の側: 64 bit 集まるごとに列へ
  logic [62:0] sh;
  logic [5:0]  nbit;
  logic [4:0]  wp, wp_gray;        // 書いた数
  logic [63:0] fifo [0:15];
  logic        clear;              // start で、sclk の側も始めから (非同期)
  always_ff @(posedge sclk or posedge clear)
    if (clear) begin nbit <= '0; wp <= '0; wp_gray <= '0; end
    else if (svalid) begin
      nbit <= nbit + 6'd1;
      if (nbit == 6'd63) begin wp <= wp + 5'd1; wp_gray <= (wp + 5'd1) ^ ((wp + 5'd1) >> 1); end
    end
  always_ff @(posedge sclk)
    if (svalid) begin
      sh <= {sh[61:0], sbit};
      if (nbit == 6'd63) fifo[wp[3:0]] <= {sh, sbit};
    end

  // --- clk の側
  typedef enum logic [2:0] {L_CLEAR, L_ZERO, L_MAGIC, L_HEAD, L_DATA, L_DONE, L_BAD} state_t;
  state_t      st;
  logic [4:0]  g1, g2, wp_c, rp, used;
  logic [63:0] word;
  logic        has, over;
  logic [31:0] sum, left;
  always_comb for (int i = 0; i < 5; i++) wp_c[i] = ^(g2 >> i);
  assign used = wp_c - rp;
  assign has  = used != 5'd0;
  assign over = used > 5'd16;
  assign word = fifo[rp[3:0]];
  assign load_we   = (st == L_DATA && has) || st == L_ZERO;
  assign load_data = st == L_ZERO ? '0 : word;
  assign ready     = st == L_MAGIC;
  assign done      = st == L_DONE;
  assign bad       = st == L_BAD;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st <= L_CLEAR; g1 <= '0; g2 <= '0; rp <= '0; sum <= '0; left <= '0; load_addr <= '0; clear <= 1'b1;
    end else begin
      g1    <= wp_gray;
      g2    <= g1;
      clear <= start || st == L_CLEAR;
      if (start) begin st <= L_CLEAR; g1 <= '0; g2 <= '0; end
      else if (over && st != L_CLEAR && st != L_DONE) st <= L_BAD;
      else
        unique case (st)
          L_CLEAR: begin rp <= '0; sum <= '0; load_addr <= '0; if (g2 == '0) st <= L_ZERO; end
          L_ZERO: if (load_ready) begin
            load_addr <= load_addr + 20'd1;
            if (load_addr == 20'(WORDS - 1)) st <= L_MAGIC;
          end
          L_MAGIC: if (has) begin rp <= rp + 5'd1; st <= word == MAGIC ? L_HEAD : L_BAD; end
          L_HEAD: if (has) begin
            rp        <= rp + 5'd1;
            load_addr <= word[54:35];
            left      <= word[31:0];
            st        <= word[31:0] != '0 ? L_DATA : word[63:32] == sum ? L_DONE : L_BAD;
          end
          L_DATA: if (has && load_ready) begin
            rp        <= rp + 5'd1;
            load_addr <= load_addr + 20'd1;
            left      <= left - 32'd1;
            sum       <= {sum[30:0], sum[31]} + word[63:32] + word[31:0];
            if (left == 32'd1) st <= L_HEAD;
          end
          default: ;
        endcase
    end
endmodule
