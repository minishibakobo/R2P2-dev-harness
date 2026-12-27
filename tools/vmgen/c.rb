# マイクロ命令の手順 (fpga/v2/ucode/*.rb、生成した手順も) から、C の通訳を作る (Ruby コード)。
# 手順の 1 行 (72 bit) を C の 1 塊に直すだけで、手順の中身は変えない。意味は fpga/rtl/rite_v2_core.sv の 1 cycle と同じ:
#   a と b を読む → 演算 → 条件 → 記憶と値の口 → dst と unit → 次の行
# 回路にあって要らない物は作らない: stack の窓と cache (記憶をじかに読む)、待ち、枠の控え (nocard はいつも真で、意味の同じ長い道へ行く)
# 記憶は 64 bit の語を機械の並びで持つ。番地はビッグエンディアンなので、小さい読み書きは番地の下を裏返す (^7、^6、^4)
#
# 出す物は 2 つ:
#   速い道: 命令ごとに、よく通る行 (profile) だけを切り出した塊。一時の値は塊の中の変数なので、機械のレジスタに収まる。並べ方は C の側で選ぶ (中身は同じ):
#     1 つの関数に並べて番地で飛ぶ (x86-64、gcc)、命令ごとに関数にして「最後の呼び出し」で次へ飛ぶ (VM_TAIL。引数がそのままレジスタになる。ARM64 の clang)
#     呼び出し、yield、戻り、iv の一番多い形は、行を並べる代わりに短く書いた物 (quick) を先に試し、合わなければ何も書かないうちに手順へ
#   slow:   手順の全部。速い道から外れた時に、その時に生きている値だけ (flow.rb) を受けて、その命令の終わりまで走る
require_relative "../fpga/mmio"
require_relative "flow"
require_relative "nruby"

module VmGen
  class C
    U = FpgaV2::Ucode
    L = FpgaV2::Layout
    O = FpgaV2::Ops
    VARS = Flow::VARS
    # 命令の境目では意味を持たない値。流れの上では生きて見えるが、起こらない組み合わせの道の分 (VM_TRACE では境目でごみを入れて、頼っていないことを見る)
    SCRATCH = %i[r_t3 r_t4 r_dst m yp yt].freeze
    # 速い道で機械のレジスタに置く物。ほかの、境目をまたぐ値は S の中
    HOT = %i[fpc r_base r_syms r_ci fw].freeze
    # fw は !step で足りるので、速い道では変数にしない
    REGS = (HOT - %i[fw]).freeze
    # 装置の番地を触り得る primitive。ほかの行の 32 bit の読み書きは、装置を見ない
    DEVICE = %w[__fpga_ld32 __fpga_st32].freeze

    # profile: {命令の番号 => {行 => 通った数}}
    def initialize(profile = {}, flow: Flow.new, ratio: 200, native: Nruby.new, herd: nil)
      @native = native
      native.herd = herd
      @native_ireps = native.ireps(FpgaV2::Build.booted(heap_size: FpgaV2::CoreSim::HEAP))
      @flow = flow
      @m = flow.m
      @kept = flow.kept - SCRATCH
      @mix = @m.pt_mix(FpgaV2::Image::PRIMS.map { |n| FpgaV2::Image.sym_hash(n) })
      @entry = @m.dispatch
      @hot = profile.to_h { |op, rows| [op, rows.select { |_, n| n * ratio >= rows.values.max }.keys.to_h { |r| [r, true] }] }
      @exits = {}
      # 遅い道の入口: primitive の配り、電源の後、時刻の割り込み、命令ごと。残りは速い道から外れる所で、出しながら足す
      @cold = [:prim, *[0, @m.labels.fetch(:irq), *@entry].uniq.map { |e| [e, nil, nil] }]
    end

    def source
      fast = O::NAMES.each_with_index.map { |n, i| op(n, i) }.join
      <<~C
        // tools/vmgen/c.rb の生成物。手で変えない
        #include "vm.h"
        #define BOP_ADDR #{L::IMG.fetch(:bop_redefined) * L::WORD}u
        #define SWITCHING #{L::IMG.fetch(:task_switching) * L::WORD}u
        #{%i[STBASE STEND CIBASE CIEND].map { |n| "#define CTX_#{n} #{L.const_get(:"CTX_#{n}")}" }.join("\n")}
        #{{ CI_SIZE: L::CI_SIZE, CI_STACK: L::CI_STACK, CI_N: L::CI_N, CI_PROC: L::CI_PROC, P_BODY: L::P_BODY, I_NREGS: L::I_NREGS, I_ISEQ: L::I_ISEQ, H_FLAGS: L::H_FLAGS, IV: L::IV, MT_ROWS: L::MT_ROWS, MT_CAPA: L::MT_CAPA,
            TT_OBJECT: L::TT[:OBJECT], TT_EXCEPTION: L::TT[:EXCEPTION] }.map { |n, v| "#define #{n} #{v}" }.join("\n")}
        #define TICK #{FpgaV2::Board::INSNS_PER_TICK}
        #define MMIO_BASE #{FpgaMmio::BASE}u
        #{FpgaMmio::TABLE.map { |n, a| "#define MMIO_#{n} #{a}u" }.join("\n")}
        typedef struct state { int (*ops[128])(struct state *, uint64_t *, uint32_t, uint64_t, uint64_t, int, int, uint64_t); /* 命令の番号 → 関数 (VM_TAIL)。先頭に置くと、飛び先が 1 回の読みで取れる */ #{VARS.map { |v, t| "#{t} #{v};" }.join(' ')} uint32_t ret1, ret2, row; int left; vm_t *owner; } state_t;
        #include "vm_body.h"
        static inline uint32_t pt_turn(uint32_t s, int by) { const uint32_t t = (s >> 14 & 3) << 4 | (s & 15); return ((t << by) | (t >> (10 - by))) & 1023; }
        static inline uint32_t pt_row(uint32_t s) { return ((s >> 4) & 1023)#{@mix.reject(&:negative?).map { |i| " ^ pt_turn(s, #{i})" }.join}; }
        #{decode_any}
        #{@native.source}#{"static void herd_flush(vm_t *vm, uint64_t *M) { (void)vm; (void)M; }\nstatic int herd_calm(const uint64_t *M, uint64_t w, uint64_t syms, uint64_t base, uint32_t pc, uint32_t gen) { return 0; }\n#define HERD_LEFT (-(1 << 30))\n#define HERD_ARM()\n" unless @native.herd}
        // 答えが列にある間 (flock_vm.rb): 待てる命令ならそのまま、待てなければ書き戻してから。どちらも、いつもの配りへ
        #define HERD_STEP(go) do { if (left <= HERD_LEFT) { FETCH(); S->left -= step; const int calm_ = S->left >= 0 && vm->live && herd_calm(M, w, r_syms, r_base, fpc, vm->gen); if (calm_) left = HERD_LEFT; else { herd_flush(vm, M); left = S->left; } if (left >= 0 || calm_) { SEEN(); go; } } } while (0)
        // メソッドの表の値 → C の関数の番号 (Proc の中のバイトコードの番地で引く)
        static uint32_t native_of(const uint64_t *M, uint32_t val) {
          switch ((uint32_t)LD32C((val & ~7u) + #{L::P_BODY})) { #{@native_ireps.map { |at, n| "case #{at}: return #{n};" }.join(' ')} default: return 0; }
        }
        #{slow}
        static const uint16_t EXT_ROW[128] = {#{@entry.map { |e| cold([e, nil, nil]) }.join(', ')}};
        #define SAVE() do { #{HOT.map { |v| "S->#{v} = #{v};" }.join(' ')} } while (0)
        #define FETCH() (w = CODE(fpc))
        // 次の mruby の命令。Ruby のフレームでは、命令を TICK 個走らせるごとに時刻の割り込み。left は次の tick までの数、step は 1 命令で減る数 (firmware では 0)
        #ifdef VM_TAIL
        #define ARGS state_t *const S, uint64_t *const M, uint32_t fpc, uint64_t r_base, uint64_t r_ci, int left, int step, uint64_t w
        #define PASS S, M, fpc, r_base, r_ci, left, step, w
        #define vm (S->owner)
        #define mc (S->owner->mc)
        #define r_syms S->r_syms
        #define fw (!step)
        #define SETFW(c) (step = !(c))
        #define NEXT() do { left -= step; if (UNLIKELY(left < 0)) __attribute__((musttail)) return ticked(PASS); SEEN(); FETCH(); __attribute__((musttail)) return S->ops[w >> 56 & 127](PASS); } while (0)
        #define TO_SLOW(n) do { S->row = (n); __attribute__((musttail)) return to_slow(PASS); } while (0)
        #define OP_BEGIN(name) static int OP_##name(ARGS)
        #define OP_END
        typedef int (*op_t)(ARGS);
        static int ticked(ARGS);
        static int to_slow(ARGS);
        #{O::NAMES.map { |n| "static int OP_#{n}(ARGS);" }.join(' ')}
        static int OP_BAD(ARGS) { vm->error = 3; return 3; }
        static const op_t OP[128] = {#{O::NAMES.map { |n| "OP_#{n}" }.join(', ')}, #{(['OP_BAD'] * (128 - O::NAMES.size)).join(', ')}};
        #undef r_syms
        #undef fw
        #undef SAVE
        #define SAVE() do { S->fpc = fpc; S->r_base = r_base; S->r_ci = r_ci; S->fw = !step; } while (0)
        static int to_slow(ARGS) {
          SAVE();
          const int r = slow(vm, S, S->row);
          if (UNLIKELY(r)) return r;
          fpc = S->fpc; r_base = S->r_base; r_ci = S->r_ci; step = !S->fw;
          HERD_ARM();
          NEXT();
        }
        #define r_syms S->r_syms
        #define fw (!step)
        static int ticked(ARGS) { HERD_STEP(__attribute__((musttail)) return S->ops[w >> 56 & 127](PASS)); left = TICK; #{ticked} }
        #{fast}
        #undef r_syms
        #undef fw
        #undef vm
        #undef mc
        int vm_run(vm_t *vm) {
          state_t state = {0};
          #{'herd_start();' if @native.herd}
          memcpy(state.ops, OP, sizeof OP);
          state.owner = vm;
          state.row = #{cold([0, nil, nil])};
          state.fw = 1;
          return to_slow(&state, vm->mem, 0, 0, 0, TICK - 1 - vm->run, 0, 0);
        }
        #else
        #define SETFW(c) (step = !(c))
        #ifdef VM_SLICE
        #define PAUSE() do { if (UNLIKELY(vm->pause)) goto PAUSED; } while (0)
        #else
        #define PAUSE()
        #endif
        #define NEXT() do { PAUSE(); left -= step; if (UNLIKELY(left < 0)) goto TICKED; SEEN(); FETCH(); goto *OP[w >> 56 & 127]; } while (0)
        #define TO_SLOW(n) do { row = (n); goto SLOW; } while (0)
        #define OP_BEGIN(name) OP_##name:
        #define OP_END
        #undef SAVE
        #define SAVE() do { #{REGS.map { |v| "S->#{v} = #{v};" }.join(' ')} S->fw = !step; } while (0)
        int vm_run(vm_t *vm) {
        #ifdef VM_SLICE
          const int again = vm->state != NULL;
          if (!again) vm->state = calloc(1, sizeof(state_t));
          state_t *const S = vm->state;
        #else
          const int again = 0;
          state_t state = {0};
          state_t *const S = &state;
        #endif
          if (!again) { #{'herd_start();' if @native.herd} }
          uint64_t *const M = vm->mem;
          mc_t *const mc = vm->mc;
          uint64_t w;
          int left = TICK - 1 - vm->run, step = 0;
          uint32_t row = #{cold([0, nil, nil])};
          #{REGS.map { |v| "#{VARS[v]} #{v} = 0;" }.join(' ')}
          static const void *const OP[128] = {#{O::NAMES.map { |n| "&&OP_#{n}" }.join(', ')}, #{(['&&OP_BAD'] * (128 - O::NAMES.size)).join(', ')}};
        #ifdef VM_SLICE
          if (again) { #{REGS.map { |v| "#{v} = S->#{v};" }.join(' ')} step = !S->fw; left = vm->run; NEXT(); }
        #endif
        SLOW:
          SAVE();
          { const int r = slow(vm, S, row); if (UNLIKELY(r)) return r; }
          #{REGS.map { |v| "#{v} = S->#{v};" }.join(' ')}
          step = !S->fw;
          HERD_ARM();
          NEXT();
        TICKED: HERD_STEP(goto *OP[w >> 56 & 127]); left = TICK; #{ticked}
        OP_BAD: vm->error = 3; return 3;
        #ifdef VM_SLICE
        PAUSED: vm->pause = 0; SAVE(); vm->run = left; return 5;
        #endif
        #define fw (!step)
        #{fast}
        }
        #undef fw
        #endif
      C
    end

    private

    # 時刻の割り込み: 今の命令を取り出しただけの状態で、手順へ
    def ticked
      "vm->ticks++; vm->irqs |= 1; { const decoded_t d = decode_any(CODE(fpc)); S->opnum = d.op; S->opa = d.a; S->opb = d.b; S->opc = d.c; S->pc0 = fpc; S->pcn = fpc + d.len; } TO_SLOW(#{cold([@m.labels.fetch(:irq), nil, nil])});"
    end

    # --- 遅い道: 全部の行
    def slow
      @where = :slow
      rows = @flow.rows.each_index.map { |i| "U#{i}: { STEP(#{i});#{row([i, nil, nil])} }\n" }.join
      returns = @flow.rows.each_index.select { |i| @flow.rows[i][:seq] == :call }.map { |i| [i + 1, i + 1] }
      <<~C
        static __attribute__((noinline)) int slow(vm_t *const vm, state_t *const S, const uint32_t row) {
          uint64_t *const M = vm->mem;
          mc_t *const mc = vm->mc;
          #{VARS.map { |v, t| "#{t} #{v} = 0;" }.join(' ')}
          uint32_t ret1 = 0, ret2 = 0;
          COUNT_FROM(S->opnum);
          #{HOT.map { |v| "#{v} = S->#{v};" }.join(' ')}
          #{(@kept - HOT).map { |v| "#{v} = S->#{v};" }.join(' ')}
          switch (row) {
        #{@cold.each_with_index.map { |s, n| "  case #{n}: #{enter(s)}\n" }.join}  default: __builtin_unreachable();
          }
        PRIM: #{switch('pt_num', @flow.prims.each_with_index.to_a.map(&:reverse))}
        RET: { const uint32_t to = ret1; ret1 = ret2; #{switch('to', returns)} }
        #{rows}
        END: #{@kept.map { |v| "S->#{v} = #{v};" }.join(' ')} return 0;
        }
      C
    end

    # 行き先を並べた飛び先。計算した番地へ飛ぶ (goto *) のは命令の配りだけにする: コンパイラは goto * を 1 つにまとめて見るので、
    # 手順の戻りまでそれにすると、どこからどこへも飛び得ることになり、使い終わった値がどれも消えない
    def switch(what, pairs) = "switch (#{what}) { #{pairs.map { |n, to| "case #{n}: goto U#{to};" }.join(' ')} default: __builtin_unreachable(); }"

    # 遅い道の入口の番号。速い道を先に出し、使った入口だけを slow に作る
    def cold(state) = @cold.index(state) || (@cold << state).size - 1

    def carried(state) = (state == :prim ? [:pt_num, *@flow.prims.flat_map { |e| @flow.live.fetch([e, nil, nil]) }].uniq : @flow.live.fetch(state)) - @kept - SCRATCH + (state == :prim ? [] : scratch_of(state))
    # 命令の途中では SCRATCH も値を持つ
    def scratch_of(state) = @flow.live.fetch(state) & SCRATCH

    def enter(state)
      load = (state == :prim ? carried(state) | SCRATCH : carried(state)).map { |v| "#{v} = S->#{v};" }.join(" ")
      return "#{load} goto PRIM;" if state == :prim
      i, r1, r2 = state
      "#{load}#{" ret1 = #{r1};" if r1}#{" ret2 = #{r2};" if r2} goto U#{i};"
    end

    # --- 速い道: 命令ごと
    def op(name, num)
      @where = :fast
      return "OP_BEGIN(#{name}) { const decoded_t d = decode_any(w); S->opnum = d.op; S->opa = d.a; S->opb = d.b; S->opc = d.c; S->pc0 = fpc; fpc = S->pcn = fpc + d.len; TO_SLOW(EXT_ROW[d.op]); } OP_END\n" if O::EXT.key?(name)

      len, a, b, c = SHAPES.fetch(O::FORMATS.fetch(name))
      start = [@entry[num], nil, nil]
      @rows_hot = @hot.fetch(num, {})
      @op = name
      @todo = [start]
      @seen = { start => true }
      @outs = {}
      body = +quick(name)
      if @rows_hot.key?(start[0])
        until @todo.empty?
          s = @todo.pop
          body << "#{label(s)}: {#{row(s)} }\n"
        end
      else
        body << "S->opnum = #{num}; #{out(start)};\n" # 番号は、数える時 (VM_COUNT) に要る
      end
      outs = @outs.map do |s, l|
        "#{l}: #{(s == :prim ? carried(s) | SCRATCH : carried(s)).map { |v| "S->#{v} = #{v};" }.join(' ')} TO_SLOW(#{cold(s)});\n"
      end.join
      locals = (VARS.keys - @kept).select { |v| /\b#{v}\b/.match?(body + outs) } | %i[opnum opa opb opc pc0 pcn]
      "OP_BEGIN(#{name}) { #{locals.map { |v| "#{VARS[v]} #{v};" }.join(' ')} opnum = #{num}; opa = #{a}; opb = #{b}; opc = #{c}; pc0 = fpc; fpc = pcn = pc0 + #{len};\n#{body}#{outs}} OP_END\n"
    end

    def label(s) = "F_#{@op}_#{s.map { |x| x || 0 }.join('_')}"
    def out(s) = "goto #{@outs[s] ||= "X_#{@op}_#{@outs.size}"}"

    # 次の行へ
    def go(s)
      return "goto U#{s[0]};" if @where == :slow
      return "#{out(s)};" unless @rows_hot.key?(s[0])

      @todo << s unless @seen[s]
      @seen[s] = true
      "goto #{label(s)};"
    end

    # 値の名前: 速い道では、境目をまたいで、レジスタに置かない物は S の中
    def v(name) = @where == :fast && @kept.include?(name) && !HOT.include?(name) ? "S->#{name}" : name.to_s

    # 見つけたメソッドを、この場所に覚える
    def remember(kind, n: 0, proc: 0, more: "0, 0, 0, 0")
      " *SITE(pc0) = (site_t){SITE_KEY(mc_cls << 3, mc_sym) | (mc[mc_row].val & 3 ? SITE_ODD : 0), SITE_#{kind}, mc[mc_row].val >> 2 & 1, #{n}, #{proc}, #{more}};"
    end

    # 手順のこの行に来たら覚える (呼び出しの命令の、速い道だけ)
    def remember_at(i)
      return "" unless @where == :fast && SENDS.include?(@op)
      @sites ||= { call_fast_push: 0, call_attr_fast: 7, attr_write: 3 }.to_h { |l, k| [@m.labels.fetch(l) + k, l] }
      case @sites[i] # C の関数があるのに降りて来た時は、覚えを替えない (次はまた C で試す)
      when :call_fast_push then " if (!mc[mc_row].native)" + remember(:RUBY, n: "(uint16_t)LD16C(r_t6 + I_NREGS)", proc: u32("r_t7"), more: %i[found t6].map { |x| u32("r_#{x}") }.join(", ") + ", (uint32_t)LD32C(r_t6 + I_ISEQ), (uint32_t)LD32C(r_t6 + #{L::I_SYMS})")
      when :call_attr_fast then remember(:READ, proc: u32("r_t1"))
      when :attr_write then remember(:WRITE, proc: u32("r_t1"))
      else ""
      end
    end

    SENDS = %w[SEND SEND0 SSEND SSEND0].freeze
    # 手順の行を並べるより短く書ける、よく通る形。条件を全部先に見て、合わなければ何も書かないうちに手順へ。する事は手順と同じ (突き合わせで確かめる)
    def quick(name)
      case name
      when *SENDS then site(name)
      when "BLKCALL" then yield_block
      when "RETURN" then return_near
      when "GETIV", "SETIV" then own_iv(name)
      else ""
      end
    end

    # よく呼ぶ小さい関数は、番号が合えばここに開く。書かない関数なので、降りても、表から呼び直して同じ
    def inline(argc)
      n, f, rest = @native.inline(argc)
      args = (1..argc).map { |k| "V(GETT(v + #{16 * k}), GETP(v + #{16 * k}))" } + ["V(15, 0)"] * rest
      "(at->n == #{n} && opc == #{argc} && #{f}(vm, M, V(t, p)#{args.map { |a| ", #{a}" }.join}, &out))"
    end

    # 枠を 1 つ積む (手順の push のうち、ブロックも続きも活性化の印も無い形)。sym、found、proc、irep、iseq、syms は C の式
    def push_frame(argc, sym, found, proc, irep, iseq, syms)
      "ST32C(r_ci + #{L::CI_PC}, pcn); r_ci += CI_SIZE;" \
        " ST64C(r_ci + #{L::CI_N}, (uint64_t)#{argc} << 56 | #{sym}); ST64C(r_ci + #{L::CI_PROC}, (uint64_t)#{proc} << 32);" \
        " ST64C(r_ci + #{L::CI_STACK}, v << 32 | #{iseq}); ST64C(r_ci + #{L::CI_U}, (uint64_t)#{found} << 32 | #{argc});" \
        " ST64C(r_ci + #{L::CI_CDST}, 0); ST64C(r_ci + #{L::CI_AI}, 0); ST32C(S->r_ctx + #{L::CTX_CI}, r_ci);" \
        " r_base = v; fpc = #{iseq}; r_syms = #{syms}; S->r_proc = #{proc}; S->r_irep = #{irep}; SETFW(#{irep} < S->r_heap);"
    end

    # BLKCALL (yield): Ruby の枠から、普通の Proc を。引数は 14 個まで
    def yield_block
      <<~C
        { const uint64_t v = r_base + ((uint64_t)opa << 4), p = GETP(v);
          #{'if (UNLIKELY(vm->part) && pc0 == EACH_YIELD && herd_part(vm, M, (uint32_t)r_base)) NEXT();' if @native.herd}
          if (GETT(v) == #{L::TAG_OBJ} && LD8C(p + H_FLAGS + 3) == #{L::TT[:PROC]} && !fw && opb < 15 && r_ci < S->r_cifast && !LD32C(S->r_ctx + #{L::CTX_SVARS})) {
            const uint64_t body = LD64C(p + P_BODY), irep = body >> 32, code = LD64C(irep + I_ISEQ), iseq = code >> 32;
            const uint64_t top = v + (LD16C(irep + I_NREGS) << 4);
            if (S->r_stlim >= top) { // stlim は 16 個の余裕を引いてあるので、引数の分は見なくてよい
              uint64_t sym = 0, found;
              if (body & #{L::PROC_ENVSET}) { const uint64_t e = LD32C(p + #{L::P_ENV}), self = LD32C(e + #{L::E_STACK}); sym = LD32C(e + #{L::E_MID}); found = LD32C(e + #{L::H_CLASS}); const uint32_t t = GETT(self); const uint64_t q = GETP(self); PUTV(v, t, q); }
              else found = LD32C(p + #{L::P_TCLASS});
              #{push_frame('opb', 'sym', 'found', 'p', 'irep', 'iseq', '(uint32_t)code')}
              for (uint64_t q = v + ((uint64_t)opb << 4) + 16; q < top; q += 16) PUTV(q, 0, 0);
              #{look} #{finish}
            }
          }
        }
      C
    end

    # GETIV と SETIV: 普通の物の、もうある変数で、iv の表の 1 つ目の行で当たる時。黒い物に物を入れる時は write barrier のある道へ
    def own_iv(name)
      v = "r_base + ((uint64_t)opa << 4)"
      from, to = name == "GETIV" ? ["row + #{L::IV_VAL}", v] : [v, "row + #{L::IV_VAL}"]
      ok = "const uint32_t f = (uint32_t)LD32C(p + H_FLAGS); if (!(f & FROZEN) && (t != #{L::TAG_OBJ} || (f >> #{L::H_COLOR_SHIFT} & 7) != #{L::GC_BLACK}))" if name == "SETIV"
      <<~C
        { const uint64_t p = GETP(r_base), row = GETT(r_base) == #{L::TAG_OBJ} ? iv_at(M, p, (uint32_t)LD32C(r_syms + ((uint64_t)opb << 2))) : 0;
          if (row) { const uint32_t t = GETT(#{from}); const uint64_t q = GETP(#{from}); #{ok} { PUTV(#{to}, t, q); #{finish} } } }
      C
    end

    # RETURN: env も catch も渡したブロックも続きも置き場所も活性化の印も無い枠から (手順の return_far)
    def return_near
      <<~C
        { const uint64_t found = LD32C(r_ci + #{L::CI_U});
          if (found && LD8C(found + H_FLAGS + 3) != #{L::TT[:ENV]} && !LD32C(S->r_irep + #{L::I_CLEN}) && r_ci != S->r_cibase &&
              !(LD32C(r_ci + #{L::CI_BLK}) | LD8C(r_ci + #{L::CI_CONT}) | LD64C(r_ci + #{L::CI_CDST}) | LD32C(r_ci + #{L::CI_AI}))) {
            const uint64_t v = r_base + ((uint64_t)opa << 4); const uint32_t t = GETT(v); const uint64_t p = GETP(v);
            PUTV(r_base, t, p);
            r_ci -= CI_SIZE; ST32C(S->r_ctx + #{L::CTX_CI}, r_ci);
            const uint64_t at = LD64C(r_ci + #{L::CI_STACK}), proc = LD32C(r_ci + #{L::CI_PROC}), irep = LD32C(proc + P_BODY); const int was = fw;
            r_base = at >> 32; fpc = (uint32_t)at; S->r_proc = proc; S->r_irep = irep; r_syms = LD32C(irep + #{L::I_SYMS}); SETFW(irep < S->r_heap);
            if (!fw) { ST32C(#{L::IMG.fetch(:gc_arena_idx) * L::WORD}, #{v(:r_ai)}); if (was) #{look} }
            #{finish}
          }
        }
      C
    end
    # 呼び出しの場所の覚えに当たれば、名前の表もメソッドの表も引かずに進む。どの種類も、合わなければ何も書かないうちに、いつもの道へ (C の関数は、いつもの道が書く物だけ書いてある)
    def site(name)
      own = name.start_with?("SS") # 自分へ: 受け手は R[0]。public でなくてもよい
      me = own ? "r_base" : "v"
      nil_block = "PUTV(v + 16 + ((uint64_t)opc << 4), 0, 0);"
      <<~C
        { const uint64_t v = r_base + ((uint64_t)opa << 4); const uint32_t t = GETT(#{me}); const uint64_t p = GETP(#{me}); const site_t *const at = SITE(pc0);
          const uint32_t cls = (uint32_t)(t == #{L::TAG_OBJ} ? LD32C(p) : LD32C(LD32C(#{L::IMG.fetch(:core_classes) * L::WORD}) + t * 4));
          if ((at->key#{' & ~SITE_ODD' if own}) == SITE_KEY(cls, LD32C(r_syms + ((uint64_t)opb << 2))) && opc < 15) switch (at->kind) {
          case SITE_NATIVE: { val_t out; ST32C(r_ci + #{L::CI_PC}, pcn);
            if (#{inline(name.end_with?('0') ? 0 : 1)} || ({#{' PUTV(v, t, p);' if own} #{nil_block} NATIVE[at->n](vm, M, (uint32_t)v, opc, &out); })) { PUTV(v, out.t, out.p); SKIPPED(v);
              if (!fw) { ST32C(#{L::IMG.fetch(:gc_arena_idx) * L::WORD}, #{v(:r_ai)}); #{look} } #{finish} }
            break; }
          case SITE_READ: { uint64_t row; if (t != #{L::TAG_OBJ} || opc || !(row = iv_at(M, p, at->proc))) break;
            ST32C(r_ci + #{L::CI_PC}, pcn); #{nil_block} const uint32_t xt = GETT(row + #{L::IV_VAL}); const uint64_t xp = GETP(row + #{L::IV_VAL}); PUTV(v, xt, xp);
            #{look} #{finish} }
          case SITE_WRITE: { uint64_t row; if (t != #{L::TAG_OBJ} || opc != 1 || !(row = iv_at(M, p, at->proc))) break;
            const uint32_t flags = (uint32_t)LD32C(p + H_FLAGS), xt = GETT(v + 16); const uint64_t xp = GETP(v + 16);
            if ((flags & FROZEN) || (xt == #{L::TAG_OBJ} && (flags >> #{L::H_COLOR_SHIFT} & 7) == #{L::GC_BLACK})) break; // 黒い物に物を入れる時は、write barrier のある道へ
            ST32C(r_ci + #{L::CI_PC}, pcn); #{nil_block} PUTV(row + #{L::IV_VAL}, xt, xp); PUTV(v, xt, xp);
            S->r_resumed = 0; #{look} #{finish} }
          case SITE_RUBY: { if ((fw && !at->helper) || r_ci >= S->r_cifast || S->r_stlim < v + ((uint64_t)at->n << 4) || LD32C(S->r_ctx + #{L::CTX_SVARS})) break;
            #{'PUTV(v, t, p); ' if own}#{nil_block}
            #{push_frame('opc', '(at->key >> 32 & 0xFFFF)', 'at->found', 'at->proc', 'at->irep', 'at->iseq', 'at->syms')}
            #{look} #{finish} }
          }
        }
      C
    end

    # task の切り替えの印を見る
    def look = "if (#{cond(:look, {})}) #{go([@m.labels.fetch(:jumped), nil, nil])}"

    # --- 1 行
    def u32(e) = "(uint32_t)(#{e})"
    # いつも番地 (か、番地に足す小さい数) が入っている物。足しても 32 bit に収まるので、切らずに済む (ARM では「番地 + ずれ」の読み書き 1 つになる)
    PLACES = %i[ci base ctx irep syms proc stbase cibase z k img imm a16 b16 b4].freeze
    def place(f, e) = [f[:a], f[:b]].all? { |s| PLACES.include?(s) } ? e : u32(e)
    def imm(f) = f[:imm] >= 2048 ? f[:imm] - 4096 : f[:imm]

    def src(s, f)
      case s
      when :z then "0ull"
      when *U::REGS then v(:"r_#{s}")
      when :mem then v(:m)
      when :meml then "(uint64_t)#{u32(v(:m))}"
      when :memh then "(#{v(:m)} >> 32)"
      when :xt, :yt then "(uint64_t)#{v(s)}"
      when :xp, :yp, :int_q then v(s)
      when :opa, :opb, :opc, :opnum, :pcn, :pc0 then "(uint64_t)#{v(s)}"
      when :a16 then "((uint64_t)opa << 4)"
      when :b16 then "((uint64_t)opb << 4)"
      when :b4 then "((uint64_t)opb << 2)"
      when :cn then "((uint64_t)(opc & 255) << 24)"
      when :sb then "(uint64_t)(int64_t)(int16_t)opb"
      when :sa then "(uint64_t)(int64_t)(int16_t)opa"
      when :sbc then "(uint64_t)(int64_t)(int32_t)(opb << 16 | opc)"
      when :mc_val then "(uint64_t)mc[mc_row].val"
      when :mc_proc then "(uint64_t)(mc[mc_row].val & ~7u)"
      when :mc_found then "(uint64_t)(mc[mc_row].found << 3)"
      when :k then "#{@m.consts[f[:imm] & 63]}ull"
      when :imm then "(uint64_t)(int64_t)#{imm(f)}"
      when :img then "#{0x1000 | f[:imm]}ull"
      else raise "source #{s}"
      end
    end

    def alu(f)
      case f[:op]
      when :mov then "a"
      when :add then "a + b"
      when :sub then "a - b"
      when :and then "a & b"
      when :or then "a | b"
      when :xor then "a ^ b"
      when :shl then "(b > 63 ? 0 : a << b)"
      when :shr then "(b > 63 ? 0 : a >> b)"
      when :sar then "(uint64_t)((int64_t)a >> (b > 63 ? 63 : b))"
      when :bfx then "((a >> #{f[:imm] & 63}) & #{(1 << (f[:imm] >> 6)) - 1}ull)"
      when :clz then "(uint64_t)(#{u32('a')} ? __builtin_clz(#{u32('a')}) : 32)"
      when :ivrow then "(uint64_t)((#{u32('a')} & #{u32('b - 1')} & 0xFFFF) * 24)"
      end
    end

    PLAIN = "(fw || LD32C(BOP_ADDR) == 0)" # 整数の演算が再定義されていない
    MC_HIT = "(mc[mc_row].v && mc[mc_row].cls == mc_cls && mc[mc_row].sym == mc_sym)"
    def cond(c, f)
      case c
      when :always, :nocard then nil
      when :z then "r == 0"
      when :nz then "r != 0"
      when :neg then "(int64_t)r < 0"
      when :nneg then "(int64_t)r >= 0"
      when :ltu then "a < b"
      when :geu then "a >= b"
      when :lts then "(int64_t)a < (int64_t)b"
      when :ges then "(int64_t)a >= (int64_t)b"
      when :mcmiss then "!#{MC_HIT}"
      when :mcodd then "!#{MC_HIT} || (mc[mc_row].val & 3)"
      when :fw then "fw"
      when :nfw then "!fw"
      when :badint then "xt != 3 || yt != 3 || !#{PLAIN}"
      when :xbadint then "xt != 3 || !#{PLAIN}"
      when :badadd, :xbadadd
        "xt != 3 || #{'yt != 3 || ' if c == :badadd}!#{PLAIN} || ({ int64_t o_; __builtin_#{f[:op]}_overflow((int64_t)a, (int64_t)b, &o_); })"
      when :int_err then "int_err != 0"
      when :cbig then "opc >= 15"
      when :prim then "pt_hit"
      # 回路は「変わったかもしれない」の印で見る回数を減らす。ここではいつも見る (続く手順が見直すので、答えは同じ)
      when :look then "!fw && (LD32C(SWITCHING) != 0 || LD32C(#{v(:r_ctx)} + #{L::CTX_STATUS}) == #{L::TASK_STOPPED})"
      when :noiv then "((a & 255) < #{L::TT[:OBJECT]} || (a & 255) > #{L::TT[:EXCEPTION]})"
      when :more then "count != 1"
      when :xfalsy then "xt < 2"
      when :xtruthy then "xt >= 2"
      when :xnil then "xt == 0"
      when :xnnil then "xt != 0"
      when :xobj then "xt == 7"
      when :xnobj then "xt != 7"
      else raise "cond #{c}"
      end
    end

    # 値の番地
    def vaddr(f)
      e = case f[:vsel]
          when :a then "r_base + ((uint64_t)opa << 4)"
          when :a1 then "r_base + ((uint64_t)opa << 4) + 16"
          when :a2 then "r_base + ((uint64_t)opa << 4) + 32"
          when :b then "r_base + ((uint64_t)opb << 4)"
          when :b1 then "r_base + ((uint64_t)opb << 4) + 16"
          when :n1 then "r_base + ((uint64_t)(opa + opc + 1) << 4)"
          when :self then "r_base"
          when :alu then "a + #{%i[wrt wrb wrg].include?(f[:val]) ? off(f) : 'b'}"
          end
      f[:vsel] == :alu ? u32(e) : e
    end

    def off(f) = [f[:a], f[:b]].any? { |s| %i[k img].include?(s) } ? "0" : "(uint64_t)(int64_t)#{imm(f)}"

    LOADS = { ld8: "LD8", ld16: "LD16", ld32: "LD32", ld64: "LD64", ldc: "LD64", ldc8: "LD8", ldc32: "LD32" }.freeze
    STORES = { st8: "ST8", st32: "ST32", st64: "ST64", stc: "ST64", stc32: "ST32" }.freeze

    # 32 bit の読み書きの名前。装置を見るのは、遅い道と、装置を触り得る primitive だけ
    def port(name, i)
      return name unless name.end_with?("32")
      @where == :slow || DEVICE.any? { |p| @m.where(i).start_with?(p) } ? "#{name}D" : name
    end

    def row(state)
      i, = state
      f = @flow.rows[i]
      return " vm->error = 2; return #{i};" if %i[back fill].include?(f[:unit]) # 枠の控えの道。nocard がいつも真なので来ない

      o = +(@flow.native_at.key?(i) ? native_call(state) : "")
      o << remember_at(i)
      o << close_env(state) if i == @flow.close_at
      o << " const uint64_t a = #{src(f[:a], f)}, b = #{src(f[:b], f)}, r = #{alu(f)}; (void)a; (void)b; (void)r;"
      c = cond(f[:cond], f)
      o << " const int c = #{c};" if c && (%i[jmp call ret jmpd jmpq table].include?(f[:seq]) || f[:val] == :wrb)
      # 書かない、読まない条件。x の tag を見て飛ぶ時は、飛ぶなら読まない
      kill = %i[jmpd jmpq].include?(f[:seq]) && c ? "if (!c) " : ""
      if f[:mem] != :none
        ci = %i[ldc ldc8 ldc32 stc stc32].include?(f[:mem])
        store = STORES[f[:mem]]
        at = if ci then "r_ci + #{off(f)}" else place(store ? f.merge(b: :z) : f, store ? "a + #{off(f)}" : "a + b") end
        o << if (st = STORES[f[:mem]]) then " #{port(st, i)}(#{at}, #{f[:mem] == :stc ? 'a << 32 | (uint32_t)b' : 'b'});"
             else " #{'if (!c) ' if f[:seq] == :jmp && @flow.tag_cond?(f)}#{v(:m)} = #{port(LOADS[f[:mem]], i)}(#{at});"
             end
      end
      case f[:val]
      when :rdx, :rdy then x = f[:val][2]; o << " { const uint64_t v = #{vaddr(f)}; #{x}t = GETT(v); #{x}p = GETP(v); }"
      when :wrx, :wry then x = f[:val][2]; o << " #{kill}PUTV(#{vaddr(f)}, #{x}t, #{x}p);"
      when :wrt then o << " #{kill}PUTV(#{vaddr(f)}, #{f[:vtag]}u, #{f[:vtag] < 3 ? '0' : f[:vsel] == :alu ? 'b' : 'r'});"
      when :wrg then o << " #{kill}PUTV(#{vaddr(f)}, xp & 15, b);"
      when :wrb then o << " PUTV(#{vaddr(f)}, #{c ? '(c ? 2 : 1)' : '2'}, 0);"
      end
      o << unit(f, kill)
      o << " #{v(:"r_#{f[:dst]}")} = r;" unless f[:dst] == :z
      o << " count--;" if f[:cond] == :more
      o << next_row(state, f, c)
    end

    # 戻る枠に、stack の上の env がある (罠 __fpga_op_return → __fpga_unwinding → __fpga_unwind_close → __fpga_unwind_ret)。catch も特別な変数も無い
    # メソッドの枠か、外の env を持つブロックの枠なら (外の枠の特別な変数を引き取る、svar_scopeless_frame_p の枠でないなら)、ここで env を閉じて (中身を確保して写す)、普通に戻る
    def close_env((_, r1, r2))
      f, sure = @native.direct("__fpga_env_unshare")
      " { const uint64_t e = LD32C(r_ci + #{L::CI_U}); val_t out; if (!LD32C(#{v(:r_irep)} + #{L::I_CLEN}) && !LD32C(#{L::IMG.fetch(:svar_used) * L::WORD}) && !LD32C(#{v(:r_ctx)} + #{L::CTX_SVARS})" \
        " && (LD32C(#{v(:r_proc)} + #{L::P_FLAGS}) & #{L::PROC_SCOPE | L::PROC_ENVSET}) && #{sure} && #{f}(vm, M, V(0, 0), V(3, e), V(1, 0), &out)) {" \
        " ST32C(r_ci + #{L::CI_PC}, pcn); ST32C(#{L::IMG.fetch(:exc) * L::WORD}, 0); SKIPPED(r_base); #{go([@m.labels.fetch(:ret_pop), r1, r2])} } }"
    end

    # C にしたメソッドがあれば、枠を積まずに呼ぶ。降りたら (0) いつもの道。戻った後は、firmware から戻った時 (RETURN の手順) と同じ事をする
    def native_call((i, r1, r2))
      jumped = go([@m.labels.fetch(:jumped), r1, r2])
      # 罠: 値は捨てて次の命令へ (CONT_ADVANCE)。arena を戻すのは、そう頼まれた時だけ (fcall)
      if @flow.native_at[i] == :trap_go
        return " if (#{v(:r_t4)} == #{L::CONT_ADVANCE} && #{v(:r_fcall)} <= 1) { const uint32_t k = trap_native(#{u32(v(:r_t0))}); val_t out; vm->trap_base = (uint32_t)r_base; vm->trap_ci = (uint32_t)r_ci;" \
               " if (k && NATIVE[k](vm, M, #{u32(v(:r_w))}, #{u32(v(:r_n))}, &out)) { SKIPPED(#{v(:r_w)}); fpc = #{u32(v(:r_ret_pc))};" \
               " if (!fw && #{v(:r_fcall)}) { ST32C(#{L::IMG.fetch(:gc_arena_idx) * L::WORD}, #{v(:r_ai)}); if (#{cond(:look, {})}) #{jumped} } #{finish} } }"
      end
      ok, k, at, n, to = if @flow.native_at[i] == :call_fast then ["1", "mc[mc_row].native", "r_base + ((uint64_t)opa << 4)", "opc", ""]
                         else # 普通の呼び出し (置き場所の指定も、続きも、特別な見え方も無い) だけ
                           ["#{v(:r_dst)} == 0 && #{v(:r_resumed)} == 0 && #{v(:r_fcall)} <= 2 && #{v(:r_n)} < 15 && (vm->ci = (uint32_t)r_ci)", "native_of(M, #{u32(v(:r_link))})", v(:r_w), u32(v(:r_n)), " fpc = #{u32(v(:r_ret_pc))};"]
                         end
      " if (#{ok}) { const uint32_t k = #{k}; val_t out; const uint32_t v = (uint32_t)(#{at});" \
        " if (k && NATIVE[k](vm, M, v, #{n}, &out)) { PUTV(v, out.t, out.p); SKIPPED(v);#{to}#{' HERD_ARM();' if @where == :fast && @flow.native_at[i] == :call_proc}#{remember(:NATIVE, n: "k") if @flow.native_at[i] == :call_fast && @where == :fast}" \
        " if (!fw) { ST32C(#{L::IMG.fetch(:gc_arena_idx) * L::WORD}, #{v(:r_ai)}); if (#{cond(:look, {})}) #{jumped} } #{finish} } }"
    end

    def unit(f, kill)
      case f[:unit]
      when :none, :calm, :flush, :wsize, :card, :plain, :pop then ""
      when :setpc then " #{kill}fpc = #{u32('a + b')} & 0xFFFFFF;"
      when :mc_look then " mc_cls = #{u32('a')} >> 3; mc_sym = (uint16_t)#{v(:r_sym)}; mc_row = mc_hash(#{u32('a')}, mc_sym);"
      when :mc_fill then " mc[mc_row] = (mc_t){1, mc_cls, mc_sym, #{u32('a')}, #{u32('b')} >> 3, native_of(M, #{u32('a')})};"
      when :mc_clear then " MC_CLEAR();"
      when :mc_clear_id then " for (int k = 0; k < 1024; k++) if (mc[k].v && mc[k].sym == (uint16_t)a) mc[k].v = 0; vm->gen++; memset(vm->site, 0, sizeof vm->site);"
      when :int then " int_err = int_op(#{f[:imm] & 3}, xp, yp, &int_q);"
      when :setfw then " #{@where == :fast ? 'SETFW' : 'fw = '}(#{u32('a')} < #{u32(v(:r_heap))});"
      when :halt then " vm->halted = 1; return 1;"
      when :err then " vm->error = 1; vm->pc = pc0; return 1000 + (int)opnum;"
      when :putc then " VM_PUTC((char)(r & 255));"
      when :setx then " xt = #{f[:vtag]}; xp = #{f[:vtag] < 3 ? '0' : 'r'};"
      when :pt_fill then " vm->pt[pt_row(#{u32('a')} & 0xFFFF)] = (pt_t){1, (uint8_t)((a >> 14 & 3) << 4 | (a & 15)), (uint8_t)(b & 127)};"
      when :pt_look then " { const pt_t p = vm->pt[pt_row(#{u32('a')} & 0xFFFF)]; pt_num = p.num; pt_hit = p.v && p.tg == ((a >> 14 & 3) << 4 | (a & 15)); }"
      when :count then " count = (uint16_t)r;"
      when :take then " { const decoded_t d = decode_any(CODE(fpc)); pc0 = fpc; opnum = d.op; opa = d.a; opb = d.b; opc = d.c; fpc = pcn = pc0 + d.len; }"
      else raise "unit #{f[:unit]}"
      end
    end

    def next_row((i, r1, r2), f, c)
      fall = go([i + 1, r1, r2]) unless %i[done halt].include?(f[:seq]) || c.nil? && f[:seq] != :next || f[:seq] == :jmpd
      to = case f[:seq]
           when :next then return f[:unit] == :halt || f[:unit] == :err ? "" : " #{fall}"
           when :done then return " #{finish}"
           when :jmp, :jmpq, :jmpd then go([f[:target], r1, r2])
           when :call then @where == :slow ? "{ ret2 = ret1; ret1 = #{i + 1}; goto U#{f[:target]}; }" : go([f[:target], i + 1, r1])
           when :ret then @where == :slow ? "goto RET;" : go([r1, r2, r2])
           when :table then @where == :slow ? "goto PRIM;" : prims(r1)
           end
      return " if (c) #{to} #{finish}" if f[:seq] == :jmpd

      c ? " if (c) #{to} #{fall}" : " #{to}"
    end

    def finish = @where == :slow ? "goto END;" : "NEXT();"

    # primitive へ。よく通る物だけを並べる
    def prims(ret)
      raise "a primitive inside a subroutine" if ret
      hot = @flow.prims.each_with_index.select { |e, _| @rows_hot.key?(e) }
      "switch (pt_num) { #{hot.map { |e, n| "case #{n}: #{go([e, nil, nil])}" }.join(' ')} default: #{out(:prim)}; }"
    end

    # --- 命令の取り出し: 番号ごとに、その形の operand を取り出してから手順へ
    SHAPES = {
      "Z" => [1, "0", "0", "0"], "B" => [2, "B(1)", "0", "0"], "BB" => [3, "B(1)", "B(2)", "0"], "BBB" => [4, "B(1)", "B(2)", "B(3)"], "BS" => [4, "B(1)", "H(2)", "0"],
      "BSS" => [6, "B(1)", "H(2)", "H(4)"], "S" => [3, "H(1)", "0", "0"], "W" => [4, "B(1) << 16 | H(2)", "0", "0"]
    }.freeze

    # EXT1〜3 の付いた物も
    def decode_any
      shapes = O::NAMES.map { |n| SHAPES.keys.index(O::FORMATS.fetch(n)) }.join(", ")
      <<~C
        static const uint8_t SHAPE[128] = {#{shapes}}; // #{SHAPES.keys.join(' ')}
        static __attribute__((noinline)) decoded_t decode_any(uint64_t w) {
          uint32_t ext = 0, len = 1;
          const uint32_t first = w >> 56;
          if (first == #{O::NUM["EXT1"]}) ext = 1; else if (first == #{O::NUM["EXT2"]}) ext = 2; else if (first == #{O::NUM["EXT3"]}) ext = 3;
          if (ext) { w <<= 8; len = 2; }
          decoded_t d = {(w >> 56) & 127, 0, 0, 0, 0};
          w <<= 8;
          const int f = SHAPE[d.op], la = (ext & 1) && !(ext == 3 && f == #{SHAPES.keys.index("B")}), lb = ext >> 1;
          #define TAKE(n) ({ const uint32_t t_ = (uint32_t)(w >> (64 - 8 * (n))); w <<= 8 * (n); len += (n); t_; })
          switch (f) {
          case #{SHAPES.keys.index("B")}: d.a = TAKE(1 + la); break;
          case #{SHAPES.keys.index("BB")}: d.a = TAKE(1 + la); d.b = TAKE(1 + lb); break;
          case #{SHAPES.keys.index("BBB")}: d.a = TAKE(1 + la); d.b = TAKE(1 + lb); d.c = TAKE(1); break;
          case #{SHAPES.keys.index("BS")}: d.a = TAKE(1 + la); d.b = TAKE(2); break;
          case #{SHAPES.keys.index("BSS")}: d.a = TAKE(1 + la); d.b = TAKE(2); d.c = TAKE(2); break;
          case #{SHAPES.keys.index("S")}: d.a = TAKE(2); break;
          case #{SHAPES.keys.index("W")}: d.a = TAKE(3); break;
          }
          #undef TAKE
          d.len = len;
          return d;
        }
      C
    end
  end
end
