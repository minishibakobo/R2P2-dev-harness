`timescale 1ns / 1ps
// データの cache: 8 KB、2 way、1 行 16 バイト (256 組)、書き戻し。行を 32 バイトにしても外れの数は変わらず、転送が倍になる
//
// 受けた (req && ready) 次の cycle に、当たれば resp_valid (読みは rdata)。毎 cycle 1 つ受けられる。例外は、前の書きと同じ 64 bit か、
// 札を書く組をすぐ次に読む時で、受けた後に 1 cycle 読み直す (stale。記憶の同じ番地の読みと書きが重なった読みは使わない)。
// ready は番地に依らない: 番地はコアの加算器のすぐ後で、ready はコアの止める条件に入るので、つなぐと一番深い道になる
// 外れたら、読みの要求をすぐ出し、最初の語が来るまで (上流の待ちで 8 cycle 以上) の間に追い出す行を wbuf へ写す。書き戻しは読みの後ろで走る。
// 番地は大きさに揃っていること (揃わない 64 bit は呼ぶ側が 32 bit 2 つに分ける)。並びは big endian
module rite_dcache (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        req,
  input  logic        we,
  input  logic [1:0]  size,        // 0: 8 bit、1: 16、2: 32、3: 64
  input  logic [22:0] addr,
  input  logic [63:0] wdata,       // 下に寄せる
  output logic        ready,
  output logic        resp_valid,
  output logic [63:0] rdata,       // 下に寄せる (上は 0)
  input  logic        flush,       // 1 cycle。変わった行を全部書き戻す (行は残る)。終わるまで ready が落ちる
  output logic        flushing,
  output logic        rd_req,
  input  logic        rd_gnt,
  output logic [22:4] rd_line,
  input  logic        rd_valid,
  input  logic [1:0]  rd_idx,
  input  logic [31:0] rd_data,
  input  logic        rd_done,
  output logic        wb_we,
  output logic        wb_idx,
  output logic [63:0] wb_data,
  output logic        wb_go,
  output logic [22:4] wb_line,
  input  logic        wb_busy
);
  typedef enum logic [3:0] {S_CLEAR, S_RUN, S_MISS, S_REPLAY, S_FL_READ, S_FL_CHECK, S_FL_EVICT, S_FL_WAIT} state_t;
  typedef struct packed {logic v; logic d; logic [10:0] t;} tag_t;
  typedef struct packed {logic lru; tag_t w1; tag_t w0;} row_t; // lru: 次に追い出す way

  state_t      state;
  logic [7:0]  clr;                 // S_CLEAR と flush の組
  logic        fl_way, flush_q;
  // S1 (受けた物)
  logic        s1_v, s1_we, stale;
  logic [1:0]  s1_size;
  logic [22:0] s1_a;
  logic [63:0] s1_wd;
  // 外れの間
  logic        vway, granted, filled;
  logic        ev_need;             // 追い出しが残っている
  logic [1:0]  ev_n;                // 0〜1 は読みの番地、1〜2 の cycle に前の番地の中身を wbuf へ
  logic [10:0] vtag;

  // --- 記憶 (BSRAM、同期読み)
  // 同じ番地の読みと書きが重なった cycle の q は使わない (no_rw_check)。シミュレーションでは、使うと検査が落ちるよう反転した値を出す
  (* no_rw_check *) row_t tags [0:255];
  row_t        row, tag_wd;
  logic        tag_we;
  logic [7:0]  tag_ra, tag_wa;
  logic [8:0]  data_ra, data_wa;
  logic [63:0] q0, q1, data_wd;
  logic [7:0]  be, be0, be1;

  always_ff @(posedge clk) begin
    if (tag_we) tags[tag_wa] <= tag_wd;
`ifndef SYNTHESIS
    if (tag_we && tag_wa == tag_ra) row <= ~tags[tag_ra]; else
`endif
    row <= tags[tag_ra];
  end
  rite_dcache_way way0 (.clk, .be(be0), .wa(data_wa), .wd(data_wd), .ra(data_ra), .q(q0));
  rite_dcache_way way1 (.clk, .be(be1), .wa(data_wa), .wd(data_wd), .ra(data_ra), .q(q1));

  // --- 当たり
  logic        hit0, hit1, hit, run_s1, miss, accept, conflict, victim, evicting, ev_last;
  logic [63:0] q, sh_wd;
  logic [7:0]  sh_be;
  assign hit0 = row.w0.v && row.w0.t == s1_a[22:12];
  assign hit1 = row.w1.v && row.w1.t == s1_a[22:12];
  assign hit  = hit0 || hit1;
  assign run_s1     = state == S_RUN && s1_v && !stale;
  assign miss       = run_s1 && !hit;
  assign resp_valid = run_s1 && hit;
  assign q          = hit1 ? q1 : q0;
  assign victim     = !row.w0.v ? 1'b0 : !row.w1.v ? 1'b1 : row.lru;
  always_comb
    unique case (s1_size)
      2'd0: rdata = {56'd0, q[{~s1_a[2:0], 3'd0} +: 8]};
      2'd1: rdata = {48'd0, q[{~s1_a[2:1], 4'd0} +: 16]};
      2'd2: rdata = {32'd0, s1_a[2] ? q[31:0] : q[63:32]};
      default: rdata = q;
    endcase

  // --- 書き
  always_comb
    unique case (s1_size)
      2'd0: begin sh_wd = {8{s1_wd[7:0]}};  sh_be = 8'h80 >> s1_a[2:0]; end
      2'd1: begin sh_wd = {4{s1_wd[15:0]}}; sh_be = 8'hC0 >> {s1_a[2:1], 1'b0}; end
      2'd2: begin sh_wd = {2{s1_wd[31:0]}}; sh_be = s1_a[2] ? 8'h0F : 8'hF0; end
      default: begin sh_wd = s1_wd; sh_be = 8'hFF; end
    endcase
  logic hit_write, fill;
  assign hit_write = resp_valid && s1_we;
  assign fill      = state == S_MISS && rd_valid;
  assign data_wa   = fill ? {s1_a[11:4], rd_idx[1]} : s1_a[11:3];
  assign data_wd   = fill ? {2{rd_data}} : sh_wd;
  assign be        = fill ? (rd_idx[0] ? 8'h0F : 8'hF0) : hit_write ? sh_be : 8'h00;
  assign be0       = (fill ? !vway : hit0) ? be : 8'h00;
  assign be1       = (fill ? vway : hit1) ? be : 8'h00;

  // --- 札
  logic [7:0] set;
  assign set = s1_a[11:4];
  always_comb begin
    tag_we = 1'b0;
    tag_wa = set;
    tag_wd = row;
    unique case (state)
      S_CLEAR: begin tag_we = 1'b1; tag_wa = clr; tag_wd = '0; end
      S_RUN: if (resp_valid) begin
        tag_wd.lru = hit0;
        if (s1_we && hit0) tag_wd.w0.d = 1'b1;
        if (s1_we && hit1) tag_wd.w1.d = 1'b1;
        tag_we = tag_wd != row;
      end
      S_MISS: if (filled || rd_done) begin
        tag_we = !ev_need;
        if (vway) tag_wd.w1 = '{v: 1'b1, d: 1'b0, t: s1_a[22:12]};
        else      tag_wd.w0 = '{v: 1'b1, d: 1'b0, t: s1_a[22:12]};
      end
      S_FL_EVICT: begin
        tag_we = ev_last;
        tag_wa = clr;
        if (fl_way) tag_wd.w1.d = 1'b0; else tag_wd.w0.d = 1'b0;
      end
      default: ;
    endcase
  end

  // --- 受ける
  assign conflict = (hit_write && s1_a[11:3] == addr[11:3]) || (tag_we && set == addr[11:4]);
  assign ready    = state == S_RUN && !miss && !stale && !flush && !flush_q;
  assign accept   = req && ready;

  // --- 追い出し (外れと flush で同じ)
  assign evicting = ev_need && !wb_busy && (state == S_MISS || state == S_FL_EVICT);
  assign ev_last  = evicting && ev_n == 2'd2;
  assign wb_we    = evicting && ev_n != 2'd0;
  assign wb_idx   = ev_n[1];
  assign wb_data  = vway ? q1 : q0;
  assign wb_go    = ev_last;
  assign wb_line  = {vtag, state == S_FL_EVICT ? clr : set};

  always_comb begin
    tag_ra  = accept ? addr[11:4] : set;
    data_ra = accept ? addr[11:3] : s1_a[11:3];
    if (state == S_MISS) begin
      tag_ra  = set; // 外れの間は同じ組の札を出し続ける
      data_ra = {set, ev_n[0]};
    end
    if (state == S_FL_READ || state == S_FL_CHECK || state == S_FL_EVICT || state == S_FL_WAIT) begin
      tag_ra  = clr;
      data_ra = {clr, ev_n[0]};
    end
  end

  assign rd_req   = miss || (state == S_MISS && !granted);
  assign rd_line  = s1_a[22:4];
  assign flushing = flush || flush_q;

  tag_t fl_tag;
  assign fl_tag = fl_way ? row.w1 : row.w0;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      state <= S_CLEAR; clr <= '0; fl_way <= 1'b0; flush_q <= 1'b0; s1_v <= 1'b0; stale <= 1'b0; s1_we <= 1'b0; s1_size <= '0; s1_a <= '0; s1_wd <= '0;
      vway <= 1'b0; granted <= 1'b0; filled <= 1'b0; ev_need <= 1'b0; ev_n <= '0; vtag <= '0;
    end else begin
      if (flush) flush_q <= 1'b1;
      if (evicting) ev_n <= ev_last ? 2'd0 : ev_n + 1'b1;
      if (ev_last) ev_need <= 1'b0;
      unique case (state)
        S_CLEAR: begin
          clr <= clr + 1'b1;
          if (clr == 8'hFF) state <= S_RUN;
        end
        S_RUN:
          if (miss) begin
            state   <= S_MISS;
            vway    <= victim;
            vtag    <= victim ? row.w1.t : row.w0.t;
            ev_need <= victim ? (row.w1.v && row.w1.d) : (row.w0.v && row.w0.d);
            ev_n    <= '0;
            granted <= rd_gnt;
            filled  <= 1'b0;
          end else if (stale) stale <= 1'b0;
          else begin
            s1_v  <= accept;
            stale <= accept && conflict;
            if (accept) begin s1_we <= we; s1_size <= size; s1_a <= addr; s1_wd <= wdata; end
            if (flush_q) begin state <= S_FL_READ; clr <= '0; fl_way <= 1'b0; end
          end
        S_MISS: begin
          if (rd_gnt) granted <= 1'b1;
          if (rd_done) filled <= 1'b1;
          if ((filled || rd_done) && !ev_need) state <= S_REPLAY;
        end
        S_REPLAY: state <= S_RUN;
        S_FL_READ: state <= S_FL_CHECK;
        S_FL_CHECK:
          if (fl_tag.v && fl_tag.d) begin
            state <= S_FL_EVICT; vway <= fl_way; vtag <= fl_tag.t; ev_need <= 1'b1; ev_n <= '0;
          end else if (!fl_way) fl_way <= 1'b1;
          else begin
            fl_way <= 1'b0; clr <= clr + 1'b1;
            state  <= clr == 8'hFF ? S_FL_WAIT : S_FL_READ;
          end
        S_FL_EVICT: if (ev_last) state <= S_FL_READ;
        S_FL_WAIT: if (!wb_busy) begin flush_q <= 1'b0; state <= S_REPLAY; end // S1 の札と中身を読み直してから受ける
        default: state <= S_CLEAR;
      endcase
    end

`ifndef SYNTHESIS
  // 上流の待ちは追い出しの写し (3 cycle) より長いはず。破れると、埋める語が追い出す前の中身を消す
  always_ff @(posedge clk) if (fill && ev_need) $fatal(1, "rite_dcache: the fill overtook the eviction");
`endif
endmodule

// 1 way の中身: 64 bit × 512、byte ごとの書き
/* verilator lint_off DECLFILENAME */
module rite_dcache_way (
/* verilator lint_on DECLFILENAME */
  input  logic        clk,
  input  logic [7:0]  be,
  input  logic [8:0]  wa,
  input  logic [63:0] wd,
  input  logic [8:0]  ra,
  output logic [63:0] q
);
  (* no_rw_check *) logic [63:0] mem [0:511];
  always_ff @(posedge clk) begin
    for (int i = 0; i < 8; i++) if (be[i]) mem[wa][8*i +: 8] <= wd[8*i +: 8];
`ifndef SYNTHESIS
    if (be != 0 && wa == ra) q <= ~mem[ra]; else
`endif
    q <= mem[ra];
  end
endmodule
