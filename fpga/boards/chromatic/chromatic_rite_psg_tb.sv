`timescale 1ns / 1ps
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off BLKSEQ */
module chromatic_rite_psg_tb;
  parameter int CYC  = 500;
  parameter int FRAC = 11025;
  localparam int CLK_HZ  = 22050 * CYC + FRAC;
  localparam int MAX_OPS = 262144;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic       rst_n = 1'b0;
  logic       we = 1'b0;
  logic [1:0] op = '0;
  logic [7:0] a = '0;
  logic [7:0] v = '0;
  wire [11:0] sample_l, sample_r;
  wire [15:0] left, right;

  chromatic_rite_psg #(.CLK_HZ(CLK_HZ)) dut (
    .clk, .rst_n, .we, .op, .a, .v, .sample_l, .sample_r, .left, .right
  );

  int sidx [0:MAX_OPS-1];
  int sop  [0:MAX_OPS-1];
  int sa   [0:MAX_OPS-1];
  int sv   [0:MAX_OPS-1];
  int nops = 0;
  int pos  = 0;
  int total = 0;
  int cycle = 0;
  int fd_out;
  int fd_in;
  string script_path;
  string out_path;
  logic bad = 1'b0;
  logic issuing = 1'b0;
  logic done_q = 1'b0;
  int got = 0;
  int go_count = 0;
  int first_go = -1;
  int last_go = -1;
  int go_cycle = 0;
  int max_latency = 0;

  task automatic fail(input string msg);
    $display("FAIL %s", msg);
    bad = 1'b1;
  endtask

  initial begin
    int r;
    int i0, o0, a0, v0;
    if (!$value$plusargs("script=%s", script_path)) script_path = "tmp/work/c3b/psg/script.txt";
    if (!$value$plusargs("out=%s", out_path)) out_path = "tmp/work/c3b/psg/out.txt";
    if (!$value$plusargs("n=%d", total)) total = 1000;
    fd_in = $fopen(script_path, "r");
    if (fd_in == 0) begin
      $display("FAIL cannot open %s", script_path);
      $finish;
    end
    while ($fscanf(fd_in, "%d %d %d %d", i0, o0, a0, v0) == 4) begin
      sidx[nops] = i0;
      sop[nops] = o0;
      sa[nops] = a0;
      sv[nops] = v0;
      nops++;
    end
    $fclose(fd_in);
    fd_out = $fopen(out_path, "w");
  end

  always @(posedge clk) begin
    cycle <= cycle + 1;
    done_q <= dut.sample_done;
    if (issuing && dut.sample_go) fail("sample started while the testbench was still writing");
    if (dut.overflow) fail("write FIFO overflowed");
    if (dut.sample_go) begin
      go_count <= go_count + 1;
      if (first_go < 0) first_go <= cycle;
      last_go <= cycle;
      go_cycle <= cycle;
    end
    if (done_q) begin
      if (left !== {sample_l, 3'b000} || right !== {sample_r, 3'b000}) fail($sformatf("left/right %0d/%0d are not sample_l/r %0d/%0d shifted", left, right, sample_l, sample_r));
      if (cycle - go_cycle > max_latency) max_latency <= cycle - go_cycle;
      $fdisplay(fd_out, "%0d %0d", sample_l, sample_r);
      got <= got + 1;
    end
  end

  // 書き込みと sample_go の見張りは negedge で (posedge の DUT の always_ff と競らない)
  task automatic issue(input int k);
    issuing = 1'b1;
    while (pos < nops && sidx[pos] == k) begin
      @(negedge clk);
      we = 1'b1;
      op = 2'(sop[pos]);
      a = 8'(sa[pos]);
      v = 8'(sv[pos]);
      pos++;
    end
    @(negedge clk);
    we = 1'b0;
    issuing = 1'b0;
  endtask

  initial begin
    wait (nops > 0 || total == 0);
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    repeat (2) @(negedge clk);
    if (sample_l !== 12'd0 || sample_r !== 12'd0) fail("output is not 0 before the first reset_psg");
    issue(0);
    for (int k = 1; k < total; k++) begin
      do @(negedge clk); while (!dut.sample_go);
      repeat (1 + (k * 13 + 5) % 37) @(negedge clk);   // sample_go の cycle の後から (0 だと見張りがその cycle を書き込み中と数える)
      issue(k);
    end
    while (got < total) @(negedge clk);
    $fclose(fd_out);
    if (go_count != total) fail($sformatf("%0d samples started, expected %0d", go_count, total));
    if (bad) $display("FAIL chromatic_rite_psg_tb");
    else $display("PASS chromatic_rite_psg_tb samples=%0d first_go=%0d last_go=%0d max_latency=%0d clk_hz=%0d", total, first_go, last_go, max_latency, CLK_HZ);
    $finish;
  end

  always @(posedge clk) begin
    if (cycle > total * CYC * 4 + 200000) begin
      $display("FAIL chromatic_rite_psg_tb timeout");
      $finish;
    end
  end
endmodule
