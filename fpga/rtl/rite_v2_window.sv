`timescale 1ns / 1ps
// 値の口: 16 バイトの値 {tag, 64 bit} を 1 つずつ読み書きし、読んだ値を x か y に持つ。値の番地はいつも 8 バイト境界。
//
// 今の context の stack (stbase から size バイト) の値は、512 行の窓 (BSRAM、直接写像、書き戻し) に置く。当たれば、頼んだ次の cycle に
// 使え、毎 cycle 1 つ受けられる。stack の外の値 (配列、iv の表、env) は窓に入れず、データの cache を 2 回読み書きする。
// firmware は stack を生の読み書き (ld32 ほか) で触らない (写しと埋めは、手順が範囲を見て、値として写すか flush してからする)。
// 書く値は頼んだ cycle の終わりに受け、窓へは次の cycle に書く。その時まで取り消せる (op_kill)
module rite_v2_window (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [23:0] stbase,
  input  logic [23:0] size,
  // 頼む (op_valid は op_ready の時だけ)
  output logic        op_ready,
  output logic        idle,        // 何も残っていない (flush はこの時に)
  input  logic        op_valid,
  input  logic        op_we,
  input  logic        op_y,        // 読みの行き先: 0 は x、1 は y
  input  logic        op_set,      // 記憶を見ずに x を {op_tag, op_data} に (op_we は 0)
  input  logic [23:0] op_rel,      // stbase からのバイト
  input  logic        op_kill,     // 書きだけ
  input  logic [3:0]  op_tag,
  input  logic [63:0] op_data,
  input  logic        flush,       // 窓を全部書き戻して空にする
  // x と y (読みが済んだら ready)
  output logic        x_ready,
  output logic        y_ready,
  output logic [3:0]  xt,
  output logic [3:0]  yt,
  output logic [63:0] xp,
  output logic [63:0] yp,
  // データの cache (いつも 64 bit)。port が 1 の間は、ほかの読み書きを後ろに待たせる (頼まれた順を守る)
  output logic        port,
  output logic        d_req,
  output logic        d_we,
  output logic [31:0] d_addr,
  output logic [63:0] d_wdata,
  input  logic        d_ready,
  input  logic        d_valid,     // 窓の読みの答え
  input  logic [63:0] d_rdata
);
  typedef struct packed {logic v; logic d; logic [8:0] tg; logic [3:0] vt; logic [63:0] p;} row_t;
  typedef enum logic [3:0] {S_CLEAR, S_IDLE, S_EVICT0, S_EVICT1, S_READ0, S_READ1, S_WAIT, S_WRITE0, S_WRITE1, S_FL_READ, S_FL_CHECK} state_t;
  state_t      st;
  (* no_rw_check *) row_t mem [0:511];
  row_t        q, row, fwd, wr_row;
  logic        fwd_v, wr;
  logic [8:0]  ridx, widx;

  // S1: 受けた物
  logic        s1_v, s1_we, s1_y, s1_set, killed;
  logic        filled;              // 答えが fwd にある (記憶から読んだ物と op_set)
  logic [23:0] s1_rel, s1_addr, ev_addr;
  logic [3:0]  s1_tag, r_tag;
  logic [63:0] s1_data;
  logic [8:0]  scan, umax;          // flush の行と、使った一番上の行
  logic        flushing, got;       // got: tag の語は届いた

  assign row = fwd_v ? fwd : q;
  logic inside_, hit, fast_rd, fast_wr, s1_go, fast, r_last, set_now;
  assign inside_ = s1_rel < size;
  assign hit     = row.v && row.tg == s1_rel[21:13];
  assign s1_go   = s1_v && !killed && st == S_IDLE;
  assign set_now = s1_go && s1_set && !filled;
  assign fast_rd = s1_go && !s1_we && (filled || (!s1_set && inside_ && hit));
  assign fast_wr = s1_go && s1_we && inside_ && (hit || !row.v || !row.d);
  assign fast    = killed || fast_rd || fast_wr;
  assign op_ready = st == S_IDLE && (!s1_v || fast);
  assign idle     = st == S_IDLE && !s1_v;
  assign port     = st != S_IDLE || (s1_v && !fast);
  assign s1_addr  = stbase + s1_rel;

  // --- 記憶
  assign ridx   = op_valid ? op_rel[12:4] : (flushing || st == S_CLEAR) ? scan : s1_rel[12:4];
  assign r_last = st == S_WAIT && d_valid && got;
  always_comb begin
    wr = 1'b0;
    widx = s1_rel[12:4];
    wr_row = '{v: 1'b1, d: st != S_WAIT, tg: s1_rel[21:13], vt: st == S_WAIT ? r_tag : s1_tag, p: st == S_WAIT ? d_rdata : s1_data};
    if (st == S_CLEAR || (st == S_FL_CHECK && !(row.v && row.d)) || (st == S_EVICT1 && d_ready && flushing)) begin wr = 1'b1; widx = scan; wr_row.v = 1'b0; end
    else if (fast_wr || (st == S_EVICT1 && d_ready && s1_we) || (r_last && inside_)) wr = 1'b1;
  end
  always_ff @(posedge clk) begin
    if (wr) mem[widx] <= wr_row;
    q     <= mem[ridx];
    fwd   <= wr_row;
    fwd_v <= (wr && widx == ridx) || r_last || set_now;
  end

  // --- x と y
  logic        x_ok, y_ok;
  logic [3:0]  xt_q, yt_q;
  logic [63:0] xp_q, yp_q;
  assign x_ready = x_ok || (fast_rd && !s1_y);
  assign y_ready = y_ok || (fast_rd && s1_y);
  assign xt = x_ok ? xt_q : row.vt;
  assign xp = x_ok ? xp_q : row.p;
  assign yt = y_ok ? yt_q : row.vt;
  assign yp = y_ok ? yp_q : row.p;
  always_ff @(posedge clk) begin
    if (!x_ok) begin xt_q <= row.vt; xp_q <= row.p; end
    if (!y_ok) begin yt_q <= row.vt; yp_q <= row.p; end
  end

  // --- データの cache へ: tag の語か中身の語。追い出しは row、stack の外への書きは S1
  logic evict, tag_word;
  assign evict    = st == S_EVICT0 || st == S_EVICT1;
  assign tag_word = st == S_EVICT0 || st == S_READ0 || st == S_WRITE0;
  assign d_req    = evict || st == S_READ0 || st == S_READ1 || st == S_WRITE0 || st == S_WRITE1;
  assign d_we     = st != S_READ0 && st != S_READ1;
  assign d_addr   = {8'd0, (evict ? ev_addr : s1_addr) + (tag_word ? 24'd0 : 24'd8)};
  assign d_wdata  = tag_word ? {28'd0, evict ? row.vt : s1_tag, 32'd0} : evict ? row.p : s1_data;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st <= S_CLEAR; s1_v <= 1'b0; s1_we <= 1'b0; s1_y <= 1'b0; s1_set <= 1'b0; killed <= 1'b0; filled <= 1'b0; s1_rel <= '0; s1_tag <= '0; s1_data <= '0;
      scan <= '0; umax <= '0; flushing <= 1'b0; got <= 1'b0; r_tag <= '0; ev_addr <= '0; x_ok <= 1'b1; y_ok <= 1'b1;
    end else begin
      if (fast_rd && !s1_y) x_ok <= 1'b1;
      if (fast_rd && s1_y)  y_ok <= 1'b1;
      if (d_valid && !got) begin got <= 1'b1; r_tag <= d_rdata[35:32]; end
      if (s1_v && fast && st == S_IDLE) begin s1_v <= 1'b0; filled <= 1'b0; end
      if (r_last || set_now) filled <= 1'b1;
      if (op_valid) begin
        s1_v <= 1'b1; s1_we <= op_we; s1_y <= op_y; s1_set <= op_set; s1_rel <= op_rel; s1_tag <= op_tag; s1_data <= op_data; killed <= op_kill;
        if (!op_we) begin if (op_y) y_ok <= 1'b0; else x_ok <= 1'b0; end
      end
      if (wr && wr_row.v && widx > umax) umax <= widx;
      unique case (st)
        S_CLEAR: begin scan <= scan + 9'd1; if (scan == 9'h1FF) begin st <= S_IDLE; scan <= '0; end end
        S_IDLE: begin
          got <= 1'b0;
          if (s1_v && !fast && !s1_set) begin
            ev_addr <= stbase + {2'd0, row.tg, s1_rel[12:4], 4'd0};
            st <= !inside_ ? (s1_we ? S_WRITE0 : S_READ0) : (row.v && row.d) ? S_EVICT0 : S_READ0;
          end else if (flush) begin flushing <= 1'b1; scan <= '0; st <= S_FL_READ; end
        end
        S_EVICT0: if (d_ready) st <= S_EVICT1;
        S_EVICT1: if (d_ready) begin
          if (flushing) begin scan <= scan + 9'd1; st <= S_FL_READ; if (scan == umax) begin st <= S_IDLE; flushing <= 1'b0; umax <= '0; end end
          else if (s1_we) begin st <= S_IDLE; s1_v <= 1'b0; end
          else st <= S_READ0;
        end
        S_READ0:  if (d_ready) st <= S_READ1;
        S_READ1:  if (d_ready) st <= S_WAIT;
        S_WAIT:   if (r_last) st <= S_IDLE;
        S_WRITE0: if (d_ready) st <= S_WRITE1;
        S_WRITE1: if (d_ready) begin st <= S_IDLE; s1_v <= 1'b0; end
        S_FL_READ:  st <= S_FL_CHECK;
        S_FL_CHECK:
          if (row.v && row.d) begin ev_addr <= stbase + {2'd0, row.tg, scan, 4'd0}; st <= S_EVICT0; end
          else begin scan <= scan + 9'd1; st <= S_FL_READ; if (scan == umax) begin st <= S_IDLE; flushing <= 1'b0; umax <= '0; end end
        default: st <= S_IDLE;
      endcase
    end
endmodule
