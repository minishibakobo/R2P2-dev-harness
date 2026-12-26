// マイクロ命令から作った C の VM (tools/vmgen/c.rb) の、機械の側。記憶、板の装置、メソッドの cache、乗除、EXT の命令のデコード
#pragma once
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { uint8_t v; uint32_t cls; uint16_t sym; uint32_t val, found; } mc_t;
typedef struct { uint8_t v, tg, num; } pt_t;
typedef struct { uint32_t op, a, b, c, len; } decoded_t;
typedef struct {
  uint64_t *mem;                 // 8 MB。64 bit の語を機械の並びで持つ (番地はビッグエンディアン)
  mc_t mc[1024];
  pt_t pt[1024];
  uint32_t out, dir, up, down, drive, level, ticks, irqs, rng;
  int run;                       // 前の tick から走った Ruby の命令の数
  int halted, error;
  uint32_t pc;
  uint64_t insns;
  FILE *trace;                   // 参照の列 (pc ci)。命令ごとに比べる (VM_TRACE の時)
} vm_t;
int vm_run(vm_t *vm);
