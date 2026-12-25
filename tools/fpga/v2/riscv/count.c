// qemu-user (riscv64) の plugin: 走った命令を数え、v2 と同じ大きさの cache (命令 8 KB 直接写像 32 バイト、データ 8 KB 2 way 16 バイト) を通す。
// 出すのは setup.sh が作る qemu。環境変数 PCS=<file> で、番地ごとの回数も書く。qemu-plugin.h が無くてもよいよう、使う宣言だけを書いてある
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#define EXP __attribute__((visibility("default")))
typedef uint64_t qemu_plugin_id_t; typedef uint32_t minfo;
struct qemu_plugin_tb; struct qemu_plugin_insn;
extern void qemu_plugin_register_vcpu_tb_trans_cb(qemu_plugin_id_t, void(*)(qemu_plugin_id_t, struct qemu_plugin_tb*));
extern size_t qemu_plugin_tb_n_insns(const struct qemu_plugin_tb*);
extern struct qemu_plugin_insn* qemu_plugin_tb_get_insn(const struct qemu_plugin_tb*, size_t);
extern uint64_t qemu_plugin_insn_vaddr(const struct qemu_plugin_insn*);
extern size_t qemu_plugin_insn_size(const struct qemu_plugin_insn*);
extern const void* qemu_plugin_insn_data(const struct qemu_plugin_insn*);
extern void qemu_plugin_register_vcpu_insn_exec_cb(struct qemu_plugin_insn*, void(*)(unsigned, void*), int, void*);
extern void qemu_plugin_register_vcpu_mem_cb(struct qemu_plugin_insn*, void(*)(unsigned, minfo, uint64_t, void*), int, int, void*);
extern int qemu_plugin_mem_is_store(minfo);
extern void qemu_plugin_register_atexit_cb(qemu_plugin_id_t, void(*)(qemu_plugin_id_t, void*), void*);
extern void qemu_plugin_outs(const char*);
EXP int qemu_plugin_version = 1;
static uint64_t n, im, dm, ld, st, wb, jmp, mul, dv, fp, last;
static uint64_t it[256]; static uint64_t dt[256][2]; static uint8_t dd[256][2], lru[256];
typedef struct { uint64_t pc; uint32_t w; uint8_t len; uint64_t c; } In; static In *all[4000000]; static size_t na;
static void ex(unsigned c, void *u) { In *i = u; n++; i->c++;
  uint64_t l = i->pc >> 5; if (it[l & 255] != l + 1) { im++; it[l & 255] = l + 1; }
  if (((i->pc + i->len - 1) >> 5) != l) { l++; if (it[l & 255] != l + 1) { im++; it[l & 255] = l + 1; } }
  if (last && i->pc != last) jmp++; last = i->pc + i->len;
  if (i->len == 4) { uint32_t w = i->w, op = w & 127; if ((op == 0x33 || op == 0x3b) && (w >> 25) == 1) { if (w & 0x4000) dv++; else mul++; } if (op == 0x53 || op == 0x43 || op == 0x47 || op == 0x4b || op == 0x4f) fp++; } }
static void mem(unsigned c, minfo mi, uint64_t a, void *u) { int s = qemu_plugin_mem_is_store(mi); if (s) st++; else ld++;
  uint64_t l = a >> 4; int k = l & 255, w; if (dt[k][0] == l + 1) w = 0; else if (dt[k][1] == l + 1) w = 1; else { dm++; w = lru[k]; if (dd[k][w] && dt[k][w]) wb++; dt[k][w] = l + 1; dd[k][w] = 0; }
  if (s) dd[k][w] = 1; lru[k] = !w; }
static void tr(qemu_plugin_id_t id, struct qemu_plugin_tb *tb) { size_t m = qemu_plugin_tb_n_insns(tb);
  for (size_t j = 0; j < m; j++) { struct qemu_plugin_insn *q = qemu_plugin_tb_get_insn(tb, j); In *i = malloc(sizeof *i); i->pc = qemu_plugin_insn_vaddr(q); i->len = qemu_plugin_insn_size(q); i->w = 0; i->c = 0; if (na < 4000000) all[na++] = i; memcpy(&i->w, qemu_plugin_insn_data(q), i->len);
    qemu_plugin_register_vcpu_insn_exec_cb(q, ex, 0, i); qemu_plugin_register_vcpu_mem_cb(q, mem, 0, 3, 0); } }
static void done(qemu_plugin_id_t id, void *p) { char b[400]; snprintf(b, 400, "CNT insn %lu imiss %lu dmiss %lu load %lu store %lu wb %lu jump %lu mul %lu div %lu fp %lu\n", n, im, dm, ld, st, wb, jmp, mul, dv, fp); qemu_plugin_outs(b); if (getenv("PCS")) { FILE *f = fopen(getenv("PCS"), "w"); for (size_t j = 0; j < na; j++) fprintf(f, "%lx %lu\n", all[j]->pc, all[j]->c); fclose(f); } }
EXP int qemu_plugin_install(qemu_plugin_id_t id, const void *info, int argc, char **argv) { qemu_plugin_register_vcpu_tb_trans_cb(id, tr); qemu_plugin_register_atexit_cb(id, done, 0); return 0; }
