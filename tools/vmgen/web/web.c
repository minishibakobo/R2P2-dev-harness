// ブラウザ版の口 (demo.rb が build する)。記憶を渡し、1 コマずつ走らせ、画面の配列を絵にする
#include "vm.h"
#include "web_layout.h" // demo.rb の生成物: 番地の定数
static vm_t *vm;
static uint32_t screen_at, rgba[WEB_CELLS];
#ifdef MEM_BYTES
#define WORD(w) __builtin_bswap64(w)
#else
#define WORD(w) (w)
#endif
#define W32(at) ((uint32_t)(WORD(vm->mem[(at) >> 3]) >> ((at) & 4 ? 0 : 32)))

// words は {語の番地, 続く数, 語 ...} の並び。初めは 0 の記憶へ、重ねて何度でも
void web_reset(uint32_t dev[10], int herd_off) {
  if (vm) { free(vm->mem); free(vm->state); free(vm); }
  vm = calloc(1, sizeof *vm);
  vm->mem = calloc(WEB_WORDS + 1, 8);
  vm->out = dev[0]; vm->dir = dev[1]; vm->up = dev[2]; vm->down = dev[3]; vm->drive = dev[4]; vm->level = dev[5]; vm->ticks = dev[6]; vm->irqs = dev[7]; vm->rng = dev[8]; vm->run = (int)dev[9];
  vm->herd_off = herd_off;
  screen_at = 0;
}
void web_words(uint32_t at, uint32_t n, const uint32_t *w) { for (uint32_t i = 0; i < n; i++) vm->mem[at + i] = WORD((uint64_t)w[2 * i] << 32 | w[2 * i + 1]); }
// プログラムの中の印の数 (12345678) を、粒の数に
int web_count(uint32_t from, uint32_t to, uint32_t n) {
  int found = 0;
  for (uint32_t p = from; p < to; p++) {
    uint32_t v = 0;
    for (int k = 0; k < 4; k++) v = v << 8 | (uint32_t)(WORD(vm->mem[(p + k) >> 3]) >> (56 - 8 * ((p + k) & 7)) & 255);
    if (v != 12345678) continue;
    for (int k = 0; k < 4; k++) { const uint32_t q = p + k, s = 56 - 8 * (q & 7); uint64_t w = WORD(vm->mem[q >> 3]); w = (w & ~(255ull << s)) | (uint64_t)(n >> (24 - 8 * k) & 255) << s; vm->mem[q >> 3] = WORD(w); }
    found++;
  }
  return found;
}
// 1 コマ。5 なら続きがある
int web_frame(void) { return vm_run(vm); }
int web_runs(void) { return (int)vm->herd_runs; }
int web_gave_up(void) { return (int)vm->herd_gave_up; }
// 画面の配列 (長さ WEB_CELLS) を、heap の page をたどって探す
static uint32_t find_screen(void) {
  for (uint32_t page = W32(WEB_HEAPS); page; page = W32(page + WEB_HP_NEXT))
    for (uint32_t i = 0, p = page + WEB_HP_OBJECTS; i < WEB_PAGE_SLOTS; i++, p += WEB_SLOT)
      if ((W32(p + 4) & 255) == WEB_TT_ARRAY && W32(p + WEB_A_LEN) == WEB_CELLS) return p;
  return 0;
}
const uint32_t *web_picture(void) {
  static const uint32_t PALETTE[8] = {0xff160a1c, 0xff7a5bff, 0xff54b4ff, 0xffd6f1ff, 0xffffd47f, 0xffc6f0a8, 0xffffffff, 0xffffffff};
  if (!screen_at) screen_at = find_screen();
  if (!screen_at) return 0;
  const uint32_t at = W32(screen_at + WEB_A_PTR);
  for (uint32_t i = 0; i < WEB_CELLS; i++) rgba[i] = PALETTE[WORD(vm->mem[(at + 16 * i + 8) >> 3]) & 7];
  return rgba;
}
// 画面の配列の全部をまぜた数 (bench.rb で、公式の VM の画面と同じかを見る)
uint32_t web_sum(void) {
  if (!screen_at) screen_at = find_screen();
  const uint32_t at = screen_at ? W32(screen_at + WEB_A_PTR) : 0;
  uint64_t t = 0;
  for (uint32_t i = 0; at && i < WEB_CELLS; i++) t = (t * 31 + WORD(vm->mem[(at + 16 * i + 8) >> 3])) & 65535;
  return (uint32_t)t;
}
