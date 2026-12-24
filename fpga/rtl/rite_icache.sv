`timescale 1ns / 1ps
// 命令の cache: 8 KB、直接写像、1 行 32 バイト (256 行)。64 bit ずつ読む
//
// 受けた (req && ready) 次の cycle に、当たれば resp_valid と rdata。毎 cycle 1 つ受けられる。外れたら行を埋めてから答える。
// 命令は回路からは書かない。firmware がプログラムを書いた後は、データの cache を flush してから inval する
module rite_icache (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        req,
  input  logic [22:3] addr,
  output logic        ready,
  output logic        resp_valid,
  output logic [63:0] rdata,       // 番地の小さい方が上
  input  logic        inval,       // 1 cycle。ready が落ちて、全部の行を無効にする
  output logic        rd_req,
  input  logic        rd_gnt,
  output logic [17:0] rd_line,
  input  logic        rd_valid,
  input  logic [2:0]  rd_idx,
  input  logic [31:0] rd_data,
  input  logic        rd_done
);
  typedef enum logic [2:0] {S_CLEAR, S_RUN, S_WAIT, S_FILL, S_REPLAY} state_t;
  state_t      state;
  logic [7:0]  clr;
  logic        s1_v, inval_q;
  logic [22:3] s1_a;
  logic [12:3] ra;
  logic        hit, miss, accept;
  logic [10:0] tag_q;               // {valid, tag 10 bit}

  // 記憶 (BSRAM、同期読み)
  // 同じ番地の読みと書きが重なった cycle の q は使わない (no_rw_check)。シミュレーションでは、使うと検査が落ちるよう反転した値を出す
  (* no_rw_check *) logic [31:0] data_hi [0:1023];
  (* no_rw_check *) logic [31:0] data_lo [0:1023];
  (* no_rw_check *) logic [10:0] tags [0:255];
  logic [31:0] q_hi, q_lo;
  logic        fill_hi, fill_lo, tag_we;
  logic [7:0]  tag_wa;
  logic [10:0] tag_wd;

  assign hit        = tag_q == {1'b1, s1_a[22:13]};
  assign miss       = state == S_RUN && s1_v && !hit;
  assign resp_valid = state == S_RUN && s1_v && hit;
  assign rdata      = {q_hi, q_lo};
  assign ready      = state == S_RUN && !miss && !inval && !inval_q;
  assign accept     = req && ready;
  assign ra         = accept ? addr[12:3] : s1_a[12:3];
  assign rd_req     = miss || state == S_WAIT;
  assign rd_line    = s1_a[22:5];

  assign fill_hi = state == S_FILL && rd_valid && !rd_idx[0];
  assign fill_lo = state == S_FILL && rd_valid && rd_idx[0];
  assign tag_we  = state == S_CLEAR || (state == S_FILL && rd_done);
  assign tag_wa  = state == S_CLEAR ? clr : s1_a[12:5];
  assign tag_wd  = state == S_CLEAR ? '0 : {1'b1, s1_a[22:13]};

  always_ff @(posedge clk) begin
    if (fill_hi) data_hi[{s1_a[12:5], rd_idx[2:1]}] <= rd_data;
`ifndef SYNTHESIS
    if (fill_hi && {s1_a[12:5], rd_idx[2:1]} == ra) q_hi <= ~data_hi[ra]; else
`endif
    q_hi <= data_hi[ra];
  end
  always_ff @(posedge clk) begin
    if (fill_lo) data_lo[{s1_a[12:5], rd_idx[2:1]}] <= rd_data;
`ifndef SYNTHESIS
    if (fill_lo && {s1_a[12:5], rd_idx[2:1]} == ra) q_lo <= ~data_lo[ra]; else
`endif
    q_lo <= data_lo[ra];
  end
  always_ff @(posedge clk) begin
    if (tag_we) tags[tag_wa] <= tag_wd;
`ifndef SYNTHESIS
    if (tag_we && tag_wa == ra[12:5]) tag_q <= ~tags[ra[12:5]]; else
`endif
    tag_q <= tags[ra[12:5]];
  end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      state <= S_CLEAR; clr <= '0; s1_v <= 1'b0; s1_a <= '0; inval_q <= 1'b0;
    end else begin
      if (inval) inval_q <= 1'b1;
      unique case (state)
        S_CLEAR: begin
          clr <= clr + 1'b1;
          inval_q <= 1'b0;
          if (clr == 8'hFF) state <= S_RUN;
        end
        S_RUN: begin
          if (miss) state <= rd_gnt ? S_FILL : S_WAIT;
          else begin
            s1_v <= accept;
            if (accept) s1_a <= addr;
            if (inval || inval_q) state <= S_CLEAR;
          end
        end
        S_WAIT:   if (rd_gnt) state <= S_FILL;
        S_FILL:   if (rd_done) state <= S_REPLAY;
        S_REPLAY: state <= S_RUN;
        default:  state <= S_CLEAR;
      endcase
    end
endmodule
