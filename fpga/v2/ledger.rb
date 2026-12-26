# 総勘定元帳 (Ruby コード)。改良 1 つが仕訳 1 本。rake fpga:v2:ledger が読んで docs/research/fpga-ledger.md を書く。道具は tools/fpga/v2/ledger.rb
#   words マイクロ命令の語、lut / ff / bsram / depth は rake "fpga:synth[rite_v2_sys]" の数。仕訳では増減を書く (depth も)
#   work  決まった仕事を最後まで走らせた cycle (rake fpga:v2:ledger_measure)。仕訳の後の数を書く (増減は道具が出す)
#   op    1 操作の cycle [前, 後] (仕事の全部では測っていない時)
#   from  比べた相手の cycle (直前の残高の版でない時)、guess 見積もりの得 (0.1 = 10%)
#   state :adopted 採った (残高に入る)、:rejected 捨てた、:deferred 払えないので保留、:planned 見積もり (どれも残高に入らない)
opening "2026-12-26", "生成器を入れた所 (PR #94)",
        words: 2690, lut: 9534, ff: 1781, bsram: 32, depth: 26,
        work: { game_each: 5_937_773, game_while: 1_330_281, ops_mix: 4_884_287, deltablue: 16_809_345, bounce: 12_057_653 }

entry "small-helpers", "2026-12-26", "小さな関数 29 個をマイクロ命令へ (PR #95)", state: :adopted,
      words: 234, lut: 118,
      work: { game_each: 5_048_833, game_while: 1_104_830, ops_mix: 3_970_989, deltablue: 14_233_418, bounce: 10_482_551 },
      op: { new: [15_728, 13_535] }

entry "est-malloc", "2026-12-26", "確保の本体 est_malloc をマイクロ命令へ", state: :deferred,
      words: 232,
      from: { game_each: 5_242_992, game_while: 1_156_020, ops_mix: 4_135_434, deltablue: 14_516_692, bounce: 10_815_201 },
      work: { game_each: 4_903_903, game_while: 1_062_333, ops_mix: 4_030_562, deltablue: 13_133_407, bounce: 10_232_938 },
      why: "new だけで測って捨てたが、仕事全体では効く。語が足りないので、語を空けてから"

entry "frame-bank", "2026-12-26", "枠の控え: 枠のレジスタを 16 段の分散 RAM に置き、戻る時に記憶を読まない", state: :planned,
      words: 10, lut: 300, depth: 1, guess: 0.10,
      why: "戻る 25 → 5 cycle と見た (記憶の待ちを入れると 12%)。当たる割合は測って 99%。LUT と段数は勘"

entry "frame-bank", "2026-12-26", "枠の控え (1 版目)", state: :adopted,
      words: 14, lut: 640, ff: 74,
      work: { game_each: 4_705_540, game_while: 1_040_987, ops_mix: 3_693_454, deltablue: 13_399_359, bounce: 9_885_651 },
      why: "戻る 25 → 13 cycle。罠などの遅い道で積んだ枠では使えず、見積もりに届かない。LUT は見張りと鍵の比べが見積もりの外だった"

entry "frame-bank-slow", "2026-12-26", "枠の控えを、遅い道で積んだ枠 (block、罠) でも使う", state: :adopted,
      words: 14, lut: -126, ff: 1,
      work: { game_each: 4_594_230, game_while: 1_032_806, ops_mix: 3_627_165, deltablue: 13_259_047, bounce: 9_641_084 },
      why: "戻る 13 → 10 cycle。戻り先を、呼ぶ時に写すのでなく記憶へ書く時に控えたので、どの道で積んでも同じ形になり、LUT も減った。引数の数の書き直しで控えを捨てていたのも止めた"

entry "est-malloc-tidy", "2026-12-26", "マイクロ命令の片付け (ushare.rb) で語を空け、est_malloc を入れる", state: :adopted,
      words: 98, lut: 277,
      work: { game_each: 4_257_411, game_while: 940_393, ops_mix: 3_522_590, deltablue: 11_889_550, bounce: 9_066_623 },
      why: "片付けは 125 語空けた (cycle は増えない)。est_malloc は 281 語、要らなくなった部品 10 個を firmware に戻して 58 語返った"
