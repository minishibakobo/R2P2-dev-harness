/* ページの中のコンパイラーの C の口: 上流の mrbc の main を、JS から呼べる関数にする。app.rb を読んで out.mrb に書き、mrbc の終了の値を返す
   (引数は tools/fpga/v2/build.rb の compile と同じ -g。文法の誤りは stderr に「app.rb:行:桁: 文」) */
#define main mrbc_main
#include MRBC_C
#undef main
#include <emscripten.h>

EMSCRIPTEN_KEEPALIVE int emu_compile(void)
{
  char *argv[] = {"mrbc", "-g", "-o", "out.mrb", "app.rb", NULL};
  return mrbc_main(5, argv);
}
