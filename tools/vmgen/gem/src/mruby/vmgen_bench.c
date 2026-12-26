// 同じバイトコードを、上流の C の VM (この mrb) と、マイクロ命令の手順から生成した VM で走らせて比べる。
//   VMGen.names          -> 書き方の名前の並び
//   VMGen.generated(i, k) -> [ナノ秒, 答え]。k は 0 が短い方、1 が長い方
//   VMGen.upstream(i, k)  -> 同じ
//   VMGen.bench           -> 表の文字列 (歩数の差を取るので、起動の分は入らない。3 回の一番速い物)
#include <mruby.h>
#include <mruby/array.h>
#include <mruby/irep.h>
#include <mruby/string.h>
#include <mruby/variable.h>
#include <time.h>
#include "../../include/vm.h"
#include "../../include/vmgen_data.h" // tools/vmgen/gem.rb の生成物

static int64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static void put(uint64_t *mem, const vmgen_run_t *runs, uint32_t n, const uint64_t *words) {
  for (uint32_t i = 0; i < n; i++)
    for (uint32_t k = 0; k < runs[i].n; k++) mem[runs[i].at + k] = __builtin_bswap64(*words++);
}

// 時間 (ns)。答えは出力の文字列から
static int64_t generated(mrb_state *mrb, const vmgen_case_t *c, int64_t *answer) {
  vm_t *vm = calloc(1, sizeof *vm);
  if (vm) vm->mem = calloc((1u << 20) + 1, 8);
  if (!vm || !vm->mem) { free(vm); mrb_raise(mrb, E_RUNTIME_ERROR, "no memory for the generated VM"); }
  put(vm->mem, vmgen_base_runs, VMGEN_BASE_RUNS, vmgen_base_words);
  put(vm->mem, c->runs, c->nruns, c->words);
  vm->out = c->dev[0]; vm->dir = c->dev[1]; vm->up = c->dev[2]; vm->down = c->dev[3]; vm->drive = c->dev[4];
  vm->level = c->dev[5]; vm->ticks = c->dev[6]; vm->irqs = c->dev[7]; vm->rng = c->dev[8]; vm->run = (int)c->dev[9];
  const int64_t t = now_ns();
  vm_run(vm);
  const int64_t spent = now_ns() - t;
  const int ok = vm->halted == 1 && !vm->error;
  *answer = strtoll(vm->text, NULL, 10);
  free(vm->mem);
  free(vm);
  if (!ok) mrb_raise(mrb, E_RUNTIME_ERROR, "the generated VM stopped");
  return spent;
}

static int64_t upstream(mrb_state *mrb, const vmgen_case_t *c, int64_t *answer) {
  const int ai = mrb_gc_arena_save(mrb);
  mrb_gv_set(mrb, mrb_intern_lit(mrb, "$vmgen_quiet"), mrb_true_value());
  const int64_t t = now_ns();
  const mrb_value v = mrb_load_irep_buf(mrb, c->mrb, c->mrb_size);
  const int64_t spent = now_ns() - t;
  mrb_gc_arena_restore(mrb, ai);
  if (mrb->exc) { mrb_value e = mrb_obj_value(mrb->exc); mrb->exc = NULL; mrb_exc_raise(mrb, e); }
  if (!mrb_integer_p(v)) mrb_raise(mrb, E_RUNTIME_ERROR, "no answer");
  *answer = mrb_integer(v);
  return spent;
}

typedef int64_t (*runner_t)(mrb_state *, const vmgen_case_t *, int64_t *);
static mrb_value one(mrb_state *mrb, runner_t run) {
  mrb_int i, k;
  mrb_get_args(mrb, "ii", &i, &k);
  if (i < 0 || i >= VMGEN_STYLES || k < 0 || k > 1) mrb_raise(mrb, E_ARGUMENT_ERROR, "no such case");
  int64_t answer = 0;
  const int64_t t = run(mrb, &vmgen_cases[i * 2 + k], &answer);
  const mrb_value pair[2] = {mrb_int_value(mrb, t), mrb_int_value(mrb, answer)};
  return mrb_ary_new_from_values(mrb, 2, pair);
}
static mrb_value vmgen_generated(mrb_state *mrb, mrb_value self) { return one(mrb, generated); }
static mrb_value vmgen_upstream(mrb_state *mrb, mrb_value self) { return one(mrb, upstream); }

static mrb_value vmgen_names(mrb_state *mrb, mrb_value self) {
  mrb_value a = mrb_ary_new(mrb);
  for (int i = 0; i < VMGEN_STYLES; i++) mrb_ary_push(mrb, a, mrb_str_new_cstr(mrb, vmgen_cases[i * 2].name));
  return a;
}

static mrb_value vmgen_bench(mrb_state *mrb, mrb_value self) {
  char line[128];
  snprintf(line, sizeof line, "%-11s %10s %10s %7s\n", "ns/step", "generated", "upstream", "ratio");
  mrb_value out = mrb_str_new_cstr(mrb, line);
  static const runner_t RUN[2] = {generated, upstream};
  for (int i = 0; i < VMGEN_STYLES; i++) {
    double ns[2];
    int64_t want = 0;
    for (int w = 0; w < 2; w++) {
      int64_t best[2] = {INT64_MAX, INT64_MAX};
      for (int k = 0; k < 2; k++)
        for (int n = 0; n < 3; n++) {
          int64_t answer = 0;
          const int64_t t = RUN[w](mrb, &vmgen_cases[i * 2 + k], &answer);
          if (t < best[k]) best[k] = t;
          if (k == 1 && w == 0) want = answer;
          if (k == 1 && w == 1 && answer != want) mrb_raisef(mrb, E_RUNTIME_ERROR, "%s: the answers differ", vmgen_cases[i * 2].name);
        }
      ns[w] = (double)(best[1] - best[0]) / (16.0 * (vmgen_cases[i * 2 + 1].steps - vmgen_cases[i * 2].steps));
    }
    snprintf(line, sizeof line, "%-11s %10.1f %10.1f %7.2f\n", vmgen_cases[i * 2].name, ns[0], ns[1], ns[0] / ns[1]);
    mrb_str_cat_cstr(mrb, out, line);
  }
  return out;
}

void mrb_picoruby_vmgen_bench_gem_init(mrb_state *mrb) {
  struct RClass *m = mrb_define_module(mrb, "VMGen");
  mrb_define_module_function(mrb, m, "names", vmgen_names, MRB_ARGS_NONE());
  mrb_define_module_function(mrb, m, "generated", vmgen_generated, MRB_ARGS_REQ(2));
  mrb_define_module_function(mrb, m, "upstream", vmgen_upstream, MRB_ARGS_REQ(2));
  mrb_define_module_function(mrb, m, "bench", vmgen_bench, MRB_ARGS_NONE());
}
void mrb_picoruby_vmgen_bench_gem_final(mrb_state *mrb) {}
