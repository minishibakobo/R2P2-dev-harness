`timescale 1ns / 1ps
// v2 のコアの、64bit の符号つきの乗算、floor の除算と剰余。加算器は 1 つ、乗算は 32×32 の乗算器 (DSP) を 4 回使う。
// start の次の cycle から busy、落ちたら q と err が出ている (次の start まで)。乗算は 9 cycle (どちらも 32bit に収まる 0 以上の数なら 4)、除算と剰余は被除数が 32bit なら約 36、ほかは約 68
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
  typedef enum logic [2:0] {S_IDLE, S_ABSX, S_ABSY, S_MUL, S_DIV, S_FIX, S_FIN} state_t;
  state_t      st;
  logic [1:0]  o;
  logic [5:0]  n;
  logic [63:0] x, y, r, p, bb, s;  // x 被乗数か被除数 (除算では下から商が入る)、y、r 積か余り
  logic        sx, sy, high, rnz, diff, short_, cy, neg;
  logic [64:0] aa;
  assign busy   = st != S_IDLE;
  assign q      = x;
  assign rnz    = r != '0;
  assign diff   = sx != sy;
  assign short_ = o == 2'd0 && x[63:32] == '0 && y[63:32] == '0;
  rite_v2_mul32 mul32 (.clk, .a(n[0] ? x[63:32] : x[31:0]), .b(n[1] ? y[63:32] : y[31:0]), .p);

  // 加算器 1 つ: aa ± bb (neg は bb を反転、cy は下からの桁上げ)
  always_comb begin
    aa = '0; bb = r; neg = 1'b0; cy = 1'b0;
    unique case (st)
      S_ABSX: begin bb = x; neg = sx; cy = sx; end
      S_ABSY: begin bb = y; neg = sy; cy = sy; end
      S_MUL:  begin aa = {1'b0, r}; bb = {n[1:0] == 2'd1 && n[2] == 1'b0 ? p[63:32] : p[31:0], n[2:0] == 3'd1 ? p[31:0] : 32'd0}; end
      S_DIV:  begin aa = {r, x[63]}; bb = y; neg = 1'b1; cy = 1'b1; end
      S_FIX:  begin aa = {1'b0, r}; bb = y; neg = 1'b1; cy = 1'b1; end  // 余りを割る数の符号に: r - |y| (被除数が負なら S_FIN で裏返して |y| - r)
      default:                     // S_FIN
        if (o == 2'd0)      begin neg = diff; cy = diff; end
        else if (o == 2'd1) begin bb = x; neg = diff; cy = !rnz; end   // 負で余りがあれば -x - 1 = ~x
        else                begin neg = sx; cy = sx; end
    endcase
  end
  logic carry;
  assign {carry, s} = {1'b0, aa[63:0]} + {1'b0, neg ? ~bb : bb} + {64'd0, cy && neg};
  logic below;                     // aa < bb (引いた時)
  assign below = !aa[64] && !carry;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st <= S_IDLE; o <= '0; n <= '0; x <= '0; y <= '0; r <= '0; sx <= 1'b0; sy <= 1'b0; high <= 1'b0; err <= '0;
    end else
      unique case (st)
        S_IDLE: if (start) begin st <= S_ABSX; o <= op; x <= a; y <= b; sx <= a[63]; sy <= b[63]; high <= 1'b0; err <= '0; r <= '0; n <= '0; end
        S_ABSX: begin x <= s; st <= short_ ? S_MUL : S_ABSY; n[0] <= short_; end
        S_ABSY: begin
          y <= s;
          st <= o == 2'd0 ? S_MUL : S_DIV;
          if (o != 2'd0) begin
            if (y == '0) begin err <= 2'd2; st <= S_IDLE; end
            if (x[63:32] == '0) begin x <= {x[31:0], 32'd0}; n <= 6'd32; end
          end
        end
        S_MUL: begin
          n <= n + 6'd1;
          if (n[2:0] != 3'd0 && n[2:0] != 3'd4) r <= s;
          if (n[2:0] == 3'd2 || n[2:0] == 3'd3) high <= high || carry || p[63:32] != '0;
          if (n[2:0] == 3'd4) high <= high || p != '0;
          if (n[2:0] == 3'd4 || (n[2:0] == 3'd1 && short_)) st <= S_FIN;
        end
        S_DIV: begin
          n <= n + 6'd1;
          r <= below ? aa[63:0] : s;
          x <= {x[62:0], !below};
          if (n == 6'd63) st <= S_FIX;
        end
        S_FIX: begin st <= S_FIN; if (o == 2'd2 && diff && rnz) r <= s; end
        default: begin
          st <= S_IDLE; x <= s;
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
