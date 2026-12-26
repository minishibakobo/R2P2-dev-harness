`timescale 1ns / 1ps
// 帳簿 (総勘定元帳の PL): コアの cycle を 1 つずつ、命令の種類、使った者、マイクロ命令の行、待ちの理由の 4 つの分け方で数える。
// core_tb と sys_tb が置き、終わりに dump を呼ぶ。tools/fpga/v2/core_sim.rb の read_books が読む。装置で眠っている間 (asleep) は数えない
/* verilator lint_off BLKSEQ */
module rite_v2_books (
  input logic        clk,
  input logic        on,
  input logic        enter,        // 次の命令に入る cycle
  input logic        halted,
  input logic [31:0] ci,
  input logic        fw,
  input logic [6:0]  op,
  input logic [11:0] upc,
  input logic        commit,
  input logic        d_wait,       // データの cache が外れて止まっている
  input logic        i_wait,       // 命令の cache が外れて止まっている
  input logic        asleep,
  input logic        st,           // 記憶への書き (枠の名前を知るため)
  input logic [31:0] st_addr,
  input logic [1:0]  st_size,
  input logic [63:0] st_data
);
  localparam int FRAME = 64; // layout.rb の CI_SIZE。枠の +4 が呼んだ名前 (CI_MID)
  longint by_kind [int], kind_count [int], by_owner [int], owner_calls [int], by_line [0:4095], by_wait [0:3], kind_wait [int], spent;
  int     mid_at [int];
  logic [31:0] was_ci;
  logic [6:0]  was_op;
  bit     was_fw, open, deeper;
  longint waited [0:3];
  int     kind, owner, why;
  function automatic int name_of(input logic [31:0] at, input bit firm);
    name_of = !firm ? -1 : mid_at.exists(int'(at)) != 0 ? mid_at[int'(at)] : 0;
  endfunction
  initial begin open = 1'b0; spent = 0; for (int i = 0; i < 4096; i++) by_line[i] = 0; for (int i = 0; i < 4; i++) begin by_wait[i] = 0; waited[i] = 0; end end
  // 今の命令の分を、種類と使った者に付ける
  task automatic post;
    kind = int'({1'b0, was_op}) + (deeper ? 128 : 0);
    owner = name_of(was_ci, was_fw);
    kind_count[kind]++;
    for (int i = 0; i < 4; i++) begin
      by_kind[kind] += waited[i]; by_owner[owner] += waited[i]; kind_wait[kind * 4 + i] += waited[i]; waited[i] = 0;
    end
  endtask
  always @(negedge clk) if (on) begin
    if (st && st_addr[2:0] == 3'd0 && st_size == 2'd3) mid_at[int'(st_addr)] = int'(st_data[31:0]);
    if (st && st_addr[2:0] == 3'd4 && st_size == 2'd2) mid_at[int'(st_addr - 32'd4)] = int'(st_data[31:0]);
    if (open && !asleep) begin
      why = commit ? 0 : d_wait ? 1 : i_wait ? 2 : 3;
      spent++; by_line[upc]++; by_wait[why]++; waited[why]++;
    end
    if (enter || halted) begin
      if (open) begin
        deeper = ci == was_ci + FRAME;
        post();
        if (deeper) begin owner = name_of(ci, fw); owner_calls[owner]++; end
      end
      open = !halted; was_ci = ci; was_fw = fw; was_op = op;
    end
  end
  task automatic dump;
    if (open && waited[0] + waited[1] + waited[2] + waited[3] > 0) begin deeper = 1'b0; post(); end // 時刻で打ち切った時の、途中の命令
    foreach (by_kind[k]) $display("kind %0d %0d %0d %0d %0d %0d %0d", k, kind_count[k], by_kind[k], kind_wait[k * 4], kind_wait[k * 4 + 1], kind_wait[k * 4 + 2], kind_wait[k * 4 + 3]);
    foreach (by_owner[k]) $display("owner %0d %0d %0d", k, owner_calls[k], by_owner[k]);
    for (int i = 0; i < 4096; i++) if (by_line[i] > 0) $display("line %0d %0d", i, by_line[i]);
    $display("wait %0d %0d %0d %0d", by_wait[0], by_wait[1], by_wait[2], by_wait[3]);
  endtask
endmodule
