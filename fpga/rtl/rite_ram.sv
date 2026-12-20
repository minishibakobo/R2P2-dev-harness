`timescale 1ns / 1ps
// rite_core の表 (M9K の形: 同期読み 1 本、書き 1 本)。ra を置いた次の cycle の終わりに q が mem[ra] になる
//
// 同じ cycle に同じ番地を書いて読む (we && wa == ra) と、M9K の q は古い値か新しい値かは決まらない。
// rite_core はその cycle の q を使わない (読んだ次の cycle で値が揃うまで待つ rd_wait が、書きの次の cycle に当たる)。
// それをシミュレーションで確かめるため、合成しない時 (SYNTHESIS が無い時) だけ衝突した cycle の q を x にする
module rite_ram #(
  parameter int W = 8,
  parameter int D = 64
) (
  input  logic                 clk,
  input  logic                 we,
  input  logic [$clog2(D)-1:0] wa,
  input  logic [W-1:0]         wd,
  input  logic [$clog2(D)-1:0] ra,
  output logic [W-1:0]         q
);
  logic [W-1:0] mem [0:D-1];
  always_ff @(posedge clk) begin
    if (we) mem[wa] <= wd;
`ifndef SYNTHESIS
    if (we && wa == ra) q <= 'x;
    else
`endif
    q <= mem[ra];
  end
endmodule
