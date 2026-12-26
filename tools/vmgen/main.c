// 生成した VM を走らせる: vm <start.hex> <dev.txt>。3 つ目に参照の列 (VM_TRACE で作った物)、4 つ目に終わりの記憶の書き先。VM_COUNT で作った物は、数を stderr に出す
#include "vm.h"
#include <time.h>
#define WORDS (1u << 20)
#ifdef MEM_BYTES // 記憶のバイトの並び (vm_body.h)
#define WORD(w) __builtin_bswap64(w)
#else
#define WORD(w) (w)
#endif

static void die(const char *what) { fprintf(stderr, "%s\n", what); exit(2); }
int main(int argc, char **argv) {
  if (argc < 3) die("vm <start.hex> <dev.txt>");
  static vm_t vm;
  vm.mem = calloc(WORDS + 1, 8);
  FILE *f = fopen(argv[1], "r");
  if (!f) die(argv[1]);
  char line[64];
  for (uint32_t at = 0; fgets(line, sizeof line, f);)
    if (line[0] == '@') at = (uint32_t)strtoul(line + 1, NULL, 16);
    else if (at < WORDS) vm.mem[at++] = WORD(strtoull(line, NULL, 16));
  fclose(f);
  f = fopen(argv[2], "r");
  if (!f || fscanf(f, "%u %u %u %u %u %u %u %u %u %d", &vm.out, &vm.dir, &vm.up, &vm.down, &vm.drive, &vm.level, &vm.ticks, &vm.irqs, &vm.rng, &vm.run) != 10) die(argv[2]);
  fclose(f);
  if (argc > 3 && !(vm.trace = fopen(argv[3], "r"))) die(argv[4]);
  vm.herd_off = getenv("HERD_OFF") != NULL; // 群れを使わない時と比べる
  struct timespec a, b;
  clock_gettime(CLOCK_MONOTONIC, &a);
  const int r = vm_run(&vm);
  clock_gettime(CLOCK_MONOTONIC, &b);
  fflush(stdout);
  const double s = (double)(b.tv_sec - a.tv_sec) + (double)(b.tv_nsec - a.tv_nsec) * 1e-9;
  fprintf(stderr, "%s %d %llu insns %.4f s\n", vm.error ? "error" : vm.halted == 1 ? "halted" : vm.halted == 2 ? "same" : vm.halted == 3 ? "between" : r == 9 ? "differs" : "limit", r, (unsigned long long)vm.insns, s);
  if (vm.herd_runs | vm.herd_gave_up) fprintf(stderr, "herd %llu runs %llu objects %llu gave up %llu flushes\n", (unsigned long long)vm.herd_runs, (unsigned long long)vm.herd_objects, (unsigned long long)vm.herd_gave_up, (unsigned long long)vm.herd_flushes);
#ifdef VM_COUNT
  extern uint64_t vm_count[128][4096];
  for (int i = 0; i < 128; i++) for (int k = 0; k < 4096; k++) if (vm_count[i][k]) fprintf(stderr, "row %d %d %llu\n", i, k, (unsigned long long)vm_count[i][k]);
#endif
  if (argc > 4 && (f = fopen(argv[4], "w"))) {
    for (uint32_t i = 0; i < WORDS; i++) fprintf(f, "%016llx\n", (unsigned long long)WORD(vm.mem[i]));
    fclose(f);
  }
#ifdef VM_TRACE
  for (uint32_t i = 0; i < vm.nctx; i++) fprintf(stderr, "ctx %u %u %u %u %u\n", vm.ctxs[i][0], vm.ctxs[i][1], vm.ctxs[i][2], vm.ctxs[i][3], vm.ctxs[i][4]);
#endif
  return vm.error || r == 9;
}
