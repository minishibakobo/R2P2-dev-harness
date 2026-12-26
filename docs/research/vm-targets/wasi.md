# E: Ruby 製の WASI エンジン (2026-12-26)

> subagent の調査と設計。まとめと決めた事は[設計](../../superpowers/specs/2026-12-26-vm-targets-design.md)。文中の `tmp/work/fable/` は作業の時の置き場で、repo には無い (G の試作だけ `tools/vmgen/msl/`)

読み方: 「Wasm の module を読み込んで実行し、WASI の口を出す処理系を、Ruby (mruby ソースコードでも動く範囲) で書く」。逆の読み (mruby の処理系を WASI の上で動かす) は 9 章。

印: [事実] は URL か file と行、[測った] は今日この場で走らせた数、[計算] はもうある数からの算術、[推測]。読んだ深さは 本文 / 要約 / 記憶。

方針の変更 (coordinator から、作業の途中に届いた): VM は上流の C を土台にせず、マイクロ命令の DSL (`fpga/v2/ucode/`)・firmware・注釈・生成器から作る。上流の C は参考と比べる相手。実用の速さも目標。E では「命令セットを DSL で書くと、CPU の通訳もマイクロ命令も出る」生成器に、mruby と Wasm の 2 つを載せられるかを検討する。→ 4.2 と 5 章。なお、私が読んだ時点の `brief.md` の「仮の骨組み」は 3 項目の古い文のままだった。上の要点だけを前提にした。

## 1. 結論

- **Ruby 製の Wasm / WASI の処理系は、作らない。** もうある。Wardite 1.5.0 は、同じ Ruby のソースが CRuby と Spinel の native で走り、公式の spec test (wg-3.0 の 37 本) が 15,707 通過 / 0 失敗 / 5 skip、WASI preview 1 の関数を 30 個ほど持ち、ruby.wasm を起動する。最後の commit は昨日。「同じ Ruby を CRuby と native に置ける」は、理由にならない
- **作る価値が残るのは 2 つ、どちらも処理系ではなく部品。**
  (a) **Wasm の命令の意味を、2 つ目の命令セットとして生成器に載せる。** 生成器が mruby 専用の道具か、命令セット一般の道具かを確かめる検査台になる。Wasm には公式の検査 (1.5 万件) があり、mruby より強い正解がある。
  (b) **通訳でなく変換** (Wasm → mruby ソースコードかバイトコード)。手で書いた上限は、3 つの置き場のどれでも通訳の約 40 倍だった [測った]
- **Chromatic で Wasm の app を動かすのは、今の板では無理。** マイクロ命令の記憶は 3,050 / 3,072 語 (99.3%) [事実: `docs/research/fpga-ledger.md` 12 行目]、LUT の余りは約 300 [事実: `docs/superpowers/specs/2026-12-24-fpga-v2-core-microarch.md` 89 行目]。Wasm の手順を足す場所が無い
- **エッジで使える物ではない。面白さと学びと、生成器の検査のための物。** 理由は 6 章と 10 章
- 逆の読み (生成した mruby の VM を wasm32-wasi に置く) の方が、今の持ち物に合う (9 章)

## 2. 誰が何に使うか、今ある物で足りない理由

| 使う人 | 欲しい事 | 今ある物 | 足りないか |
|---|---|---|---|
| Ruby / Spinel の app に、C の依存なしで Wasm を埋め込みたい人 | gem 1 つで動く、native にもなる | Wardite | **足りている** |
| この repo (生成器を作る側) | 生成器が mruby 以外の命令セットも書けるかの証拠。強い正解 | 無い (生成器の相手は mruby の 1 つだけ) | 足りない → (a) |
| Chromatic、Pico、Watch で C / Rust / Zig の小さい計算を動かしたい人 | PicoRuby の app から Wasm の関数を呼ぶ | C なら wasm3 (約 64 KB の code、約 10 KB の RAM [事実、本文: wasm3 の README 43 行目])、WAMR (fast interpreter 約 58.9 KB [事実、本文: README 43 行目])。mruby コアには C が無いので載らない | mruby コアでだけ足りない → (b)。ただし速さは 6 章 |
| エッジ (Workers の類) | 速さ、起動、隔離 | Wasmtime、V8 | 足りている。Ruby の通訳で勝てる所が無い |

## 3. 先行例

### 3.1 Ruby で書かれた Wasm の処理系

| 物 | 何をしたか | 私たちとの違い | 深さ |
|---|---|---|---|
| [Wardite](https://github.com/udzura/wardite) 1.5.0 (commit efbde27、2026-12-25) | 純 Ruby。`lib/` は約 15,700 行。RBS (rbs-inline) で全部に型。**CRuby と Spinel の両方で CI**。通訳は Efflorescence という名のレジスタ式: Wasm を MIR に直し、COPY・即値・分岐・命令の融合の pass を通し、平らな整数の列にして回す。関数は初めて呼ばれた時に直す。MIR を file に貯める (`.wmir`)。WASI の起動の後の記憶を snapshot にして次から再開。macOS arm64 では関数の JIT (実験)。例外処理、共有記憶と atomics、i64、f32、f64 を持つ。table の命令、参照の命令、SIMD は README の表で未対応 | **mruby では動かない** (`lib/wardite/value.rb` 137 行目に「TODO: eliminate use of pack, to support mruby」。`pack` / `unpack` / `IO::Buffer` が `lib/` に 87 か所)。マイクロ命令には置けない。変換はしない (通訳と、arm64 の JIT) | 本文 (README 全部、`docs/official-core-spec.md`、ADR 0029 と 0032、`lib/` の file の一覧と行数。VM のソースの中身は読んでいない) |
| Wardite の検査 | 公式の spec test を wast2json / wasm-tools で JSON にして、Spinel の native の worker で回す。wg-1.0: 14,970 / 0 / 96、wg-3.0: 15,707 / 0 / 5。例外の 4 本は 100 件全部 | 検査の回し方はそのまま真似られる | 本文 (`docs/official-core-spec.md`) |
| Wardite の WASI | preview 1。`args_*`、`environ_*`、`clock_*`、`fd_read` / `fd_write` / `fd_readdir` ほか、`path_open` ほか 10 個、`poll_oneoff`、`sched_yield`、`random_get`、`proc_exit` (`lib/wardite/wasi.rb` 1,034 行に `def` が 34)。README の先頭のチェック欄は「WASI (p1)」が未完のまま。preview 2 と component model は見当たらない | — | 本文 (`def` の名前を数えた) |
| Wardite の速さ | Apple M3 Pro、JIT 無し、Spinel。4 MiB の Base64 decode の全体: Wardite 199.58 ms、iwasm (fast interpreter) 55.27 ms、Wasmtime 21.81 ms。**iwasm の 3.61 倍、Wasmtime の 9.15 倍の時間**。計算の loop だけなら 176.89 対 48.49 対 1.89 ms (Wasmtime の 94 倍)。ruby.wasm の起動は cache 無し 2,135 ms、全部復元で 147.65 ms (Wasmtime の事前コンパイル済みは 30.85 ms) | 私の最小の通訳の数 (6 章) と桁が合う | 本文 (ADR 0029。数は著者の測定で、私は再現していない) |
| Wardite の隔離 | ADR 0032 (提案、未実装): instance ごとの fuel、記憶と table の上限、host の関数の許可。使い道は「Spinel の app が、Wasm の中の mruby/edge で利用者の Ruby の設定を評価する」 | **Ruby 製の Wasm 処理系が要る場面の、唯一の具体例。** 私たちの場面ではない | 本文 |
| [warble](https://rubygems.org/gems/warble) 0.1.0 (2023-01-22) | 純 Ruby。教育用、読みやすさ優先。WASI の記述は検索に出ない | 止まっている | 要約 (検索の要約だけ) |
| wasmtime-rb、wasmer-ruby | native の処理系への binding | Ruby で書かれていない | 要約 |

### 3.2 小さい処理系と、通訳の作り方

| 物 | 通訳の作り方 | 大きさ・速さ・保守 | 深さ |
|---|---|---|---|
| [wasm3](https://github.com/wasm3/wasm3) | 読み込みの時に Wasm を自前の命令 (M3) に直す。命令は C の関数で、末尾呼び出しでつなぐ。レジスタに上の値を持つ | 約 64 KB の code、約 10 KB の RAM。spec test を通る。**最小限の保守の段階**と README の先頭に書いてある | 本文 (README)。作り方は記憶 |
| [WAMR](https://github.com/bytecodealliance/wasm-micro-runtime) (iwasm) | classic は Wasm をその場で回す。fast は読み込みの時にレジスタ式の命令へ直す。AOT と JIT 2 段もある | fast 約 58.9 KB、classic 約 56.3 KB、AOT の runtime 約 29.4 KB、libc-wasi 約 21.4 KB | 本文 (README) |
| [Wizard](https://github.com/titzer/wizard-engine) | **Wasm を書き換えずにその場で回す** (in-place)。分岐の行き先は横の表 (side table) に持つ。x86-64 の手書きの通訳は素直な通訳の約 40 倍 | 研究用の処理系 | 本文 (README) |
| [toywasm](https://github.com/yamt/toywasm) | C。spec を実装して学ぶのが目的。正しさと小ささ優先、速さは目標外。WASI p1、threads、littlefs | — | 本文 (README)。作り方は読んでいない |
| [wazero](https://github.com/tetratelabs/wazero) | Go。依存なし (CGO 無し)。通訳と、amd64 / arm64 のコンパイラー | 「言語の中で完結する処理系」の成功例 | 本文 (README) |
| WasmEdge | 通訳と LLVM の AOT | — | 記憶 |
| [w2c2](https://github.com/turbolent/w2c2)、wasm2c | **通訳でなく変換**: Wasm → C89 | (b) と同じ考えの C 版 | 本文 (README) |
| [Wasynth](https://github.com/Rerumu/Wasynth) | **Wasm → Lua / LuaJIT のソース**。spec test で検査。打ち切りと README に書いてある | (b) と同じ形の先例。動的な言語のソースへ変える道は人が通っている | 本文 (README の先頭) |
| [wasmachine](https://github.com/piranna/wasmachine) | Wasm を FPGA で直接実行。分岐の行き先を埋めた「広げた」binary を使う。初期の状態 | Wasm の CPU は先例がある | 本文 (README) |
| Wasm の部分集合の stack CPU (arXiv 2512.00974、Tang Nano 9K、27 MHz)、FPGA の Wasm 加速器 (2024、36 命令) | Gowin の小さい板で Wasm 風の命令を直接実行 | Chromatic と同じ会社の FPGA | 要約 |
| Wasm の spec の SpecTec、Sail (RISC-V、Arm) | **命令セットを DSL で書き、文書・通訳・証明の入力を作る** | 4.2 の「命令セットを DSL で書く」の本家。読んでいない | 記憶 |

通訳の作り方は 3 つに分かれる: その場で回す (Wizard、WAMR classic)、読み込みの時に自前の命令へ直す (wasm3、WAMR fast、Wardite)、別の言語へ変換する (w2c2、Wasynth)。Ruby で書くと 1 命令の値段が高いので、命令の数を減らせる 2 番目か 3 番目しか選べない。Wardite が融合の pass を重ねているのも同じ理由 [推測]。

### 3.3 それがもうある時、私たちが作る理由の候補を 1 つずつ

| 候補 | 判定 | 理由 |
|---|---|---|
| 同じ Ruby のソースを CRuby と native (Spinel) に置ける | **理由にならない** | Wardite がもうしている |
| mruby (PicoRuby) でも走る | 弱い | 走るが遅い。最小の通訳で毎秒 330〜570 万命令 [測った]。Pico や mruby コアではさらに下 |
| mruby コア (FPGA) の上で、mruby ソースコードの通訳として走る | **無理に近い** | 6.3 の計算で毎秒 数万〜十数万命令 [推測] |
| マイクロ命令に置ける (Wasm の命令をコアが直接実行) | 設計はできる、**今の板には入らない** | 語が 99.3% 埋まっている。4.2 |
| Wasm の命令を mruby のバイトコードに変えて走らせる (変換) | **見込みあり** | 上限 40 倍 [測った]。危険は 10 章 |
| Chromatic で Wasm の app が動く | 変換でだけ、小さい計算なら | 記憶は SDRAM 32 MB、線形の記憶 1 page (64 KiB) は置ける。速さは 6.3 |
| 生成器の 2 つ目の命令セット | **一番の理由** | 4.2 |

## 4. 設計

作るのは処理系ではないので、設計は「もし載せるなら、どこが共通で、どこが Wasm だけか」を書く。

```mermaid
flowchart LR
  W[".wasm"] --> L["読み込みと検証 (Ruby コード、host)"]
  L --> F["平らな命令 + 横の表"]
  L --> T["変換器 (b)"]
  S["命令の意味の表: 注釈つきの関数 (mruby ソースコード)"] --> G["生成器 (ugen の拡張)"]
  G --> R["参照の Ruby → CRuby / Spinel の通訳"]
  G --> U["マイクロ命令の手順"]
  S --> T
  T --> B["mruby ソースコード / バイトコード"]
  F --> R
  F --> U
  B --> V["mruby の VM (C、コア、AOT)"]
  X["spec test (.wast → JSON)"] --> R
  X --> U
  X --> V
```

### 4.1 部品

**読み込み。** binary の節 (type、import、function、table、memory、global、export、start、element、code、data) を読む。LEB128 は読み込みの時に全部ほどく (wasmachine の「広げた形」と同じ)。実行する側に LEB128 を残さない。試作の読み込みは約 320 行で、PicoRuby でも走った [測った: `tmp/work/fable/E/interp.rb`]。

**検証。** spec の検証 (型の積みを 1 回なぞる) は、分岐の行き先と「分岐の時に積みを何個まで戻すか」を決める作業と同じ 1 回の走査でできる。試作はこの走査で高さだけを数え、型は見ていない。本物にするなら型も同じ所で見る。検証は host (CRuby) だけで走らせ、板や mruby の側には検証済みの平らな命令だけを渡す。板で検証しない代わりに、渡す形に署名か検査の和が要る (隔離の項)。

**数の意味。** Ruby の Integer は桁あふれしない。mruby の Integer と firmware の Integer は符号付き 64 bit で、あふれは罠 [事実: `docs/fpga-v2-deviations.md` D51、D104]。Spinel も既定であふれを検査する [事実: Wardite の README「Wasm integer operations bound their intermediate values」]。3 つで同じ答えにするには、途中の値を 63 bit の中に収める:

| 型 | 持ち方 | 気をつける所 |
|---|---|---|
| i32 | 0〜2^32−1 の Integer | 足し引きは `& 0xFFFFFFFF`。**積は 32 × 32 bit が 64 bit を超える**ので 16 bit ずつに分ける (試作で `2147483647*4` は通り、`(1<<62)+(1<<62)` は PicoRuby で RangeError [測った])。符号付きの比較は `(x ^ 0x80000000)` 同士で比べる。`div_s` は −2^31 ÷ −1 が罠、0 で割るのも罠。Ruby の `/` と `%` は負の時に床へ丸めるので、符号を外して割ってから戻す。shift は数を `& 31` |
| i64 | 符号付き 64 bit の Integer (bit の並びとして) | `+ - *` はあふれるので、上と下の 32 bit に分けて計算する。firmware にはもう `__fpga_u64_*` と `__fpga_mul64` がある [事実: D51]。符号なしの比較と割り算は上の bit をずらして比べる。CRuby だけなら `& 0xFFFF_FFFF_FFFF_FFFF` で済むが、それは mruby で走らない |
| f32 | 32 bit の並びを Integer で持つ | Ruby の Float は binary64。f32 の演算を Float でして丸め直すと、`+ - * / sqrt` は二重丸めでも正しい (53 ≥ 2×24+2 の定理) [記憶]。それ以外 (`nearest`、`min` / `max` の ±0 と NaN、`copysign`、変換の飽和) は bit で書く。firmware には bit で正しい soft-float (`__fpga_f64_*`、`__fpga_f64_to_f32`、最近接偶数、非正規化数、NaN) がある [事実: D50] |
| f64 | 64 bit の並びを Integer で持つか、Float | NaN の中身は spec が幅を許す。spec test は `nan:canonical` と `nan:arithmetic` で比べるので、D50 の x86 の決まりで通る見込み [推測] |

**つまり、Wasm の数の意味に要る helper (`__fpga_u32`、`__fpga_i32`、`__fpga_u64_*`、`__fpga_mul64`、soft-float) は、firmware がもう持っている。** これが、この設計で一番安く手に入る物。

**線形の記憶。** 3 つの置き場で持ち方が違う。ここは共通にしない。

| 置き場 | 持ち方 |
|---|---|
| CRuby、Spinel | 1 本の binary の String。`getbyte` / `setbyte`。4 byte の読みは 4 回 (試作)。CRuby だけなら `unpack1("V", offset:)` や `IO::Buffer` が速いが、mruby で走らなくなる (Wardite がそうなっている) |
| mruby コア | SDRAM の連続した領域。番地 = 底 + offset を `__fpga_ld32` / `__fpga_st32` で。境の検査は比較 1 つ。GC の外に置く (estalloc の 1 つの大きい塊) |
| 変換した mruby ソースコード | 同じ String。`memory.grow` は String を伸ばす |

境の検査は毎回する (罠は spec の一部)。64 KiB の page を板で何枚許すかは資源の予算の話 (Mac の持ち物)。

**呼び出し。** 局所変数と作業の値を 1 本の配列に置き、関数ごとの枠は fp で指す (試作)。戻る pc と fp は別の配列。`call_indirect` は table を引き、型の番号を比べる。host の関数 (import) は番号で分ける。

**WASI。**

| 範囲 | する / しない | 理由 |
|---|---|---|
| preview 1 のうち `fd_write`、`fd_read`、`fd_close`、`fd_seek`、`fd_fdstat_get`、`args_*`、`environ_*`、`clock_time_get`、`random_get`、`proc_exit` (12 個ほど) | する (試作の次の段) | wasi-libc の `printf` と `main` が動く最小 [記憶。数えていない] |
| `path_open` などの file | host では Wardite を見る。板では PicoRuby の VFS に 1 対 1 で渡せる物だけ | 板の file は小さい |
| `poll_oneoff`、socket、threads | しない | 使う場面が無い |
| preview 2、component model | **しない** | canonical ABI、WIT、resource の表、非同期まで要り、通訳より大きい。Wardite にも無い。p1 の module が動けば、p2 の世界へは外の道具 (adapter) でつなぐ物 [記憶] |

**隔離 (capability)。** Wasm は import に無い物を呼べない。だから隔離は「何を import に渡すか」だけで決まる。決めるのは 3 つ: (1) 渡す host の関数の表を明示する (既定は空。WASI も頼まれた関数だけ)。(2) fuel: 命令を数え、上限で罠 (試作の `cnt` がそのまま使える。数える値段は 6.2)。(3) 記憶の page と table の上限。Wardite の ADR 0032 と同じ 3 つで、新しい考えは無い。板では、host で検証した印の無い module を走らせない。

**公式の spec test の使い方。** `.wast` を wast2json (WABT) か `wasm-tools json-from-wast` で、`.wasm` の束と JSON (`assert_return`、`assert_trap` ほか) に直す。これを、今の 172 本の検査と同じ形で使う: **同じ JSON を、参照 (CRuby)、Spinel の native、マイクロ命令の模型、変換した mruby ソースコードの 4 つで回し、答えの bit が同じか比べる。** この cloud には wast2json も wasm-tools も入っていない [測った: `which`]。入れるのは人の判断。

### 4.2 生成器に 2 つ目の命令セットを載せられるか

今の生成器の形 [事実]:
- 命令ごとの手順は、マイクロ命令の行 (`u ...`) を `label :MOVE` のように命令の名前で並べた物 (`fpga/v2/ucode/10_basic.rb` 73 行目〜)。`val: %i[rdx b]` や `:opb` は、mruby の命令の operand の形と、tag 付きの値の窓に結び付いている
- `#: %a{place:microcode} (Integer, Integer) -> Integer` を付けた firmware の関数は、ugen がマイクロ命令の手順と参照の Ruby の両方にする (`tools/fpga/v2/ugen.rb` 1〜8 行目)。変えられるのは、引数 4 つまで、整数、`+ -`、定数倍、比較、`if` / `while`、記憶の読み書き、`__fpga_and` などで、整数は 64 bit で回る。注釈の付いた関数は今 34 個 (firmware を grep で数えた)

Wasm の命令を 2 つに分けると、載る物と載らない物が分かれる:

| Wasm の命令 | 数 (MVP) | 生成器に載るか |
|---|---|---|
| **純粋な計算** (i32 / i64 / f32 / f64 の算術、比較、変換) | 約 125 [記憶。0x45〜0xC4] | **載る。** 引数 1〜2 個の整数の関数で、ugen の subset にほぼ収まる。`i32.add` は `__fpga_u32(a + b)` の 1 行。積、割り算、shift (可変)、clz は subset に入口があるか確かめが要る (`__fpga_shl`、`__fpga_clz` の名前は ugen.rb にある)。f32 / f64 は soft-float の関数を呼ぶだけ |
| **骨組み** (取り出し、局所変数、積み、分岐、呼び出し、記憶の番地と境、罠) | 約 45 | **命令セットごと、置き場ごとに手で書く。** mruby は tag 付きのレジスタの窓、Wasm は tag の無い積み。共通にできない |

提案する形: 注釈に命令の名前を足す。

```ruby
#: %a{place:microcode, op:"i32.add"} (Integer a, Integer b) -> Integer
def wasm_i32_add(a, b) = __fpga_u32(a + b)
```

生成器はこの表から 4 つを出す: 参照の Ruby (`case` の腕)、Spinel で native になる通訳 (同じ Ruby)、マイクロ命令の手順、変換器が埋め込む式 (b)。**「命令の意味の表」は命令セットごとに 1 つ、それを読む生成器は 1 つ**、が共通の線になる。mruby の `OP_ADD` の整数の速い道も同じ表に書ければ、mruby と Wasm は「表が 2 枚、骨組みが 2 つ、生成器と helper と検査の仕組みが 1 つ」になる。

正直な限界:
- 表に載るのは純粋な計算だけ。速さを決めるのは骨組みの方 (6.2) なので、**DSL が共通でも、速い通訳が自動で出るわけではない**
- 板には入らない (1 章)。マイクロ命令の記憶を Wasm の手順に差し替えた「Wasm のコア」は、同じ datapath で作れる見込みはある [推測] が、窓 (tag 付き 512 値) とメソッドの cache は Wasm では使い道が無く、datapath が共通とは言い切れない。**模型 (シミュレーション) までにする**
- mruby の命令の手順は今 `u` の行で直接書いてある。Wasm を載せるために生成器を一般化すると、mruby の側の 99.3% 埋まった語の並びに触る危険がある。Wasm の表は別の file、別の出力にして、mruby の語を 1 つも変えない事を条件にする

### 4.3 共通に使う物と、違う物

| | 共通 | Wasm だけ |
|---|---|---|
| 数の helper (`__fpga_u32`、`__fpga_u64_*`、soft-float) | ◯ (firmware の物) | |
| 注釈と生成器 (ugen、ref_gen) | ◯ (`op:` を足す) | |
| 検査の仕組み (同じ入力を置き場ごとに回して bit で比べる) | ◯ | 入力が spec test の JSON |
| 起動の後の像 | 考え方は同じ (Wizer、Wardite の snapshot) | 像の中身は線形の記憶と global と table。mruby の像とは別の形 |
| 命令の取り出し、値の置き場、呼び出し、GC | | ◯ (Wasm に GC は無い。MVP の範囲) |
| 読み込みと検証 | | ◯ (host の Ruby コード) |

## 5. mruby コアに還元できる物、共通の土台への要求

還元できる物:
1. **整数の桁あふれを包む命令。** Wasm を載せると、`(a + b) & 0xFFFFFFFF` が全部の算術に付く。mruby のバイトコードでは `&` がメソッド呼び出しになり、命令の数が数倍になる [事実: `tmp/work/fable/report.md` 2.2 の 3.「`>>`、`&`、`|` がメソッド呼び出しになるため 5.6 倍」]。「包んで足す」を primitive か 1 命令にすれば、Wasm だけでなく、hash、乱数、checksum、音の合成を書く mruby の app が速くなる
2. **spec test という強い正解。** 生成器の計算の腕 (整数、soft-float) を、mruby の test と別の 1.5 万件で検査できる。soft-float (D50) と u64 (D51) の検査が増える
3. **「変換は通訳の 40 倍」の数** (6 章)。GPU の列 (通訳 1 割、変換 8 割弱) と同じ向きの結果が、CPU の上の VM でも出た

要求:
- 生成器 (ugen) に、命令の名前を持つ注釈 (`op:`) と、出力先を命令セットごとに分ける口。Error は今と同じく黙らない
- ugen の subset に、32 bit の積、可変の shift、割り算の入口があるかの一覧 (無ければ「載らない」と表に書けるように)
- 検査の仕組みを、入力の形 (mruby の `.rb` / spec test の JSON) から切り離す
- 値の形: 「tag の無い 64 bit の整数の列」を、GC が歩かない記憶として持てる事 (線形の記憶と Wasm の積み)。G (GPU と記憶を分け合う) と W (記憶が限られる) の要求と同じ物のはず

## 6. 予算と見込み

### 6.1 測った数

機械は cloud の Xeon 2.30 GHz、4 core。ほかの作業が同時に走っていて、数は 2〜3 割揺れた (幅で書く)。module は `tmp/work/fable/E/w.c` を `clang --target=wasm32 -O1` と wasm-ld で作った 246 byte。1 回の loop は i32 の足し算、and、積、比較、分岐、`load8_u`、`store8`、1,024 回に 1 回の呼び出しで、平らな命令で 43.0 個 (300 万回で 129,041,031 命令)。答えは全部の置き場で native の C と同じ (300 万回で 749520710)。

通訳 (`interp.rb`、同じソース):

| 置き場 | 回数 | 時間 | 1 回の loop | 毎秒の Wasm 命令 |
|---|---|---|---|---|
| CRuby 4.0.10、YJIT 無し | 300 万 | 9.4〜12.9 秒 | 3.1〜4.3 µs | 1,000〜1,400 万 |
| CRuby、YJIT (先に 60 回呼んで native にした後) | 300 万 | 2.0〜2.3 秒 | 670〜770 ns | 5,600〜6,400 万 |
| Spinel (885c891d、gcc 13.3) | 300 万 / 3,000 万 | 0.51〜0.60 秒 / 5.5〜7.8 秒 | 170〜260 ns | 1.7〜2.5 億 |
| PicoRuby 4.1.0 (host) | 20 万 | 1.5〜2.6 秒 | 7.6〜13 µs | 330〜570 万 |
| (比べる相手) node 22 の V8 | 3 億 | 1.15 秒 | 3.8 ns | — |
| (比べる相手) native の C `-O1` | 3 億 | 0.24 秒 | 0.8 ns | — |

変換の上限 (`direct.rb`: 同じ計算を、変換器が出すであろう形で手で書いた mruby ソースコード。変換器はまだ無い):

| 置き場 | 1 回の loop | 通訳との比 |
|---|---|---|
| CRuby、YJIT | 16〜19 ns | 約 40 倍 |
| Spinel | 4.2〜4.5 ns (native の C の約 5.5 倍) | 約 42 倍 |
| PicoRuby (host) | 200〜265 ns | 約 40 倍 |

読めること:
- **変換した物を PicoRuby で回す (200〜265 ns) 方が、通訳を YJIT で回す (670〜770 ns) より速い。** 通訳をどの置き場に置くかより、通訳するか変換するかの方が効く
- 通訳の置き場の差は、Spinel : YJIT : PicoRuby ≒ 1 : 4 : 45
- Spinel の通訳は native の約 230 倍、V8 の約 50 倍遅い。Wardite の「Wasmtime の 9〜94 倍」と同じ桁
- 罠を 1 つ踏んだ: **YJIT は、1 回だけ呼ばれた関数の中の長い loop を native にしない。** 初めは YJIT ありと無しが同じ 9.4 秒だった (`--yjit-stats` で、native になった iseq は 4 つ、通訳の本体は入っていなかった)。通訳の入口を先に 60 回呼ぶと 4〜5 倍速くなった。Ruby 製の処理系を CRuby で測る時は、これを知らないと数を誤る

### 6.2 Ruby で通訳すると何が重いか

測り分けていない。[推測] で順に:
1. **命令 1 つごとの取り出しと振り分け** (`code[pc]`、`case`)。配列の添字の検査と、分岐の予測が外れる分。Wardite の ADR 0029 は、同じ所 (レジスタの配列の読み書き、線形の記憶への道、振り分け) を 1 つずつ変えて 33 ms、26 ms、14 ms 縮めている [事実、本文]
2. **積みの読み書き** (`st[sp - 1]`)。1 命令に 2〜3 回の配列の読み書き。レジスタ式に直して命令を減らすのが効く (wasm3、WAMR fast、Wardite が全部そうしている理由)
3. **32 bit に包む mask と、あふれの検査**
4. **記憶の境の検査と `getbyte`**

Spinel で native にした時: 最小の通訳で毎秒 1.7〜2.5 億命令 [測った]。命令の融合とレジスタ式で 2〜3 倍は取れる [推測。Wardite が iwasm の 3.6 倍遅い所まで来ている事から]。それでも JIT の 10〜100 分の 1。

### 6.3 板の上の見込み [推測]

- 変換した mruby のバイトコードを mruby コア (33.55 MHz) で: host の PicoRuby で 200〜265 ns。コアは C の VM の 2〜6 倍の時間 (`docs/research/vm-placement.md` の while_if 64 → 129、method 115 → 652 から)。なので 1 回の loop に 0.4〜1.6 µs、**毎秒 60〜250 万回**。小さい計算なら使える
- 通訳を mruby ソースコードで書いて mruby コアで: その 40 倍で 16〜64 µs、毎秒 1.5〜6 万回。**使えない**
- マイクロ命令で直接: 1 命令 3〜6 cycle と置けば毎秒 500〜1,000 万命令。語が無いので作れない

### 6.4 大きさ

- 最小の通訳は 539 行、Spinel の出す C は 106 KB (2,924 行)、実行 file は 467 KB [測った]。i64、f32、f64、table、WASI を足すと Wardite の大きさ (15,700 行) に近づく
- 電力は測っていないし、言える事が無い

## 7. 最小の試作

もう済んだ物 (今日、cloud だけ): 最小の通訳を 3 つの置き場で走らせ、変換の上限を測った (6.1)。file は `tmp/work/fable/E/` の `interp.rb`、`gen.rb`、`direct.rb`、`w.c`、`w.wasm`。

次の 1 日でできる物。どちらも cloud の Linux だけ。Mac も実機も要らない。

| | する事 | 通過の条件 | やめる条件 |
|---|---|---|---|
| **P1 意味の表** | i32 の純粋な命令 約 30 個を、注釈つきの関数で 1 つの file に書く (firmware の外)。ugen に通し、参照の Ruby とマイクロ命令の手順を出す。参照の Ruby を `interp.rb` の `case` の腕に差し込み、spec test の `i32.wast` (wg-3.0 で 460 件) を CRuby と Spinel で回す | (1) 30 個のうち 27 個以上が、ugen の変更 100 行以内で通る。(2) `i32.wast` が両方で 0 失敗。(3) Spinel で、手で書いた `interp.rb` の 1.5 倍以内の時間。(4) mruby の側のマイクロ命令の語が 1 つも変わらない | ugen の変更が 300 行を超える。または時間が 3 倍を超える。または mruby の語が変わる |
| **P2 変換** | `w.wasm` を機械で mruby ソースコードに変える変換器 (Ruby コード、host)。block / loop / br は `while` と旗で書く | 答えが同じ。PicoRuby (host) で通訳の 10 倍以上 (1 回の loop が 1 µs 以下)。上限は 40 倍 | 5 倍に届かない。または `br` を旗で書いた形が、3 段より深い入れ子で通訳より遅い |

P1 には wast2json か wasm-tools が要る (cloud に無い。入れてよいかは人が決める)。無ければ `i32.wast` の代わりに、clang で作った小さい module 10 本と native の C の答えを比べる (弱い検査になる)。

Mac・実機が要る物: 無い。板に載せる話は、マイクロ命令の記憶に余りができるまで始めない。

## 8. 一番の危険と、強い反論

**一番の危険: Wardite の作り直しに滑り落ちる事。** P1 と P2 は「表」と「変換器」で止める約束だが、spec test を通そうとすると table、i64、f32、WASI と足していき、気がつくと 2 つ目の Ruby 製の処理系ができている。それは Wardite より遅く、狭く、保守する人が 1 人少ない。止める線は「読み込みと検証は 500 行まで。WASI は 12 個まで。超えるなら Wardite を使う」。

2 番目の危険: 変換した mruby のバイトコードは、`& 0xFFFFFFFF` がメソッド呼び出しになって膨らむ (5 章の 1)。`direct.rb` の 40 倍は host の PicoRuby の数で、mruby コアで同じ倍率が出るかは測っていない。

強い反論:
1. **「Wardite に mruby 対応と変換を PR で足せば済む。自分で持つ理由が無い」。** 通訳としてはその通り。反論できるのは (a) の「生成器の検査台」だけで、これは Wardite の中では作れない (firmware の helper と ugen が相手なので)
2. **「mruby の命令セット 1 つも板に収まり切っていないのに、2 つ目を載せるのは順番が違う」。** その通り。v2 は今ゲーム 1 本を板に載せる所で、マイクロ命令は 99.3%。E は host の中だけの検査として、v2 の邪魔をしない範囲に置く。優先は 4 つの設計の中で一番下でよい
3. **「命令セットを DSL で書いて通訳を出すのは SpecTec や Sail がもうしている。新しくない」。** 新しくない。違いは、出す先にマイクロ命令と native (Spinel) が並ぶ事と、相手が動的な言語の VM である事。ただし SpecTec と Sail を私は読んでいない (記憶だけ)。主張する前に読む
4. **「Chromatic で Wasm の app」は誰も頼んでいない。** 頼まれていない。C で書かれた小さい計算 (音、乱数、圧縮) を板で使う道としては、mruby ソースコードに書き直す方が早い

## 9. 逆の読み: mruby の処理系を WASI の上で動かす

| 物 | 何か | 深さ |
|---|---|---|
| [picoruby-wasm](https://github.com/picoruby/picoruby/tree/master/mrbgems/picoruby-wasm) | 上流の C の PicoRuby を wasm に。npm の `@picoruby/wasm-wasi`。task を止めて JavaScript の event loop に返す形。主な相手はブラウザ | 本文 (README) |
| mruby/edge | mruby の VM を Rust で書き直し、wasm 向けに。Wardite の ADR 0032 が「Wasm の中の mruby/edge で設定の Ruby を評価する」と使っている | 要約 (`docs/research/vm-placement-survey.md` 182 行目と、Wardite の ADR 経由。README は今日 404 で取れなかった) |
| ruby.wasm | CRuby を WASI に | 要約 (同じ survey) |
| この repo の参照 v2 | Spinel → C → emscripten で wasm。node で毎秒 約 540 万命令 | 事実 (brief) |

こちらの読みでは、作る物は「処理系」ではなく**置き場が 1 つ増えるだけ**: 生成器が出す VM (Spinel → C) を `wasm32-wasi` で build し、起動の後の像 (`tools/fpga/v2/board_image.rb`) を data の節に入れる。Wizer と同じ考えで、起動が 0 に近くなる。要る WASI は `fd_write`、`fd_read`、`clock_time_get`、`random_get`、`proc_exit` くらい。

**どちらが今の持ち物に合うか: 逆の読み。**
- 順の読み (Ruby で Wasm を実行) は Wardite が占めていて、私たちの持ち物 (生成器、像、検査) を使う所が helper と検査しか無い
- 逆の読みは、生成器・像・172 本の検査がそのまま使える。B (ブラウザ) と同じ wasm の置き場で、違いは口 (WebGL / JavaScript か、WASI か) だけ。**B と E の逆の読みは 1 つの置き場として設計し、口だけ分ける**のがよい
- ただしエッジで使える速さではまだない。毎秒 540 万命令は、C の PicoRuby を wasm にした物より 1 桁以上遅いはず [推測。測っていない]。方針の「実用の速さ」は、生成した VM が C の VM に並んでから言える

おまけ: 2 つの読みを重ねると、「Ruby 製の Wasm 処理系 (Wardite) の上で、wasm にした mruby の VM が走る」になる。Wardite の ADR 0032 がまさにそれで、生成した VM の wasm を Wardite と Wasmtime と node で回して答えを比べれば、wasm の置き場の検査が 1 行増える。作る物は無い。

## 10. エッジで本当に使える物か

**使えない。面白さと学びと、生成器の検査のための物。**
- 速さ: Spinel の通訳で native の 200 倍、V8 の 50 倍遅い [測った]。Wardite が最適化の ADR を 30 本ほど重ねても iwasm の 3.6 倍、Wasmtime の 9〜94 倍 [事実]
- 隔離: Wasm の隔離は処理系に bug が無い事に頼る。Ruby で書くと記憶の安全は言語が守るので、C の通訳より破られにくい。これは本当の利点だが、fuel と上限はこれから (Wardite も提案の段階)
- 使える場面は 1 つだけ: **host が Ruby / Spinel の app で、C の依存を足さずに、信頼しない小さい計算を埋め込みたい時。** それは Wardite の場面で、私たちが作る理由にならない

## 11. 調べていない物、確かめていない物

- Wardite の VM のソース (`lib/wardite/efflorescence/vm.rb` 1,833 行) の中身。README と ADR と行数だけ
- Wardite を手元で走らせていない。速さの数は全部、著者の ADR の数
- warble、wasmtime-rb、wasmer-ruby、WasmEdge、SpecTec、Sail、FPGA の論文 2 本は README も本文も読んでいない (要約か記憶)
- wasm3、WAMR、toywasm の通訳の中の作り (README の範囲だけ)
- f32 の二重丸めの定理、wasi-libc が最小で要る import の数、MVP の命令の数の内訳は記憶
- 「見つからなかった」は検索 3 回の範囲: Wasm → mruby / Ruby のソースへの変換器、mruby で動く Wasm の処理系
- ugen が 32 bit の積、可変の shift、割り算を通すか (P1 で分かる)
- 手元の数は、ほかの作業が同時に走る 4 core の cloud で測った。揺れは 2〜3 割
