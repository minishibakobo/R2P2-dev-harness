/* Spinel の Integer は intptr_t で、wasm32 では 32 bit になる。Spinel の source を直さずに 64 bit にする (emcc の -include で全部の file の頭に入れる) */
#ifndef __ASSEMBLER__
#include <stdint.h>
#include <inttypes.h>
#include <stddef.h>
#undef INTPTR_MAX
#undef INTPTR_MIN
#undef UINTPTR_MAX
#undef PRIdPTR
#undef PRIuPTR
#undef PRIxPTR
#define INTPTR_MAX INT64_MAX
#define INTPTR_MIN INT64_MIN
#define UINTPTR_MAX UINT64_MAX
#define PRIdPTR PRId64
#define PRIuPTR PRIu64
#define PRIxPTR PRIx64
#define intptr_t int64_t
#define uintptr_t uint64_t
#endif
