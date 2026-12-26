# 総勘定元帳 (Ruby コード)。改良 1 つが仕訳 1 本。rake fpga:v2:ledger が読んで docs/research/fpga-ledger.md を書く。道具は tools/fpga/v2/ledger.rb
#   words マイクロ命令の語、lut / ff / bsram / depth は rake "fpga:synth[rite_v2_sys]" の数。仕訳では増減を書く (depth も)
#   work  決まった仕事を最後まで走らせた cycle (rake fpga:v2:ledger_measure)。仕訳の後の数を書く (増減は道具が出す)
#   op    1 操作の cycle [前, 後] (仕事の全部では測っていない時)
#   state :adopted 採った (残高に入る)、:rejected 捨てた (入らない)、:planned 見積もり (入らない)
opening "2026-12-26", "生成器を入れた所 (PR #94)",
        words: 2690, lut: 9534, ff: 1781, bsram: 32, depth: 26,
        work: { game_each: 5_937_773, game_while: 1_330_281, ops_mix: 4_884_287, deltablue: 16_809_345, bounce: 12_057_653 }

entry "small-helpers", "2026-12-26", "小さな関数 29 個をマイクロ命令へ (PR #95)", state: :adopted,
      words: 234, lut: 118,
      work: { game_each: 5_048_833, game_while: 1_104_830, ops_mix: 3_970_989, deltablue: 14_233_418, bounce: 10_482_551 },
      op: { new: [15_728, 13_535] }

entry "est-malloc", "2026-12-26", "確保の本体 est_malloc をマイクロ命令へ", state: :rejected,
      words: 219, op: { new: [14_080, 13_493] }, why: "語あたりの得が、小さな関数の 3 分の 1 以下"
