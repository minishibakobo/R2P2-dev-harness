`timescale 1ns / 1ps
// rite_mem (cache と PSRAM の口) を、上流の口の model につないで確かめる
//   +RANDOM=<n>: 乱数の読み書き n 回を影の記憶と比べ、最後に flush して PSRAM の中身も影と比べる
//   +TRACE=<file>: 参照の記憶の読み書きの列 (1 行 16 進 32 bit: {1'b fetch, 1'b we, 2'b size, 5'b0, 23'b 番地}) を流し、外れの数と cycle を出す
//   +VIDEO=1: 画面の合成の口 (320 バイトの読み 2 本と書き 1 本) を走査線の間隔で動かす
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off BLKSEQ */
module rite_mem_tb;
  logic xclk, clk, rst_n;
  int   ticks;
  // 2 つの時計は同じ PLL から出て、立ち上がりが揃う
  initial begin
    xclk = 1'b0; clk = 1'b0; ticks = 0;
    forever begin
      #7.45;
      ticks = ticks + 1;
      if (ticks % 4 == 1) begin xclk = 1'b1; clk = 1'b1; end
      else if (ticks % 4 == 2) xclk = 1'b0;
      else if (ticks % 4 == 3) begin xclk = 1'b1; clk = 1'b0; end
      else xclk = 1'b0;
    end
  end

  localparam logic [22:0] BASE = 23'h100000;
  localparam int BYTES = 1 << 20;            // 乱数の検査で使う範囲
  logic        i_req, i_ready, i_valid, i_inval, d_req, d_we, d_ready, d_valid, d_flush, d_flushing;
  logic [22:3] i_addr;
  logic [63:0] i_data, d_wdata, d_rdata;
  logic [1:0]  d_size;
  logic [22:0] d_addr;

  localparam int N = 4;
  logic        request [N], rnw [N], write_next [N], done [N], dout_valid [N];
  logic [22:0] addr [N];
  logic [10:0] burst [N];
  logic [15:0] din [N], dout;

  rite_mem #(.BASE(BASE)) dut (
    .clk, .rst_n, .i_req, .i_addr, .i_ready, .i_valid, .i_data, .i_inval, .d_req, .d_we, .d_size, .d_addr, .d_wdata, .d_ready, .d_valid,
    .d_rdata, .d_flush, .d_flushing, .xclk, .ram_request(request[0]), .ram_rnw(rnw[0]), .ram_addr(addr[0]), .ram_burst(burst[0]),
    .ram_din(din[0]), .ram_write_next(write_next[0]), .ram_done(done[0]), .ram_dout_valid(dout_valid[0]), .ram_dout(dout));
  psram_ctrl_model #(.N(N)) ram (.clk(xclk), .rst_n, .request, .rnw, .addr, .burst, .din, .write_next, .done, .dout_valid, .dout);

  // 画面の合成: 144 本の走査線 × 60 fps に縦の休みを足した 1 本 約 108 us = 7,280 xclk ごとに 3 本
  logic video;
  int   line_n;
  always_ff @(posedge xclk or negedge rst_n)
    if (!rst_n) begin
      line_n <= 0;
      for (int i = 1; i < N; i++) begin request[i] <= 1'b0; rnw[i] <= i != 3; addr[i] <= 23'(i * 'h10000); burst[i] <= 11'd320; din[i] <= '0; end
    end else begin
      line_n <= line_n == 7279 ? 0 : line_n + 1;
      for (int i = 1; i < N; i++) request[i] <= video && line_n == i * 100;
    end

  // --- 数え
  int n_i, n_d, n_wb, cycles, wait_i, wait_d;
  logic counting;
  always_ff @(posedge clk) if (counting) begin
    cycles <= cycles + 1;
    if (dut.i_gnt) n_i <= n_i + 1;
    if (dut.d_gnt) n_d <= n_d + 1;
    if (dut.wb_go) n_wb <= n_wb + 1;
  end

  logic [7:0] shadow [0:BYTES-1];
  function automatic logic [63:0] expect_at(input logic [22:0] a, input int n);
    expect_at = '0;
    for (int k = 0; k < n; k++) expect_at = {expect_at[55:0], shadow[a[19:0] + 20'(k)]};
  endfunction

  // 待ち行列: 受けた読みの答え (書きは番だけ)
  typedef struct packed {logic we; logic [63:0] want; logic [22:0] a;} pend_t;
  pend_t dq [$], iq [$];
  int    bad, got_d, got_i;
  always @(posedge clk) begin
    if (d_valid && !counting) begin
      automatic pend_t p = dq.pop_front();
      got_d++;
      if (!p.we && d_rdata !== p.want) begin bad++; if (bad < 10) $display("data %h: got %h want %h", p.a, d_rdata, p.want); end
    end
    if (i_valid && !counting) begin
      automatic pend_t p = iq.pop_front();
      got_i++;
      if (i_data !== p.want) begin bad++; if (bad < 10) $display("insn %h: got %h want %h", p.a, i_data, p.want); end
    end
  end

  // 乱数の番地: 局所性のある 8 か所の周りと、時々どこでも
  logic [22:0] base_a [0:7];
  function automatic logic [22:0] pick_addr(input int lg);
    logic [22:0] a;
    a = $urandom_range(99) < 80 ? base_a[$urandom_range(7)] + 23'($urandom_range(255)) : 23'($urandom_range(BYTES - 1));
    a = {3'd0, a[19:0]};
    pick_addr = (a >> lg) << lg;
  endfunction

  task automatic random_test(input int n);
    automatic int sent = 0;
    automatic logic [22:0] a;
    automatic int lg;
    automatic pend_t p;
    for (int k = 0; k < 8; k++) base_a[k] = 23'($urandom_range(BYTES - 1));
    d_req = 1'b0; i_req = 1'b0;
    while (sent < n) begin
      @(negedge clk);
      // データ
      if (!d_req && $urandom_range(9) < 8) begin
        lg = $urandom_range(3);
        a = pick_addr(lg);
        // 命令の範囲 (上の 1/8) には書かない
        d_we = $urandom_range(1) == 1 && a[19:17] != 3'd7;
        d_size = 2'(lg); d_addr = a; d_wdata = {$urandom, $urandom}; d_req = 1'b1;
      end
      if (!i_req && $urandom_range(9) < 8) begin
        a = pick_addr(3);
        i_addr = {3'd0, 3'd7, a[16:3]}; i_req = 1'b1;
      end
      if ($urandom_range(999) == 0) begin base_a[$urandom_range(7)] = 23'($urandom_range(BYTES - 1)); end
      d_flush = $urandom_range(19999) == 0;
      i_inval = $urandom_range(9999) == 0;
      #1;
      if (d_req && d_ready) begin
        p.we = d_we; p.a = d_addr; p.want = expect_at(d_addr, 1 << d_size);
        if (d_we) for (int k = 0; k < (1 << d_size); k++) shadow[d_addr[19:0] + 20'(k)] = 8'(d_wdata >> (8 * ((1 << d_size) - 1 - k)));
        dq.push_back(p); sent++;
      end
      if (i_req && i_ready) begin
        p.we = 1'b0; p.a = {i_addr, 3'd0}; p.want = expect_at({i_addr, 3'd0}, 8);
        iq.push_back(p); sent++;
      end
      begin
        automatic logic da = d_req && d_ready, ia = i_req && i_ready;
        @(posedge clk); #1;
        if (da) d_req = 1'b0;
        if (ia) i_req = 1'b0;
      end
    end
    d_flush = 1'b0; i_inval = 1'b0; d_req = 1'b0; i_req = 1'b0;
    for (int k = 0; k < 4000 && (dq.size() != 0 || iq.size() != 0); k++) @(posedge clk);
    if (dq.size() != 0 || iq.size() != 0) begin bad++; $display("no answer: %0d data, %0d insn", dq.size(), iq.size()); end
    @(negedge clk) d_flush = 1'b1;
    @(negedge clk) d_flush = 1'b0;
    while (d_flushing) @(negedge clk);
    for (int k = 0; k < BYTES; k += 2)
      if (ram.mem[(int'(BASE) + k) / 2] !== {shadow[k], shadow[k + 1]}) begin
        bad++; if (bad < 10) $display("PSRAM %h: got %h want %h%h", k, ram.mem[(int'(BASE) + k) / 2], shadow[k], shadow[k + 1]);
      end
  endtask

  // 1 つ出して答えを待つ (コアの形: 命令を取り、その命令の読み書きを順に)
  task automatic trace_test(input string file);
    automatic int fd = $fopen(file, "r");
    automatic logic [31:0] w;
    automatic int t0;
    if (fd == 0) $fatal(1, "no %s", file);
    while (!(i_ready && d_ready)) @(negedge clk); // 札を消し終えるまで
    counting = 1'b1;
    while ($fscanf(fd, "%h", w) == 1) begin
      @(negedge clk);
      t0 = cycles;
      if (w[31]) begin
        got_i++;
        i_req = 1'b1; i_addr = w[22:3]; #1;
        while (!i_ready) begin @(negedge clk); #1; end
        @(negedge clk) i_req = 1'b0; #1;
        while (!i_valid) begin @(negedge clk); #1; end
        wait_i += cycles - t0 - 1;
      end else begin
        got_d++;
        d_req = 1'b1; d_we = w[30]; d_size = w[29:28]; d_addr = w[22:0]; d_wdata = '0; #1;
        while (!d_ready) begin @(negedge clk); #1; end
        @(negedge clk) d_req = 1'b0; #1;
        while (!d_valid) begin @(negedge clk); #1; end
        wait_d += cycles - t0 - 1;
      end
    end
    counting = 1'b0;
    $display("trace: %0d insns, %0d data, insn miss %0d wait %0d, data miss %0d writeback %0d wait %0d", got_i, got_d, n_i, wait_i, n_d, n_wb, wait_d);
  endtask

  int    n_random, seed;
  string trace_file;
  initial begin
    if (!$value$plusargs("RANDOM=%d", n_random)) n_random = 0;
    if (!$value$plusargs("SEED=%d", seed)) seed = 1;
    seed = int'($urandom(seed));
    video = $test$plusargs("VIDEO") != 0;
    {i_req, i_inval, d_req, d_we, d_flush, counting} = '0;
    i_addr = '0; d_size = '0; d_addr = '0; d_wdata = '0; bad = 0; got_d = 0; got_i = 0;
    {n_i, n_d, n_wb, cycles, wait_i, wait_d} = '0;
    for (int k = 0; k < BYTES; k++) shadow[k] = 8'($urandom);
    for (int k = 0; k < BYTES; k += 2) ram.mem[(int'(BASE) + k) / 2] = {shadow[k], shadow[k + 1]};
    rst_n = 1'b0; #100;
    @(negedge clk) rst_n = 1'b1;
    if (n_random > 0) begin
      random_test(n_random);
      $display("random: %0d data, %0d insn, %0d bad", got_d, got_i, bad);
    end
    if ($value$plusargs("TRACE=%s", trace_file)) trace_test(trace_file);
    if (bad != 0) $fatal(1, "rite_mem: %0d bad", bad);
    $finish;
  end
endmodule
