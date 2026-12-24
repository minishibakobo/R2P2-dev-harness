// Integer (64bit、MRB_INT64、bigint 無し) の演算器。rite_core が使う。
//
// 32bit の加算器 1 つ (加算と減算と桁上げ) を 2 回使って 64bit にする。方式は fpga/lean/MrbInt の Halves、HalvesShift、DivCircuit と
// 同じで、mruby の意味 (桁あふれは RangeError、floor の除算、0 除算) と合うことを Lean で証明してある。乗算だけは形が違い
// (HalvesMul は部分積、ここは絶対値の 1 bit ずつの足し込み)、証明でなくテストベクトル (fpga/lean/vectors/int64.txt) で確かめる。
//
// start の cycle に op、a、b を取り込み、done の cycle に q と err が揃う (次の start まで保つ)。
// かかる cycle: 加減算と比較 3、bit 演算 2、シフト ずらす数 + 2、乗算 約 135、除算 約 137
`timescale 1ns / 1ps
module rite_int
  import rite_int_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        start,
  input  int_op_t     op,
  input  logic [63:0] a,
  input  logic [63:0] b,
  output logic        done,   // 1 cycle の pulse
  output logic [63:0] q,      // 比較は 0 か 1。x をそのまま出すので、done の cycle から次の start まで
  output logic [1:0]  err     // IE_*
);
  typedef enum logic [2:0] { S_IDLE, S_AS, S_ABSX, S_ABSY, S_LOOP, S_FIN, S_SH } state_t;
  state_t      st;
  int_op_t     o;
  logic [63:0] x, y, r;       // x: 被演算数 (除算では商が下から入る)、y: 演算数、r: 積か剰余
  logic        sx, sy;        // 元の符号
  logic        hi;            // 0: 下の 32bit、1: 上の 32bit
  logic [31:0] lo;
  logic        cy, over;
  logic [6:0]  cnt;
  assign q = x;
  logic        left;

  // ---- 33bit の加算器 1 つ (33 bit 目は除算の余りの 65 bit 目) ----
  logic [64:0] aa, bb;        // 足す 2 つ (bb は sub なら反転して 1 を足す)
  logic        sub;
  logic [33:0] s;
  logic [64:0] r2;            // 1 bit ずらした r (除算は被除数の上の bit を入れる)
  logic        rnz, diff;
  assign r2   = {r, (o == I_MUL) ? 1'b0 : x[63]};
  assign rnz  = (r != 64'd0);
  assign diff = (sx != sy);
  always_comb begin
    aa = '0; bb = '0; sub = 1'b0;
    case (st)
      S_ABSX: begin bb = {1'b0, x}; sub = 1'b1; end
      S_ABSY: begin bb = {1'b0, y}; sub = 1'b1; end
      S_LOOP: begin
        aa = r2;
        if (o == I_MUL) bb = y[63] ? {1'b0, x} : '0;
        else begin bb = {1'b0, y}; sub = 1'b1; end
      end
      S_FIN:
        if (o == I_MUL)      begin bb = {1'b0, r}; sub = diff; end
        else if (o == I_DIV) begin bb = {1'b0, (diff && rnz) ? ~x : x}; sub = diff && !rnz; end   // 負で余りがあれば -x - 1 = ~x
        else if (diff && rnz) begin aa = {1'b0, sx ? y : r}; bb = {1'b0, sx ? r : y}; sub = 1'b1; end   // 余りを y の符号に
        else                 begin bb = {1'b0, r}; sub = sx; end
      default: begin aa = {1'b0, x}; bb = {1'b0, y}; sub = (o != I_ADD); end   // S_AS
    endcase
  end
  assign s = hi ? {1'b0, aa[64:32]} + {1'b0, bb[64:32] ^ {33{sub}}} + 34'(cy)
                : {2'b0, aa[31:0]} + {2'b0, bb[31:0] ^ {32{sub}}} + 34'(sub);
  // 加減算の桁あふれと、x < y (引いた結果の符号と桁あふれ)
  logic yn, as_over, lt, zero;
  assign yn      = y[63] ^ sub;
  assign as_over = (x[63] == yn) && (s[31] != x[63]);
  assign lt      = s[31] ^ as_over;
  assign zero    = ({s[31:0], lo} == 64'd0);

  // シフトの幅: |b| を 64 で頭打ちにする (64 より多くずらしても結果は同じ)
  logic [6:0] shw;
  assign shw = b[63] ? ((&b[62:6]) ? 7'd64 - {1'b0, b[5:0]} : 7'd64) : ((b[62:6] == '0) ? {1'b0, b[5:0]} : 7'd64);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE; o <= I_ADD; x <= '0; y <= '0; r <= '0; sx <= 1'b0; sy <= 1'b0; hi <= 1'b0; lo <= '0; cy <= 1'b0; over <= 1'b0;
      cnt <= '0; left <= 1'b0; done <= 1'b0; err <= IE_NONE;
    end else begin
      done <= 1'b0;
      // 2 回に分けた加算の 1 回目はどの状態でも同じ
      if (st != S_IDLE && st != S_SH) begin
        hi <= !hi;
        if (!hi) begin lo <= s[31:0]; cy <= s[32]; end
      end
      case (st)
        S_IDLE: if (start) begin
          o <= op; x <= a; y <= b; r <= '0; sx <= a[63]; sy <= b[63]; hi <= 1'b0; over <= 1'b0; err <= IE_NONE;
          cnt <= 7'd64; left <= (op == I_SHL) ^ b[63];
          case (op)
            I_AND: begin x <= a & b; done <= 1'b1; end
            I_OR:  begin x <= a | b; done <= 1'b1; end
            I_XOR: begin x <= a ^ b; done <= 1'b1; end
            I_SHL, I_SHR: begin
              cnt <= shw; st <= S_SH;
              if (op == I_SHR && b == {1'b1, 63'd0}) begin err <= IE_RANGE; done <= 1'b1; st <= S_IDLE; end   // int_rshift: 幅の符号を返せない
            end
            I_MUL: st <= S_ABSX;
            I_DIV, I_MOD:
              if (b == 64'd0) begin err <= IE_ZERODIV; done <= 1'b1; end
              else st <= S_ABSX;
            default: st <= S_AS;
          endcase
        end
        S_AS: if (hi) begin
          st <= S_IDLE; done <= 1'b1;
          case (o)
            I_LT:    x <= {63'd0, lt};
            I_LE:    x <= {63'd0, lt || zero};
            I_GT:    x <= {63'd0, !(lt || zero)};
            I_GE:    x <= {63'd0, !lt};
            default: begin x <= {s[31:0], lo}; if (as_over) err <= IE_RANGE; end
          endcase
        end
        S_ABSX: if (hi) begin if (sx) x <= {s[31:0], lo}; st <= S_ABSY; end
        S_ABSY: if (hi) begin if (sy) y <= {s[31:0], lo}; st <= S_LOOP; end
        S_LOOP: if (hi) begin
          if (o == I_MUL) begin
            // r = 2r + (y の上の bit なら x)。64 bit からあふれたら over
            r <= {s[31:0], lo}; y <= {y[62:0], 1'b0};
            if (r[63] || (s[32] && !r[63])) over <= 1'b1;
          end else begin
            // 引き戻し法: 引けたら余りを置き換え、商の bit は 1
            r <= s[33] ? {s[31:0], lo} : r2[63:0];
            x <= {x[62:0], s[33]};
          end
          cnt <= cnt - 7'd1;
          if (cnt == 7'd1) st <= S_FIN;
        end
        S_FIN: if (hi) begin
          st <= S_IDLE; done <= 1'b1; x <= {s[31:0], lo};
          // 積の絶対値は、負なら 2^63 まで、ほかは 2^63 未満。商は MIN / -1 だけがあふれる
          if (o == I_MUL && (over || (r[63] && !(diff && r[62:0] == '0)))) err <= IE_RANGE;
          if (o == I_DIV && !diff && x[63]) err <= IE_RANGE;
        end
        S_SH: begin
          if (cnt == 7'd0 || err != IE_NONE) begin st <= S_IDLE; done <= 1'b1; end
          else begin
            cnt <= cnt - 7'd1;
            if (left && x[63] != x[62]) err <= IE_RANGE;   // 符号の bit が変わる
            x <= left ? {x[62:0], 1'b0} : {x[63], x[63:1]};
          end
        end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule
