`timescale 1ns / 1ps
// v2 のコアの、64bit の符号つきの乗算、floor の除算と剰余。加算器は 1 つ、乗算は 32×32 の乗算器 (DSP) を 4 回使う。
// start の次の cycle から busy、落ちたら q と err が出ている (次の start まで)。乗算は 9 cycle (どちらも 32bit に収まる 0 以上の数なら 3)、除算と剰余は被除数が 32bit なら約 36、ほかは約 68
module rite_v2_int (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        start,
  input  logic [1:0]  op,          // 0 乗算、1 除算、2 剰余
  input  logic [63:0] a,
  input  logic [63:0] b,
  output logic        busy,
  output logic [63:0] q,
  output logic [1:0]  err          // 1 は 64bit に収まらない、2 は 0 で割った
);
  typedef enum logic [2:0] {S_IDLE, S_ABSX, S_ABSY, S_MUL, S_DIV, S_FIN, S_SHORT} state_t;
  state_t      st;
  logic [1:0]  o;
  logic [6:0]  n;
  logic [63:0] x, y, r, p;         // x 被乗数か被除数 (除算では下から商が入る)、y、r 積か余り
  logic        sx, sy, high, rnz, diff;
  logic [31:0] m, k;
  logic [64:0] aa, bb, s;
  logic        sub;
  assign busy = st != S_IDLE;
  assign q    = x;
  assign m    = n[0] ? x[63:32] : x[31:0];
  assign k    = n[1] ? y[63:32] : y[31:0];
  assign rnz  = r != '0;
  assign diff = sx != sy;
  always_comb begin
    aa = '0; bb = '0; sub = 1'b0;
    unique case (st)
      S_ABSX: begin bb = {1'b0, x}; sub = sx; end
      S_ABSY: begin bb = {1'b0, y}; sub = sy; end
      S_MUL:  begin aa = {1'b0, r}; bb = {1'b0, p[31:0], 32'd0}; end
      S_DIV:  begin aa = {r, x[63]}; bb = {1'b0, y}; sub = 1'b1; end
      default:                     // S_FIN
        if (o == 2'd0)      begin bb = {1'b0, r}; sub = diff; end
        else if (o == 2'd1) begin bb = {1'b0, (diff && rnz) ? ~x : x}; sub = diff && !rnz; end  // 負で余りがあれば -x - 1 = ~x
        else if (diff && rnz) begin aa = {1'b0, sx ? y : r}; bb = {1'b0, sx ? r : y}; sub = 1'b1; end // 余りを y の符号に
        else                begin bb = {1'b0, r}; sub = sx; end
    endcase
  end
  assign s = aa + (sub ? ~bb : bb) + {64'd0, sub};
  rite_v2_mul32 mul32 (.clk, .a(m), .b(k), .p);
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st <= S_IDLE; o <= '0; n <= '0; x <= '0; y <= '0; r <= '0; sx <= 1'b0; sy <= 1'b0; high <= 1'b0; err <= '0;
    end else
      unique case (st)
        S_IDLE: if (start) begin st <= S_ABSX; o <= op; x <= a; y <= b; sx <= a[63]; sy <= b[63]; high <= 1'b0; err <= '0; r <= '0; n <= '0; end
        S_ABSX: begin x <= s[63:0]; st <= o == 2'd0 && x[63:32] == '0 && y[63:32] == '0 ? S_SHORT : S_ABSY; end
        S_SHORT: begin x <= p; err <= {1'b0, p[63]}; st <= S_IDLE; end
        S_ABSY: begin
          y <= s[63:0];
          st <= o == 2'd0 ? S_MUL : S_DIV;
          if (o != 2'd0) begin
            if (y == '0) begin err <= 2'd2; st <= S_IDLE; end
            if (x[63:32] == '0) begin x <= {x[31:0], 32'd0}; n <= 7'd32; end
          end
        end
        S_MUL: begin
          n <= n + 7'd1;
          unique case (n[2:0])
            3'd1: r <= p;
            3'd2, 3'd3: begin r <= s[63:0]; high <= high || s[64] || p[63:32] != '0; end
            3'd4: begin high <= high || p != '0; st <= S_FIN; end
            default: ;
          endcase
        end
        S_DIV: begin
          n <= n + 7'd1;
          r <= s[64] ? {r[62:0], x[63]} : s[63:0];
          x <= {x[62:0], !s[64]};
          if (n == 7'd63) st <= S_FIN;
        end
        default: begin
          st <= S_IDLE; x <= s[63:0];
          if (o == 2'd0) err <= {1'b0, high || (r[63] && !(diff && r[62:0] == '0))};
          if (o == 2'd1) err <= {1'b0, !diff && x[63]};
        end
      endcase
endmodule

// 32×32 の乗算器 1 つ (GW5A では DSP に入る。yosys は LUT で作るので、数える時は blackbox にする)
/* verilator lint_off DECLFILENAME */
module rite_v2_mul32 (
/* verilator lint_on DECLFILENAME */
  input  logic        clk,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic [63:0] p
);
  always_ff @(posedge clk) p <= a * b;
endmodule
