`timescale 1ns / 1ps
// v2 のコアを、参照の途中の記憶から走らせ、mruby の命令ごとに {pc, ci} を参照の列と突き合わせる (tools/fpga/v2/core_sim.rb が呼ぶ)
//   +MEM=<file>: 始めの記憶 ($readmemh、64 bit の語、番地は参照と同じ)、+TRACE=<file>: 参照の列 (1 行 "pc ci")
//   +DEV=<file>: 板の装置の始めの値 (1 行に 10 進で out dir pull_up pull_down drive level ticks irq rng run、run は前の tick から走った Ruby の命令の数)、
//   +OUT=<file>: 終わりの記憶、+STALL=1: 記憶が時々待たせる
/* verilator lint_off BLKSEQ */
/* verilator lint_off UNUSEDSIGNAL */
//   +FREE=<n>: 参照と比べずに、halt するまで (多くて n 命令) 走らせる。出力 (__fpga_putc) は stdout に、終わりは "\nFREE halted|limit <命令> <cycle>"
module rite_v2_core_tb;
  import rite_mmio_pkg::*;
  parameter UCODE = "build/fpga/v2core/ucode.hex";
  parameter logic [31:0] BOP_ADDR = 32'd0;
  parameter int INSNS_PER_TICK = 64000; // tools/fpga/v2/board.rb
  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  logic        irq, irq_ack, i_req, i_ready, i_valid, d_req, d_we, d_ready, d_valid, con_valid, halted, error, trace_valid;
  logic [31:3] i_addr;
  logic [63:0] i_data, d_wdata, d_rdata;
  logic [1:0]  d_size;
  logic [31:0] d_addr, trace_pc, trace_ci;
  logic [7:0]  con_data;
  logic [11:0] err_code;
  rite_v2_core #(.UCODE(UCODE), .BOP_ADDR(BOP_ADDR)) dut (.*);

  // 板の装置 (tools/fpga/v2/board.rb と同じ)。時刻は tick の数で、WFI の書きと、Ruby のフレームの命令 INSNS_PER_TICK 個ごとに進む
  logic [31:0] g_out, g_dir, g_up, g_down, g_drive, g_level, ticks, irqs, rng, rng1, rng2, rng3;
  int          run, taken = 0;      // taken: 受けた割り込みの数
  assign irq  = run + 1 >= INSNS_PER_TICK;
  assign rng1 = rng ^ (rng << 13);
  assign rng2 = rng1 ^ (rng1 >> 17);
  assign rng3 = rng2 ^ (rng2 << 5);
  function automatic logic [31:0] device(input logic [31:0] a);
    unique case (a)
      MMIO_GPIO_OUT:       device = g_out;
      MMIO_GPIO_DIR:       device = g_dir;
      MMIO_GPIO_IN:        device = (g_dir & g_out) | (~g_dir & ((g_drive & g_level) | (~g_drive & ~g_down)));
      MMIO_GPIO_PULL_UP:   device = g_up;
      MMIO_GPIO_PULL_DOWN: device = g_down;
      MMIO_TIMER_TICKS:    device = ticks;
      MMIO_IRQ:            device = irqs;
      MMIO_RNG:            device = rng3;
      default: begin device = '0; $fatal(1, "mmio read of %h (u %0d)", a, dut.upc); end
    endcase
  endfunction
  logic dev;
  assign dev = d_addr >= MMIO_BASE;
  logic [63:0] mem [0:(1 << 20) - 1];
  logic stall;
  logic [63:0] q;
  logic [31:0] watch;               // +WATCH=<番地>: そこを含む 8 バイトへの書きを出す
  logic [31:0] pa, ia;
  assign pa = d_addr;
  assign ia = {i_addr, 3'd0};
  always_ff @(posedge clk) begin
    i_valid <= i_req && i_ready;
    d_valid <= d_req && d_ready;
    i_ready <= !stall || $urandom_range(3) != 0;
    d_ready <= !stall || $urandom_range(3) != 0;
    if (i_req && i_ready) i_data <= mem[ia[22:3]];
    if (trace_valid && !dut.fw) run <= run + 1;
    if (irq_ack) begin taken <= taken + 1; run <= -1; ticks <= ticks + 1; irqs <= irqs | MMIO_IRQ_TICK; end
    if (d_req && d_ready && dev) begin
      if (d_size != 2) $fatal(1, "mmio size %0d at %h (u %0d)", d_size, d_addr, dut.upc);
      if (!d_we) begin
        d_rdata <= {32'd0, device(d_addr)};
        if (d_addr == MMIO_RNG) rng <= rng3;
      end else
        unique case (d_addr)
          MMIO_GPIO_OUT:       g_out <= d_wdata[31:0];
          MMIO_GPIO_DIR:       g_dir <= d_wdata[31:0];
          MMIO_GPIO_PULL_UP:   g_up <= d_wdata[31:0];
          MMIO_GPIO_PULL_DOWN: g_down <= d_wdata[31:0];
          MMIO_WFI:            begin ticks <= ticks + 1; irqs <= irqs | MMIO_IRQ_TICK; end
          MMIO_IRQ:            irqs <= irqs & ~d_wdata[31:0];
          MMIO_LCD_PUT, MMIO_PSG_SELECT, MMIO_PSG_REG, MMIO_PSG_MUTE: ;
          default: $fatal(1, "mmio write of %h (u %0d)", d_addr, dut.upc);
        endcase
    end else if (d_req && d_ready) begin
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
      if (d_we && d_addr[31:3] == watch[31:3]) $display("WRITE insn %0d u %0d addr %h size %0d data %h", n, dut.upc, d_addr, d_size, d_wdata);
    end
  end

  // 窓の中の、まだ書き戻していない値を記憶に重ねる
  task automatic overlay;
    logic [31:0] at;
    for (int i = 0; i < 512; i++)
      if (dut.window.mem[i].v && dut.window.mem[i].d) begin
        at = {8'd0, dut.stbase} + {10'd0, dut.window.mem[i].tg, 9'(i), 4'd0};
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

  string  mem_file, trace_file, out_file, dev_file, cost_file; // +COST: 命令ごとの cycle を 1 行ずつ、+COST.u にマイクロ命令の行ごとの cycle
  int     cost_fd = 0;
  longint u_cycles [0:4095];
  int     dbg;
  longint free, freed, spent;
  // +BOOKS (free の時): cycle を、命令の種類 (フレームを 1 つ積んだ命令は別に)、使った者 (firmware の関数の名前の番号、app は 0)、マイクロ命令の行で数える
  bit     books;
  longint by_kind [int], kind_count [int], by_owner [int], owner_calls [int], began;
  logic [31:0] was_ci;
  bit     was_fw;
  task automatic post(input longint now, input logic [31:0] next_ci);
    int kind, owner;
    kind = int'({1'b0, last_op}) + (next_ci == was_ci + 32'd64 ? 128 : 0);
    owner = was_fw ? int'(mem[was_ci[22:3]][31:0]) : 0;
    by_kind[kind] += now - began; kind_count[kind]++;
    by_owner[owner] += now - began;
    if (next_ci == was_ci + 32'd64) begin owner = dut.fw ? int'(mem[next_ci[22:3]][31:0]) : 0; owner_calls[owner]++; end
  endtask
  bit     freely;
  int     fd, n, cycles, idle, start_cycles;
  logic [31:0] want_pc, want_ci;
  logic [6:0]  last_op;
  longint op_cycles [0:127], op_count [0:127];
  // 参照の列の終わりまで合った: 記憶を書き出す
  task automatic same;
    // コアを止めて、最後の命令の値の書きが済むのを待つ
    @(negedge clk);
    force dut.started = 1'b0;
    while (!dut.window.idle) @(negedge clk);
    overlay();
    $writememh(out_file, mem);
    $display("\nSAME %0d insns %0d cycles", n, cycles);
    $display("IRQS %0d", taken);
    if (cost_fd != 0) $writememh({cost_file, ".u"}, u_cycles);
    for (int i = 0; i < 128; i++) if (op_count[i] > 0) $display("op %0d %0d %0d", i, op_count[i], op_cycles[i]);
    $finish;
  endtask
  initial begin
    freely = $value$plusargs("FREE=%d", free) != 0;
    if (!$value$plusargs("MEM=%s", mem_file) || (!freely && (!$value$plusargs("TRACE=%s", trace_file) || !$value$plusargs("OUT=%s", out_file)))) $fatal(1, "+MEM +TRACE +OUT");
    if (!$value$plusargs("DEBUG=%d", dbg)) dbg = 32'h7FFF_FFFF; // この番目の命令から、マイクロ命令を 1 つずつ出す
    if (!$value$plusargs("WATCH=%h", watch)) watch = '1;
    stall = $test$plusargs("STALL") != 0;
    books = $test$plusargs("BOOKS") != 0;
    if ($value$plusargs("COST=%s", cost_file)) cost_fd = $fopen(cost_file, "w");
    $readmemh(mem_file, mem);
    if (!$value$plusargs("DEV=%s", dev_file)) $fatal(1, "+DEV");
    fd = $fopen(dev_file, "r");
    if ($fscanf(fd, "%d %d %d %d %d %d %d %d %d %d", g_out, g_dir, g_up, g_down, g_drive, g_level, ticks, irqs, rng, run) != 10) $fatal(1, "%s", dev_file);
    $fclose(fd);
    if (!freely) fd = $fopen(trace_file, "r");
    for (int i = 0; i < 32; i++) dut.rf.mem[i] = '0;
    for (int i = 0; i < 128; i++) begin op_cycles[i] = 0; op_count[i] = 0; end
    n = 0; cycles = 0; idle = 0; start_cycles = 0; last_op = '0;
    #22 rst_n = 1'b1;
    freed = 0; spent = 0;
    while (freely) begin
      @(negedge clk);
      spent++; idle++;
      if (con_valid) $write("%c", con_data);
      if (books && freed > 0) u_cycles[dut.upc]++;
      if (trace_valid || halted) begin
        if (books) begin
          if (freed > 0) post(spent, trace_ci);
          began = spent; was_ci = trace_ci; was_fw = dut.fw; last_op = dut.f_op[6:0];
        end
        if (trace_valid) freed++;
        idle = 0;
      end
      if (error || idle > 50000000) begin $display("\nFREE %s %0d %0d op %0d u %0d pc %h", error ? "error" : "stuck", freed, spent, err_code, dut.upc, dut.pc0); $finish; end
      if (halted || freed >= free) begin
        $display("\nFREE %s %0d %0d", halted ? "halted" : "limit", freed, spent);
        if (books) begin
          foreach (by_kind[k]) $display("kind %0d %0d %0d", k, kind_count[k], by_kind[k]);
          foreach (by_owner[k]) $display("owner %0d %0d %0d", k, owner_calls[k], by_owner[k]);
          for (int i = 0; i < 4096; i++) if (u_cycles[i] > 0) $display("line %0d %0d", i, u_cycles[i]);
        end
        $finish;
      end
    end
    forever begin
      @(negedge clk);
      cycles++; idle++;
      if (cost_fd != 0 && n > 0) u_cycles[dut.upc]++;
      if (halted) begin // 終わりの命令で参照も止まっていること
        if ($fscanf(fd, "%h %h", want_pc, want_ci) != 2) same();
        $display("\nHALTED at insn %0d, reference pc %h ci %h", n, want_pc, want_ci);
        $finish;
      end
      if (error) begin $display("\nERROR at insn %0d: op %0d u %0d pc %h", n, err_code, dut.upc, dut.pc0); $finish; end
      if (n >= dbg && dut.commit) $display("U %0d cycle %0d insn %0d rel %h we %b val %b x %h.%h y %h.%h res %h addr %h m %h", dut.upc, cycles, n, dut.w_rel, dut.w_we, dut.w_op, dut.xt, dut.xp, dut.yt, dut.yp, dut.result, dut.agu, dut.mem_l);
      if (con_valid) $write("%c", con_data);
      if (idle > 200000) begin $display("STUCK at insn %0d u %0d pc %h", n, dut.upc, dut.pc0); $finish; end
      if (trace_valid) begin
        idle = 0;
        if (n == 0) start_cycles = cycles;
        else begin if (cost_fd != 0) $fdisplay(cost_fd, "%0d", cycles - start_cycles); op_cycles[last_op] += longint'(cycles) - longint'(start_cycles); op_count[last_op]++; start_cycles = cycles; end
        last_op = dut.f_op[6:0];
        if ($fscanf(fd, "%h %h", want_pc, want_ci) != 2) begin
          same();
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
