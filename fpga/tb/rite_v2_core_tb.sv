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

  // 参照の番地 (pool は 8 MB から) → 板の番地 (3 MB から)
  function automatic logic [31:0] phys(input logic [31:0] a);
    phys = a >= 32'h80_0000 ? a - 32'h50_0000 : a;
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

  // 窓の中の、まだ書き戻していない値を記憶に重ねる
  task automatic overlay;
    logic [31:0] at;
    for (int i = 0; i < 512; i++)
      if (dut.window.mem[i].v && dut.window.mem[i].d) begin
        at = phys({8'd0, dut.stbase} + {10'd0, dut.window.mem[i].tg, 9'(i), 4'd0});
        mem[at[22:3]] = {28'd0, dut.window.mem[i].vt, 32'd0};
        mem[at[22:3] + 1] = dut.window.mem[i].p;
      end
  endtask

  // 窓に入っている値を、手順が窓を通さずに読み書きしたら止める (firmware が stack を生の番地で触った時に、黙って古い値を使わない)
  logic [31:0] rel;
  assign rel = d_addr - {8'd0, dut.stbase};
  always_ff @(posedge clk)
    if (rst_n && d_req && d_ready && !dut.w_port && rel < {8'd0, dut.wsize} && dut.window.mem[rel[12:4]].v && dut.window.mem[rel[12:4]].tg == rel[21:13])
      $fatal(1, "%h is in the stack window (u %0d)", d_addr, dut.upc);

  string  mem_file, trace_file, out_file;
  int     dbg;
  int     fd, ai, n, cycles, idle, start_cycles;
  logic [31:0] want_pc, want_ci;
  logic [6:0]  last_op;
  longint op_cycles [0:127], op_count [0:127];
  initial begin
    if (!$value$plusargs("MEM=%s", mem_file) || !$value$plusargs("TRACE=%s", trace_file) || !$value$plusargs("OUT=%s", out_file)) $fatal(1, "+MEM +TRACE +OUT");
    if (!$value$plusargs("AI=%d", ai)) ai = 0;
    if (!$value$plusargs("DEBUG=%d", dbg)) dbg = 32'h7FFF_FFFF; // この番目の命令から、マイクロ命令を 1 つずつ出す
    stall = $test$plusargs("STALL") != 0;
    $readmemh(mem_file, mem);
    fd = $fopen(trace_file, "r");
    for (int i = 0; i < 32; i++) dut.rf.mem[i] = '0;
    dut.rf.mem[rite_v2_ucode_pkg::R_AI[4:0]] = 64'(ai);
    for (int i = 0; i < 128; i++) begin op_cycles[i] = 0; op_count[i] = 0; end
    n = 0; cycles = 0; idle = 0; start_cycles = 0; last_op = '0;
    #22 rst_n = 1'b1;
    forever begin
      @(negedge clk);
      cycles++; idle++;
      if (error) begin $display("\nERROR at insn %0d: op %0d u %0d pc %h", n, err_code, dut.upc, dut.pc0); $finish; end
      if (n >= dbg && dut.commit) $display("U %0d cycle %0d insn %0d rel %h we %b val %b x %h.%h y %h.%h res %h addr %h m %h", dut.upc, cycles, n, dut.w_rel, dut.w_we, dut.w_op, dut.xt, dut.xp, dut.yt, dut.yp, dut.result, dut.agu, dut.mem_l);
      if (con_valid) $write("%c", con_data);
      if (idle > 200000) begin $display("STUCK at insn %0d u %0d pc %h", n, dut.upc, dut.pc0); $finish; end
      if (trace_valid) begin
        idle = 0;
        if (n == 0) start_cycles = cycles;
        else begin op_cycles[last_op] += longint'(cycles) - longint'(start_cycles); op_count[last_op]++; start_cycles = cycles; end
        last_op = dut.f_op[6:0];
        if ($fscanf(fd, "%h %h", want_pc, want_ci) != 2) begin
          // コアを止めて、最後の命令の値の書きが済むのを待つ
          @(negedge clk);
          force dut.started = 1'b0;
          while (!dut.window.idle) @(negedge clk);
          overlay();
          $writememh(out_file, mem);
          $display("\nSAME %0d insns %0d cycles", n, cycles);
          for (int i = 0; i < 128; i++) if (op_count[i] > 0) $display("op %0d %0d %0d", i, op_count[i], op_cycles[i]);
          $finish;
        end
        if (trace_pc != want_pc || trace_ci != want_ci) begin
          $display("\nDIFF at insn %0d: pc %h ci %h, reference pc %h ci %h (the insn before: op %0d pc %h)", n, trace_pc, trace_ci, want_pc, want_ci, dut.op_q, dut.pc0);
          $finish;
        end
        n++;
      end
    end
  end
endmodule
