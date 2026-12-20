`timescale 1ns / 1ps
module chromatic_rite_psg #(
  parameter int CLK_HZ    = 33_554_432,
  parameter int FIFO_BITS = 4
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        we,
  input  logic [1:0]  op,
  input  logic [7:0]  a,
  input  logic [7:0]  v,
  output logic [11:0] sample_l,
  output logic [11:0] sample_r,
  output logic [15:0] left,
  output logic [15:0] right
);
  localparam int SAMPLE_HZ = 22050;
  localparam int ACC_W     = $clog2(CLK_HZ + SAMPLE_HZ) + 1;

  localparam logic [2:0] IDLE = 3'd0, APPLY = 3'd1, DIV1 = 3'd2, DIV2 = 3'd3,
                         ENV = 3'd4, NOISE = 3'd5, TRK = 3'd6, OUT = 3'd7;

  logic [ACC_W-1:0] acc;
  logic             tick_q;
  wire  [ACC_W-1:0] acc_sum = acc + ACC_W'(SAMPLE_HZ);
  wire              acc_wrap = acc_sum >= ACC_W'(CLK_HZ);
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      acc    <= '0;
      tick_q <= 1'b0;
    end else begin
      acc    <= acc_wrap ? acc_sum - ACC_W'(CLK_HZ) : acc_sum;
      tick_q <= acc_wrap;
    end
  end

  logic [17:0]        fifo [0:(1 << FIFO_BITS) - 1];
  logic [FIFO_BITS:0] wptr, rptr;
  wire                empty = wptr == rptr;
  wire                full  = (wptr[FIFO_BITS] != rptr[FIFO_BITS]) && (wptr[FIFO_BITS-1:0] == rptr[FIFO_BITS-1:0]);
  always_ff @(posedge clk) begin
    if (we && !full) fifo[wptr[FIFO_BITS-1:0]] <= {op, a, v};
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wptr     <= '0;
    end else if (we && !full) begin
      wptr <= wptr + 1'b1;
    end
  end

  logic [2:0]  st;
  logic [17:0] cur;
  logic [1:0]  trk;
  logic        active;
  logic        go_pending;
  logic [17:0] rem;   // 余りは除数 (17 bit 以下) より小さい
  logic [47:0] quo;
  logic [18:0] dvs;
  logic [5:0]  dcnt;
  logic [13:0] mix;

  wire [1:0] cur_op = cur[17:16];
  wire [7:0] cur_a  = cur[15:8];
  wire [7:0] cur_v  = cur[7:0];

  logic [11:0] period     [0:2];
  logic [31:0] tone_inc   [0:2];
  logic [31:0] tone_phase [0:2];
  logic [4:0]  volume     [0:2];
  logic [15:0] env_cnt    [0:2];
  logic [3:0]  env_level  [0:2];
  logic [2:0]  env_dir;
  logic [2:0]  env_running;
  logic [2:0]  mute;
  logic [5:0]  mixer;
  logic [4:0]  noise_period;
  logic [5:0]  noise_cnt;
  logic [16:0] noise_shift;
  logic [15:0] env_period;
  logic        sh_cont, sh_attack, sh_alt, sh_hold;


  // testbench が見る印 (回路の中では使わない): 標本の計算の始まりと終わり、FIFO が溢れた (立ったまま)
  /* verilator lint_off UNUSEDSIGNAL */
  wire  sample_go   = (st == IDLE) && empty && go_pending && active;
  wire  sample_done = st == OUT;
  logic overflow;
  /* verilator lint_on UNUSEDSIGNAL */
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) overflow <= 1'b0;
    else if (we && full) overflow <= 1'b1;

  wire        do_psg_reset = (st == APPLY) && (cur_op == 2'd0);
  wire        reg_write    = (st == APPLY) && (cur_op == 2'd1);
  wire        msb_write    = reg_write && (cur_a == 8'd1 || cur_a == 8'd3 || cur_a == 8'd5);
  wire [1:0]  msb_trk      = cur_a[2:1];
  wire [11:0] msb_period   = {cur_v[3:0], period[msb_trk][7:0]};

  wire [18:0] div_t   = {rem, quo[47]};
  wire        div_ge  = div_t >= dvs;
  wire [17:0] div_rem = 18'(div_ge ? div_t - dvs : div_t);
  wire [47:0] div_quo = {quo[46:0], div_ge};
  wire        div_last = dcnt == 6'd1;

  wire        inc_store = (st == DIV2) && div_last;
  wire        zero_inc  = msb_write && (msb_period == 12'd0);
  wire        env_reset_tone = (inc_store || zero_inc) && volume[inc_store ? trk : msb_trk][4];

  wire        e_v4    = volume[trk][4];
  wire        e_run   = env_running[trk];
  wire [15:0] e_cnt_n = env_cnt[trk] + 16'd1;
  wire        e_up    = env_dir[trk];
  wire [3:0]  e_lvl   = env_level[trk];
  wire        e_skip  = !e_v4 || !e_run || (env_period == 16'd0);
  wire        e_hit   = !e_skip && !(e_cnt_n < env_period);
  wire        e_step  = e_hit && (e_up ? e_lvl != 4'd15 : e_lvl != 4'd0);
  wire        e_stop  = e_hit && !e_step && (!sh_cont || sh_hold);
  wire        e_wrap  = e_hit && !e_step && !e_stop;
  wire        e_dir_n = sh_alt ? !e_up : sh_attack;
  wire        e_ret   = e_step || e_stop;

  wire [5:0]  n_cnt_n = noise_cnt + 6'd1;
  wire        n_fire  = n_cnt_n >= ({1'b0, noise_period} + 6'd1);
  wire        n_fb    = noise_shift[0] ^ noise_shift[3];

  wire [31:0] t_phase_n = (tone_inc[trk] != 32'd0) ? tone_phase[trk] + tone_inc[trk] : tone_phase[trk];
  wire        t_use_tone  = !mixer[3'(trk)];
  wire        t_use_noise = !mixer[3'(trk) + 3'd3];
  wire        t_active    = (t_use_tone && t_phase_n[31]) || (t_use_noise && noise_shift[0]);
  wire [3:0]  t_vol       = volume[trk][4] ? env_level[trk] : volume[trk][3:0];

  // psg.c の pan 8 の利得 (定数の表に畳む)。積の上位は 0 (2,899 × 4,095 × 2,896 >> 24 < 4,096)
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic [11:0] pan8(input logic [11:0] gain);
    logic [23:0] amp;
    logic [23:0] c;
    amp = (24'd4095 * {12'd0, gain}) >> 12;
    c   = (amp * 24'd2896) >> 12;
    return 12'(c);
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  function automatic logic [11:0] contrib(input logic [3:0] vol);
    case (vol)
      4'd0:    return pan8(12'd0);
      4'd1:    return pan8(12'd258);
      4'd2:    return pan8(12'd307);
      4'd3:    return pan8(12'd365);
      4'd4:    return pan8(12'd434);
      4'd5:    return pan8(12'd516);
      4'd6:    return pan8(12'd613);
      4'd7:    return pan8(12'd728);
      4'd8:    return pan8(12'd865);
      4'd9:    return pan8(12'd1029);
      4'd10:   return pan8(12'd1223);
      4'd11:   return pan8(12'd1453);
      4'd12:   return pan8(12'd1727);
      4'd13:   return pan8(12'd2052);
      4'd14:   return pan8(12'd2439);
      default: return pan8(12'd2899);
    endcase
  endfunction

  wire [13:0] clip_d = mix - 14'd3600;
  wire [13:0] clip_y = 14'd3600 + (clip_d >> 3) - (clip_d >> 7);
  wire [11:0] clipped = (mix <= 14'd3600) ? mix[11:0] : (clip_y > 14'd4095 ? 12'd4095 : clip_y[11:0]);

  // psg.c の reset_psg と同じ状態 (rst_n と select_pwm の両方で)
`define PSG_RESET_REGS begin \
      for (int i = 0; i < 3; i++) begin \
        period[i]     <= '0; \
        tone_inc[i]   <= '0; \
        tone_phase[i] <= '0; \
        volume[i]     <= 5'd15; \
        env_cnt[i]    <= '0; \
        env_level[i]  <= '0; \
      end \
      env_dir      <= '0; \
      env_running  <= '0; \
      mute         <= 3'b111; \
      mixer        <= 6'h38; \
      noise_period <= '0; \
      noise_cnt    <= '0; \
      noise_shift  <= 17'h1FFFF; \
      env_period   <= '0; \
      sh_cont      <= 1'b0; \
      sh_attack    <= 1'b0; \
      sh_alt       <= 1'b0; \
      sh_hold      <= 1'b0; \
end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) `PSG_RESET_REGS
    else if (do_psg_reset) `PSG_RESET_REGS
    else begin
      if (reg_write) begin
        case (cur_a)
          8'd0, 8'd2, 8'd4: period[cur_a[2:1]][7:0] <= cur_v;
          8'd1, 8'd3, 8'd5: period[msb_trk][11:8] <= cur_v[3:0];
          8'd6: begin
            noise_period <= cur_v[4:0];
            if (noise_shift == 17'd0) noise_shift <= 17'h1FFFF;
          end
          8'd7: mixer <= cur_v[5:0];
          8'd8, 8'd9, 8'd10: volume[cur_a[1:0]] <= cur_v[4:0];
          8'd11: env_period[7:0]  <= cur_v;
          8'd12: env_period[15:8] <= cur_v;
          8'd13: begin
            sh_cont     <= cur_v[3];
            sh_attack   <= cur_v[2];
            sh_alt      <= cur_v[1];
            sh_hold     <= cur_v[0];
            env_dir     <= {3{cur_v[2]}};
            env_running <= 3'b111;
            for (int i = 0; i < 3; i++) begin
              env_level[i] <= cur_v[2] ? 4'd0 : 4'd15;
              env_cnt[i]   <= '0;
            end
          end
          default: ;
        endcase
      end
      if (st == APPLY && cur_op == 2'd2 && cur_a[1:0] != 2'd3) mute[cur_a[1:0]] <= cur_v != 8'd0;
      if (zero_inc) tone_inc[msb_trk] <= '0;
      if (inc_store) tone_inc[trk] <= div_quo[31:0];
      if (env_reset_tone) begin
        env_dir[inc_store ? trk : msb_trk]     <= sh_attack;
        env_running[inc_store ? trk : msb_trk] <= 1'b1;
        env_level[inc_store ? trk : msb_trk]   <= sh_attack ? 4'd0 : 4'd15;
        env_cnt[inc_store ? trk : msb_trk]     <= '0;
      end
      if (st == ENV && !e_skip) begin
        env_cnt[trk] <= e_hit ? 16'd0 : e_cnt_n;
        if (e_step) env_level[trk] <= e_up ? e_lvl + 4'd1 : e_lvl - 4'd1;
        if (e_stop) env_running[trk] <= 1'b0;
        if (e_wrap) begin
          env_dir[trk]   <= e_dir_n;
          env_level[trk] <= e_dir_n ? 4'd0 : 4'd15;
        end
      end
      if (st == NOISE) begin
        if (n_fire) begin
          noise_shift <= {n_fb, noise_shift[16:1]};
          noise_cnt   <= '0;
        end else begin
          noise_cnt <= n_cnt_n;
        end
      end
      if (st == TRK) tone_phase[trk] <= t_phase_n;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st         <= IDLE;
      active     <= 1'b0;
      go_pending <= 1'b0;
      rptr       <= '0;
      sample_l   <= '0;
      sample_r   <= '0;
    end else begin
      if (tick_q) go_pending <= 1'b1;
      case (st)
        IDLE: begin
          if (!empty) begin
            cur  <= fifo[rptr[FIFO_BITS-1:0]];
            rptr <= rptr + 1'b1;
            st   <= APPLY;
          end else if (go_pending) begin
            go_pending <= tick_q;
            if (active) begin
              st  <= ENV;
              trk <= 2'd0;
              mix <= '0;
            end
          end
        end
        APPLY: begin
          st <= IDLE;
          if (cur_op == 2'd0) active <= 1'b1;
          if (msb_write && msb_period != 12'd0) begin
            trk  <= msb_trk;
            dvs  <= {2'b00, msb_period, 5'b00000};
            quo  <= {21'd2_000_000, 27'd0};
            rem  <= '0;
            dcnt <= 6'd21;
            st   <= DIV1;
          end
        end
        DIV1: begin
          rem  <= div_rem;
          quo  <= div_quo;
          dcnt <= dcnt - 6'd1;
          if (div_last) begin
            quo  <= {div_quo[15:0], 32'd0};
            rem  <= '0;
            dvs  <= 19'd22050;
            dcnt <= 6'd48;
            st   <= DIV2;
          end
        end
        DIV2: begin
          rem  <= div_rem;
          quo  <= div_quo;
          dcnt <= dcnt - 6'd1;
          if (div_last) st <= IDLE;
        end
        ENV: begin
          if (e_ret || trk == 2'd2) st <= NOISE;
          else trk <= trk + 2'd1;
        end
        NOISE: begin
          st  <= TRK;
          trk <= 2'd0;
        end
        TRK: begin
          if (!mute[trk] && t_active) mix <= mix + {2'b00, contrib(t_vol)};
          if (trk == 2'd2) st <= OUT;
          else trk <= trk + 2'd1;
        end
        OUT: begin
          sample_l <= clipped;
          sample_r <= clipped;
          st       <= IDLE;
        end
        default: st <= IDLE;
      endcase
    end
  end

  assign left  = {1'b0, sample_l, 3'b000};
  assign right = {1'b0, sample_r, 3'b000};
endmodule
`undef PSG_RESET_REGS
