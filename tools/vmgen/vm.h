// マイクロ命令から作った C の VM (tools/vmgen/c.rb) の、機械の側。記憶、板の装置、メソッドの cache、乗除、EXT の命令のデコード
#pragma once
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { _Alignas(32) uint8_t v; uint32_t cls; uint16_t sym; uint32_t val, found, native; } mc_t; // native は C にしたメソッドの番号 (0 は無し)
typedef struct { uint8_t v, tg, num; } pt_t;
// 呼び出しの場所ごとの覚え: 前にここで呼んだのが、どのクラスのどの名前で、どの C の関数だったか。鍵は {クラス、名前} (場所は行を選ぶだけなので、
// 場所のコードが入れ替わっても間違えない)。メソッドの cache を捨てる時に、一緒に捨てる
typedef struct { uint32_t cls, sym, native, pad; } site_t; // native が 0 なら空
typedef struct { uint32_t op, a, b, c, len; } decoded_t;
typedef struct {
  uint64_t *mem;                 // 8 MB。64 bit の語を機械の並びで持つ (番地はビッグエンディアン)
  mc_t mc[1024];
  pt_t pt[1024];
  site_t site[1024];
  uint32_t out, dir, up, down, drive, level, ticks, irqs, rng;
  int run;                       // 前の tick から走った Ruby の命令の数
  int halted, error;
  uint32_t gen;                  // メソッドの cache を捨てた回数
  uint64_t herd_runs, herd_objects, herd_gave_up; // 群れ (flock_vm.rb) として走った each の数、物の数、降りた数
  uint32_t pc;
  uint64_t insns;
  char text[256];                // VM_CAPTURE の時の出力 (あふれた分は捨てる)
  uint32_t text_n;
  uint32_t window, last_ci, last_ctx, last_at; // 使い終わったレジスタの掃除 (VM_TRACE の時)
  uint32_t trap_base;            // C にした罠の関数が見る、罠を起こした枠のレジスタ
  uint32_t ci;                   // C にした関数が見る、呼んだ側の枠 (引き直した道 call_proc から呼ぶ時だけ。0 は不明)
  int skipped;                   // C の関数で済ませた (参照は、その間バイトコードを走らせている)
  uint32_t ctxs[64][5], nctx;       // 走った context (VM_TRACE の時)
  FILE *trace;                   // 参照の列 (pc ci)。命令ごとに比べる (VM_TRACE の時)
} vm_t;
int vm_run(vm_t *vm);
