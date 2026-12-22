# 課題: `Binding#local_variable_set` の write barrier が別の env に掛かる (mruby、コードを読んだ限り)

**再現していない。upstream には未報告** (2026-12-22)。host の picoruby で起きるとは言えないので、patch は当てていない。

- 場所: `mrbgems/mruby-binding/src/binding.c` の `binding_local_variable_set`
- 見た版: picoruby `222e523` が持つ mruby

## 読んで分かったこと

`binding_local_variable_search(mrb, proc, env, varname)` は、字句の scope を外へ辿りながら `env` を進め、見つけた値の番地を返す。
`env` は値渡しなので、呼んだ側の `env` は binding の置き場 (lvspace) の env のまま。その後の
`mrb_field_write_barrier(mrb, (struct RBasic*)env, ...)` は、値が外側の env に入った時も lvspace の env に掛かる。

外側の env が黒く、lvspace の env が黒くない時、置いた白い値を GC に知らせる物が無い。ほかから参照されていなければ回収されうる。

## 試したこと (host の picoruby、どれも値は失われなかった)

- 同じ binding に何度も置く (GC.step、2,000 個の binding に 40 回)
- 閉じた scope の env を長く生かし、毎回新しい binding から置く (3,000 回、間に文字列の確保と `GC.start`)
- 上と同じ形で、`GC.generational_mode` が false の時と true の時 (50 個の scope に 400 回ずつ)

起きない理由は調べていない。

## harness の扱い

参照 v2 の firmware は、値が入った env に barrier を掛ける (`docs/fpga-v2-deviations.md` の D187)。
