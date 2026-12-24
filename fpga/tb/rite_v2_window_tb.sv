`timescale 1ns / 1ps
// rite_v2_window (stack の窓) を乱数の読み書きで確かめる: 読んだ値が最後に書いた値で、flush の後の記憶が全部合うこと。
// 窓の行を取り合う番地 (8 KB 離れた物)、stack の外、4 バイトだけ揃った番地、取り消した書き、記憶の待ちを混ぜる
/* verilator lint_off BLKSEQ */
module rite_v2_window_tb;
  localparam int N = 200000;
  localparam logic [31:0] SIZE = 32'h6000;       // 24 KB (窓は 8 KB)
  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;
  logic [31:0] stbase, op_rel, d_addr;
  logic        op_ready, idle, op_valid = 1'b0, op_we = 1'b0, op_y = 1'b0, op_kill = 1'b0, flush = 1'b0, x_ready, y_ready, port, d_req, d_we, d_ready, d_valid;
  logic [3:0]  op_tag, xt, yt;
  logic [63:0] op_data, xp, yp, d_wdata, d_rdata;
  logic [1:0]  d_size;
  rite_v2_window dut (.clk, .rst_n, .stbase, .size(SIZE), .op_ready, .idle, .op_valid, .op_we, .op_y, .op_rel, .op_kill, .op_tag, .op_data, .flush,
                      .setx(1'b0), .setx_tag('0), .setx_data('0), .x_ready, .y_ready, .xt, .yt, .xp, .yp, .port, .d_req, .d_we, .d_size, .d_addr, .d_wdata, .d_ready, .d_valid, .d_rdata);

  logic [31:0] mem [0:16383], want [0:16383];    // 64 KB。want は、窓が無い時の記憶 (値の 2 つ目の語は 0)
  always_ff @(posedge clk) begin
    d_ready <= $urandom_range(3) != 0;
    d_valid <= d_req && d_ready && !d_we;
    if (d_req && d_ready) begin
      if (d_size < 2 || d_addr[1:0] != 0 || (d_size == 3 && d_addr[2])) $fatal(1, "bad access %h size %0d", d_addr, d_size);
      d_rdata <= d_size == 3 ? {mem[d_addr[15:2]], mem[d_addr[15:2] + 1]} : {32'd0, mem[d_addr[15:2]]};
      if (d_we && d_size == 3) begin mem[d_addr[15:2]] = d_wdata[63:32]; mem[d_addr[15:2] + 1] = d_wdata[31:0]; end
      if (d_we && d_size == 2) mem[d_addr[15:2]] = d_wdata[31:0];
    end
  end

  logic [67:0] ex, ey;
  logic        ex_v, ey_v;
  logic [13:0] at;
  logic [31:0] r;
  initial begin
    for (int pass = 0; pass < 2; pass++) begin
      stbase = pass == 0 ? 32'h1000 : 32'h1008;
      rst_n = 1'b0; ex_v = 1'b0; ey_v = 1'b0;
      for (int i = 0; i < 16384; i++) begin mem[i] = '0; want[i] = '0; end
      repeat (3) @(negedge clk);
      rst_n = 1'b1;
      for (int i = 0; i < N; i++) begin
        @(negedge clk);
        if (ex_v && x_ready && {xt, xp} != ex) $fatal(1, "x is %h.%h, want %h.%h (op %0d)", xt, xp, ex[67:64], ex[63:0], i);
        if (ey_v && y_ready && {yt, yp} != ey) $fatal(1, "y is %h.%h, want %h.%h (op %0d)", yt, yp, ey[67:64], ey[63:0], i);
        op_valid = 1'b0; flush = 1'b0;
        r = $urandom;
        if (idle && r[9:0] == 0) flush = 1'b1;
        else if (op_ready && r[31:30] != 0) begin
          op_valid = 1'b1; op_we = r[29]; op_y = r[28]; op_kill = op_we && r[27:26] == 0;
          op_tag = {1'b0, r[25:23]}; op_data = {$urandom, $urandom};
          op_rel = r[22:20] == 0 ? SIZE + 32'h100 + {24'd0, r[15:10], 2'd0} * 32'd5 : {17'd0, 2'(r[19:18] % 3), 5'd0, r[17:14], 4'd0};
          at = 14'((stbase + op_rel) >> 2);
          if (op_we && !op_kill) begin want[at] = {28'd0, op_tag}; want[at + 1] = '0; want[at + 2] = op_data[63:32]; want[at + 3] = op_data[31:0]; end
          if (!op_we && !op_y) begin ex = {want[at][3:0], want[at + 2], want[at + 3]}; ex_v = 1'b1; end
          if (!op_we && op_y)  begin ey = {want[at][3:0], want[at + 2], want[at + 3]}; ey_v = 1'b1; end
        end
      end
      @(negedge clk); op_valid = 1'b0; flush = 1'b0;
      while (!idle) @(negedge clk);
      flush = 1'b1; @(negedge clk); flush = 1'b0;
      while (!idle || port) @(negedge clk);
      for (int i = 0; i < 16384; i++) if (mem[i] != want[i]) $fatal(1, "memory %h is %h, want %h", i * 4, mem[i], want[i]);
    end
    $display("PASS rite_v2_window_tb");
    $finish;
  end
endmodule
