`timescale 1ns / 1ps
// v2 のコアを、参照の途中の記憶から走らせ、mruby の命令ごとに {pc, ci} を参照の列と突き合わせる (tools/fpga/v2/core_sim.rb が呼ぶ)
//   +MEM=<file>: 始めの記憶 ($readmemh、64 bit の語、参照の番地を板の番地に畳んだ物)、+TRACE=<file>: 参照の列 (1 行 "pc ci")
//   +AI=<n>: 始めの ai、+OUT=<file>: 終わりの記憶、+STALL=1: 記憶が時々待たせる
/* verilator lint_off BLKSEQ */
/* verilator lint_off UNUSEDSIGNAL */
module rite_v2_core_tb;
  parameter UCODE = "build/fpga/v2core/ucode.hex";
  parameter logic [31:0] BOP_ADDR = 32'd0;
  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  logic        i_req, i_ready, i_valid, d_req, d_we, d_ready, d_valid, con_valid, halted, error, trace_valid;
  logic [31:3] i_addr;
  logic [63:0] i_data, d_wdata, d_rdata;
  logic [1:0]  d_size;
  logic [31:0] d_addr, trace_pc, trace_ci;
  logic [7:0]  con_data;
  logic [11:0] err_code;
  rite_v2_core #(.UCODE(UCODE), .BOP_ADDR(BOP_ADDR)) dut (.*);

  // 参照の番地 (pool は 8 MB から) → 板の番地 (2 MB から)
  function automatic logic [31:0] phys(input logic [31:0] a);
    phys = a >= 32'h80_0000 ? a - 32'h60_0000 : a;
  endfunction
  logic [63:0] mem [0:(1 << 20) - 1];
  logic stall;
  logic [63:0] q;
  logic [31:0] pa, ia;
  assign pa = phys(d_addr);
  assign ia = phys({i_addr, 3'd0});
  always_ff @(posedge clk) begin
    i_valid <= i_req && i_ready;
    d_valid <= d_req && d_ready;
    i_ready <= !stall || $urandom_range(3) != 0;
    d_ready <= !stall || $urandom_range(3) != 0;
    if (i_req && i_ready) i_data <= mem[ia[22:3]];
    if (d_req && d_ready) begin
      if (pa[31:23] != 0) $fatal(1, "data address %h is outside (u %0d)", d_addr, dut.upc);
      if ((d_size == 3 && pa[2:0] != 0) || (d_size == 2 && pa[1:0] != 0) || (d_size == 1 && pa[0])) $fatal(1, "misaligned %h size %0d (u %0d)", d_addr, d_size, dut.upc);
      q = mem[pa[22:3]];
      unique case (d_size)
        2'd0: begin d_rdata <= {56'd0, q[{~pa[2:0], 3'd0} +: 8]};  if (d_we) q[{~pa[2:0], 3'd0} +: 8] = d_wdata[7:0]; end
        2'd1: begin d_rdata <= {48'd0, q[{~pa[2:1], 4'd0} +: 16]}; if (d_we) q[{~pa[2:1], 4'd0} +: 16] = d_wdata[15:0]; end
        2'd2: begin d_rdata <= {32'd0, q[{~pa[2], 5'd0} +: 32]};   if (d_we) q[{~pa[2], 5'd0} +: 32] = d_wdata[31:0]; end
        default: begin d_rdata <= q; if (d_we) q = d_wdata; end
      endcase
      if (d_we) mem[pa[22:3]] <= q;
    end
  end

  string  mem_file, trace_file, out_file;
  int     fd, ai, n, cycles, idle, start_cycles;
  logic [31:0] want_pc, want_ci;
  logic [6:0]  last_op;
  longint op_cycles [0:127], op_count [0:127];
  initial begin
    if (!$value$plusargs("MEM=%s", mem_file) || !$value$plusargs("TRACE=%s", trace_file) || !$value$plusargs("OUT=%s", out_file)) $fatal(1, "+MEM +TRACE +OUT");
    if (!$value$plusargs("AI=%d", ai)) ai = 0;
    stall = $test$plusargs("STALL") != 0;
    $readmemh(mem_file, mem);
    fd = $fopen(trace_file, "r");
    for (int i = 0; i < 32; i++) dut.rf[i] = '0;
    dut.rf[rite_v2_ucode_pkg::R_AI[4:0]] = 64'(ai);
    for (int i = 0; i < 128; i++) begin op_cycles[i] = 0; op_count[i] = 0; end
    n = 0; cycles = 0; idle = 0; start_cycles = 0; last_op = '0;
    #22 rst_n = 1'b1;
    forever begin
      @(negedge clk);
      cycles++; idle++;
      if (error) begin $display("ERROR at insn %0d: op %0d u %0d pc %h", n, err_code, dut.upc, dut.pc0); $finish; end
      if (con_valid) $write("%c", con_data);
      if (idle > 200000) begin $display("STUCK at insn %0d u %0d pc %h", n, dut.upc, dut.pc0); $finish; end
      if (trace_valid) begin
        idle = 0;
        if (n == 0) start_cycles = cycles;
        else begin op_cycles[last_op] += longint'(cycles) - longint'(start_cycles); op_count[last_op]++; start_cycles = cycles; end
        last_op = dut.f_op[6:0];
        if ($fscanf(fd, "%h %h", want_pc, want_ci) != 2) begin
          // 最後の命令の値の書きが残っていれば待つ (次の命令は、それが終わるまで書けない)
          @(negedge clk);
          while (dut.half != 0) @(negedge clk);
          $writememh(out_file, mem);
          $display("SAME %0d insns %0d cycles", n, cycles);
          for (int i = 0; i < 128; i++) if (op_count[i] > 0) $display("op %0d %0d %0d", i, op_count[i], op_cycles[i]);
          $finish;
        end
        if (trace_pc != want_pc || trace_ci != want_ci) begin
          $display("DIFF at insn %0d: pc %h ci %h, reference pc %h ci %h (the insn before: op %0d pc %h)", n, trace_pc, trace_ci, want_pc, want_ci, dut.op_q, dut.pc0);
          $finish;
        end
        n++;
      end
    end
  end
endmodule
