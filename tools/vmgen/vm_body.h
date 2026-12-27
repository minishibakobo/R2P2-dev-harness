// 生成した手順が使う部品
typedef uint32_t __attribute__((may_alias)) u32a;
typedef uint16_t __attribute__((may_alias)) u16a;
typedef uint8_t __attribute__((may_alias)) u8a;
// 速い道の並べ方 (c.rb の頭)。「最後の呼び出し」を約束できて、引数を 8 個レジスタで渡せる所
#if defined(__clang__) && defined(__aarch64__) && !defined(VM_GOTO)
#define VM_TAIL
#endif
// 画面への 1 文字。app に組み込む時 (VM_CAPTURE) は vm の中に貯める
#ifdef VM_CAPTURE
#define VM_PUTC(c) do { if (vm->text_n < sizeof vm->text - 1) vm->text[vm->text_n++] = (c); } while (0)
#else
#define VM_PUTC(c) putchar(c)
#endif
#define UNLIKELY(x) __builtin_expect(!!(x), 0)
// 番地。回路は下の 27 bit だけを使う。ここでは切らない (手順の番地はいつも記憶か装置の中)。VM_TRACE では外に出ていないことを見る
#ifdef VM_TRACE
#define AT(p) ({ const uint64_t at_ = (uint64_t)(p); if (UNLIKELY(at_ >> 27)) { fprintf(stderr, "line %d: address %llx\n", __LINE__, (unsigned long long)at_); exit(3); } at_; })
#else
#define AT(p) (p)
#endif

static __attribute__((noinline, cold)) uint32_t dev_read(vm_t *vm, uint32_t a) {
  switch (a) {
  case MMIO_GPIO_OUT: return vm->out;
  case MMIO_GPIO_DIR: return vm->dir;
  case MMIO_GPIO_IN: return (vm->dir & vm->out) | (~vm->dir & ((vm->drive & vm->level) | (~vm->drive & ~vm->down)));
  case MMIO_GPIO_PULL_UP: return vm->up;
  case MMIO_GPIO_PULL_DOWN: return vm->down;
  case MMIO_TIMER_TICKS: return vm->ticks;
  case MMIO_IRQ: return vm->irqs;
  case MMIO_RNG: vm->rng ^= vm->rng << 13; vm->rng ^= vm->rng >> 17; vm->rng ^= vm->rng << 5; return vm->rng;
  }
  fprintf(stderr, "read of %08x\n", a); exit(3);
}
static __attribute__((noinline, cold)) void dev_write(vm_t *vm, uint32_t a, uint32_t v) {
  switch (a) {
  case MMIO_GPIO_OUT: vm->out = v; return;
  case MMIO_GPIO_DIR: vm->dir = v; return;
  case MMIO_GPIO_PULL_UP: vm->up = v; return;
  case MMIO_GPIO_PULL_DOWN: vm->down = v; return;
  case MMIO_WFI: vm->ticks++; vm->irqs |= 1; return;
  case MMIO_IRQ: vm->irqs &= ~v; return;
#ifdef VM_SLICE
  case MMIO_LCD_PUT: vm->pause = 1; return;
#else
  case MMIO_LCD_PUT: return;
#endif
  case MMIO_PSG_SELECT: case MMIO_PSG_REG: case MMIO_PSG_MUTE: return;
  }
  fprintf(stderr, "write of %08x\n", a); exit(3);
}

// 記憶のバイトの並び。番地はビッグエンディアン (回路と同じ) なので、
//   MEM_BYTES: 記憶もその並びのまま持ち、語の読み書きで裏返す (bswap)。命令の取り出しが 1 回の読みで済む。x86-64 と ARM はこちらが速い
//   無ければ: 64 bit の語を機械の並びで持ち、小さい読み書きの番地の下を裏返す。bswap の無い wasm 向き
#ifdef MEM_BYTES
typedef uint64_t __attribute__((may_alias, aligned(1))) u64u;
#define LD8C(p) ((uint64_t)((u8a *)M)[AT(p)])
#define LD16C(p) ((uint64_t)__builtin_bswap16(*(u16a *)((u8a *)M + AT(p))))
#define LD32C(p) ((uint64_t)__builtin_bswap32(*(u32a *)((u8a *)M + AT(p))))
#define LD64C(p) (__builtin_bswap64(*(uint64_t *)((u8a *)M + AT(p))))
#define ST8C(p, v) (((u8a *)M)[AT(p)] = (uint8_t)(v))
#define ST32C(p, v) (*(u32a *)((u8a *)M + AT(p)) = __builtin_bswap32((uint32_t)(v)))
#define ST64C(p, v) (*(uint64_t *)((u8a *)M + AT(p)) = __builtin_bswap64(v))
#define CODE(at) (__builtin_bswap64(*(const u64u *)((const u8a *)M + (at))))
#define GETT(v) (((u8a *)M)[(v) + 3] & 15u)
#define GETP(v) (__builtin_bswap64(*(uint64_t *)((u8a *)M + (v) + 8)))
#define PUTV(p, t, q) do { const uint64_t v_ = (p); *(uint64_t *)((u8a *)M + v_) = (uint64_t)(t) << 24; *(uint64_t *)((u8a *)M + v_ + 8) = __builtin_bswap64(q); } while (0)
#else
#define LD8C(p) ((uint64_t)((u8a *)M)[AT(p) ^ 7])
#define LD16C(p) ((uint64_t)((u16a *)M)[(AT(p) >> 1) ^ 3])
#define LD32C(p) ((uint64_t)((u32a *)M)[(AT(p) >> 2) ^ 1])
#define LD64C(p) (M[AT(p) >> 3])
#define ST8C(p, v) (((u8a *)M)[AT(p) ^ 7] = (uint8_t)(v))
#define ST32C(p, v) (((u32a *)M)[(AT(p) >> 2) ^ 1] = (uint32_t)(v))
#define ST64C(p, v) (M[AT(p) >> 3] = (v))
#define CODE(at) ({ const uint32_t p_ = (at), s_ = (p_ & 7) * 8; M[p_ >> 3] << s_ | (M[(p_ >> 3) + 1] >> 1) >> (63 - s_); })
#define GETT(v) ((uint32_t)(M[(v) >> 3] >> 32) & 15)
#define GETP(v) (M[((v) >> 3) + 1])
#define PUTV(p, t, q) do { const uint32_t v_ = (p); M[v_ >> 3] = (uint64_t)(t) << 32; M[(v_ >> 3) + 1] = (q); } while (0)
#endif
#define LD8 LD8C
#define LD16 LD16C
#define LD64 LD64C
#define ST8 ST8C
#define ST64 ST64C
// 装置は 32 bit の読み書きだけ
#define LD32D(p) ({ const uint32_t p_ = AT(p); UNLIKELY(p_ >= MMIO_BASE) ? (uint64_t)dev_read(vm, p_) : LD32C(p_); })
#define ST32D(p, v) do { const uint32_t p_ = AT(p); if (UNLIKELY(p_ >= MMIO_BASE)) dev_write(vm, p_, (uint32_t)(v)); else ST32C(p_, v); } while (0)
#ifdef VM_TRACE
// 装置を見ない所が装置を触ったら止める
#define NOT_DEVICE(p) ({ const uint32_t q_ = AT(p); if (q_ >= MMIO_BASE) { fprintf(stderr, "line %d touches the device %08x\n", __LINE__, q_); exit(3); } q_; })
#define LD32(p) LD32C(NOT_DEVICE(p))
#define ST32(p, v) ST32C(NOT_DEVICE(p), v)
#else
#define NOT_DEVICE(p) (p)
#define LD32 LD32C
#define ST32 ST32C
#endif
#define MC_CLEAR() do { vm->gen++; memset(vm->mc, 0, sizeof vm->mc); memset(vm->site, 0, sizeof vm->site); } while (0)
#define SITE(pc) (&vm->site[((pc) ^ (pc) >> 10) & 1023])
// 物 p の iv の行の番地。表の 1 つ目の行で当たらなければ 0 (手順の iv_type と iv_row の、よく通る道)
static inline uint64_t iv_at(const uint64_t *M, uint64_t p, uint32_t sym) {
  const uint32_t tt = (uint32_t)LD8C(p + H_FLAGS + 3);
  if (UNLIKELY(tt < TT_OBJECT || tt > TT_EXCEPTION)) return 0;
  const uint64_t t = LD32C(p + IV);
  if (UNLIKELY(!t)) return 0;
  const uint64_t at = LD32C(t + MT_ROWS) + (sym & (LD32C(t + MT_CAPA) - 1) & 0xFFFF) * 24;
  return LD32C(at) == sym ? at : 0;
}
static inline uint32_t mc_hash(uint32_t cls, uint32_t s) { return ((cls >> 6) ^ s ^ (s >> 10) ^ (cls >> 16 & 255)) & 1023; }

static inline uint32_t int_op(int op, uint64_t x, uint64_t y, uint64_t *q) {
  const int64_t a = (int64_t)x, b = (int64_t)y;
  int64_t r;
  if (op == 0) { const int over = __builtin_mul_overflow(a, b, &r); *q = (uint64_t)r; return over; }
  if (b == 0) return 2;
  if (b == -1) { *q = op == 1 ? 0 - x : 0; return op == 1 && a == INT64_MIN; }
  if (op == 1) { r = a / b; if (a % b != 0 && (a ^ b) < 0) r--; } else { r = a % b; if (r != 0 && (r ^ b) < 0) r += b; }
  *q = (uint64_t)r;
  return 0;
}

// w (pc から 8 バイト) の i バイト目から
#define B(i) ((uint32_t)(w >> (56 - 8 * (i))) & 255)
#define H(i) ((uint32_t)(w >> (48 - 8 * (i))) & 65535)
// 作り分け: VM_TRACE は参照の列と命令ごとに比べる (境目で一時の値にごみを入れる。C で済ませた後は、参照がそこへ戻るまで列を読み飛ばす。insns は読んだ行)、VM_COUNT は命令と行ごとに通った数を数える、VM_STEP は行を 1 つずつ出す
#if defined(VM_TRACE)
// 呼び出しから戻った時、使い終わった一時のレジスタ (呼ばれた側の窓の 2 つ目から、自分のレジスタの終わりまで) と、入った枠の、まだ書いていないレジスタを nil にする。GC はそこの古い値も
// 生きていると見るので、残りかすが違うと解放の時期がずれる。参照の側でも同じ事をする (check.rb の Clean)
static void clean(uint64_t *M, uint32_t from, uint32_t to) { for (; from < to; from += 8) ST64C(from, 0); }
// 走った context と、その時の stack の範囲 (広げて引っ越したら、もう 1 つ)
static void seen_context(vm_t *vm, uint64_t *M, uint32_t ctx) {
  for (uint32_t i = 0; i < vm->nctx; i++) if (vm->ctxs[i][0] == ctx && vm->ctxs[i][1] == (uint32_t)LD32C(ctx + CTX_STBASE) && vm->ctxs[i][3] == (uint32_t)LD32C(ctx + CTX_CIBASE)) return;
  if (vm->nctx == 64) return;
  uint32_t *x = vm->ctxs[vm->nctx++];
  x[0] = ctx; x[1] = (uint32_t)LD32C(ctx + CTX_STBASE); x[2] = (uint32_t)LD32C(ctx + CTX_STEND); x[3] = (uint32_t)LD32C(ctx + CTX_CIBASE); x[4] = (uint32_t)LD32C(ctx + CTX_CIEND);
}
#define SEEN() do { \
    unsigned a_, b_; \
    const int late_ = vm->skipped; \
    int wait_ = late_ ? 50000000 : 1; \
    seen_context(vm, M, (uint32_t)S->r_ctx); \
    { const uint32_t up_ = late_ ? vm->window : (uint32_t)r_ci < vm->last_ci ? (uint32_t)LD32C(r_ci + CI_SIZE + CI_STACK) : 0; \
      const uint32_t end_ = (uint32_t)r_base + 16 * (uint32_t)LD16C(S->r_irep + I_NREGS); \
      const uint32_t at_ = (uint32_t)LD32C(S->r_ctx + CTX_CIBASE) ^ (uint32_t)LD32C(S->r_ctx + CTX_STBASE) << 1; /* 引っ越した時は掃除しない */ \
      if (vm->last_ctx == (uint32_t)S->r_ctx && vm->last_at == at_) { \
        if (up_) clean(M, up_ + 16, end_); \
        else if ((uint32_t)r_ci > vm->last_ci && fpc == (uint32_t)LD32C(S->r_irep + I_ISEQ)) { const uint32_t n_ = (uint32_t)LD8C(r_ci + CI_N); clean(M, (uint32_t)r_base + 16 * (2 + ((n_ & 15) == 15 ? 1 : n_ & 15) + (n_ >> 4 & 1)), end_); \
          const uint32_t by_ = (uint32_t)r_ci - CI_SIZE, proc_ = (uint32_t)LD32C(by_ + CI_PROC); /* 呼んだ枠との間のすき間も (罠の窓は 1 つ空ける) */ \
          if (proc_) { const uint32_t k_ = (uint32_t)LD8C(by_ + CI_N), given_ = 2 + ((k_ & 15) == 15 ? 1 : k_ & 15) + (k_ >> 4 & 1), regs_ = (uint32_t)LD16C(LD32C(proc_ + P_BODY) + I_NREGS); /* 引数がレジスタの数より多い時は、その上も生きている */ \
            clean(M, (uint32_t)LD32C(by_ + CI_STACK) + 16 * (regs_ > given_ ? regs_ : given_), (uint32_t)r_base); } } \
      } \
      vm->last_at = at_; } \
    vm->last_ci = (uint32_t)r_ci; vm->last_ctx = (uint32_t)S->r_ctx; \
    vm->skipped = 0; \
    S->r_t3 = S->r_t4 = S->r_dst = S->m = S->yp = 0xDEADBEEFDEADBEEFull; S->yt = 9; \
    do { \
      if (fscanf(vm->trace, "%x %x", &a_, &b_) != 2) { herd_flush(vm, M); vm->halted = late_ ? 3 : 2; return 0; } \
      vm->insns++; \
    } while (--wait_ && (a_ != fpc || b_ != (uint32_t)r_ci || --vm->times > 0)); \
    if (a_ != fpc || b_ != (uint32_t)r_ci) { fprintf(stderr, "DIFF at insn %llu: pc %x ci %x, reference pc %x ci %x\n", (unsigned long long)vm->insns, fpc, (uint32_t)r_ci, a_, b_); return 9; } \
    } while (0)
#define SKIPPED(w) (vm->skipped = 1, vm->window = (uint32_t)(w), vm->times = 0)
#define PART_SKIPPED(w, n) (vm->skipped = 1, vm->window = (uint32_t)(w), vm->times = (int)(n))
#elif defined(VM_COUNT)
#define SKIPPED(w)
#define PART_SKIPPED(w, n)
#define SEEN() (vm->insns++)
#else
#define SKIPPED(w)
#define PART_SKIPPED(w, n)
#define SEEN()
#endif
#ifdef VM_COUNT
uint64_t vm_count[128][4096];
#define COUNT_FROM(op) const uint32_t from_ = (op) & 127
#define STEP(i) (vm_count[from_][i]++)
#else
#define COUNT_FROM(op)
#ifdef VM_STEP
#define STEP(i) fprintf(stderr, "u %d insn %llu x %u.%llx y %u.%llx m %llx\n", i, (unsigned long long)vm->insns, xt, (unsigned long long)xp, yt, (unsigned long long)yp, (unsigned long long)m)
#else
#define STEP(i)
#endif
#endif
