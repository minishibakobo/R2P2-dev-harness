// rite_core を ROM の .mrb で走らせ、ピンの変化を `pin <ms> <pin> <水準>` の行で、LCD.put を `lcd <ms> <x> <y> <c>` の行で、
// PSG の操作を `psg <ms> <init|reg|mute> <a> <v>` の行で、同じ順に出す (host の板のモデルの stderr と同じ形)。
// UNTIL_MS を超える時刻の前で止め、`end halted=<0|1> error=<0|1> op=<> pc=<>` を出す。
//
// +ROM=<file> (1 行 1 バイトの hex、既定 fpga/rite/blink.hex)、+UNTIL_MS=<ms> (既定 2000)。
// +EXPECT=<file> (既定 fpga/rite/blink.pins、host の picoruby が出したピンの列。rake fpga:rite:hex が作る) があれば、
// pin、lcd、psg の列がそれと同じで error が立たなければ PASS。+EXPECT=none で比べない (rake fpga:rite:check が host と比べる)。
// +TRACE で、実行した命令を `insn <cycle> <ms> <pc> <op>` の行で出す (rake fpga:rite:view)
`timescale 1ns / 1ps
module rite_core_tb;
  // 1 ms は Chromatic の pClk (33.554432 MHz) と同じ 33,554 cycle (PERIDOT-Air の 50 MHz なら 50,000)。rite_core の ms は app を
  // 実行し始めた時が 0 (起動の像と mrblib を読む間は数えない) なので、host の板のモデルと同じ ms にピンが変わる
  localparam int MS_CYCLES = 33_554;
  logic clk;
  initial clk = 1'b0;
  logic rst_n = 1'b0;
  // テストベンチのクロック生成は blocking で書くのが定石なので、ここだけ Verilator の -Wall を黙らせる
  /* verilator lint_off BLKSEQ */
  always #5 clk = ~clk;
  /* verilator lint_on BLKSEQ */

  logic [31:0] pins, ms_now;
  logic        lcd_we;
  logic [4:0]  lcd_x;
  logic [3:0]  lcd_y;
  logic [7:0]  lcd_c;
  logic        psg_we;
  logic [1:0]  psg_op;
  logic [7:0]  psg_a, psg_v;
  logic        halted, error;
  logic [7:0]  error_op;
  logic [15:0] error_pc;
  logic [31:0] ext_drive = '0, ext_level = '0;
  logic [31:0] io_addr, io_wdata, io_rdata;
  logic        io_we;
  rite_core #(.ROM_BYTES(16384), .MS_CYCLES(MS_CYCLES)) dut (
    .clk, .rst_n, .io_addr, .io_wdata, .io_we, .io_rdata, .ms_now, .halted, .error, .error_op, .error_pc
  );
  // 装置は Chromatic の wrapper と同じ rite_mmio が番地で振る
  rite_mmio mmio (
    .clk, .rst_n, .io_addr, .io_wdata, .io_we, .io_rdata, .ext_drive, .ext_level, .pins,
    .lcd_we, .lcd_x, .lcd_y, .lcd_c, .psg_we, .psg_op, .psg_a, .psg_v
  );

  string  rom_file, expect_file, stim_file;
  localparam int NSEEN = 4096;
  integer until_ms, fd, n_seen, n_expect, ems, ea, eb, ec, ek;
  logic [31:0] ekind, esub;
  integer n_stim, next_stim, sms, spin, slv;
  integer stim_ms [0:255], stim_pin [0:255], stim_lv [0:255];
  logic   bad;
  integer seen_kind [0:NSEEN-1], seen_ms [0:NSEEN-1], seen_a [0:NSEEN-1], seen_b [0:NSEEN-1], seen_c [0:NSEEN-1];
  logic [31:0] last;
  logic        trace;
  longint      cycle;
  integer      sp_max, reg_max;

  task automatic log_pins();
    if (pins !== last) begin
      for (int p = 0; p < 32; p++)
        if (pins[p] !== last[p]) begin
          $display("pin %0d %0d %0d", ms_now, p, pins[p]);
          if (n_seen < NSEEN) begin seen_kind[n_seen] = 0; seen_ms[n_seen] = ms_now; seen_a[n_seen] = p; seen_b[n_seen] = 32'(pins[p]); seen_c[n_seen] = 0; end
          n_seen++;
        end
      last = pins;
    end
  endtask

  task automatic log_lcd();
    if (lcd_we) begin
      $display("lcd %0d %0d %0d %0d", ms_now, lcd_x, lcd_y, lcd_c);
      if (n_seen < NSEEN) begin seen_kind[n_seen] = 1; seen_ms[n_seen] = ms_now; seen_a[n_seen] = 32'(lcd_x); seen_b[n_seen] = 32'(lcd_y); seen_c[n_seen] = 32'(lcd_c); end
      n_seen++;
    end
  endtask

  task automatic log_psg();
    if (psg_we) begin
      case (psg_op)
        2'd0:    $display("psg %0d init %0d %0d", ms_now, psg_a, psg_v);
        2'd1:    $display("psg %0d reg %0d %0d", ms_now, psg_a, psg_v);
        default: $display("psg %0d mute %0d %0d", ms_now, psg_a, psg_v);
      endcase
      if (n_seen < NSEEN) begin seen_kind[n_seen] = 2 + 32'(psg_op); seen_ms[n_seen] = ms_now; seen_a[n_seen] = 32'(psg_a); seen_b[n_seen] = 32'(psg_v); seen_c[n_seen] = 0; end
      n_seen++;
    end
  endtask

  initial begin
    if (!$value$plusargs("ROM=%s", rom_file)) rom_file = "fpga/rite/blink.hex";
    if (!$value$plusargs("UNTIL_MS=%d", until_ms)) until_ms = 2000;
    if (!$value$plusargs("EXPECT=%s", expect_file)) expect_file = "fpga/rite/blink.pins";
    if (!$value$plusargs("STIM=%s", stim_file)) stim_file = "none";
    n_stim = 0;
    next_stim = 0;
    if (stim_file != "none") begin
      fd = $fopen(stim_file, "r");
      if (fd == 0) $fatal(1, "no %s", stim_file);
      while (n_stim < 256 && $fscanf(fd, "%d %d %d\n", sms, spin, slv) == 3) begin
        stim_ms[n_stim] = sms; stim_pin[n_stim] = spin; stim_lv[n_stim] = slv;
        n_stim++;
      end
      $fclose(fd);
    end
    $readmemh(rom_file, dut.rom.mem);
    n_seen = 0;
    trace = $test$plusargs("TRACE");
    cycle = 0;
    sp_max = 0;
    reg_max = 0;
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    last = 32'hFFFF_FFFF;  // 起動の時の水準 (全部入力で pull_down 無し)
    while (!(error || ms_now > until_ms || (halted && next_stim >= n_stim))) begin
      @(posedge clk);
      cycle++;
      #1;
      if (32'(dut.sp) > sp_max) sp_max = 32'(dut.sp);
      if (dut.in_clr && 32'(dut.clr_end) > reg_max) reg_max = 32'(dut.clr_end);
      if (trace && dut.in_exec) $display("insn %0d %0d %0d %0d", cycle, ms_now, dut.op_pc, dut.op);
      log_pins();
      while (next_stim < n_stim && stim_ms[next_stim] <= ms_now) begin
        ext_drive[stim_pin[next_stim]] = 1'b1;
        ext_level[stim_pin[next_stim]] = stim_lv[next_stim][0];
        next_stim++;
        #0.01;
        log_pins();
      end
      log_lcd();
      log_psg();
    end
    // 表をどこまで使ったか (使った数 / 上限)。sp_max は枠の一番深い所
    $display("tables sym %0d/%0d names %0d/%0d irep %0d/%0d reps %0d/%0d class %0d/%0d method %0d/%0d const %0d/%0d object %0d/%0d ivar %0d/%0d frame %0d/%0d reg %0d/%0d",
             dut.sym_n, dut.NSYM, dut.sm_n, dut.NSMAP, dut.ir_n, dut.NIREP, dut.rep_n, dut.NREPS, dut.cls_n, dut.NCLS, dut.mt_n, dut.NMT,
             dut.co_n, dut.NCONST, dut.ob_n, dut.NOBJ, dut.iv_n, dut.NIV, sp_max, dut.NCI, reg_max, dut.NREG);
    $display("end halted=%0d error=%0d op=%0d pc=%0d", halted, error, error_op, error_pc);
    // $finish の後も続ける simulator (Verilator) があるので、比べる所は if の中に置く
    if (expect_file != "none") begin
      bad = error;
      n_expect = 0;
      fd = $fopen(expect_file, "r");
      if (fd == 0) $fatal(1, "no %s", expect_file);
      while ($fscanf(fd, "%s", ekind) == 1) begin
        ec = 0;
        ek = 0;
        if (ekind == "pin") begin
          if ($fscanf(fd, "%d %d %d", ems, ea, eb) != 3) bad = 1;
        end else if (ekind == "lcd") begin
          ek = 1;
          if ($fscanf(fd, "%d %d %d %d", ems, ea, eb, ec) != 4) bad = 1;
        end else if (ekind == "psg") begin
          if ($fscanf(fd, "%d %s %d %d", ems, esub, ea, eb) != 4) bad = 1;
          ek = (esub == "init") ? 2 : (esub == "reg") ? 3 : 4;
        end else bad = 1;
        if (n_expect >= n_seen || seen_kind[n_expect] != ek || seen_ms[n_expect] != ems ||
            seen_a[n_expect] != ea || seen_b[n_expect] != eb || seen_c[n_expect] != ec) begin
          $display("expected [%0d] %0s %0d %0d %0d %0d", n_expect, ekind, ems, ea, eb, ec);
          bad = 1;
        end
        n_expect++;
      end
      $fclose(fd);
      if (n_expect != n_seen) begin $display("expected %0d changes, got %0d", n_expect, n_seen); bad = 1; end
      if (bad) $fatal(1, "FAIL rite_core_tb");
      $display("PASS rite_core_tb");
    end
    $finish;
  end
endmodule
