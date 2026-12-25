`timescale 1ns / 1ps
// 命令の取り出しとデコード: 命令の cache から 64 bit ずつ 2 つまで先に読み、pc の所の命令を組み合わせでデコードする (EXT1〜3 も 1 命令として)
//
// valid の間、op、a、b、c と、pc、次の pc が出ている。take で次の命令へ、jump で target へ (jump が勝つ)
module rite_v2_fetch
  import rite_v2_ucode_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        take,
  input  logic        jump,
  input  logic [31:0] target,
  output logic        valid,
  output logic [31:0] pc,
  output logic [31:0] pc_next,
  output logic [7:0]  op,
  output logic [23:0] a,
  output logic [15:0] b,
  output logic [15:0] c,
  // 命令の cache
  output logic        i_req,
  output logic [31:3] i_addr,
  input  logic        i_ready,
  input  logic        i_valid,
  input  logic [63:0] i_data
);
  logic        run;             // 最初の jump の後
  logic [23:0] pc_q, pc_n;      // 番地は 24 bit (記憶は 8 MB)
  logic [63:0] d0, d1;          // pc のある 64 bit と、その次
  logic [1:0]  n;               // 入っている数
  logic [23:3] fa;              // 次に頼む番地
  logic        pend, drop;      // 頼んだ物が 1 つ飛んでいる、それは捨てる

  // --- デコード
  logic [127:0] win;
  logic [63:0]  w;              // pc から 8 バイト (一番長い命令は EXT1 と LOADI32)
  logic [4:0]   avail;
  logic [3:0]   len;
  logic [1:0]   ext;
  logic [47:0]  r;              // 命令の番号の後ろ
  logic         la, lb;         // a と b が 2 バイト
  logic [2:0]   f;              // 命令の形
  logic [31:0]  t;              // a の後ろ
  logic         a2, b2;
  assign win   = {d0, d1} << {pc_q[2:0], 3'd0};
  assign w     = win[127:64];
  assign avail = {n, 3'd0} - {2'd0, pc_q[2:0]};
  assign ext   = w[63:56] == OP_EXT1 ? 2'd1 : w[63:56] == OP_EXT2 ? 2'd2 : w[63:56] == OP_EXT3 ? 2'd3 : 2'd0;
  assign op    = ext != 0 ? w[55:48] : w[63:56];
  assign r     = ext != 0 ? w[47:0] : w[55:8];
  assign la    = ext[0] && !(ext[1] && f == F_B); // EXT3 の後でも b の無い命令の a は 1 バイト (opcode.h の FETCH_B_3)
  assign lb    = ext[1];
  assign f     = op_format(op[6:0]);
  assign t     = la ? r[31:0] : r[39:8];
  assign a2    = la || f == F_S || f == F_W;
  assign b2    = lb || f == F_BS || f == F_BSS;
  always_comb begin
    a = {8'd0, a2 ? r[47:32] : {8'd0, r[47:40]}};
    b = b2 ? t[31:16] : {8'd0, t[31:24]};
    c = f == F_BSS ? t[15:0] : {8'd0, lb ? t[15:8] : t[23:16]};
    if (f == F_W) a = r[47:24];
    if (f == F_Z) a = '0;
    if (f == F_Z || f == F_B || f == F_S || f == F_W) b = '0;
    if (f != F_BBB && f != F_BSS) c = '0;
    unique case (f)
      F_Z:        len = 4'd1;
      F_B:        len = 4'd2 + {3'd0, la};
      F_BB:       len = 4'd3 + {3'd0, la} + {3'd0, lb};
      F_BBB:      len = 4'd4 + {3'd0, la} + {3'd0, lb};
      F_BS:       len = 4'd4 + {3'd0, la};
      F_BSS:      len = 4'd6 + {3'd0, la};
      F_S:        len = 4'd3;
      default:    len = 4'd4;                // F_W
    endcase
    if (ext != 0) len = len + 4'd1;
  end
  assign pc      = {8'd0, pc_q};
  assign pc_n    = pc_q + {20'd0, len};
  assign pc_next = {8'd0, pc_n};
  assign valid   = run && avail >= {1'b0, len} && n != 0;

  // --- 先読み
  // i_req は受けた状態だけから決める (take は演算の結果に依るので、使うと組み合わせの道が cache まで伸びる)
  logic shift, got;
  logic [1:0] n_after;
  assign shift   = take && valid && pc_n[3] != pc_q[3]; // 1 命令は 8 バイト以下なので、またぐのは 1 つまで
  assign got     = i_valid && pend && !drop;
  assign n_after = n - {1'b0, shift} + {1'b0, got};
  assign i_req   = jump || (run && n + {1'b0, pend && !drop} < 2'd2);
  assign i_addr  = {8'd0, jump ? target[23:3] : fa};

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      run <= 1'b0; pc_q <= '0; d0 <= '0; d1 <= '0; n <= '0; fa <= '0; pend <= 1'b0; drop <= 1'b0;
    end else begin
      if (i_valid) begin pend <= 1'b0; drop <= 1'b0; end
      if (jump) begin
        run  <= 1'b1;
        pc_q <= target[23:0];
        n    <= '0;
        fa   <= i_ready ? target[23:3] + 21'd1 : target[23:3];
        if (i_ready) begin pend <= 1'b1; drop <= 1'b0; end
        else if (pend && !i_valid) drop <= 1'b1;
      end else begin
        if (take && valid) pc_q <= pc_n;
        if (shift) d0 <= d1;
        if (got) begin
          if (n - {1'b0, shift} == 0) d0 <= i_data; else d1 <= i_data;
        end
        n <= n_after;
        if (i_req && i_ready) begin pend <= 1'b1; fa <= fa + 21'd1; end
      end
    end
endmodule
