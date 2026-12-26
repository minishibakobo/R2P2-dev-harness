// マイクロ命令から作った C の VM (tools/vmgen/c.rb) の、機械の側。記憶、板の装置、メソッドの cache、乗除、EXT の命令のデコード
#pragma once
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { _Alignas(32) uint8_t v; uint32_t cls; uint16_t sym; uint32_t val, found, native; } mc_t; // native は C にしたメソッドの番号 (0 は無し)
typedef struct { uint8_t v, tg, num; } pt_t;
// 呼び出しの場所ごとの覚え: 前にここで呼んだのが、どのクラスのどの名前で、何だったか (C の関数、attr、mruby のメソッド)。鍵は {クラス、名前} (場所は行を選ぶ
// だけなので、場所のコードが入れ替わっても間違えない)。中身はメソッドの cache の行と、そこからたどれる変わらない値だけで、メソッドの cache を捨てる時
// (再定義、クラスの変更) に一緒に全部捨てる。public でないメソッドには印を付け、受け手を書いた呼び出し (SEND) では当てない
enum { SITE_NATIVE, SITE_READ, SITE_WRITE, SITE_RUBY };
#define SITE_KEY(cls, sym) ((uint64_t)(sym) << 32 | (cls)) // クラスの番地は 0 でないので、0 は空
#define SITE_ODD (1ull << 63) // public でない
typedef struct {
  uint64_t key;
  uint8_t kind, helper;          // helper: 名前が __fpga_ の、firmware から呼べる物
  uint16_t n;                    // C の関数の番号、mruby のメソッドのレジスタの数
  uint32_t proc, found, irep, iseq, syms; // attr は proc に変数の名前
} site_t;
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
  uint32_t consts;               // 定数が増えた、変わった回数
  uint32_t part, part_window, part_tries, part_done; // 変な物が混ざった each: 今その中にいる配列 (0 は無し)、次に試す個数、試した回数、できた数
  int times;                     // skipped の時、参照がそこを何度目に通る所か (VM_TRACE の時。0 は 1 度目)
  int herd_off;                  // 群れを使わない (比べる時)
  int pause; void *state;        // VM_SLICE: 画面の 1 コマ (LCD.put) で vm_run から戻り、次に呼ぶと続きから
  int live;                      // 群れの答えが列にあって、物へまだ書き戻していない
  uint64_t herd_runs, herd_objects, herd_gave_up, herd_flushes; // 群れ (flock_vm.rb) として走った each の数、物の数、降りた数、書き戻した数
  uint32_t pc;
  uint64_t insns;
  char text[256];                // VM_CAPTURE の時の出力 (あふれた分は捨てる)
  uint32_t text_n;
  uint32_t window, last_ci, last_ctx, last_at; // 使い終わったレジスタの掃除 (VM_TRACE の時)
  uint32_t ci;                   // C にした関数が見る、呼んだ側の枠 (引き直した道 call_proc から呼ぶ時だけ。0 は不明)
  uint32_t trap_base, trap_ci;   // C にした罠の関数が見る、罠を起こした枠のレジスタと、枠 (mrb_callinfo)
  int skipped;                   // C の関数で済ませた (参照は、その間バイトコードを走らせている)
  uint32_t ctxs[64][5], nctx;       // 走った context (VM_TRACE の時)
  FILE *trace;                   // 参照の列 (pc ci)。命令ごとに比べる (VM_TRACE の時)
} vm_t;
int vm_run(vm_t *vm);
