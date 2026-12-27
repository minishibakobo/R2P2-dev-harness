// 公式の VM (PicoRuby の C の VM) の、ブラウザ版の口 (../versus.rb が build する)。同じ mruby bytecode を渡し、LCD.put まで 1 歩ずつ走らせる
#include <mruby.h>
#include <mruby/array.h>
#include <mruby/class.h>
#include <mruby/dump.h>
#include <mruby/gc.h>
#include <mruby/proc.h>
#define CELLS 76800
static mrb_state *mrb;
static mrb_value fiber;
static struct RArray *screen;
static uint32_t rgba[CELLS];

// 1 歩の終わり。プログラムの全体を 1 つの fiber で走らせておき、ここで呼んだ側へ戻る
static mrb_value put(mrb_state *m, mrb_value self) {
  mrb_int x, y, c;
  mrb_get_args(m, "iii", &x, &y, &c);
  return mrb_fiber_yield(m, 0, NULL);
}
int off_load(const uint8_t *code, uint32_t n) {
  if (mrb) mrb_close(mrb);
  screen = NULL;
  if (!(mrb = mrb_open())) return 0;
  mrb_define_class_method(mrb, mrb_define_class(mrb, "LCD", mrb->object_class), "put", put, MRB_ARGS_REQ(3));
  mrb_irep *irep = mrb_read_irep_buf(mrb, code, n);
  if (!irep) return 0;
  struct RProc *proc = mrb_proc_new(mrb, irep);
  MRB_PROC_SET_TARGET_CLASS(proc, mrb->object_class);
  fiber = mrb_fiber_new(mrb, proc);
  mrb_gc_register(mrb, fiber);
  return !mrb->exc;
}
int off_step(void) {
  const int ai = mrb_gc_arena_save(mrb);
  mrb_fiber_resume(mrb, fiber, 0, NULL);
  mrb_gc_arena_restore(mrb, ai);
  return mrb->exc ? 0 : 5;
}
static int find(mrb_state *m, struct RBasic *o, void *d) {
  if (o->tt == MRB_TT_ARRAY && ARY_LEN((struct RArray *)o) == CELLS) screen = (struct RArray *)o;
  return MRB_EACH_OBJ_OK;
}
const uint32_t *off_picture(void) {
  static const uint32_t PALETTE[8] = {0xff160a1c, 0xff7a5bff, 0xff54b4ff, 0xffd6f1ff, 0xffffd47f, 0xffc6f0a8, 0xffffffff, 0xffffffff};
  if (!screen) mrb_objspace_each_objects(mrb, find, NULL);
  if (!screen) return NULL;
  for (int i = 0; i < CELLS; i++) rgba[i] = PALETTE[mrb_integer(ARY_PTR(screen)[i]) & 7];
  return rgba;
}
uint32_t off_sum(void) {
  if (!screen) mrb_objspace_each_objects(mrb, find, NULL);
  uint64_t t = 0;
  for (int i = 0; screen && i < CELLS; i++) t = (t * 31 + (uint64_t)mrb_integer(ARY_PTR(screen)[i])) & 65535;
  return (uint32_t)t;
}
void mrb_picoruby_vmgen_official_gem_init(mrb_state *m) {}
void mrb_picoruby_vmgen_official_gem_final(mrb_state *m) {}
