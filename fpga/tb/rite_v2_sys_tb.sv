`timescale 1ns / 1ps
// rite_v2_sys (コア、cache、時計) に、装置の rite_mmio と PSRAM の口の model をつなぎ、像から app を走らせて、
// ピン・画面・音の行を rite_core_tb と同じ形で印字する (tools/fpga/v2/sys_sim.rb が呼ぶ)
//   +MEM=<file>: 始めの記憶 ($readmemh、64 bit の語)、+STIM=<file>: ボタン (1 行 <ms> <pin> <0|1>)、+UNTIL=<ms>: 終わりの時刻
//   +LOAD=1: 記憶を PSRAM に置かず、積み込みの口から書く、+VIDEO=1: 画面の合成の口を走査線の間隔で動かす
/* verilator lint_off BLKSEQ */
/* verilator lint_off UNUSEDSIGNAL */
module rite_v2_sys_tb;
  parameter                    UCODE       = "build/fpga/v2core/ucode.hex";
  parameter logic [31:0]       BOP_ADDR    = 32'd0;
  parameter int                TICK_CYCLES = 134_218;
  localparam logic [22:0]      BASE        = 23'h100000;
  localparam int               WORDS       = 7 << 17; // 7 MB の 64 bit の語
  // 2 つの時計は同じ PLL から出て、立ち上がりが揃う
  logic xclk = 1'b0, clk = 1'b0, rst_n = 1'b0;
  always begin
    #7.45 begin xclk = 1'b1; clk = 1'b1; end
    #7.45 xclk = 1'b0;
    #7.45 begin xclk = 1'b1; clk = 1'b0; end
    #7.45 xclk = 1'b0;
  end

  logic        load_we, load_ready, load_done, io_we, con_valid, halted, error;
  logic [22:3] load_addr;
  logic [63:0] load_data;
  logic [31:0] io_addr, io_wdata, io_rdata, ticks, pins, pins_q, drive, level;
  logic [7:0]  con_data;
  logic [11:0] err_code;

  localparam int N = 4;
  logic        request [N], rnw [N], write_next [N], done [N], dout_valid [N];
  logic [22:0] addr [N];
  logic [10:0] burst [N];
  logic [15:0] din [N], dout;
  rite_v2_sys #(.UCODE(UCODE), .BOP_ADDR(BOP_ADDR), .BASE(BASE), .TICK_CYCLES(TICK_CYCLES)) dut (
    .clk, .rst_n, .load_we, .load_addr, .load_data, .load_ready, .load_done, .io_addr, .io_wdata, .io_we, .io_rdata, .ticks,
    .con_valid, .con_data, .halted, .error, .err_code,
    .xclk, .ram_request(request[0]), .ram_rnw(rnw[0]), .ram_addr(addr[0]), .ram_burst(burst[0]), .ram_din(din[0]),
    .ram_write_next(write_next[0]), .ram_done(done[0]), .ram_dout_valid(dout_valid[0]), .ram_dout(dout));
  psram_ctrl_model #(.N(N)) ram (.clk(xclk), .rst_n, .request, .rnw, .addr, .burst, .din, .write_next, .done, .dout_valid, .dout);

  logic        lcd_we, psg_we;
  logic [4:0]  lcd_x;
  logic [3:0]  lcd_y;
  logic [7:0]  lcd_c, psg_a, psg_v;
  logic [1:0]  psg_op;
  rite_mmio mmio (.clk, .rst_n, .io_addr, .io_wdata, .io_we, .io_rdata, .ext_drive(drive), .ext_level(level), .pins,
                  .lcd_we, .lcd_x, .lcd_y, .lcd_c, .psg_we, .psg_op, .psg_a, .psg_v);

  // 画面の合成 (rite_mem_tb と同じ): 走査線 1 本 約 108 us ごとに、読み 2 本と書き 1 本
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

  logic [63:0] image [0:WORDS-1];
  string  mem_file, stim_file;
  int     until_ms, fd, at_ms, at_pin, at_level, ms;
  longint cycles, busy, insns, i_miss, i_wait, d_miss, d_wait, d_stale;
  logic   more;
  assign ms = int'(ticks) * 4;
  // 装置の行。時刻は tick
  always_ff @(posedge clk) begin
    pins_q <= rst_n ? pins : 32'hFFFF_FFFF; // 始めから押されていないボタンの行も出す (host と同じ)
    if (rst_n) begin
      cycles <= cycles + 1;
      if (!(dut.dev_q && !dut.dev_end)) busy <= busy + 1; // WFI で待っていない cycle
      if (dut.trace_valid) insns <= insns + 1;
      if (dut.core_rst_n) begin // cache: 外れの数と、外れで止まっている cycle、同じ所の書きの後で読み直した cycle
        if (dut.mem.icache.miss) i_miss <= i_miss + 1;
        if (dut.mem.icache.miss || dut.mem.icache.state != dut.mem.icache.S_RUN) i_wait <= i_wait + 1;
        if (dut.mem.dcache.miss) d_miss <= d_miss + 1;
        if (dut.mem.dcache.miss || dut.mem.dcache.state != dut.mem.dcache.S_RUN) d_wait <= d_wait + 1;
        if (dut.mem.dcache.stale) d_stale <= d_stale + 1;
      end
      for (int i = 0; i < 32; i++) if (pins[i] != pins_q[i]) $display("pin %0d %0d %0d", ms, i, pins[i]);
      if (lcd_we) $display("lcd %0d %0d %0d %0d", ms, lcd_x, lcd_y, lcd_c);
      if (psg_we && psg_op == 2'd0) $display("psg %0d init %0d %0d", ms, psg_a, psg_v);
      if (psg_we && psg_op == 2'd1) $display("psg %0d reg %0d %0d", ms, psg_a, psg_v);
      if (psg_we && psg_op == 2'd2) $display("psg %0d mute %0d %0d", ms, psg_a, psg_v);
      if (con_valid) $display("con %0d", con_data);
    end
  end

  bit books; // +BOOKS: cycle の内訳を数えて終わりに出す
  rite_v2_books ledger (.clk, .on(books && dut.core_rst_n), .enter(dut.trace_valid), .halted, .ci(dut.trace_ci), .fw(dut.core.fw), .op(dut.core.f_op[6:0]), .upc(dut.core.upc), .commit(dut.core.commit),
                        .d_wait(dut.mem.dcache.miss || dut.mem.dcache.state != dut.mem.dcache.S_RUN), .i_wait(dut.mem.icache.miss || dut.mem.icache.state != dut.mem.icache.S_RUN),
                        .asleep(dut.dev_q && !dut.dev_end), .st(dut.d_we && dut.d_req && dut.d_ready), .st_addr(dut.d_addr), .st_size(dut.d_size), .st_data(dut.d_wdata));

  task automatic next_stim;
    more = 1'b0;
    if (fd != 0) more = $fscanf(fd, "%d %d %d", at_ms, at_pin, at_level) == 3;
  endtask
  initial begin
    if (!$value$plusargs("MEM=%s", mem_file)) $fatal(1, "+MEM");
    if (!$value$plusargs("UNTIL=%d", until_ms)) until_ms = 2000;
    fd = 0;
    if ($value$plusargs("STIM=%s", stim_file)) fd = $fopen(stim_file, "r");
    books = $test$plusargs("BOOKS") != 0;
    video = $test$plusargs("VIDEO") != 0;
    load_we = 1'b0; load_addr = '0; load_data = '0; load_done = 1'b0;
    drive = '0; level = '0; cycles = 0; busy = 0; insns = 0; i_miss = 0; i_wait = 0; d_miss = 0; d_wait = 0; d_stale = 0;
    next_stim();
    while (more && at_ms <= 0) begin drive[at_pin] = 1'b1; level[at_pin] = at_level != 0; next_stim(); end
    for (int i = 0; i < WORDS; i++) image[i] = '0;
    $readmemh(mem_file, image);
    if (!$test$plusargs("LOAD"))
      for (int i = 0; i < WORDS; i++)
        for (int k = 0; k < 4; k++) ram.mem[int'(BASE) / 2 + i * 4 + k] = image[i][(3 - k) * 16 +: 16];
    #100 @(negedge clk) rst_n = 1'b1;
    if ($test$plusargs("LOAD"))
      for (int i = 0; i < WORDS; i++) begin
        load_we = 1'b1; load_addr = 20'(i); load_data = image[i];
        do @(posedge clk); while (!load_ready);
        @(negedge clk);
      end
    load_we = 1'b0; load_done = 1'b1;
    forever begin
      @(negedge clk);
      while (more && at_ms <= ms) begin drive[at_pin] = 1'b1; level[at_pin] = at_level != 0; next_stim(); end
      if (error) begin $display("ERROR op %0d u %0d pc %h", err_code, dut.core.upc, dut.core.pc0); $finish; end
      if (halted || ms > until_ms) begin
        $display("END %s ms %0d insns %0d cycles %0d busy %0d i_miss %0d i_wait %0d d_miss %0d d_wait %0d d_stale %0d",
                 halted ? "halted" : "until", ms, insns, cycles, busy, i_miss, i_wait, d_miss, d_wait, d_stale);
        if (books) begin #1 ledger.dump(); end
        $finish;
      end
    end
  end
endmodule
