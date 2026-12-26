# 総勘定元帳 (Ruby コード): fpga/v2/ledger.rb の仕訳から、貸借対照表 (BS)、損益計算書 (PL)、仕訳帳、利回りを作る。
#   BS 資源の残高。使用中 + 残り = 上限。払える物があと幾つか
#   PL 決まった仕事を最初から最後まで走らせた cycle を、命令の種類、関数、マイクロ命令の行の 3 つの分け方で数えた物。合計が合わなければ、測り方の間違い
# cycle と語と LUT は単位が違うので、足さない。比べる時は「残りの何 % を払って、時間の何 % を得たか」にそろえる
require "json"
require_relative "core_debug"
require_relative "sys_sim"

module FpgaV2
  class Ledger
    ROOT = File.expand_path("../../..", __dir__)
    BOOK = File.join(ROOT, "fpga/v2/ledger.rb")
    PL = File.join(ROOT, "fpga/v2/ledger_pl.json")
    DOC = File.join(ROOT, "docs/research/fpga-ledger.md")
    BENCH = File.join(ROOT, "fpga/v2/bench")
    # 上限: 語は回路の深さ、ほかは tools/fpga/synth.rb の予算と同じ (ledger_test が確かめる)
    LIMITS = { words: Ucode::DEPTH, lut: 10_500, ff: 2000, bsram: 32, depth: 28 }.freeze
    NAMES = { words: "マイクロ命令の語", lut: "LUT", ff: "FF", bsram: "BSRAM", depth: "段数" }.freeze
    STATES = { adopted: "採った", rejected: "捨てた", deferred: "保留", planned: "見積もり" }.freeze
    Entry = Struct.new(:id, :date, :title, :state, :cost, :work, :op, :from, :guess, :why, keyword_init: true)

    # PL の命令の種類。フレームを積んだ命令は、何でも「呼ぶ」。積まない SEND などは primitive か、フレームの要らないメソッド
    KINDS = {
      "primitive など (枠なし)" => %w[SEND SEND0 SENDB SSEND SSEND0 SSENDB BLKCALL SUPER CALL], "入る" => %w[ENTER], "戻る" => %w[RETURN RETNIL RETSELF RETTRUE RETFALSE RETURN_BLK BREAK],
      "写す" => %w[MOVE], "飛ぶ" => %w[JMP JMPIF JMPNOT JMPNIL JMPUW],
      "計算と比べる" => %w[ADD ADDI ADDILV SUB SUBI SUBILV MUL DIV EQ LT LE GT GE],
      "定数を置く" => %w[LOADI LOADINEG LOADI__1 LOADI_0 LOADI_1 LOADI_2 LOADI_3 LOADI_4 LOADI_5 LOADI_6 LOADI_7 LOADI8 LOADI16 LOADI32 LOADL LOADSYM LOADNIL LOADSELF LOADT LOADF LOADTRUE LOADFALSE],
      "変数と配列" => %w[GETIV SETIV GETGV SETGV GETUPVAR SETUPVAR GETCONST GETMCNST GETIDX GETIDX0 SETIDX AREF ASET ARRAY ARRAY2 HASH STRING]
    }.freeze

    attr_reader :start, :entries

    def self.load(path = BOOK) = new.tap { |l| l.instance_eval(File.read(path, encoding: "UTF-8"), path) }
    def initialize = @entries = []

    def opening(date, title, work:, **balance)
      raise ArgumentError, "opening needs #{LIMITS.keys}" unless balance.keys.sort == LIMITS.keys.sort
      @start = { date: date, title: title, work: work, balance: balance }
    end

    def entry(id, date, title, state:, work: {}, op: {}, from: nil, guess: nil, why: nil, **cost)
      raise ArgumentError, "#{id}: unknown #{cost.keys - LIMITS.keys}" unless (cost.keys - LIMITS.keys).empty?
      raise ArgumentError, "#{id}: no such state" unless STATES.key?(state)
      raise ArgumentError, "#{id} is posted twice" if state != :planned && @entries.any? { |e| e.id == id && e.state != :planned } # 見積もりと実績は同じ id で並べる
      @entries << Entry.new(id: id, date: date, title: title, state: state, cost: LIMITS.to_h { |k, _| [k, cost[k] || 0] }, work: work, op: op, from: from, guess: guess, why: why)
    end

    def adopted = @entries.select { |e| e.state == :adopted }
    def balance(before: nil) = (before ? adopted.take_while { |e| !e.equal?(before) } : adopted).each_with_object(@start[:balance].dup) { |e, b| e.cost.each { |k, v| b[k] += v } }
    def work(before: nil) = (before ? adopted.take_while { |e| !e.equal?(before) } : adopted).each_with_object(@start[:work].dup) { |e, w| w.merge!(e.work) }

    # 得: 仕事ごとの減った割合の平均 (仕事で測っていなければ操作の)。[割合, 何の]
    def gain(e)
      if e.work.any?
        was = e.from || work(before: at(e))
        both = e.work.keys & was.keys
        [both.sum { |k| 1 - e.work[k].fdiv(was[k]) } / both.size, "仕事 #{both.size} 本"]
      elsif e.guess then [e.guess, "見積もり"]
      elsif e.op.any? then [e.op.values.sum { |a, b| 1 - b.fdiv(a) } / e.op.size, e.op.keys.join("、")]
      end
    end

    # 払: 残りに対する割合が一番大きい物。[割合, 名前]。残りが無い物を使えば無限大
    def price(e)
      had = balance(before: at(e))
      e.cost.select { |_, v| v.positive? }.map { |k, v| [v.fdiv([LIMITS[k] - had[k], 0].max), NAMES[k]] }.max_by(&:first) || [0.0, "なし"]
    end

    # 採らなかった物は、その時点の残高で見る: 後に採った物の前まで
    def at(e) = e.state == :adopted ? e : @entries[(@entries.index(e))..].find { |x| x.state == :adopted }

    # --- 測る
    def self.jobs(awfy = ENV["AWFY"])
      own = { game_each: Cost.load_source("game_each", 12), game_while: Cost.load_source("game_while", 12), ops_mix: File.read(File.join(BENCH, "ops_mix.rb"), encoding: "UTF-8").sub("TIMES", "150") }
      return own unless awfy # are-we-fast-yet (この repo には入れない) を 1 file にまとめた物の置き場
      own.merge(%i[deltablue bounce].to_h { |n| [n, File.read(File.join(awfy, "#{n}.rb"), encoding: "UTF-8")] })
    end

    # {"ideal" => 記憶が待たせない時、"memory" => cache と PSRAM と画面の合成を入れた時 (fpga:v2:sys の回路)} の、仕事ごとの内訳
    # 画面と音の app は、本当の時計で動くので memory の側だけ
    APPS = %w[lcd rhythm].freeze
    def self.measure
      CoreSim.sim_bin
      SysSim.sim_bin
      Build.booted(heap_size: CoreSim::HEAP)
      dir = ->(kind, k) { File.join(ROOT, "tmp/work/ledger/#{kind}_#{k}") }
      ideal = jobs.map do |k, src|
        [k, Thread.new do
          r = CoreSim.free_run([Build.compile_source(src)], dir.(:ideal, k), max: 20_000_000, books: true)
          raise "#{k}: #{r.how}" unless r.how.start_with?("halted")
          statement(r.books, r.cycles, r.insns)
        end]
      end
      memory = jobs.map { |k, src| [k, Thread.new { sys(Build.compile_source(src), dir.(:memory, k), "halted", until_ms: 60_000) }] } +
               APPS.map { |k| [k, Thread.new { rb = File.join(ROOT, "fpga/rite/#{k}.rb"); sys(Build.compile([rb]), dir.(:memory, k), "until", stim: FpgaRite.stim_path(rb)) }] }
      { ideal: ideal, memory: memory }.transform_values { |list| list.to_h { |k, t| [k, t.value] } }
    end

    def self.sys(mrb, dir, how, **opts)
      out = SysSim.run(mrb, dir, books: true, **opts)
      last = out.find { |l| l.start_with?("END", "ERROR") }.to_s
      raise "#{dir}: #{last}" unless last.match?(/\AEND +#{how}\b/)
      statement(CoreSim.read_books(out.join("\n")), last[/ cycles (\d+)/, 1].to_i, last[/ insns (\d+)/, 1].to_i)
    end

    # 合計は回路が数えた全部の cycle。最初の命令までの分 (起動) は、内訳に無いので分けて置く
    def self.statement(b, cycles, insns)
      kinds = Hash.new(0)
      waits = Hash.new { |h, k| h[k] = [0, 0, 0, 0] }
      calls = 0
      b[:kinds].each do |(op, deeper), (n, c, *why)|
        kind = deeper ? "呼ぶ" : KINDS.find { |_, list| list.include?(op) }&.first || "ほか"
        kinds[kind] += c
        waits[kind] = waits[kind].zip(why).map(&:sum)
        calls += n if deeper
      end
      owners = b[:owners].reject { |f, _| f == :app }
      { cycles: cycles, insns: insns, calls: calls, booked: kinds.values.sum, kinds: kinds.sort_by { |_, c| -c }.to_h, app: b[:owners].fetch(:app, [0, 0])[1], firmware: owners.sum { |_, (_, c)| c },
        top: owners.sort_by { |_, (_, c)| -c }.first(20).to_h, lines: b[:lines].values.sum, waits: b[:waits], kind_waits: waits }
    end

    # --- 書く
    def n(v) = v.to_s.gsub(/(\d)(?=(\d{3})+$)/, '\1,')
    def pct(v) = v.infinite? ? "∞" : format("%.1f%%", 100 * v)

    def document(books)
      pl, memory = books.values_at("ideal", "memory")
      b = balance
      o = +"<!-- rake fpga:v2:ledger が fpga/v2/ledger.rb と ledger_pl.json から書く。手で直さない -->\n# ワンチップ mruby の総勘定元帳\n\n"
      o << "改良 1 つが仕訳 1 本。言葉とつながりは[トレードオフの地図](fpga-tradeoffs.md)、経緯は[研究の計画](fpga-research-plan.md)の台帳。数は全部シミュレーションと yosys で、板の数ではない。\n\n"
      o << "## 貸借対照表 (BS): 資源の残高\n\n使用中 + 残り = 上限。\n\n| 資源 | 期首 | 使用中 | 残り | 上限 | 使用率 |\n|---|---|---|---|---|---|\n"
      LIMITS.each { |k, lim| o << "| #{NAMES[k]} | #{n(@start[:balance][k])} | #{n(b[k])} | #{n(lim - b[k])} | #{n(lim)} | #{pct(b[k].fdiv(lim))} |\n" }
      o << "\n段数は積み上がる資源ではなく、一番深い道の長さ。残りは、あと何段深くしてよいか。\n\n"
      o << "## 損益計算書 (PL): cycle の使い道\n\n決まった仕事を最初から最後まで。同じ cycle を 3 つの分け方で数え、合計を突き合わせる。\n\n"
      o << "| 命令の種類 | #{pl.keys.join(' | ')} |\n|---|#{'---|' * pl.size}\n"
      pl.values.flat_map { |s| s["kinds"].keys }.uniq.sort_by { |k| -pl.values.sum { |s| s["kinds"].fetch(k, 0).fdiv(s["booked"]) } }.each do |k|
        o << "| #{k} | #{pl.values.map { |s| c = s['kinds'].fetch(k, 0); "#{n(c)} (#{pct(c.fdiv(s['booked']))})" }.join(' | ')} |\n"
      end
      o << "| *呼ぶ・入る・戻るの小計* | #{pl.values.map { |s| c = s['kinds'].values_at('呼ぶ', '入る', '戻る').sum(&:to_i); "#{n(c)} (#{pct(c.fdiv(s['booked']))})" }.join(' | ')} |\n"
      o << "| *呼んだ数と、1 回の 3 つの合計* | #{pl.values.map { |s| "#{n(s['calls'])} 回、#{s['kinds'].values_at('呼ぶ', '入る', '戻る').sum(&:to_i) / s['calls']} cycle" }.join(' | ')} |\n"
      o << "| **検算 1: 命令の種類の合計** | #{pl.values.map { |s| n(s['kinds'].values.sum) }.join(' | ')} |\n"
      o << "\n| 使った者 | #{pl.keys.join(' | ')} |\n|---|#{'---|' * pl.size}\n"
      { "app" => "app", "ランタイム (firmware)" => "firmware" }.each { |name, k| o << "| #{name} | #{pl.values.map { |s| "#{n(s[k])} (#{pct(s[k].fdiv(s['booked']))})" }.join(' | ')} |\n" }
      o << "| **検算 2: 使った者の合計** | #{pl.values.map { |s| n(s['app'] + s['firmware']) }.join(' | ')} |\n"
      o << "| **検算 3: マイクロ命令の行の合計** | #{pl.values.map { |s| n(s['lines']) }.join(' | ')} |\n\n"
      o << "多く使うランタイムの関数 (自分だけの cycle と、呼ばれた数):\n\n"
      pl.each { |k, s| o << "- `#{k}`: #{s['top'].first(8).map { |f, (calls, c)| "`#{f}` #{pct(c.fdiv(s['booked']))} (#{n(calls)} 回)" }.join('、')}\n" }
      o << "\n## 記憶の待ちを入れた PL\n\n上は記憶が待たせない時。こちらは cache、PSRAM、画面の合成が読む分を入れた回路 (`fpga:v2:sys`) で、同じ仕事と、画面と音の app (2 秒間、眠っている間を除く)。\n\n"
      o << "| 命令の種類 | #{memory.keys.join(' | ')} |\n|---|#{'---|' * memory.size}\n"
      share = ->(s, *ks) { pct(s["kinds"].values_at(*ks).sum(&:to_i).fdiv(s["booked"])) }
      memory.values.flat_map { |s| s["kinds"].keys }.uniq.sort_by { |k| -memory.values.sum { |s| s["kinds"].fetch(k, 0).fdiv(s["booked"]) } }.each { |k| o << "| #{k} | #{memory.values.map { |s| share[s, k] }.join(' | ')} |\n" }
      o << "| *呼ぶ・入る・戻るの小計* | #{memory.values.map { |s| share[s, '呼ぶ', '入る', '戻る'] }.join(' | ')} |\n"
      o << "| **合計 (cycle)** | #{memory.values.map { |s| n(s['booked']) }.join(' | ')} |\n\n"
      o << "| 待ちの理由 | #{memory.keys.join(' | ')} |\n|---|#{'---|' * memory.size}\n"
      %w[動いた データの記憶を待つ 命令の記憶を待つ 中の計算などを待つ].each_with_index { |name, i| o << "| #{name} | #{memory.values.map { |s| pct(s['waits'][i].fdiv(s['booked'])) }.join(' | ')} |\n" }
      o << "| **検算 4: 待ちの理由の合計** | #{memory.values.map { |s| n(s['waits'].sum) }.join(' | ')} |\n\n"
      o << "記憶 (データと命令) を待つ割合が大きい種類 (仕事と app の平均、全体に対して): "
      per = memory.values.flat_map { |s| s["kind_waits"].keys }.uniq.to_h { |k| [k, memory.values.sum { |s| s["kind_waits"].fetch(k, [0, 0, 0, 0]).values_at(1, 2).sum.fdiv(s["booked"]) } / memory.size] }
      o << per.sort_by { |_, v| -v }.first(6).map { |k, v| "#{k} #{pct(v)}" }.join("、") << "\n"
      o << "\n## 仕事の値段\n\n決まった仕事を最後まで走らせた cycle。\n\n| 仕事 | 期首 | 今 | 減った割合 |\n|---|---|---|---|\n"
      work.each { |k, c| o << "| `#{k}` | #{n(@start[:work][k])} | #{n(c)} | #{pct(1 - c.fdiv(@start[:work][k]))} |\n" }
      o << "\n## 仕訳帳\n\n得は減った時間の割合、払は残りに対する割合が一番大きい資源。**利回り = 得 ÷ 払** (大きいほどよい。違う物で測った得どうしは比べない)。\n\n| 日 | 仕訳 | 状態 | 得 (借方) | 払 (貸方) | 一番痛い払 | 利回り |\n|---|---|---|---|---|---|---|\n"
      o << "| #{@start[:date]} | 期首: #{@start[:title]} | — | — | — | — | — |\n"
      @entries.each do |e|
        g, of = gain(e)
        p, what = price(e)
        pay = e.cost.reject { |_, v| v.zero? }.map { |k, v| "#{NAMES[k]} #{v.positive? ? '+' : ''}#{n(v)}" }.join("、")
        o << "| #{e.date} | `#{e.id}` #{e.title}#{"。#{e.why}" if e.why} | #{STATES[e.state]} | #{g ? "#{pct(g)} (#{of})" : '—'} | #{pay.empty? ? 'なし' : pay} | #{what} #{pct(p)} | #{g && p.positive? && p.finite? ? format('%.2f', g / p) : '—'} |\n"
      end
      o
    end
  end
end
