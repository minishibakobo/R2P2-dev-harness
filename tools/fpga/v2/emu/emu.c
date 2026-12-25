/* エミュレーターの C の口: Spinel が emu.rb から作った C を取り込み、JS から呼ぶ関数を出す。
   音は picoruby-psg の音源の C (ports/common/psg.c) をそのまま使う (板の回路 chromatic_rite_psg.sv が標本ごとに同じ値を作る物) */
#include "emu.gen.c"
#include <emscripten.h>
#include <signal.h>
#include <string.h>
#include "psg.h"

int sigaltstack(const stack_t *restrict a, stack_t *restrict b) { (void)a; (void)b; return -1; } /* Spinel が stack あふれを見るのに使う。wasm に無い */

EMSCRIPTEN_KEEPALIVE int emu_start(void) { return main(0, 0); }
EMSCRIPTEN_KEEPALIVE int emu_step(int ms, int buttons, int budget) { return (int)sp_emu_frame(ms, buttons, budget); }
EMSCRIPTEN_KEEPALIVE int emu_time(void) { return (int)sp_emu_ms(); }
EMSCRIPTEN_KEEPALIVE int emu_done(void) { return (int)sp_emu_over(); }

psg_cs_token_t PSG_enter_critical(void) { return 0; }
void PSG_exit_critical(psg_cs_token_t token) { (void)token; }

/* src/mruby/psg.c の reset_psg */
EMSCRIPTEN_KEEPALIVE void emu_psg_init(void)
{
  memset(&psg, 0, sizeof(psg));
  psg.noise_shift = 0x1FFFF;
  psg.r.volume[0] = psg.r.volume[1] = psg.r.volume[2] = 15;
  psg.r.mixer = 0x38;
  psg.mute_mask = 0x07;
  psg.pan[0] = psg.pan[1] = psg.pan[2] = 8;
}

/* 1 つの命令: mute が 0 ならレジスタ、1 なら mute */
EMSCRIPTEN_KEEPALIVE void emu_psg_write(int mute, int a, int v)
{
  psg_packet_t pkt;
  memset(&pkt, 0, sizeof(pkt));
  pkt.op = mute ? PSG_PKT_CH_MUTE : PSG_PKT_REG_WRITE;
  pkt.reg = (uint8_t)a;
  pkt.val = (uint8_t)v;
  PSG_process_packet(&pkt);
}

/* n 標本 (4,096 まで、22,050 Hz、上 16 bit が左、下が右、12 bit の値) を作り、置いた番地を返す */
EMSCRIPTEN_KEEPALIVE uint32_t *emu_psg_render(int n)
{
  static uint32_t buf[4096];
  PSG_render_block(buf, n > 4096 ? 4096 : n);
  return buf;
}
