# FPGA v2 S7-9: picoruby-regexp (Regexp、MatchData、String の regexp のメソッド、`$~`)

[計画 S7](2026-09-27-fpga-v2.md) の段。前の段は [S7-7](2026-12-19-fpga-v2-s7-7-str-io.md)、同じ時に S7-8 (time / logger / random) が別に進む。
消す行は D35 (regexp が無いので `String#sub` / `gsub` の置き換えの `` \` `` と `\'` を範囲外にしていた)。D132 から `MRB_TT_SVAR` と
`mrb_context.svars` を除く。新しい行は D170〜D174 ([fpga-v2-deviations.md](../../fpga-v2-deviations.md))。

## 段の表 (全段の決まりの形)

| 項目 | 中身 |
|---|---|
| 変える意味 | host の build (`build_config/fpga-tools.rb` の stdlib の gembox、gem_init.c の `GENERATED_TMP_mrb_picoruby_regexp_gem_init`) が入れる picoruby-regexp (picoruby-regexp_light ではない) を写す。engine (Pike VM と後戻りの道) の C、両方の binding が共有する C、mruby の binding の C を firmware に、mrblib はそのまま像に。`$~` が要る vm.c の svar (特別な変数の持ち主の解き方、RSvar、閉じた env の slot) と、variable.c の仮想の大域変数も写す |
| 回路 (ref.rb) | primitive `__fpga_exec_irep` (vm.c の `mrb_exec_irep`: VM から呼ばれた C の関数のフレームを、mrblib のメソッドの irep のフレームにして頭から走らせる)。cipush が `c->svars[ci]` を消す。戻り (cipop) は、env が svar の入れ物を持っていくか scopeless のフレームなら確保が要るので罠にする |
| 直す test と表 | firmware_test (注釈、L:、SEND 先、aspec、prebuilt_gems)、annotations.rb (同じ持ち主と名前の def が 2 つの file にある時の SEND 先の照らし方)、gc_calls.tsv と inventory (`rake fpga:v2:inventory`)、gc_edges.rb (svars、RSvar、env の slot)、scope.tsv (D35 の 2 件を範囲に戻す)、accept.rb の REASONS (D35 を消す)、gem_accept の GEMS (picoruby-regexp を足す) |
| oracle | host の PicoRuby。gem の test は gem_accept (picoruby-regexp の test/*_test.rb)、mruby の test/t は accept、programs は check |
| fuzz が届く所 | fuzz の生成器は regexp を使わない。boot と programs の String の `[]`、`index`、`slice`、`split` が regexp の gem の版 (Regexp でなければ元の版へ渡す) を通る |
| 資源の関所 | 回路は primitive 1 つ。firmware と mrblib の `.mrb` のバイト、起動の命令の数、起動後のヒープ (Regexp と MatchData のクラス、regexp の mrblib、`$~` の物の分増える。小さいヒープを測り直す) |

## 写すもの (正本)

| 正本 | 何を | 置き場 |
|---|---|---|
| `picoruby-regexp/lib/regex_engine.c` | 全部 (parser、code の生成、Pike VM、後戻りの道、`regex_compile_words`、`regex_exec_at`、`regex_scratch_words`、`regex_group_name`、`regex_exec_error`)。`regex_flag_bits` は binding が呼ばないので写さない | `fpga/firmware/regexp.rb` |
| `picoruby-regexp/src/regexp.c` | option の文字、mode、UTF-8 の位置の変換、escape、group の名前、置き換えの型の展開、sub / scan / rindex / split の loop | `fpga/firmware/regexp.rb` |
| `picoruby-regexp/src/mruby/regexp.c` | Regexp と MatchData の全メソッド、`$~` (`backref_gv_get` / `_set`)、String と Symbol のメソッド、`exec_ruby_loop`、gem_init (keep_original の別名) | `fpga/firmware/regexp.rb`、`fpga/firmware/string_regexp.rb` (string.rb の後に読む名前) |
| `picoruby-regexp/mrblib/regexp.rb` | そのまま (`Build::MRBLIB_BOARD_GEMS`、host の gem の順で marshal の後、picotest の前) | 像の mrblib |
| `mruby-string-ext/src/string.c` | `mrb_str_slice_bang` (regexp の `slice!` が Regexp でない時に渡す元の版。firmware に無かった) | `fpga/firmware/string.rb` |
| `src/vm.c` | svar (`svar_own_scope_p`、`svar_scope_env`、`svar_scopeless_frame_p`、`env_svar_slot`、`svar_slot_ensure`、`svar_owner_from`、`svar_new`、`svar_owner_container`、`svar_owner_force`、`mrb_svar_frame_container`、`mrb_vm_svar_get` / `_set`、`mrb_ci_svar_set`、`mrb_svars_reserve`、`svar_owner_adopt`)、`env_unshare_with_svar`、`mrb_env_detach`、cipop の svar、`mrb_env_detach_all` の resolve | `fpga/firmware/svar.rb`、`proc.rb`、`task.rb` |
| `src/gc.c`、mruby-task の `mrb_task_mark_all` と `mrb_task_free` | context の svars の印、env の slot の印 (と task の context の on-stack の env の stash)、RSvar の印と解放 | `fpga/firmware/gc.rb`、`task.rb` |
| `src/variable.c` | `mrb_gv_get` / `mrb_gv_set` の仮想の大域変数、`mrb_gv_define_virtual` | `fpga/firmware/boot.rb` |

## 判断 (engine を firmware に写すか回路の primitive にするか)

engine の C は約 2,500 行。計画の決まり (C の関数は firmware の mruby ソースコードに写し、回路は速さの要る所と C でしかできない所だけ、
計画 §C の所と D13) に従い、firmware に写した。primitive にすると、回路 (V3 の RTL) に NFA の模倣と UTF-8 の解読と記憶の確保
(後戻りの道の stack、compile の作業の並び) を持つことになり、LE の予算 (設計 §9) に収まらない。engine は記憶の上の語の並びだけを
読み書きする C なので、soft-float (S5f) と同じく `__fpga_ld32` / `__fpga_st32` で写せる。遅さは ref の命令の数に出る (結果を参照)。

## 分かっていること

- host の build の regexp は picoruby-regexp。gem_init.c に `GENERATED_TMP_mrb_picoruby_regexp_gem_init` があり、picoruby-regexp_light は
  入らない (`add_conflict`)。`REGEX_MAX_GROUPS` は既定の 16
- regexp の `$~` は vm.c の svar で持ち主のスコープに置かれる。firmware は svar を写していなかった (D132) ので一緒に写した。firmware の
  フレーム (像の中の Proc) は C の関数のフレームとして透ける (D41、D80)。プログラムの一番外の Proc は `mrb_proc_new` のままで SCOPE を
  持たない scopeless のフレームで、cipop は持ち主の入れ物を作って env に持たせる (`svar_owner_adopt`)
- core の mrblib が `String#sub` / `gsub` / `sub!` / `gsub!` を実行時に定義するので、gem の C の版で上書きするのは実行時 (D174)
- `exec_ruby_loop` (sub / gsub のブロックと Hash、scan のブロック) は、C の関数のフレームをそのまま mrblib の `__sub_loop` / `__scan_loop`
  のフレームにする。ブロックの中で task が切り替われる (C の境を越えない) のはこのため。回路の primitive `__fpga_exec_irep` で同じにした
- firmware の helper の `__fpga_iv_get` / `_set` の名前は Integer (`__fpga_addr(:@x)`)。Symbol の literal を渡すと表の行と比べられない

## 結果 (2026-12-19、worktree の branch claude/s7-9-regexp、b83fdef から)

- picoruby-regexp の gem の test (test/*_test.rb の 25 本、26 class): 271 test が全部 host と同じ (file ごとに走らせて確かめた。
  RegexpTest 116、RegexpStringTest 43、ほか 24 class の 112)。ref の命令の数は 1 class で約 1,500 万 (起動を含む)〜 7,690 万 (RegexpTest)
- `rake fpga:v2:accept`: 範囲内 978 件が全部 host と同じ (976 → 978、D35 の 2 件 `String#gsub with backslash` と `String#sub with backslash`
  が戻った)。下限 `in_scope_min.txt` と `same_min.txt` を 978 に
- `fpga:v2:check` 9/9、`check[small]` 9/9、`fpga:v2:fuzz[100,1]` 100/100
- tools/fpga/v2/*_test.rb と tools/fpga/*_test.rb が green (gc_calls.tsv は `rake fpga:v2:inventory` で作り直した)
- 起動 (空のプログラム): 13,833,658 → 13,535,819 命令 (firmware の ROM のシンボルが増え、mrblib の読みの intern が減った)。
  起動後のヒープ使用 662,112 → 692,504 バイト。firmware の `.mrb` 425,862 → 516,078 バイト、mrblib 145,770 → 152,490 バイト
- 小さいヒープは使用量の約 3 倍の 2029 KB (1940 KB から)
- gc_calls.tsv の「足りない」列に 5 行増えた (`__fpga_gv_define_virtual`、`__fpga_exec_ruby_loop`、`__fpga_sub_loop`、
  `__fpga_init_regexp`、`__fpga_partition_result`)。C の側の stack_extend と mrb_proc_new の確保を、firmware は回路の primitive と
  ARRAY の命令でしているため。`__fpga_op_SETGV` の行は無くなった
- 1 回目の `rake fpga:v2:gem_accept` (全 gem、ほかの作業と CPU を分けていた時) は picoruby-regexp の所で FrozenError で止まった。
  gem_accept.rb の parse が、区切り (`----`) の無い出力の `nil.to_s` (凍った "") に force_encoding するため。区切りが無いのは host か ref
  が結果を出さずに止まった時だが、同じ test を file ごとに 2 回 (scratchpad の固定の path と、check と同じ Dir.mktmpdir の path) 走らせ
  直すと全部同じで、止まった class は分からなかった。parse を `json.to_s.dup` にして、止まれば ref_stopped に出るようにした

## 後の段

- picoruby-strscan (`Regexp#__smatch` を使う) と picoruby-date は、gem を像に入れる段で
