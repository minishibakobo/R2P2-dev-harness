# 課題: `.rb` を直に走らせると `local_variables` に `:""` が入る (PicoRuby の不具合)

**upstream には未報告** (2026-12-22、user の判断で、いったんここに書き留める)。harness は
`firmware-patches/mrc-utils-unnamed-lv.patch` で避けている。

- 見た版: picoruby `222e523`
- 場所: `mrbgems/picoruby-mruby/src/mrc_utils.c` の `resolve_intern`、局所変数の名前 (`irep->lv`) を写す所

## 再現

```ruby
def local_var_list
  a = "hello"
  local_variables
end
p local_var_list
```

| 走らせ方 | 結果 |
|---|---|
| `picoruby t.rb` | `[:"", :a]` |
| `mrbc -o t.mrb t.rb` の後 `picoruby t.mrb` | `[:a]` |

mruby の `mrbgems/mruby-metaprog/test/metaprog.rb` の「Kernel#local_variables」は `[:a]` を期待し、`.rb` を直に走らせると落ちる。

## 原因

1. prism の code generator (`mruby-compiler`) は、名前の無い register (ブロックの枠など) の `lv` に、0 ではなく長さ 0 の定数 `""` を置く
2. `.mrb` に書く道 (`mruby-compiler/src/dump.c` の `create_lv_sym_table` と `write_lv_record`) は、`""` を `RITE_LV_NULL_MARK` に直す。読んだ側では 0 になる
3. `.rb` を直に走らせる道 (`resolve_intern`) は 0 だけを 0 にし、`""` はシンボルとして intern する。`mrb_proc_local_variables` は 0 でない名前を全部集めるので `:""` が見える

## 避け方

`resolve_intern` で、長さ 0 の名前を 0 にする (`dump.c` と同じ扱い)。`rp2040:build` と、minishibakobo/one-chip-mruby の `fpga:picoruby` が build の間だけ当てる。

確かめたこと (2026-12-22、cloud、host):

- `.rb` を直に走らせても `[:a]`
- accept の host の側、全 83 file の 1,801 assert のうち、変わったのは「Kernel#local_variables」の 1 件だけ (KO → OK)
- gem の test 47 class の出力は、直す前と同じ
- (one-chip-mruby の) `rake fpga:rite:check` は 5 本とも ok、`fpga:rite:hex` の生成物に差は無い

Pico 2 W の実機では確かめていない (`rp2040:build` も `firmware-patches/*.patch` を全部当てる)。

## 残り

- upstream への報告か PR。出す時は上の再現と原因を使う
- upstream で直ったら patch を消す (`git apply` が当たらなくなって気づく)
