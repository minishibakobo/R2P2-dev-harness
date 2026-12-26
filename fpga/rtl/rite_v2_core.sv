`timescale 1ns / 1ps
// v2 のコア: マイクロ命令で動く datapath (docs/superpowers/specs/2026-12-24-fpga-v2-core-microarch.md)。
// 手順は fpga/v2/ucode/*.rb、欄と番号は rite_v2_ucode_pkg (tools/fpga/v2/ucode.rb の生成物)。
//
// 1 cycle に 1 つのマイクロ命令: a と b を選び、演算し、dst へ書き、記憶と値の口へ 1 つずつ頼み、次の番地を決める。
// 使う物 (読みの結果、値、乗除の結果、次の命令) がまだなら、その cycle は何もせずに待つ。
//
// 組み合わせの道を短くする決まり:
// - 次のマイクロ命令は、条件が偽の時 (口 A) と真の時 (口 B) の 2 つを読んでおき、次の cycle の頭で選ぶ
// - 終わるか待つか (commit) は、演算の結果に依らない。取り消し (squash) は、値の口と dst と命令の取り出しの、受ける所にだけ効く
// - 記憶の番地は別の 32 bit の加算器 (agu)。記憶から今届いた物 (d_rdata) を同じ cycle に使えるのは、agu、書く物、論理の演算と写しだけ
//   (light)。足し算と shift は受けた後の mem_q を使うので、1 cycle 待つ
module rite_v2_core
  import rite_v2_ucode_pkg::*;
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
  input  logic        irq,         // 時刻の割り込みの頼み (受けるまで 1 のまま)
  output logic        irq_ack,     // 受けた。Ruby のフレームの、次の命令の手前で受ける (firmware の間は待つ)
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
  typedef struct packed {logic [12:0] tg; logic fw; logic own;} card_t;
  // --- マイクロ命令の記憶 (BSRAM、同期読み、読みの口 2 つ)
  logic [UW-1:0] urom [0:UDEPTH-1];
  initial $readmemh(UCODE, urom);
  logic [11:0] ua, ub, upc_a, upc_b, upc;
  uop_t       ucode_a, ucode_b, u;
  logic       sel, sel_q, commit, started;
  always_ff @(posedge clk)
    if (commit || !started) begin ucode_a <= urom[ua]; ucode_b <= urom[ub]; end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin started <= 1'b0; sel_q <= 1'b0; upc_a <= '0; upc_b <= '0; end
    else begin
      started <= 1'b1;
      if (commit) begin sel_q <= sel; upc_a <= ua; upc_b <= ub; end
    end
  assign u   = sel_q ? ucode_b : ucode_a;
  assign upc = sel_q ? upc_b : upc_a;

  // --- 作業のレジスタ。回路がいつも見る物は写しを持つ
  logic [23:0] base, base_rel, stbase, wsize;
  logic [31:0] ci, heap; // base_rel は base - stbase
  logic [15:0] sym;
  logic        base_new;                                // base_rel がまだ古い
  logic        fw, bopz;
  logic [31:0] ctx;
  logic [63:0] rf_wd;                                    // レジスタへ書く物: 演算の結果か、枠の控え
  logic        own, card_hit, card_fresh;                // 枠の控え (下)
  card_t       card;
  logic [23:0] card_to;                                 // 控えの戻り先
  logic [15:0] count;                                   // くり返しの残り (unit count と条件 more)
  logic        look;                                    // task の切り替えの印 (mrb->task.switching、context の STOPPED) が、最後に見た後で変わったかもしれない
  logic [63:0] ra, rb, result;
  rite_v2_rf rf (.clk, .we(commit && u.dst != 5'd0), .wa(u.dst), .wd(rf_wd), .aa(u.a[4:0]), .ab(u.b[4:0]), .qa(ra), .qb(rb));

  // --- 命令の取り出し
  logic        f_valid, f_take, f_jump;
  logic [31:0] f_pc, f_pc_next, agu;
  logic [7:0]  f_op, op_q;
  logic [23:0] f_a, opa;
  logic [15:0] f_b, f_c, opb, opc, opc1; // opc1 は opc + 1
  logic [31:0] pc0, pcn;          // 走っている命令の pc と、その次
  rite_v2_fetch fetch (.clk, .rst_n, .take(f_take), .jump(f_jump), .target(u.unit == U_BACK ? {8'd0, card_to} : agu), .valid(f_valid), .pc(f_pc), .pc_next(f_pc_next),
                       .op(f_op), .a(f_a), .b(f_b), .c(f_c), .i_req, .i_addr, .i_ready, .i_valid, .i_data);

  // --- 値の口 (stack の窓)
  logic        w_ready, w_idle, w_op, w_we, w_flush, w_setx, x_ready, y_ready;
  logic [23:0] w_rel;
  logic [3:0]  w_tag, xt, yt;
  logic [63:0] w_data, xp, yp;
  logic        w_port, w_req, w_dwe;
  logic [31:0] w_addr;
  logic [63:0] w_wdata;
  logic        squash;
  typedef enum logic [1:0] {P_NONE, P_MEM, P_WIN} pend_t;
  pend_t       pend;
  rite_v2_window window (.clk, .rst_n, .stbase, .size(wsize), .op_ready(w_ready), .idle(w_idle), .op_valid(w_op), .op_we(w_we), .op_y(u.val == V_RDY),
                         .op_rel(w_rel), .op_kill(squash), .op_tag(w_tag), .op_data(w_data), .flush(w_flush), .op_set(w_setx),
                         .x_ready, .y_ready, .xt, .yt, .xp, .yp, .port(w_port), .d_req(w_req), .d_we(w_dwe), .d_addr(w_addr),
                         .d_wdata(w_wdata), .d_ready, .d_valid(d_valid && pend == P_WIN), .d_rdata);

  // --- 読みの結果
  logic [63:0] mem_q, mem_l;      // mem_l は今届いた物も
  logic        mem_ok, mem_now;
  assign mem_now = d_valid && pend == P_MEM;
  assign mem_l   = mem_now ? d_rdata : mem_q;

  // --- 乗除
  logic        int_start, int_busy;
  logic [63:0] int_q;
  logic [1:0]  int_err;
  rite_v2_int alu_int (.clk, .rst_n, .start(int_start), .op(u.imm[1:0]), .a(xp), .b(yp), .busy(int_busy), .q(int_q), .err(int_err));

  // --- メソッドの cache: 1,024 行、直接写像。鍵は {クラス、シンボル}、中身は {メソッド表の値 (下 3 bit は印), 見つかったクラス}
  typedef struct packed {logic v; logic [28:0] cls; logic [15:0] sym; logic [31:0] val; logic [28:0] found;} mc_t;
  (* no_rw_check *) mc_t mc_mem [0:1023];
  mc_t         mc_rd, mc_wd;
  logic [28:0] mc_cls;
  logic [15:0] mc_sym;
  logic [9:0]  mc_row, mc_clr;
  logic        mc_we, mc_clearing, mc_hit, mc_by_id, mc_kill;
  function automatic logic [9:0] mc_hash(input logic [31:0] cls, input logic [15:0] s);
    mc_hash = cls[15:6] ^ s[9:0] ^ {4'd0, s[15:10]} ^ {2'd0, cls[23:16]};
  endfunction
  assign mc_hit = mc_rd.v && mc_rd.cls == mc_cls && mc_rd.sym == mc_sym;

  // --- 名前 → primitive の番号 (1,024 行、直接写像)。起動の時にマイクロ命令が像の表から入れる。
  // 名前の番号は名前の hash。行は、その [13:4] に残りの 6 bit (タグ) を回して xor した物で、重ならない回し方をアセンブラが選ぶ (ucode.rb の pt_mix、-1 は使わない)
  typedef struct packed {logic v; logic [5:0] tg; logic [6:0] num;} pt_t;
  (* no_rw_check *) pt_t pt_mem [0:1023];
  pt_t         pt_rd;
  logic [15:0] pt_sym;
  logic        pt_hit;
  initial for (int i = 0; i < 1024; i++) pt_mem[i] = '0;
  function automatic logic [9:0] pt_turn(input logic [15:0] s, input int by);
    logic [9:0] t;
    t = {4'd0, s[15:14], s[3:0]};
    pt_turn = by < 0 ? 10'd0 : (t << by) | (t >> (10 - by));
  endfunction
  function automatic logic [9:0] pt_row(input logic [15:0] s);
    pt_row = s[13:4] ^ pt_turn(s, PT_MIX0) ^ pt_turn(s, PT_MIX1) ^ pt_turn(s, PT_MIX2) ^ pt_turn(s, PT_MIX3);
  endfunction
  assign pt_hit = pt_rd.v && pt_rd.tg == {pt_sym[15:14], pt_sym[3:0]};

  // --- operand。a_l / b_l は今届いた読みの結果も使う方
  logic [63:0] a, b, a_l, b_l, imm;
  assign imm = {{52{u.imm[11]}}, u.imm};
  function automatic logic [63:0] pick(input logic [5:0] s, input logic [63:0] r, input logic [63:0] m, input logic [63:0] used);
    pick = r;
    unique case (s)
      S_MEM:      if (used[S_MEM]) pick = m;
      S_MEML:     if (used[S_MEML]) pick = {32'd0, m[31:0]};
      S_MEMH:     if (used[S_MEMH]) pick = {32'd0, m[63:32]};
      S_XT:       if (used[S_XT]) pick = {60'd0, xt};
      S_XP:       if (used[S_XP]) pick = xp;
      S_YT:       if (used[S_YT]) pick = {60'd0, yt};
      S_YP:       if (used[S_YP]) pick = yp;
      S_OPA:      if (used[S_OPA]) pick = {40'd0, opa};
      S_OPB:      if (used[S_OPB]) pick = {48'd0, opb};
      S_OPC:      if (used[S_OPC]) pick = {48'd0, opc};
      S_A16:      if (used[S_A16]) pick = {36'd0, opa, 4'd0};
      S_B16:      if (used[S_B16]) pick = {44'd0, opb, 4'd0};
      S_CN:       if (used[S_CN]) pick = {32'd0, opc[7:0], 24'd0};
      S_SB:       if (used[S_SB]) pick = {{48{opb[15]}}, opb};
      S_SA:       if (used[S_SA]) pick = {{48{opa[15]}}, opa[15:0]};
      S_SBC:      if (used[S_SBC]) pick = {{32{opb[15]}}, opb, opc};
      S_PCN:      if (used[S_PCN]) pick = {32'd0, pcn};
      S_PC0:      if (used[S_PC0]) pick = {32'd0, pc0};
      S_INT_Q:    if (used[S_INT_Q]) pick = int_q;
      S_MC_VAL:   if (used[S_MC_VAL]) pick = {32'd0, mc_rd.val};
      S_MC_PROC:  if (used[S_MC_PROC]) pick = {32'd0, mc_rd.val[31:3], 3'd0};
      S_MC_FOUND: if (used[S_MC_FOUND]) pick = {32'd0, mc_rd.found, 3'd0};
      S_OPNUM:    if (used[S_OPNUM]) pick = {56'd0, op_q};
      S_B4:       if (used[S_B4]) pick = {46'd0, opb, 2'd0};
      S_K:        if (used[S_K]) pick = const_at(u.imm[5:0]);
      S_IMM:      if (used[S_IMM]) pick = imm;
      S_IMG:      if (used[S_IMG]) pick = {51'd0, 1'b1, u.imm};
      default: ;
    endcase
  endfunction
  assign a   = pick(u.a, ra, mem_q, USED_A);
  assign b   = pick(u.b, rb, mem_q, USED_B);
  logic a_mem, b_mem;
  assign a_mem = u.a inside {S_MEM, S_MEML, S_MEMH};
  assign b_mem = u.b inside {S_MEM, S_MEML, S_MEMH};
  assign a_l = (a_mem && mem_now) ? (u.a == S_MEMH ? {32'd0, d_rdata[63:32]} : {u.a == S_MEML ? 32'd0 : d_rdata[63:32], d_rdata[31:0]}) : a;
  assign b_l = (b_mem && mem_now) ? (u.b == S_MEMH ? {32'd0, d_rdata[63:32]} : {u.b == S_MEML ? 32'd0 : d_rdata[63:32], d_rdata[31:0]}) : b;
  function automatic logic waits(input logic [5:0] s);
    unique case (s)
      S_MEM, S_MEML, S_MEMH: waits = !mem_ok && !(u.light && mem_now);
      S_XT, S_XP:            waits = !x_ready;
      S_YT, S_YP:            waits = !y_ready;
      S_INT_Q:               waits = int_busy;
      default:               waits = 1'b0;
    endcase
  endfunction

  // --- 演算
  logic        do_sub;
  logic [63:0] sum, bs;
  logic [64:0] add65;
  logic        z, ltu, lts, ovf;
  assign do_sub = u.op == O_SUB;
  assign bs     = do_sub ? ~b : b;
  assign add65  = {1'b0, a} + {1'b0, bs} + {64'd0, do_sub};
  assign sum    = add65[63:0];
  assign ltu    = !add65[64];       // 引いた時だけ
  assign lts    = (a[63] != b[63]) ? a[63] : sum[63];
  assign ovf    = (a[63] == (b[63] ^ do_sub)) && sum[63] != a[63];
  // shift: 右へ回して、下の keep 個 (shl は上の残り) だけを残す。ほかは 0 か、sar なら符号
  logic [5:0]  rot, lead;
  logic [6:0]  keep;
  logic [63:0] turned, low;
  logic [7:0]  low8;                // keep の下 3 bit より下
  logic        big, left, fill;
  assign big    = |b[63:6];
  assign left   = u.op == O_SHL;
  assign fill   = u.op == O_SAR && a[63];
  assign rot    = u.op == O_BFX ? u.imm[5:0] : left ? -b[5:0] : b[5:0];
  assign keep   = u.op == O_BFX ? {1'b0, u.imm[11:6]} : left ? {big, b[5:0]} : big ? 7'd0 : 7'd64 - {1'b0, b[5:0]};
  assign turned = 64'({a, a} >> rot);
  always_comb begin
    for (int i = 0; i < 8; i++) low8[i] = keep[2:0] > 3'(i);
    for (int i = 0; i < 8; i++) low[8*i +: 8] = keep[6:3] > 4'(i) ? 8'hFF : keep[6:3] == 4'(i) ? low8 : 8'h00;
  end
  logic [63:0] shifted;
  always_comb for (int i = 0; i < 64; i++) shifted[i] = (low[i] != left) ? turned[i] : fill;
  always_comb begin
    lead = 6'd32;
    for (int i = 0; i < 32; i++) if (a[i]) lead = 6'(31 - i);
  end
  logic [15:0] iv_at;
  assign iv_at = a_l[15:0] & (b_l[15:0] - 16'd1);
  logic [63:0] logical;
  assign logical = u.op == O_AND ? a_l & b_l : u.op == O_OR ? a_l | b_l : u.op == O_XOR ? a_l ^ b_l : a_l; // ほかは O_MOV
  logic [63:0] unsummed;            // 足し算でない結果
  assign result = (u.op == O_ADD || u.op == O_SUB) ? sum : unsummed;
  always_comb
    unique case (u.op)
      O_SHL, O_SHR, O_SAR, O_BFX: unsummed = shifted;
      O_CLZ:        unsummed = {58'd0, lead};
      O_IVROW:      unsummed = {43'd0, {1'd0, iv_at, 4'd0} + {2'd0, iv_at, 3'd0}};
      default:      unsummed = logical;
    endcase
  assign z = result == '0;

  // --- 条件。値の tag から決まる物 (cond_t) は、命令の取り出しの行き先を変えられる
  logic cond, cond_t, wait_c, x_int, y_int, x_falsy, plain;
  assign x_int   = xt == 4'd3;
  assign y_int   = yt == 4'd3;
  assign x_falsy = xt == 4'd0 || xt == 4'd1;
  assign plain   = fw || bopz;      // 整数の演算が再定義されていない
  always_comb begin
    cond_t = 1'b1;
    unique case (u.cond)
      C_XFALSY:  cond_t = x_falsy;
      C_XTRUTHY: cond_t = !x_falsy;
      C_XNIL:    cond_t = xt == 4'd0;
      C_XNNIL:   cond_t = xt != 4'd0;
      C_XOBJ:    cond_t = xt == 4'd7;
      C_XNOBJ:   cond_t = xt != 4'd7;
      default: ;
    endcase
    unique case (u.cond)
      C_Z:        cond = z;
      C_NZ:       cond = !z;
      C_NEG:      cond = result[63];
      C_NNEG:     cond = !result[63];
      C_LTU:      cond = ltu;
      C_GEU:      cond = !ltu;
      C_LTS:      cond = lts;
      C_GES:      cond = !lts;
      C_MCMISS:   cond = !mc_hit;
      C_MCODD:    cond = !mc_hit || mc_rd.val[1:0] != 2'd0;
      C_FW:       cond = fw;
      C_NFW:      cond = !fw;
      C_BADINT:   cond = !x_int || !y_int || !plain;
      C_XBADINT:  cond = !x_int || !plain;
      C_BADADD, C_XBADADD: cond = cond_d;
      C_INT_ERR:  cond = int_err != 2'd0;
      C_CBIG:     cond = opc >= 16'd15;
      C_PRIM:     cond = pt_hit;
      C_LOOK:     cond = !fw && look;
      C_MORE:     cond = count != 16'd1;
      C_NOCARD:   cond = !(own && card_hit);
      C_NOIV:     cond = a_l[7:0] < TT_IV_LO[7:0] || a_l[7:0] > TT_IV_HI[7:0];
      default:    cond = cond_t;
    endcase
    unique case (u.cond)
      C_BADINT, C_BADADD:   wait_c = !x_ready || !y_ready;
      C_XBADINT, C_XBADADD, C_XFALSY, C_XTRUTHY, C_XNIL, C_XNNIL, C_XOBJ, C_XNOBJ: wait_c = !x_ready;
      C_INT_ERR:            wait_c = int_busy;
      C_NOCARD:             wait_c = !card_fresh;
      default:              wait_c = 1'b0;
    endcase
  end

  // --- 次の番地
  logic [11:0] ret1, ret2;         // 手順の戻り先 (2 段)
  logic        next_insn, irq_now, enter, is_mem, is_val, go;
  // JMPD の条件は、整数の足し引きができない時だけ
  logic        cond_d;
  assign cond_d    = !x_int || (u.cond == C_BADADD && !y_int) || !plain || ovf;
  assign squash    = (u.seq == Q_JMPD && cond_d) || (u.seq == Q_JMPQ && cond_t);
  assign next_insn = u.seq == Q_DONE || u.seq == Q_JMPD; // 口 A は次の mruby の命令か、割り込みの手順
  assign irq_now   = irq && !fw;
  assign ua  = !started ? '0 : next_insn ? (irq_now ? IRQ_ENTRY : op_entry(f_op[6:0])) : upc + 12'd1;
  assign ub  = u.seq == Q_RET ? ret1 : u.seq == Q_TABLE ? prim_entry(pt_rd.num) : u.target;
  assign sel = u.seq != Q_NEXT && u.seq != Q_DONE && cond;
  // x の tag を見て飛ぶ時は、その読みを出さない (x が物でなければ、番地はごみ)
  assign is_mem = u.mem != M_NONE && !(u.seq == Q_JMP && u.cond >= C_XFALSY && cond_t);
  assign is_val = u.val != V_NONE;
  always_comb begin
    go = started && !halted && !error && !mc_clearing && !waits(u.a) && !waits(u.b) && !wait_c;
    if ((u.val == V_WRX || u.val == V_WRG) && !x_ready) go = 1'b0;
    if (u.val == V_WRY && !y_ready) go = 1'b0;
    if (is_val && (!w_ready || (base_new && u.vsel != VS_ALU))) go = 1'b0;
    if (next_insn && !f_valid) go = 1'b0;
    unique case (u.unit)
      U_SETPC, U_BACK: if (!i_ready) go = 1'b0;
      U_INT:   if (int_busy || !x_ready || !y_ready) go = 1'b0;
      U_SETX:  if (!w_ready) go = 1'b0;
      U_FLUSH: if (!w_idle) go = 1'b0;
      U_TAKE:  if (!f_valid) go = 1'b0;
      default: ;
    endcase
  end
  assign commit      = go && (!is_mem || (d_ready && !w_port));
  assign enter       = commit && next_insn && !(u.seq == Q_JMPD && cond_d);
  assign f_take      = (enter && !irq_now) || (commit && u.unit == U_TAKE);
  assign irq_ack     = enter && irq_now;
  assign f_jump      = commit && u.unit inside {U_SETPC, U_BACK} && !(u.seq == Q_JMPQ && cond_t);
  assign trace_valid = enter && !irq_now;
  assign trace_pc    = f_pc;
  assign trace_ci    = ci;

  // --- 記憶へ出す。番地は a + b、書きは a + imm、ci からの物は ci + imm
  logic        by_ci, is_store;
  logic [31:0] off;
  assign by_ci    = u.mem inside {M_LDC, M_LDC8, M_LDC32, M_STC, M_STC32};
  assign is_store = u.mem inside {M_ST8, M_ST32, M_ST64, M_STC, M_STC32};
  assign off      = (u.a == S_K || u.b == S_K || u.a == S_IMG || u.b == S_IMG) ? '0 : imm[31:0];
  assign agu      = {5'd0, (by_ci ? ci[26:0] : a_l[26:0]) + ((by_ci || is_store) ? off[26:0] : b_l[26:0])}; // 装置の番地 (MMIO_BASE から) も、そのまま記憶の側へ出す
  always_comb begin
    d_req = go && is_mem; d_we = is_store; d_addr = agu; d_wdata = u.mem == M_STC ? {a_l[31:0], b_l[31:0]} : b_l;
    unique case (u.mem)
      M_LD8, M_ST8, M_LDC8:         d_size = 2'd0;
      M_LD16:                       d_size = 2'd1;
      M_LD64, M_ST64, M_LDC, M_STC: d_size = 2'd3;
      default:                      d_size = 2'd2;
    endcase
    if (w_port) begin d_req = w_req; d_we = w_dwe; d_size = 2'd3; d_addr = w_addr; d_wdata = w_wdata; end
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin pend <= P_NONE; mem_ok <= 1'b0; end
    else begin
      if (mem_now) mem_ok <= 1'b1;
      if (d_req && d_ready) pend <= d_we ? P_NONE : w_port ? P_WIN : P_MEM; else if (d_valid) pend <= P_NONE;
      if (commit && is_mem && !is_store) mem_ok <= 1'b0;
    end
  always_ff @(posedge clk) mem_q <= mem_l;

  // --- 値の口へ出す。番地は stbase からのバイト: 今のフレームの R[...] か、a + b (書きは a + imm)
  logic        val_alu;
  logic [23:0] v1, v2, v3, vs, vc;   // 番地は 24 bit (記憶は 8 MB)
  assign val_alu = u.vsel == VS_ALU;
  always_comb begin
    v1 = base_rel; v2 = {opa[19:0], 4'd0}; v3 = '0;
    unique case (u.vsel)
      VS_A1:   v3 = 24'd16;
      VS_A2:   v3 = 24'd32;
      VS_N1:   v3 = {4'd0, opc1, 4'd0};
      VS_B:    v2 = {4'd0, opb, 4'd0};
      VS_B1:   begin v2 = {4'd0, opb, 4'd0}; v3 = 24'd16; end
      VS_SELF: v2 = '0;
      VS_ALU:  begin v1 = a_l[23:0]; v2 = u.val inside {V_WRT, V_WRB, V_WRG} ? off[23:0] : b_l[23:0]; v3 = ~stbase; end
      default: ;
    endcase
  end
  assign vs    = v1 ^ v2 ^ v3;
  assign vc    = {(v1[22:0] & v2[22:0]) | (v1[22:0] & v3[22:0]) | (v2[22:0] & v3[22:0]), val_alu}; // ~stbase + 1
  assign w_rel = vs + vc;
  assign w_op    = commit && (is_val || u.unit == U_SETX);
  assign w_we    = u.val inside {V_WRX, V_WRY, V_WRT, V_WRB, V_WRG};
  assign w_flush = commit && u.unit == U_FLUSH;
  assign w_setx  = u.unit == U_SETX;
  always_comb begin
    w_tag  = {1'b0, u.vtag};
    w_data = u.vtag < 3'd3 ? '0 : val_alu ? b_l : result; // nil、false、true の中身は 0
    unique case (u.val)
      V_WRX: begin w_tag = xt; w_data = xp; end
      V_WRY: begin w_tag = yt; w_data = yp; end
      V_WRG: begin w_tag = xp[3:0]; w_data = b_l; end
      V_WRB: begin w_tag = cond ? 4'd2 : 4'd1; w_data = '0; end // 条件を true / false に
      default: ;
    endcase
  end

  // --- 書き込みと、いろいろな印
  assign con_valid = commit && u.unit == U_PUTC;
  assign con_data  = result[7:0];
  assign int_start = commit && u.unit == U_INT;
  always_ff @(posedge clk) begin
    base_rel <= base - stbase;
    if (commit)
      unique case (u.dst)
        R_CI[4:0]:     ci     <= result[31:0];
        R_BASE[4:0]:   base   <= rf_wd[23:0];
        R_STBASE[4:0]: stbase <= result[23:0];
        R_HEAP[4:0]:   heap   <= result[31:0];
        R_CTX[4:0]:    ctx    <= result[31:0];
        R_SYM[4:0]:    sym    <= result[15:0];
        default: ;
      endcase
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      fw <= 1'b1; bopz <= 1'b1; halted <= 1'b0; error <= 1'b0; err_code <= '0; ret1 <= '0; ret2 <= '0; base_new <= 1'b0; wsize <= '0; look <= 1'b1; count <= '0;
      opa <= '0; opb <= '0; opc <= '0; opc1 <= '0; op_q <= '0; pc0 <= '0; pcn <= '0;
    end else begin
      base_new <= commit && (u.dst == R_BASE[4:0] || u.dst == R_STBASE[4:0]);
      if (commit && u.unit == U_COUNT) count <= result[15:0]; else if (commit && u.cond == C_MORE) count <= count - 16'd1;
      if (commit && u.unit == U_CALM) look <= 1'b0;
      if ((commit && u.dst == R_CTX[4:0]) || (d_req && d_ready && d_we && (d_addr == SWITCHING || d_addr == ctx + CTX_STATUS))) look <= 1'b1;
      if (d_req && d_ready && d_we && d_addr == BOP_ADDR) bopz <= d_wdata[31:0] == '0;
      if (f_take || irq_ack) begin opa <= f_a; opb <= f_b; opc <= f_c; opc1 <= f_c + 16'd1; op_q <= f_op; pc0 <= f_pc; pcn <= f_pc_next; end
      if (commit) begin
        if (u.seq == Q_CALL && cond) begin ret1 <= upc + 12'd1; ret2 <= ret1; end
        if (u.seq == Q_RET && cond) ret1 <= ret2;
        unique case (u.unit)
          U_SETFW: fw <= a_l[31:0] < heap; // irep が heap の下 (像の中) なら firmware
          U_BACK:  fw <= card.fw;
          U_WSIZE: wsize <= result[23:0];
          U_HALT:  halted <= 1'b1;
          U_ERR:   begin error <= 1'b1; err_code <= {5'd0, op_q[6:0]}; end
          default: ;
        endcase
      end
    end

  // --- 枠の控え: 枠のレジスタ (base、proc、irep、syms) は、書くたびに 16 段の表の今の枠の行にも書く。呼ぶ時 (unit card、ci を進めるマイクロ命令) に
  // 戻り先と印を足して行を有効にし、戻る時 (unit back) は 1 cycle で前の行へ飛び、レジスタへは続くマイクロ命令の空いた書きの口で移す (unit fill、dst の物)。
  // 戻り先と印の行 (card_mem) は、呼ばれた側の ci の [9:6] で引き、鍵はその上 (引き算が要らない)。枠のレジスタの行は、その枠の ci の [9:6]。
  // 枠は 64 バイトごとに並ぶが、並びの始まりは 64 の倍数とは限らない (下の 6 bit は並びの中で同じ)。
  // 書きの見張りは今の並びの下の 6 bit で数えるので、並びが替われば (context を替えた、並びを広げて動かした) 全部捨てる。
  // own は、走っている枠が普通の形 (env も続きも置き場所の指定も無い) だという印: 積んだ時に、演算の結果が 0 なら立て (unit plain)、その枠へ、戻り先と引数の数 (戻り方に関わらない) のほかを書くか、
  // ci が替われば落とす。控えを使わずに戻った時 (unit pop) は、戻った先の印だけを控えから取る
  card_t       card_mem [0:15], card_rd;
  logic [12:0] card_tag [0:15];     // 書きを見張る側の鍵の写し
  logic [15:0] card_v;
  logic [3:0]  st_row;              // 書いた枠が呼んだ側である行
  logic [23:0] card_base [0:15], card_proc [0:15], card_irep [0:15], card_syms [0:15], card_pc [0:15], card_reg;
  assign card_reg = u.dst == R_BASE[4:0] ? card_base[ci[9:6]] : u.dst == R_PROC[4:0] ? card_proc[ci[9:6]] : u.dst == R_IREP[4:0] ? card_irep[ci[9:6]] : card_syms[ci[9:6]];
  assign rf_wd    = u.unit == U_FILL ? {40'd0, card_reg} : result;
  logic [22:0] st_at, st_rel;       // 前の cycle の書きと、その番地を枠の並びの始まりから数えた物
  logic        st_mem, st_q, st_word, st_byte, st_kill, st_own, card_we, card_moved, pc_we;
  assign card_rd    = card_mem[ci[9:6]];
  assign st_row     = st_rel[9:6] + 4'd1;
  assign pc_we      = commit && u.mem == M_STC32 && u.imm == 12'(CI_PC_AT); // 呼ぶ道はどれも、ci を進める前に戻り先を今の枠へ書く。行が別の枠の控えだったとしても、今の枠に入った時 (base を書いた時) に無効になっている
  assign card_we    = commit && u.unit == U_CARD;
  assign card_moved = commit && (u.dst == R_CTX[4:0] || (u.dst == R_CI[4:0] && result[5:0] != ci[5:0]));
  assign st_mem     = d_req && d_ready && d_we && d_addr[26:23] == '0;
  assign st_rel     = st_at - {17'd0, ci[5:0]};
  assign st_kill    = st_q && card_v[st_row] && card_tag[st_rel[9:6]] == st_rel[22:10];
  assign st_own     = st_q && st_rel[22:6] == ci[22:6] && !(st_word ? st_rel[5:0] inside {CI_PC_AT, CI_ARGC_AT} : st_byte && st_rel[5:0] == CI_N_AT);
  always_ff @(posedge clk) begin
    if (commit && u.dst == R_BASE[4:0]) card_base[ci[9:6]] <= rf_wd[23:0];
    if (commit && u.dst == R_PROC[4:0]) card_proc[ci[9:6]] <= rf_wd[23:0];
    if (commit && u.dst == R_IREP[4:0]) card_irep[ci[9:6]] <= rf_wd[23:0];
    if (commit && u.dst == R_SYMS[4:0]) card_syms[ci[9:6]] <= rf_wd[23:0];
    if (card_we) begin
      card_mem[result[9:6]] <= '{tg: result[22:10], fw: fw, own: own && !st_own};
      card_tag[ci[9:6]] <= ci[22:10];
    end
    if (pc_we) card_pc[ci[9:6] + 4'd1] <= b_l[23:0];
    card <= card_rd;
    card_to <= card_pc[ci[9:6]];
    st_at <= d_addr[22:0]; st_word <= d_size == 2'd2; st_byte <= d_size == 2'd0;
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin card_v <= '0; card_hit <= 1'b0; card_fresh <= 1'b0; own <= 1'b0; st_q <= 1'b0; end
    else begin
      st_q <= st_mem && u.unit != U_PLAIN; // 積み終わりの書きは、普通の形を作る物
      if (st_kill) card_v[st_row] <= 1'b0;
      if (card_we) card_v[result[9:6]] <= 1'b1;
      // 枠のレジスタの行を書き直したら、その行へ戻る控えは使えない (16 段より深い枠が同じ行に入った時も)
      if (commit && (u.dst == R_BASE[4:0] || u.dst == R_PROC[4:0])) card_v[ci[9:6] + 4'd1] <= 1'b0;
      if (card_moved) card_v <= '0;
      card_hit   <= card_v[ci[9:6]] && card_rd.tg == ci[22:10];
      card_fresh <= !(card_we || st_mem || st_q || (commit && (u.dst == R_CI[4:0] || u.dst == R_CTX[4:0])));
      if (commit && u.unit == U_PLAIN) own <= z;
      else if (commit && u.unit == U_BACK) own <= card.own;
      else if (commit && u.unit == U_POP) own <= card_hit && card.own; // ここまでに読みが続くので、card_hit は決着している (tb が見る)
      else if (st_own || (commit && u.dst == R_CI[4:0])) own <= 1'b0;
    end

  // --- メソッドの cache の読み書き
  assign mc_wd = '{v: 1'b1, cls: mc_cls, sym: mc_sym, val: a[31:0], found: b[31:3]};
  assign mc_kill = mc_clearing && (!mc_by_id || (mc_rd.v && mc_rd.sym == mc_sym));
  assign mc_we   = commit && u.unit == U_MC_FILL;
  logic [9:0] mc_ra, mc_clr_q;
  logic       mc_scan;             // mc_rd が mc_clr_q の行
  // 引く時は commit を待たずに番地を出す: 待っている間に読んだ行は使わない (mc_look のマイクロ命令は mc_* を読まない)
  assign mc_ra = mc_clearing ? mc_clr : u.unit == U_MC_LOOK ? mc_hash(a_l[31:0], sym) : mc_row;
  always_ff @(posedge clk) begin
    if (mc_we) mc_mem[mc_row] <= mc_wd;
    else if (mc_scan && mc_kill) mc_mem[mc_clr_q] <= '0;
    mc_rd <= mc_mem[mc_ra];
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      mc_clearing <= 1'b1; mc_by_id <= 1'b0; mc_clr <= '0; mc_clr_q <= '0; mc_scan <= 1'b0; mc_row <= '0; mc_cls <= '0; mc_sym <= '0;
    end else begin
      mc_clr_q <= mc_clr;
      mc_scan  <= mc_clearing;
      if (mc_clearing) begin
        mc_clr <= mc_clr + 10'd1;
        if (mc_scan && mc_clr_q == 10'h3FF) begin mc_clearing <= 1'b0; mc_clr <= '0; mc_scan <= 1'b0; end
      end
      if (commit)
        unique case (u.unit)
          U_MC_LOOK: begin mc_cls <= a_l[31:3]; mc_sym <= sym; mc_row <= mc_hash(a_l[31:0], sym); end
          U_MC_CLEAR: begin mc_clearing <= 1'b1; mc_by_id <= 1'b0; end
          U_MC_CLEAR_ID: begin mc_clearing <= 1'b1; mc_by_id <= 1'b1; mc_sym <= a_l[15:0]; end
          default: ;
        endcase
    end

  // --- primitive の表の読み書き
  always_ff @(posedge clk) begin
    if (commit && u.unit == U_PT_FILL) pt_mem[pt_row(a[15:0])] <= '{v: 1'b1, tg: {a[15:14], a[3:0]}, num: b[6:0]};
    if (commit && u.unit == U_PT_LOOK) begin pt_rd <= pt_mem[pt_row(a_l[15:0])]; pt_sym <= a_l[15:0]; end
  end
endmodule

// 作業のレジスタ: 64 bit × 32、読み 2 つ (組み合わせ) と書き 1 つ。Gowin では分散 RAM に入る
/* verilator lint_off DECLFILENAME */
module rite_v2_rf (
/* verilator lint_on DECLFILENAME */
  input  logic        clk,
  input  logic        we,
  input  logic [4:0]  wa,
  input  logic [63:0] wd,
  input  logic [4:0]  aa,
  input  logic [4:0]  ab,
  output logic [63:0] qa,
  output logic [63:0] qb
);
  logic [63:0] mem [0:31];
  assign qa = mem[aa];
  assign qb = mem[ab];
  always_ff @(posedge clk) if (we) mem[wa] <= wd;
endmodule
