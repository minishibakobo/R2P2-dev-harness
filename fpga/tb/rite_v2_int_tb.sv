`timescale 1ns / 1ps
// rite_v2_int を、Lean が吐いたテストベクトル (fpga/lean/vectors/int64.txt、rite_int_tb.sv と同じ物) の mul、div、mod の全行で確かめる
/* verilator lint_off BLKSEQ */
module rite_v2_int_tb;
  logic        clk = 1'b0, rst_n = 1'b0, start = 1'b0, busy;
  always #5 clk = ~clk;
  logic [1:0]  op = '0, err, want_err;
  logic [63:0] a = '0, b = '0, q, va, vb, want;
  rite_v2_int dut (.clk, .rst_n, .start, .op, .a, .b, .busy, .q, .err);
  string  file, name, res;
  integer fd, ch, n = 0, bad = 0, waited;
  initial begin
    if (!$value$plusargs("VECTORS=%s", file)) file = "fpga/lean/vectors/int64.txt";
    fd = $fopen(file, "r");
    if (fd == 0) $fatal(1, "no %s", file);
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    while ($fscanf(fd, "%s", name) == 1) begin
      if (name == "mul" || name == "div" || name == "mod") begin
        if ($fscanf(fd, " %h %h %s", va, vb, res) != 3) $fatal(1, "cannot read a line of %s", name);
        op = name == "mul" ? 2'd0 : name == "div" ? 2'd1 : 2'd2;
        want = '0;
        want_err = res == "RangeError" ? 2'd1 : res == "ZeroDivisionError" ? 2'd2 : 2'd0;
        if (want_err == 0 && $sscanf(res, "%h", want) != 1) $fatal(1, "cannot read the result %s", res);
        @(negedge clk); a = va; b = vb; start = 1'b1;
        @(negedge clk); start = 1'b0; a = ~va; b = ~vb;
        waited = 0;
        while (busy && waited < 200) begin @(negedge clk); waited++; end
        n++;
        if (busy || err != want_err || (want_err == 0 && q != want)) begin
          bad++;
          if (bad <= 20) $display("%s %h %h: expected %s, got q=%h err=%0d busy=%0d", name, va, vb, res, q, err, busy);
        end
      end
      ch = $fgetc(fd);
      while (ch != 10 && ch != -1) ch = $fgetc(fd);
    end
    if (bad != 0 || n < 1000) $fatal(1, "FAIL rite_v2_int_tb: %0d bad of %0d", bad, n);
    $display("PASS rite_v2_int_tb %0d vectors", n);
    $finish;
  end
endmodule
