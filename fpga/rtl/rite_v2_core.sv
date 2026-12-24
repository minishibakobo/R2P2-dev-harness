`timescale 1ns / 1ps
// v2 のコア: マイクロ命令で動く datapath (docs/superpowers/specs/2026-12-24-fpga-v2-core-microarch.md)。
// 手順は fpga/v2/ucode/*.rb、欄と番号は rite_v2_ucode_pkg (tools/fpga/v2/ucode.rb の生成物)。
//
// 1 cycle に 1 つのマイクロ命令: a と b を選び、演算し、dst へ書き、記憶か値の口へ 1 つ頼み、次の番地を決める。
// 使う物 (読みの結果、値、乗除の結果、次の命令) がまだなら、その cycle は何もせずに待つ
module rite_v2_core
  import rite_v2_ucode_pkg::*;
  import rite_int_pkg::*;
#(
  parameter UCODE = "build/fpga/v2core/ucode.hex",
  parameter logic [31:0] BOP_ADDR = 32'd0      // mrb_state.bop_redefined の番地 (書きを見て、演算の近道をやめる)
) (
  input  logic        clk,
  input  logic        rst_n,
  output logic        i_req,
  output logic [31:3] i_addr,
  input  logic        i_ready,
  input  logic        i_valid,
  input  logic [63:0] i_data,
  output logic        d_req,
  output logic        d_we,
  output logic [1:0]  d_size,
  output logic [31:0] d_addr,
  output logic [63:0] d_wdata,
  input  logic        d_ready,
  input  logic        d_valid,
  input  logic [63:0] d_rdata,
  output logic        con_valid,   // __fpga_putc
  output logic [7:0]  con_data,
  output logic        halted,
  output logic        error,
  output logic [11:0] err_code,
  // シミュレーションの突き合わせ: mruby の命令を始める cycle に 1
  output logic        trace_valid,
  output logic [31:0] trace_pc,
  output logic [31:0] trace_ci
);
  // --- マイクロ命令の記憶 (BSRAM、同期読み)
  logic [UW-1:0] urom [0:UDEPTH-1];
  initial $readmemh(UCODE, urom);
  logic [10:0] upc, unext;
  uop_t       u;
  logic       commit;             // このマイクロ命令が今の cycle で終わる
  logic       started;
  always_ff @(posedge clk or negedge rst_n) if (!rst_n) begin upc <= '0; started <= 1'b0; end else begin started <= 1'b1; upc <= unext; end
  always_ff @(posedge clk) u <= urom[unext];

  // --- 作業のレジスタ
  logic [63:0] rf [0:31];
  logic [63:0] base, result;      // base は値の口の番地にも使うので写しを持つ
  logic        fw, bopz;
  logic [63:0] ra, rb;
  assign ra = rf[u.a[4:0]];
  assign rb = rf[u.b[4:0]];

  // --- 命令の取り出し
  logic        f_valid, f_take, f_jump;
  logic [31:0] f_pc, f_pc_next;
  logic [7:0]  f_op, op_q;
  logic [23:0] f_a, opa;
  logic [15:0] f_b, f_c, opb, opc;
  logic [31:0] pc0, pcn;          // 走っている命令の pc と、その次
  rite_v2_fetch fetch (.clk, .rst_n, .take(f_take), .jump(f_jump), .target(result[31:0]), .valid(f_valid), .pc(f_pc), .pc_next(f_pc_next),
                       .op(f_op), .a(f_a), .b(f_b), .c(f_c), .i_req, .i_addr, .i_ready, .i_valid, .i_data);

  // --- 記憶の口: 普通の読み書きと、値 (16 バイトを 2 回に分ける) が 1 本を分け合う
  typedef enum logic [2:0] {P_NONE, P_MEM, P_XT, P_XP, P_YT, P_YP, P_HI} pend_t;
  pend_t       pend, pend_next;
  logic [63:0] mem_q, xp_q, yp_q, wp_q;
  logic [3:0]  xt_q, yt_q;
  logic        mem_ok, xt_ok, xp_ok, yt_ok, yp_ok;
  // 値の残り: 中身が 64 bit に揃っていれば 1 回 (H_ALL)。iv の表の行 (20 バイト) の値は揃わないので 32 bit ずつ (書きは 0 の語も)
  typedef enum logic [2:0] {H_NONE, H_ALL, H_ZERO, H_HI, H_LO} half_t;
  half_t       half;
  logic        half_we, half_y, low32;  // low32: 今待っている中身は下の 32 bit で、上は hi_q
  logic [31:0] hi_q;
  logic [63:0] payload;
  logic [31:0] half_addr;
  logic [63:0] mem_v, xp, yp;
  logic [3:0]  xt, yt;
  assign mem_v = (d_valid && pend == P_MEM) ? d_rdata : mem_q;
  assign xt    = (d_valid && pend == P_XT) ? d_rdata[3:0] : xt_q;
  assign xp    = (d_valid && pend == P_XP) ? payload : xp_q;
  assign yt    = (d_valid && pend == P_YT) ? d_rdata[3:0] : yt_q;
  assign yp    = (d_valid && pend == P_YP) ? payload : yp_q;
  assign payload = low32 ? {hi_q, d_rdata[31:0]} : d_rdata;
  logic r_mem, r_xt, r_xp, r_yt, r_yp;
  assign r_mem = mem_ok || (d_valid && pend == P_MEM);
  assign r_xt  = xt_ok || (d_valid && pend == P_XT);
  assign r_xp  = xp_ok || (d_valid && pend == P_XP);
  assign r_yt  = yt_ok || (d_valid && pend == P_YT);
  assign r_yp  = yp_ok || (d_valid && pend == P_YP);

  // --- 乗除
  logic        int_start, int_done, int_busy;
  logic [63:0] int_q, int_r;
  logic [1:0]  int_err, int_err_q;
  rite_int alu_int (.clk, .rst_n, .start(int_start), .op(int_op_t'(u.imm[3:0])), .a(xp), .b(yp), .done(int_done), .q(int_r), .err(int_err));

  // --- メソッドの cache: 1,024 行、直接写像。鍵は {クラス、シンボル}、中身は {メソッド表の値 (下 3 bit は印), 見つかったクラス}
  typedef struct packed {logic v; logic [28:0] cls; logic [15:0] sym; logic [31:0] val; logic [28:0] found;} mc_t;
  (* no_rw_check *) mc_t mc_mem [0:1023];
  mc_t         mc_rd;
  logic [28:0] mc_cls;
  logic [15:0] mc_sym;
  logic [9:0]  mc_row, mc_clr;
  logic        mc_we, mc_clearing, mc_ok, mc_hit, mc_by_id, mc_kill;
  mc_t         mc_wd;
  function automatic logic [9:0] mc_hash(input logic [31:0] cls, input logic [15:0] sym);
    mc_hash = cls[15:6] ^ sym[9:0] ^ {4'd0, sym[15:10]} ^ {2'd0, cls[23:16]};
  endfunction
  assign mc_hit = mc_rd.v && mc_rd.cls == mc_cls && mc_rd.sym == mc_sym;

  // --- operand
  logic [63:0] a, b, imm;
  logic        wait_a, wait_b;
  assign imm = {{52{u.imm[11]}}, u.imm};
  function automatic logic [64:0] pick(input logic [5:0] s, input logic [63:0] r); // {待つ, 値}
    unique case (s)
      S_MEM:      pick = {!r_mem, mem_v};
      S_XT:       pick = {!r_xt, 60'd0, xt};
      S_XP:       pick = {!r_xp, xp};
      S_YT:       pick = {!r_yt, 60'd0, yt};
      S_YP:       pick = {!r_yp, yp};
      S_OPA:      pick = {1'b0, 40'd0, opa};
      S_OPB:      pick = {1'b0, 48'd0, opb};
      S_OPC:      pick = {1'b0, 48'd0, opc};
      S_A16:      pick = {1'b0, 36'd0, opa, 4'd0};
      S_B16:      pick = {1'b0, 44'd0, opb, 4'd0};
      S_C16:      pick = {1'b0, 44'd0, opc, 4'd0};
      S_SB:       pick = {1'b0, {48{opb[15]}}, opb};
      S_SBC:      pick = {1'b0, {32{opb[15]}}, opb, opc};
      S_SA:       pick = {1'b0, {48{opa[15]}}, opa[15:0]};
      S_PCN:      pick = {1'b0, 32'd0, pcn};
      S_PC0:      pick = {1'b0, 32'd0, pc0};
      S_INT_Q:    pick = {int_busy, int_q};
      S_MC_VAL:   pick = {!mc_ok, 32'd0, mc_rd.val};
      S_MC_FOUND: pick = {!mc_ok, 32'd0, mc_rd.found, 3'd0};
      S_OPNUM:    pick = {1'b0, 56'd0, op_q};
      S_B4:       pick = {1'b0, 46'd0, opb, 2'd0};
      S_K:        pick = {1'b0, const_at(u.imm[5:0])};
      default:    pick = {1'b0, r};
    endcase
  endfunction
  assign {wait_a, a} = pick(u.a, ra);
  assign {wait_b, b} = pick(u.b, rb);

  // --- 演算
  logic        is_store;
  logic [63:0] addend, sum, diff, shv;
  logic [64:0] cmp;
  logic        z, neg, ltu, lts, ovf;
  logic [5:0]  lead;
  assign is_store = u.mem == M_ST8 || u.mem == M_ST32 || u.mem == M_ST64 || (u.vsel == VS_ALU && (u.val == V_WRT || u.val == V_WRB || u.val == V_WRG));
  assign addend   = is_store ? '0 : b;            // 書きの番地は a + imm、b は書く物
  assign sum      = a + addend + (u.a == S_K || u.b == S_K ? '0 : imm);
  assign cmp      = {1'b0, a} - {1'b0, b};
  assign diff     = cmp[63:0];
  assign shv      = b + (u.a == S_K || u.b == S_K ? '0 : imm);
  always_comb begin
    lead = 6'd32;
    for (int i = 0; i < 32; i++) if (a[i]) lead = 6'(31 - i);
  end
  always_comb
    unique case (u.op)
      O_ADD:  result = sum;
      O_SUB:  result = diff;
      O_AND:  result = a & b;
      O_OR:   result = a | b;
      O_XOR:  result = a ^ b;
      O_SHL:  result = |shv[63:6] ? '0 : a << shv[5:0];
      O_SHR:  result = |shv[63:6] ? '0 : a >> shv[5:0];
      O_SAR:  result = 64'($signed(a) >>> (|shv[63:6] ? 6'd63 : shv[5:0]));
      O_BFX:  result = (a >> u.imm[5:0]) & ((64'd1 << u.imm[11:6]) - 64'd1); // imm: {幅, 位置}
      O_CLZ:  result = {58'd0, lead};
      O_ANDI: result = a & imm;
      O_ORI:  result = a | imm;
      default: result = sum;
    endcase
  assign z   = result == '0;
  assign neg = result[63];
  assign ltu = cmp[64];
  assign lts = (a[63] != b[63]) ? a[63] : diff[63];
  // 整数の足し引きの桁あふれ
  assign ovf = u.op == O_SUB ? (a[63] != b[63] && diff[63] != a[63]) : (a[63] == b[63] && sum[63] != a[63]); // imm が 0 の時だけ正しい

  // --- 条件
  logic cond, wait_c, x_int, y_int, x_falsy;
  assign x_int   = xt == 4'd3;
  assign y_int   = yt == 4'd3;
  assign x_falsy = xt == 4'd0 || xt == 4'd1;
  always_comb begin
    wait_c = 1'b0;
    unique case (u.cond)
      C_ALWAYS:   cond = 1'b1;
      C_Z:        cond = z;
      C_NZ:       cond = !z;
      C_NEG:      cond = neg;
      C_NNEG:     cond = !neg;
      C_LTU:      cond = ltu;
      C_GEU:      cond = !ltu;
      C_LTS:      cond = lts;
      C_GES:      cond = !lts;
      C_MCHIT:    begin cond = mc_hit; wait_c = !mc_ok; end
      C_MCMISS:   begin cond = !mc_hit; wait_c = !mc_ok; end
      C_FW:       cond = fw;
      C_NFW:      cond = !fw;
      C_BADINT:   begin cond = !x_int || !y_int || !(fw || bopz); wait_c = !r_xt || !r_yt; end
      C_XBADINT:  begin cond = !x_int || !(fw || bopz); wait_c = !r_xt; end
      C_BADADD:   begin cond = !x_int || !y_int || !(fw || bopz) || ovf; wait_c = !r_xt || !r_yt; end
      C_XBADADD:  begin cond = !x_int || !(fw || bopz) || ovf; wait_c = !r_xt; end
      C_INT_ERR:  begin cond = int_err_q != 2'd0; wait_c = int_busy; end
      C_XFALSY:   begin cond = x_falsy; wait_c = !r_xt; end
      C_XTRUTHY:  begin cond = !x_falsy; wait_c = !r_xt; end
      C_XNIL:     begin cond = xt == 4'd0; wait_c = !r_xt; end
      C_XNNIL:    begin cond = xt != 4'd0; wait_c = !r_xt; end
      C_XOBJ:     begin cond = xt == 4'd7; wait_c = !r_xt; end
      C_XNOBJ:    begin cond = xt != 4'd7; wait_c = !r_xt; end
      default:    cond = 1'b0;
    endcase
  end

  // --- 次の番地
  logic [10:0] ret1, ret2;         // 手順の戻り先 (2 段)
  logic       squash, going_done, port_ok, is_mem, is_val, wait_all;
  always_comb begin
    squash     = (u.seq == Q_JMPD || u.seq == Q_JMPQ) && cond;
    going_done = (u.seq == Q_DONE && (cond || u.val == V_WRB)) || (u.seq == Q_JMPD && !cond); // wrb の条件は書く値に使い、次へはいつも進む
  end
  assign is_mem   = u.mem != M_NONE && !squash;
  assign is_val   = u.val != V_NONE && !squash;
  assign port_ok  = (!is_mem && !is_val) || (half == H_NONE && d_ready);
  // 書き戻しの wrx / wry は中身が揃うまで待つ
  assign wait_all = wait_a || wait_b || wait_c || (u.val == V_WRX && (!r_xt || !r_xp)) || (u.val == V_WRY && (!r_yt || !r_yp)) || (u.val == V_WRG && !r_xp) ||
                    (going_done && !f_valid) || (u.unit == U_SETPC && !i_ready) || (u.unit == U_INT && int_busy) || mc_clearing;
  assign commit   = started && !wait_all && port_ok && !halted && !error;
  always_comb begin
    unext = upc + 11'd1;
    unique case (u.seq)
      Q_JMP, Q_JMPQ, Q_CALL: if (cond) unext = u.target;
      Q_JMPD:  unext = cond ? u.target : op_entry(f_op[6:0]);
      Q_DONE:  if (going_done) unext = op_entry(f_op[6:0]);
      Q_RET:   if (cond) unext = ret1;
      Q_TABLE: if (cond) unext = prim_entry(result[5:0]);
      default: ;
    endcase
    if (!commit) unext = upc;
    if (!started) unext = '0;
  end

  assign f_take      = commit && going_done;
  assign f_jump      = commit && !squash && u.unit == U_SETPC;
  assign trace_valid = f_take;
  assign trace_pc    = f_pc;
  assign trace_ci    = rf[R_CI[4:0]][31:0];

  // --- 記憶へ出す
  logic [31:0] val_addr;
  logic [23:0] val_idx;
  always_comb
    unique case (u.vsel)
      VS_A:    val_idx = opa;
      VS_A1:   val_idx = opa + 24'd1;
      VS_A2:   val_idx = opa + 24'd2;
      VS_B:    val_idx = {8'd0, opb};
      VS_B1:   val_idx = {8'd0, opb} + 24'd1;
      VS_C:    val_idx = {8'd0, opc};
      default: val_idx = '0;
    endcase
  assign val_addr = u.vsel == VS_ALU ? sum[31:0] : base[31:0] + {4'd0, val_idx, 4'd0};
  logic        val_we;
  logic [3:0]  val_tag;
  logic [63:0] val_data;
  assign val_we = u.val inside {V_WRX, V_WRY, V_WRT, V_WRB, V_WRG};
  always_comb begin
    val_tag  = u.vtag;
    val_data = u.vsel == VS_ALU ? b : result;
    unique case (u.val)
      V_WRX: begin val_tag = xt; val_data = xp; end
      V_WRY: begin val_tag = yt; val_data = yp; end
      V_WRG: val_tag = xp[3:0];
      V_WRB: begin val_tag = cond ? 4'd2 : 4'd1; val_data = '0; end // 条件を true / false に
      default: ;
    endcase
  end
  always_comb begin
    d_req = 1'b0; d_we = 1'b0; d_size = 2'd2; d_addr = sum[31:0]; d_wdata = b;
    pend_next = P_NONE;
    if (half != H_NONE) begin
      d_req = 1'b1; d_we = half_we; d_addr = half_addr;
      unique case (half)
        H_ALL:   begin d_size = 2'd3; d_wdata = wp_q; end
        H_ZERO:  d_wdata = '0;
        H_HI:    d_wdata = {32'd0, wp_q[63:32]};
        default: d_wdata = {32'd0, wp_q[31:0]};
      endcase
      pend_next = half_we ? P_NONE : half == H_HI ? P_HI : half_y ? P_YP : P_XP;
    end else if (started && !wait_all && !halted && !error) begin
      if (is_mem) begin
        d_req = 1'b1;
        unique case (u.mem)
          M_LD8, M_ST8: d_size = 2'd0;
          M_LD16:       d_size = 2'd1;
          M_LD64, M_ST64: d_size = 2'd3;
          default:      d_size = 2'd2;
        endcase
        d_we = is_store;
        pend_next = is_store ? P_NONE : P_MEM;
      end else if (is_val) begin
        d_req = 1'b1; d_we = val_we; d_addr = val_addr;
        d_size  = val_we && !val_addr[2] ? 2'd3 : 2'd2;
        d_wdata = val_addr[2] ? {60'd0, val_tag} : {28'd0, val_tag, 32'd0};
        pend_next = val_we ? P_NONE : u.val == V_RDY ? P_YT : P_XT;
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      pend <= P_NONE; half <= H_NONE; low32 <= 1'b0; half_we <= 1'b0; half_y <= 1'b0; half_addr <= '0;
      {mem_ok, xt_ok, xp_ok, yt_ok, yp_ok} <= '0;
    end else begin
      if (d_valid)
        unique case (pend)
          P_MEM: mem_ok <= 1'b1;
          P_XT:  xt_ok <= 1'b1;
          P_XP:  xp_ok <= 1'b1;
          P_YT:  yt_ok <= 1'b1;
          P_YP:  yp_ok <= 1'b1;
          default: ;
        endcase
      if (d_req && d_ready) pend <= pend_next; else if (d_valid) pend <= P_NONE;
      if (half != H_NONE && d_ready) begin
        low32     <= half == H_LO;
        half      <= half == H_ZERO ? H_HI : half == H_HI ? H_LO : H_NONE;
        half_addr <= half_addr + 32'd4;
      end
      if (commit) begin
        if (is_mem && !is_store) mem_ok <= 1'b0;
        if (!squash && u.unit == U_SETX) {xt_ok, xp_ok} <= 2'b11;
        if (is_val) begin
          half <= !val_addr[2] ? H_ALL : val_we ? H_ZERO : H_HI; half_we <= val_we; half_y <= u.val == V_RDY;
          half_addr <= val_addr + (val_addr[2] && val_we ? 32'd4 : 32'd8);
          if (u.val == V_RDX) {xt_ok, xp_ok} <= 2'b00;
          if (u.val == V_RDY) {yt_ok, yp_ok} <= 2'b00;
        end
      end
    end
  always_ff @(posedge clk) begin
    if (d_valid)
      unique case (pend)
        P_MEM: mem_q <= d_rdata;
        P_XT:  xt_q <= d_rdata[3:0];
        P_XP:  xp_q <= payload;
        P_YT:  yt_q <= d_rdata[3:0];
        P_YP:  yp_q <= payload;
        P_HI:  hi_q <= d_rdata[31:0];
        default: ;
      endcase
    if (commit && is_val) wp_q <= val_data;
    if (commit && !squash && u.unit == U_SETX) begin xt_q <= u.vtag; xp_q <= result; end
  end

  // --- 書き込みと、いろいろな印
  assign con_valid = commit && !squash && u.unit == U_PUTC;
  assign con_data  = result[7:0];
  assign int_start = commit && !squash && u.unit == U_INT;
  always_ff @(posedge clk) if (commit && !squash && u.dst != 5'd0) rf[u.dst] <= result;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      base <= '0; fw <= 1'b1; bopz <= 1'b1; halted <= 1'b0; error <= 1'b0; err_code <= '0; ret1 <= '0; ret2 <= '0;
      opa <= '0; opb <= '0; opc <= '0; op_q <= '0; pc0 <= '0; pcn <= '0; int_busy <= 1'b0; int_q <= '0; int_err_q <= '0;
    end else begin
      if (d_req && d_ready && d_we && d_addr == BOP_ADDR) bopz <= d_wdata[31:0] == '0;
      if (int_done) begin int_busy <= 1'b0; int_q <= int_r; int_err_q <= int_err; end
      if (int_start) int_busy <= 1'b1;
      if (f_take) begin opa <= f_a; opb <= f_b; opc <= f_c; op_q <= f_op; pc0 <= f_pc; pcn <= f_pc_next; end
      if (commit) begin
        if (u.seq == Q_CALL && cond) begin ret1 <= upc + 11'd1; ret2 <= ret1; end
        if (u.seq == Q_RET && cond) ret1 <= ret2;
        if (!squash) begin
          if (u.dst == R_BASE[4:0]) base <= result;
          unique case (u.unit)
            U_SETFW: fw <= ltu;       // a - b < 0: irep が heap の下 (像の中) なら firmware
            U_HALT:  halted <= 1'b1;
            U_ERR:   begin error <= 1'b1; err_code <= {5'd0, op_q[6:0]}; end
            default: ;
          endcase
        end
      end
    end

  // --- メソッドの cache の読み書き
  assign mc_wd = '{v: 1'b1, cls: mc_cls, sym: mc_sym, val: a[31:0], found: b[31:3]};
  assign mc_kill = mc_clearing && (!mc_by_id || (mc_rd.v && mc_rd.sym == mc_sym));
  assign mc_we   = commit && !squash && u.unit == U_MC_FILL;
  logic [9:0] mc_ra, mc_clr_q;
  logic       mc_scan;             // mc_rd が mc_clr_q の行
  assign mc_ra = mc_clearing ? mc_clr : (commit && u.unit == U_MC_LOOK) ? mc_hash(a[31:0], b[15:0]) : mc_row;
  always_ff @(posedge clk) begin
    if (mc_we) mc_mem[mc_row] <= mc_wd;
    else if (mc_scan && mc_kill) mc_mem[mc_clr_q] <= '0;
    mc_rd <= mc_mem[mc_ra];
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      mc_clearing <= 1'b1; mc_by_id <= 1'b0; mc_clr <= '0; mc_clr_q <= '0; mc_scan <= 1'b0; mc_ok <= 1'b0; mc_row <= '0; mc_cls <= '0; mc_sym <= '0;
    end else begin
      mc_clr_q <= mc_clr;
      mc_scan  <= mc_clearing;
      if (mc_clearing) begin
        mc_clr <= mc_clr + 10'd1;
        if (mc_scan && mc_clr_q == 10'h3FF) begin mc_clearing <= 1'b0; mc_clr <= '0; mc_scan <= 1'b0; end
      end
      if (commit && !squash)
        unique case (u.unit)
          U_MC_LOOK: begin mc_cls <= a[31:3]; mc_sym <= b[15:0]; mc_row <= mc_hash(a[31:0], b[15:0]); mc_ok <= 1'b1; end
          U_MC_CLEAR: begin mc_clearing <= 1'b1; mc_by_id <= 1'b0; mc_ok <= 1'b0; end
          U_MC_CLEAR_ID: begin mc_clearing <= 1'b1; mc_by_id <= 1'b1; mc_sym <= a[15:0]; mc_ok <= 1'b0; end
          default: ;
        endcase
    end
endmodule
