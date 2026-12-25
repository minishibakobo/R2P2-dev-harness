`timescale 1ns / 1ps
// 像の積み込み: file の列 (+STREAM=、バイナリ) を 1 bit ずつ送り、書かれた記憶を +OUT= に出す。記憶は乱数で待たせる。
// 1 度目は途中まで送って start でやり直す。+BREAK=1 なら 1 bit を壊して送り、bad になるのを見る
module rite_v2_load_tb;
  localparam int WORDS = 4096;
  logic sclk = 1'b0, clk = 1'b0, rst_n = 1'b0, sbit = 1'b0, svalid = 1'b0, start = 1'b0;
  always #3 clk = ~clk;
  always #5 sclk = ~sclk;
  logic        load_we, load_ready, ready, done, bad;
  logic [22:3] load_addr;
  logic [63:0] load_data;
  logic [63:0] mem [0:WORDS-1];
  rite_v2_load #(.WORDS(WORDS)) dut (.*);
  int hold = 0;
  always_ff @(posedge clk) begin
    hold <= hold > 0 ? hold - 1 : $urandom_range(99) == 0 ? 250 : 0; // 時々、画面や ESP32 の長い burst の分だけ待たせる
    load_ready <= hold == 0 && $urandom_range(2) != 0;
    if (load_we && load_ready) mem[load_addr[14:3]] <= load_data;
  end
  string stream, out;
  int    fd, c, sent, limit;
  bit    broken;
  task automatic send(input int bytes);
    fd = $fopen(stream, "rb"); sent = 0;
    c = $fgetc(fd);
    while (c != -1 && sent < bytes) begin
      for (int i = 7; i >= 0; i--) begin
        @(negedge sclk);
        while ($urandom_range(9) == 0) begin svalid = 1'b0; @(negedge sclk); end
        svalid = 1'b1; sbit = c[i] ^ (broken && sent == 100 && i == 0);
      end
      sent++;
      c = $fgetc(fd);
    end
    @(negedge sclk) svalid = 1'b0;
    $fclose(fd);
  endtask
  initial begin
    if (!$value$plusargs("STREAM=%s", stream) || !$value$plusargs("OUT=%s", out)) $fatal(1, "+STREAM +OUT");
    broken = $test$plusargs("BREAK") != 0;
    for (int i = 0; i < WORDS; i++) mem[i] = {$urandom, $urandom}; // 前の中身
    fork begin #60000000 $fatal(1, "timeout"); end join_none
    #50 rst_n = 1'b1;
    while (!ready) @(posedge clk);
    send(333);
    #200 @(negedge clk) start = 1'b1; @(negedge clk) start = 1'b0;
    @(posedge clk);
    while (!ready) @(posedge clk);
    send(1 << 30);
    limit = 0;
    while (!done && !bad && limit < 100000) begin @(posedge clk); limit++; end
    $writememh(out, mem);
    $display("%s", done ? "DONE" : bad ? "BAD" : "STUCK");
    $finish;
  end
endmodule
