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
- `fpga:v2:accept[,0,small]` (2029 KB): 978 件のうち 889 件が host と同じ (886 → 889、`same_min_small.txt` = 889)。届かない 89 件は
  task 59 (halted before report) と queue 27 (step limit 6 億、pool が足りず GC が回り続ける) と array 1、basicobject 1、range 1 (NoMemoryError
  の類。S7-7 の 5 件のうち string 1 と range 1 が戻った)
- `fpga:v2:stress[inc]`: 起動 23,557,334 命令、gc 2378、31 秒、programs 9 本が host と同じ
- 1 回目の `rake fpga:v2:gem_accept` (全 gem) は picoruby-regexp の所で FrozenError で止まった。原因は 2 つ:
  (1) `RegexpBackrefTest#test_backtracking_limit_raises` (`(x+x+)+y` を "x" * 40 に 3 回) が、後戻りの道の上限 RX_BT_MAX_STEPS
  (1,000 万 step) まで回るので、ref の命令の上限 (gem_accept は 20 億) に届いて結果を出さずに止まる。前の 8 test は host と同じ。
  (2) gem_accept.rb の parse が、区切り (`----`) の無い出力の `nil.to_s` (凍った "") に force_encoding した。(2) は `json.to_s.dup` に直した
  (止まれば ref_stopped に出る)。(1) は未決 (下の「残り」)

## 状態 (2026-12-20 に session を区切った所。続きはこの節から)

写したもの: 上の「写すもの」の表の全部 (engine、src/regexp.c、mruby の binding、mrblib、svar、仮想の大域変数、`String#slice!`、
回路の `__fpga_exec_irep`)。commit は d9cd609 (本体)、4638907 (下限と計画)、と WIP の commit。

確かめた (green): tools/fpga/v2/*_test.rb と tools/fpga/*_test.rb、check、check[small]、fuzz[100,1]、accept (978/978)、
accept[,0,small] (889)、stress[inc]、regexp の gem の test のうち RegexpBackrefTest#test_backtracking_limit_raises を除く 270 件
(file ごとに `tmp/work/s79_ga.rb` で。全 gem の gem_accept は 上の (1) で通していない)。

残り:
1. 済 (cloud、2026-12-20、案 (a))。`gem_scope.tsv` に `RegexpBackrefTest#test_backtracking_limit_raises` を D116 で足し、
   gem_accept.rb の REASONS に D116 の印 (`(x+x+)+y` か `backtracking limit`) を足した。範囲外にするだけでは ref がその test の本文を
   上限まで回し、同じクラスの後の test が Absent になるので、D116 の行の test は host と ref の両方で走らせない (`NOT_RUN`)。
   乖離表の D116 にこの test を書いた。`rake fpga:v2:gem_accept[picoruby-regexp]` は 26 class、範囲内 280 test が全部 host と同じ
   (RegexpBackrefTest は 9 test、RegexpTest 116、RegexpStringTest 43。627.74 秒)
2. 済 (cloud、2026-12-20、70c360d の上で)。`rake fpga:v2:gem_accept` (全 gem) は 44 class、範囲内 633 test が全部 host と同じ
   (762.37 秒。前は後戻りの上限の test が ref の上限まで回って 2,932 秒)。`gem_same_min.txt` を 632 → 633
3. 済 (cloud、2026-12-20、55da063 の上で)。`rake fpga:v2:stress` (確保ごとに full GC) を通した: 起動 2,304,413,948 命令、gc 8,837、
   freed 12,133 (2,467 秒)。programs 9 本が全部 host と同じ (args 2.29 億命令、exceptions 7.37 億命令が一番長い)。全体 4,000.08 秒
   (前は 4,285 秒)。1 回目は container の再起動で途中で消えたので、2 回目の数
4. 未確定: gc_calls.tsv の「足りない」の 5 行 (上)。`__fpga_exec_irep` の C から呼ばれた def の道 (`mrb_exec_irep` の cipush の道) は
   invoke で代えた。その道は `fpga/v2/programs/regexp_c_frame.rb` (`send` / `public_send` で gsub、sub、scan、gsub! を呼ぶ) が通る
   (cloud、2026-12-20。`send` 経由では ref の stats の exec_irep が 0 で、直に呼ぶと 2。出力は host と同じ)。svar_owner_adopt の確保の失敗 (D172) を通る test は無い
5. 測った起動の命令の数が 30 万減った理由は推測 (ROM のシンボルが増えて実行時の intern が減った)。確かめていない

判断した所: engine は回路の primitive にせず firmware に写した (上の「判断」)。gem の C の init は全部の mrblib の後 (D174)。
String の版の置き換えは string.rb の後の file (string_regexp.rb) の alias。annotations.rb は同じ持ち主と名前の def を file の順で照らす。

作業の file: `tmp/work/` (worktree の中、管理外) に s79_ga.rb (regexp の test を file ごとに host と ref で比べる)、s79_run.rb
(1 本のプログラムを ref で走らせる)、各 rake の log (s79_fpga_v2_*.log)、s79_ga/ (class ごとの host と ref の出力)。

## 後の段

- picoruby-strscan (`Regexp#__smatch` を使う) と picoruby-date は、gem を像に入れる段で

## 記録

| 日 | 何を | 結果 |
|---|---|---|
| 2026-12-20 | S7-9 を S7-8 に合わせた 4a63d08 を cloud (YJIT の Ruby 3.3.6) で通し直した (branch claude/v2-s79-merge-verify)。順に picoruby の build、ref_test、softfloat_test、check、fuzz[100,1]、accept、accept[,0,small]、gem_accept、stress[inc]、rake test | 全部 exit 0。ref_test 586 秒、softfloat_test 1,062 秒、check 9/9 (47 秒)、fuzz 100/100 (391 秒)、accept 範囲内 978 件が全部 host と同じ (654 秒、下限 978 のまま)、accept[,0,small] (2,092 KB) 978 件のうち 889 件 (777 秒、下限 889 のまま。届かない分に task の halted before report を含む)、gem_accept 44 class、範囲内 634 test のうち 632 件が host と同じ (2,932 秒、`gem_same_min.txt` を 353 → 632)。host と違う 2 件は RegexpBackrefTest の `test_backtracking_limit_raises` (ref の命令の上限 20 億に届いて止まった、2,235 秒) と、その後ろで走らなかった `test_recursive_call_nested_too_deep` (ref の出力に無い)。stress[inc] 起動 26,692,625 命令、gc 2,789、35 秒、programs が host と同じ (105 秒)。rake test 21/21 と examples の mrbc が通った (25 秒)。上の「残り」の 1 (後戻りの上限の test) と 3 (stress の全部) は開いたまま |
