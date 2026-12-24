`timescale 1ns / 1ps
// 上流の MultiPortRamCtrl と PSRAMController と PSRAM の、口から見える動きだけの model (シミュレーション用)。
// 状態機械を読んで cycle の数を合わせた物で、板の実測ではない。N 本の口を順番に回し、1 回の burst は割り込めない
//   読み: 要求を受けた edge から最初の dout_valid が見えるまで RD_LAT cycle、その後 16 bit ずつ。PSRAM が refresh 中なら REFRESH_LAT 足す
//   (設定は variable latency。CFG0_LT = 0)
//   書き: 要求を受けた edge から WR_LAT cycle で最初の 16 bit を取る。最後の 1 つを除いて、取る cycle に write_next
module psram_ctrl_model #(
  parameter int N = 1,
  parameter int WORDS = 1 << 22,     // 16 bit の語の数 (8 MB)
  parameter int RD_LAT = 15,
  parameter int WR_LAT = 8,
  parameter int REFRESH_LAT = 5,
  parameter int REFRESH_PCT = 5      // refresh に当たる割合 (%)
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        request    [N],
  input  logic        rnw        [N],
  input  logic [22:0] addr       [N],
  input  logic [10:0] burst      [N], // バイト
  input  logic [15:0] din        [N],
  output logic        write_next [N],
  output logic        done       [N],
  output logic        dout_valid [N],
  output logic [15:0] dout
);
  logic [15:0] mem [0:WORDS-1];
  typedef enum logic [1:0] {IDLE, WAIT, MOVE} st_t;
  st_t         st;
  logic        lat [N];
  logic        act_rnw, done_q, valid_q, consuming;
  int          rrb, act, left, wait_n;
  logic [21:0] wa;

  assign consuming = st == MOVE && !act_rnw;
  always_comb
    for (int i = 0; i < N; i++) begin
      write_next[i] = consuming && act == i && left > 1;
      done[i]       = done_q && act == i;
      dout_valid[i] = valid_q && act == i;
    end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st <= IDLE; rrb <= 0; act <= 0; left <= 0; wait_n <= 0; wa <= '0; act_rnw <= 1'b1; done_q <= 1'b0; valid_q <= 1'b0; dout <= '0;
      for (int i = 0; i < N; i++) lat[i] <= 1'b0;
    end else begin
      done_q  <= 1'b0;
      valid_q <= 1'b0;
      for (int i = 0; i < N; i++) if (request[i]) lat[i] <= 1'b1;
      unique case (st)
        IDLE: if (!done_q) begin
          automatic int pick = -1;
          for (int i = 0; i < N; i++) if (request[i] || lat[i]) pick = i;
          if (lat[rrb]) pick = rrb;
          rrb <= rrb == N - 1 ? 0 : rrb + 1;
          if (pick >= 0) begin
            act <= pick; lat[pick] <= 1'b0; act_rnw <= rnw[pick]; wa <= addr[pick][22:1]; left <= int'(burst[pick]) / 2;
            wait_n <= (rnw[pick] ? RD_LAT - 2 + (int'($urandom_range(99)) < REFRESH_PCT ? REFRESH_LAT : 0) : WR_LAT - 2);
            st <= WAIT;
          end
        end
        WAIT: if (wait_n == 0) st <= MOVE; else wait_n <= wait_n - 1;
        MOVE: begin
          if (act_rnw) begin valid_q <= 1'b1; dout <= mem[wa]; end
          else mem[wa] <= din[act];
          wa   <= wa + 1'b1;
          left <= left - 1;
          if (left == 1) begin done_q <= 1'b1; st <= IDLE; end
        end
        default: st <= IDLE;
      endcase
    end
endmodule
