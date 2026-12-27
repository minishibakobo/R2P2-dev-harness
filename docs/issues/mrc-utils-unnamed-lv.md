# 課題: `.rb` を直に走らせると `local_variables` に `:""` が入る (PicoRuby の不具合)

`firmware-patches/mrc-utils-unnamed-lv.patch` で避けている。**上流には未報告** (出すかは人が決める)。

```ruby
def local_var_list
  a = "hello"
  local_variables
end
p local_var_list
```

| 走らせ方 (PicoRuby `0a80e0e`) | 結果 |
|---|---|
| 上流のまま `picoruby t.rb` | `[:"", :a]` |
| 上流のまま mrbc で `.mrb` にして走らせる | `[:a]` |
| patch を当てて `picoruby t.rb` | `[:a]` |

## 原因

1. `mruby-compiler` は、名前の無い register (ブロックの枠など) の `lv` に、0 でなく長さ 0 の定数 `""` を置く
2. `.mrb` に書く道 (`dump.c`) は `""` を `RITE_LV_NULL_MARK` に直すので、読んだ側では 0 になる
3. 直に走らせる道 (`mrbgems/picoruby-mruby/src/mrc_utils.c` の `resolve_intern`) は 0 だけを 0 にし、`""` をシンボルにする

patch は 3 で、長さ 0 の名前を 0 にする。`rake setup` が当て、板、QEMU、host のどの build にも入る。
上流で直れば patch が当たらなくなり、`rake setup` が止まるので気づく。Pico 2 W の実機では未確認。
