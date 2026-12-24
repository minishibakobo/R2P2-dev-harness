`timescale 1ns / 1ps
// 値の口: 16 バイトの値 {tag, 64 bit} を 1 つずつ読み書きし、読んだ値を x か y に持つ。
//
// 今の context の stack (stbase から size バイト) の値は、512 行の窓 (BSRAM、直接写像、書き戻し) に置く。当たれば、頼んだ次の cycle に
// 使え、毎 cycle 1 つ受けられる。stack の外の値 (配列、iv の表、env) は窓に入れず、データの cache を 2〜4 回読み書きする。
// firmware は stack を生の読み書き (ld32 ほか) で触らない (写しと埋めは、手順が範囲を見て、値として写すか flush してからする)。
// 書く値は頼んだ cycle の終わりに受け、窓へは次の cycle に書く。その時まで取り消せる (op_kill)
module rite_v2_window (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [31:0] stbase,
  input  logic [31:0] size,
  // 頼む (op_valid は op_ready の時だけ)
  output logic        op_ready,
  output logic        idle,        // 何も残っていない (flush はこの時に)
  input  logic        op_valid,
  input  logic        op_we,
  input  logic        op_y,        // 読みの行き先: 0 は x、1 は y
  input  logic [31:0] op_rel,      // stbase からのバイト
  input  logic        op_kill,     // 書きだけ
  input  logic [3:0]  op_tag,
  input  logic [63:0] op_data,
  input  logic        flush,       // 窓を全部書き戻して空にする
  // x と y (読みが済んだら ready)
  input  logic        setx,
  input  logic [3:0]  setx_tag,
  input  logic [63:0] setx_data,
  output logic        x_ready,
  output logic        y_ready,
  output logic [3:0]  xt,
  output logic [3:0]  yt,
  output logic [63:0] xp,
  output logic [63:0] yp,
  // データの cache。port が 1 の間は、ほかの読み書きを後ろに待たせる (頼まれた順を守る)
  output logic        port,
  output logic        d_req,
  output logic        d_we,
  output logic [1:0]  d_size,
  output logic [31:0] d_addr,
  output logic [63:0] d_wdata,
  input  logic        d_ready,
  input  logic        d_valid,     // 窓の読みの答え
  input  logic [63:0] d_rdata
);
  typedef struct packed {logic v; logic d; logic [8:0] tg; logic [3:0] vt; logic [63:0] p;} row_t;
  typedef enum logic [3:0] {S_CLEAR, S_IDLE, S_EVICT0, S_EVICT1, S_READ0, S_READ1, S_READ2, S_WAIT, S_WRITE0, S_WRITE1, S_WRITE2, S_WRITE3, S_FL_READ, S_FL_CHECK} state_t;
  state_t      st;
  (* no_rw_check *) row_t mem [0:511];
  row_t        q, row, fwd, wr_row;
  logic        fwd_v, wr;
  logic [8:0]  ridx, widx;

  // S1: 受けた物
  logic        s1_v, s1_we, s1_y, killed;
  logic [31:0] s1_rel, s1_addr;
  logic [3:0]  s1_tag;
  logic [63:0] s1_data;
  logic [8:0]  scan, umax;          // flush の行と、使った一番上の行
  logic        flushing;
  logic [1:0]  got;                 // 届いた読みの数
  logic [3:0]  r_tag;
  logic [31:0] r_hi, ev_addr;

  assign row = fwd_v ? fwd : q;
  logic inside_, hit, fast_rd, fast_wr, s1_go, fast;
  assign inside_ = s1_rel < size;
  assign hit     = row.v && row.tg == s1_rel[21:13];
  assign s1_go   = s1_v && !killed && st == S_IDLE;
  assign fast_rd = s1_go && !s1_we && inside_ && hit;
  assign fast_wr = s1_go && s1_we && inside_ && (hit || !row.v || !row.d);
  assign fast    = killed || fast_rd || fast_wr;
  assign op_ready = st == S_IDLE && (!s1_v || fast);
  assign idle = st == S_IDLE && !s1_v;
  assign port     = st != S_IDLE || (s1_v && !fast);
  assign s1_addr  = stbase + s1_rel;

  // --- 記憶
  assign ridx = op_valid ? op_rel[12:4] : (flushing || st == S_CLEAR) ? scan : s1_rel[12:4];
  logic r_last;                     // 読みの最後の答えが今来た
  logic aligned;
  assign aligned = !s1_addr[2];
  assign r_last  = d_valid && got == (aligned ? 2'd1 : 2'd2);
  logic [63:0] r_data;
  assign r_data  = aligned ? d_rdata : {r_hi, d_rdata[31:0]};
  always_comb begin
    wr = 1'b0;
    widx = s1_rel[12:4];
    wr_row = '{v: 1'b1, d: 1'b1, tg: s1_rel[21:13], vt: s1_tag, p: s1_data};
    if (st == S_CLEAR || (st == S_FL_CHECK && !(row.v && row.d))) begin wr = 1'b1; widx = scan; wr_row = '0; end
    else if (fast_wr || (st == S_EVICT1 && d_ready && s1_we && !flushing)) wr = 1'b1;
    else if (st == S_WAIT && r_last && inside_) begin wr = 1'b1; wr_row.d = 1'b0; wr_row.vt = r_tag; wr_row.p = r_data; end
    else if (st == S_EVICT1 && d_ready && flushing) begin wr = 1'b1; widx = scan; wr_row = '0; end
  end
  always_ff @(posedge clk) begin
    if (wr) mem[widx] <= wr_row;
    q     <= mem[ridx];
    fwd   <= wr_row;
    fwd_v <= wr && widx == ridx;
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

  // --- データの cache へ
  always_comb begin
    d_req = 1'b0; d_we = 1'b0; d_size = 2'd3; d_addr = s1_addr; d_wdata = '0;
    unique case (st)
      S_EVICT0: begin d_req = 1'b1; d_we = 1'b1; d_addr = ev_addr; d_wdata = {28'd0, row.vt, 32'd0}; end
      S_EVICT1: begin d_req = 1'b1; d_we = 1'b1; d_addr = ev_addr + 32'd8; d_wdata = row.p; end
      S_READ0:  begin d_req = 1'b1; d_size = 2'd2; end
      S_READ1:  begin d_req = 1'b1; d_size = aligned ? 2'd3 : 2'd2; d_addr = s1_addr + 32'd8; end
      S_READ2:  begin d_req = 1'b1; d_size = 2'd2; d_addr = s1_addr + 32'd12; end
      S_WRITE0: begin d_req = 1'b1; d_we = 1'b1; d_size = aligned ? 2'd3 : 2'd2; d_wdata = aligned ? {28'd0, s1_tag, 32'd0} : {60'd0, s1_tag}; end
      S_WRITE1: begin d_req = 1'b1; d_we = 1'b1; d_size = aligned ? 2'd3 : 2'd2; d_addr = s1_addr + (aligned ? 32'd8 : 32'd4); d_wdata = aligned ? s1_data : '0; end
      S_WRITE2: begin d_req = 1'b1; d_we = 1'b1; d_size = 2'd2; d_addr = s1_addr + 32'd8; d_wdata = {32'd0, s1_data[63:32]}; end
      S_WRITE3: begin d_req = 1'b1; d_we = 1'b1; d_size = 2'd2; d_addr = s1_addr + 32'd12; d_wdata = {32'd0, s1_data[31:0]}; end
      default: ;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st <= S_CLEAR; s1_v <= 1'b0; s1_we <= 1'b0; s1_y <= 1'b0; killed <= 1'b0; s1_rel <= '0; s1_tag <= '0; s1_data <= '0;
      scan <= '0; umax <= '0; flushing <= 1'b0; got <= '0; r_tag <= '0; r_hi <= '0; ev_addr <= '0;
      x_ok <= 1'b1; y_ok <= 1'b1; xt_q <= '0; yt_q <= '0; xp_q <= '0; yp_q <= '0;
    end else begin
      if (fast_rd && !s1_y) begin x_ok <= 1'b1; xt_q <= row.vt; xp_q <= row.p; end
      if (fast_rd && s1_y)  begin y_ok <= 1'b1; yt_q <= row.vt; yp_q <= row.p; end
      if (setx) begin x_ok <= 1'b1; xt_q <= setx_tag; xp_q <= setx_data; end
      if (d_valid) begin
        got <= got + 2'd1;
        if (got == 0) r_tag <= d_rdata[3:0]; else r_hi <= d_rdata[31:0];
      end
      if (s1_v && fast && st == S_IDLE) s1_v <= 1'b0;
      if (op_valid) begin
        s1_v <= 1'b1; s1_we <= op_we; s1_y <= op_y; s1_rel <= op_rel; s1_tag <= op_tag; s1_data <= op_data; killed <= op_kill;
        if (!op_we) begin if (op_y) y_ok <= 1'b0; else x_ok <= 1'b0; end
      end
      if (wr && !(st == S_CLEAR) && wr_row.v && widx > umax) umax <= widx;
      unique case (st)
        S_CLEAR: begin scan <= scan + 9'd1; if (scan == 9'h1FF) begin st <= S_IDLE; scan <= '0; end end
        S_IDLE: begin
          got <= '0;
          if (s1_v && !fast) begin
            ev_addr <= stbase + {10'd0, row.tg, s1_rel[12:4], 4'd0};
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
        S_READ1:  if (d_ready) st <= aligned ? S_WAIT : S_READ2;
        S_READ2:  if (d_ready) st <= S_WAIT;
        S_WAIT:   if (r_last) begin
          st <= S_IDLE; s1_v <= 1'b0;
          if (s1_y) begin y_ok <= 1'b1; yt_q <= r_tag; yp_q <= r_data; end
          else      begin x_ok <= 1'b1; xt_q <= r_tag; xp_q <= r_data; end
        end
        S_WRITE0: if (d_ready) st <= S_WRITE1;
        S_WRITE1: if (d_ready) begin st <= aligned ? S_IDLE : S_WRITE2; if (aligned) s1_v <= 1'b0; end
        S_WRITE2: if (d_ready) st <= S_WRITE3;
        S_WRITE3: if (d_ready) begin st <= S_IDLE; s1_v <= 1'b0; end
        S_FL_READ:  st <= S_FL_CHECK;
        S_FL_CHECK:
          if (row.v && row.d) begin ev_addr <= stbase + {10'd0, row.tg, scan, 4'd0}; st <= S_EVICT0; end
          else begin scan <= scan + 9'd1; st <= S_FL_READ; if (scan == umax) begin st <= S_IDLE; flushing <= 1'b0; umax <= '0; end end
        default: st <= S_IDLE;
      endcase
    end
endmodule
