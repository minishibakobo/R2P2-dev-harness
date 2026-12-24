// rite_int を、Lean が吐いたテストベクトル (fpga/lean/vectors/int64.txt、host の mruby とも突き合わせてある) の全行で確かめる。
// 1 行 = op a b 結果。結果は 16 桁の 16 進か、RangeError か ZeroDivisionError、比較は 0 か 1。回路の別の形のベクトル (add64h など) と
// 比較の eq、pow は飛ばす (eq は rite_core の比較器、pow は回路に無い)。addi / subi は add / sub、not は xor -1 で走らせる
`timescale 1ns / 1ps
module rite_int_tb;
  import rite_int_pkg::*;
  logic clk;
  initial clk = 1'b0;
  /* verilator lint_off BLKSEQ */
  always #5 clk = ~clk;
  /* verilator lint_on BLKSEQ */
  logic        rst_n = 1'b0, start = 1'b0, done;
  int_op_t     op = I_ADD;
  logic [63:0] a = '0, b = '0, q;
  logic [1:0]  err;
  rite_int dut (.clk, .rst_n, .start, .op, .a, .b, .done, .q, .err);

  string  file, name, res;
  integer fd, ch, n, bad, n_op [0:13], waited, max_wait;
  logic [63:0] va, vb, want;
  logic [1:0]  want_err;
  logic        known;

  initial begin
    if (!$value$plusargs("VECTORS=%s", file)) file = "fpga/lean/vectors/int64.txt";
    fd = $fopen(file, "r");
    if (fd == 0) $fatal(1, "no %s", file);
    n = 0; bad = 0; max_wait = 0;
    for (int i = 0; i < 14; i++) n_op[i] = 0;
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    while ($fscanf(fd, "%s", name) == 1) begin
      known = (name != "#");
      if (known && $fscanf(fd, " %h %h %s", va, vb, res) != 3) begin $display("cannot read a line of %s", name); bad++; known = 1'b0; end
      // 行の残り (注釈と、回路の別の形のベクトルの桁あふれの欄) を読み飛ばす
      ch = $fgetc(fd);
      while (ch != 10 && ch != -1) ch = $fgetc(fd);
      // 文字列の case は Icarus が走らせられないので if で並べる
      if (!known) ;
      else if (name == "add" || name == "addi") op = I_ADD;
      else if (name == "sub" || name == "subi") op = I_SUB;
      else if (name == "mul") op = I_MUL;
      else if (name == "div") op = I_DIV;
      else if (name == "mod") op = I_MOD;
      else if (name == "lt") op = I_LT;
      else if (name == "le") op = I_LE;
      else if (name == "gt") op = I_GT;
      else if (name == "ge") op = I_GE;
      else if (name == "and") op = I_AND;
      else if (name == "or") op = I_OR;
      else if (name == "xor") op = I_XOR;
      else if (name == "shl") op = I_SHL;
      else if (name == "shr") op = I_SHR;
      else if (name == "not") begin op = I_XOR; vb = '1; end
      else known = 1'b0;
      if (known) begin
      want = '0;
      want_err = (res == "RangeError") ? IE_RANGE : (res == "ZeroDivisionError") ? IE_ZERODIV : IE_NONE;
      if (want_err == IE_NONE && $sscanf(res, "%h", want) != 1) begin $display("cannot read the result of %s: %s", name, res); bad++; end
      @(negedge clk);
      a = va; b = vb; start = 1'b1;
      @(negedge clk);
      start = 1'b0; a = 'x; b = 'x;   // 取り込んだ後は見ない
      waited = 1;
      while (!done && waited < 1000) begin @(negedge clk); waited++; end
      if (waited > max_wait) max_wait = waited;
      n++; n_op[op]++;
      if (!done || err !== want_err || (want_err == IE_NONE && q !== want)) begin
        bad++;
        if (bad <= 20) $display("%s %h %h: expected %s, got q=%h err=%0d done=%0d", name, va, vb, res, q, err, done);
      end
      end
    end
    $fclose(fd);
    for (int i = 0; i < 14; i++) if (n_op[i] < 200) begin $display("op %0d ran only %0d times", i, n_op[i]); bad++; end
    $display("%0d vectors, %0d bad, at most %0d cycles", n, bad, max_wait);
    if (bad == 0) $display("PASS rite_int_tb");
    else $fatal(1, "FAIL rite_int_tb");
    $finish;
  end
endmodule
