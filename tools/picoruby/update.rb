# 上流の PicoRuby の版を上げて検査を全部回し、前の版との差をレポートにする (rake picoruby:diff / update / check)。推論は使わない。
# 回す検査の並びは STEPS。落ちた検査があっても残りを回し、結果を全部レポートに書く
require "etc"
require "shellwords"
require_relative "upstream"

module PicorubyUpdate
  ROOT = PicorubyUpstream::ROOT
  WORK = File.join(ROOT, "tmp/work/picoruby")
  REPORTS = File.join(ROOT, "docs/picoruby-updates")
  RESULTS = File.join(ROOT, "fpga/v2/results.tsv") # 今の版での検査の数 (commit する。次の更新が比べる相手)
  GENERATED = %w[fpga/v2/inventory.tsv fpga/v2/inventory].freeze
  # 名前 => コマンド。前の物が作った build を後の物が使うので、上から順に
  STEPS = {
    "inventory" => "bundle exec rake fpga:v2:inventory",
    "tests" => "ls tools/fpga/v2/*_test.rb tools/picoruby/*_test.rb | xargs -P3 -I{} bash -c 'bundle exec ruby {} > #{WORK}/$(basename {} .rb).log 2>&1; rc=$?; echo \"$(basename {} .rb) rc $rc\"; exit $rc'",
    "check" => "bundle exec rake fpga:v2:check",
    "accept" => "bundle exec rake fpga:v2:accept",
    "accept_small" => "bundle exec rake 'fpga:v2:accept[,0,small]'",
    "gem_accept" => "bundle exec rake fpga:v2:gem_accept",
    "coverage" => "bundle exec rake fpga:v2:coverage",
    "core" => "bundle exec rake fpga:v2:core",
    "fuzz" => "bundle exec rake 'fpga:v2:fuzz[100,1]'",
    "stress_inc" => "bundle exec rake 'fpga:v2:stress[inc]'",
    "stress_minor" => "bundle exec rake 'fpga:v2:stress[minor]'",
    "pins" => "bundle exec rake fpga:v2:pins",
    "apps" => "bundle exec rake fpga:v2:apps",
    "rite" => "bundle exec rake fpga:rite:check"
  }.freeze
  # 検査ごとの file 別の数: [範囲内, 合格] の列
  SUMMARIES = { "accept" => ["build/fpga/v2accept/summary.tsv", 0], "accept_small" => ["build/fpga/v2accept_small/summary.tsv", 0], "gem_accept" => ["build/fpga/v2gem_accept/summary.tsv", 1] }.freeze
  class Error < StandardError; end

  module_function

  def log(name) = File.join(WORK, "#{name}.log")

  def own_vendor!
    return unless File.symlink?(File.join(ROOT, "vendor")) || File.symlink?(File.join(ROOT, "build"))
    raise Error, "vendor/ or build/ is a symlink to another checkout. Run this where they are real directories (it rewrites vendor/picoruby and rebuilds the host PicoRuby)"
  end

  # 走らせた検査の結果: 名前 => {rc, sec}
  def run_steps(names)
    FileUtils.mkdir_p WORK
    names.to_h do |n|
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      ok = system({ "LANG" => "C.UTF-8" }, "bash", "-c", STEPS.fetch(n), chdir: ROOT, out: log(n), err: %i[child out])
      r = { ok: ok == true, sec: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t).round }
      puts format("%-14s %-4s %5d s  %s", n, r[:ok] ? "ok" : "FAIL", r[:sec], log(n).delete_prefix("#{ROOT}/"))
      $stdout.flush
      [n, r]
    end
  end

  # 検査の数の行: [検査, file か class, 範囲内, 合格]。走らせていない検査は今の file の行を残す
  def result_rows(steps, current)
    SUMMARIES.flat_map do |n, (path, col)|
      next current.select { |r| r[0] == n } unless steps.key?(n)
      File.readlines(File.join(ROOT, path), chomp: true).then do |head, *rows|
        cols = head.split("\t")
        rows.map { |l| l.split("\t").then { |c| [n, c[col], c[cols.index("in_scope")], c[cols.index("same")]] } }
      end
    end
  end

  def read_results(text) = text.to_s.lines(chomp: true).reject { |l| l.start_with?("#") || l.empty? }.map { |l| l.split("\t") }
  def committed_results = read_results(base_file(RESULTS.delete_prefix("#{ROOT}/")))
  def write_results(rows)
    File.write(RESULTS, "# rake picoruby:check が書く。picoruby.lock の版での検査の数: 検査<TAB>file か class<TAB>範囲内<TAB>host と同じ\n" + rows.map { |r| r.join("\t") }.join("\n") + "\n")
  end

  # 検査の log から、人が見る行 (違い、落ちた test、外せる行)
  def notes(name)
    files = name == "tests" ? Dir[File.join(WORK, "*_test.log")].sort : [log(name)]
    files.flat_map do |f|
      next [] unless File.file?(f)
      ls = File.readlines(f, chomp: true, encoding: "UTF-8").map(&:scrub)
      ls.each_index.select { |i| ls[i].match?(/^\s*(differs:|DIFF |passes now|same as host now|no such assert)|^\s*\d+\) (Failure|Error):|^rake aborted!/) }
        .map { |i| (ls[i] =~ /Failure:|Error:|aborted!/ ? "#{File.basename(f, '.log')}: #{ls[i + 1]} #{ls[i + 2]}" : ls[i]).strip[0, 220] }
    end
  end

  # 棚卸しの行の増減: host にメソッドが増えたか減ったか
  def inventory_changes
    key = ->(l) { l.split("\t").values_at(0, 1, 2, 4) }
    now = File.readlines(File.join(ROOT, GENERATED[0]), chomp: true).reject { |l| l.start_with?("#") }.map(&key)
    was = base_file(GENERATED[0]).to_s.lines(chomp: true).reject { |l| l.start_with?("#") }.map(&key)
    [now - was, was - now]
  end

  def report(cmp, steps)
    before = committed_results
    rows = result_rows(steps, File.file?(RESULTS) ? read_results(File.read(RESULTS)) : before)
    write_results(rows)
    old = before.to_h { |r| [r[0, 2], r[2, 2]] }
    moved = rows.reject { |r| old[r[0, 2]] == r[2, 2] }
    added, removed = inventory_changes
    data = { comparison: cmp, steps: steps, results_changed: moved.map { |r| { row: r, before: old[r[0, 2]] } }, methods_added: added, methods_removed: removed, notes: steps.keys.to_h { |n| [n, notes(n)] } }
    FileUtils.mkdir_p WORK
    File.write(File.join(WORK, "report.json"), JSON.pretty_generate(data))
    o = +"# PicoRuby の更新 `#{cmp[:old][0, 7]}` → `#{cmp[:new][0, 7]}`\n\n`rake picoruby:update` / `picoruby:check` が書いた (数と一覧だけ。判断は下の「対応」に人か Claude が書く)。\n\n## 検査\n\n| 検査 | 結果 | 秒 | 範囲内 | host と同じ | 前の版 |\n|---|---|---|---|---|---|\n"
    sums = ->(rs, n) { rs.select { |r| r[0] == n }.then { |x| x.empty? ? ["", ""] : [x.sum { |r| r[2].to_i }, x.sum { |r| r[3].to_i }] } }
    steps.each { |n, s| a, b = sums.(rows, n); pa, pb = sums.(before, n); o << "| #{n} | #{s[:ok] ? '合格' : '**不合格**'} | #{s[:sec]} | #{a} | #{b} | #{pa.to_s.empty? ? '' : "#{pb} / #{pa}"} |\n" }
    skipped = STEPS.keys - steps.keys
    o << "\n回していない検査: #{skipped.join('、')}\n" unless skipped.empty?
    o << "\n### 数の変わった file (#{moved.size})\n\n" << moved.map { |r| was = old[r[0, 2]]; "- #{r[0]} `#{r[1]}`: #{was ? "#{was[1]} / #{was[0]}" : '無し'} → #{r[3]} / #{r[2]}\n" }.join
    o << "\n### 見る行\n\n" << steps.keys.flat_map { |n| notes(n).then { |x| x.first(40).map { |l| "- #{n}: `#{l.tr('`', "'")}`\n" } + (x.size > 40 ? ["- #{n}: ほか #{x.size - 40} 行 (log)\n"] : []) } }.join
    o << "\n### host のメソッドの増減 (棚卸し)\n\n" << (added.map { |k| "- 増えた: #{k.join(' ')}\n" } + removed.map { |k| "- 減った: #{k.join(' ')}\n" }).join
    o << "\n" << PicorubyUpstream.markdown(cmp)
    [o, data]
  end

  # レポートの「対応」は人の書いた物なので、書き直しても残す
  def write_report(text, new_sha)
    FileUtils.mkdir_p REPORTS
    path = Dir[File.join(REPORTS, "*-#{new_sha[0, 7]}.md")].first || File.join(REPORTS, "#{Time.now.strftime('%Y-%m-%d')}-#{new_sha[0, 7]}.md")
    kept = File.file?(path) && File.read(path)[/^## 対応\n.*\z/m]
    File.write(path, "#{text.rstrip}\n\n#{kept || "## 対応\n\n(まだ)\n"}")
    path
  end

  # 比べる元の file: origin/main (無ければ HEAD) の物。更新の途中の branch で commit して check を回し直しても、始めと比べる
  def base_file(path) = %w[origin/main HEAD].lazy.filter_map { |b| PicorubyUpstream.git("show", "#{b}:#{path}", dir: ROOT, ok: true) }.first
  def base_sha = base_file("picoruby.lock").to_s[/^picoruby (\h{40})/, 1] || PicorubyUpstream.locked

  def diff(ref)
    c = PicorubyUpstream.compare(base_sha, ref)
    FileUtils.mkdir_p WORK
    File.write(File.join(WORK, "diff.json"), JSON.pretty_generate(c))
    File.write(File.join(WORK, "diff.md"), PicorubyUpstream.markdown(c))
    puts "#{c[:old][0, 7]} -> #{c[:new][0, 7]}: #{c[:files].size} file(s), #{c[:affected].size} annotation(s) whose C changed, patches #{c[:patches].reject { |_, r| r == 'ok' }.keys.then { |x| x.empty? ? 'apply' : "DO NOT APPLY: #{x.join(' ')}" }}"
    puts "wrote #{WORK.delete_prefix("#{ROOT}/")}/diff.{md,json} and diffs/"
    c
  end

  def update(ref)
    own_vendor!
    c = diff(ref)
    bad = c[:patches].reject { |_, r| r == "ok" }
    raise Error, "firmware-patches do not apply to #{c[:new][0, 7]}: #{bad.keys.join(', ')}. Fix them first (tmp/work/picoruby/diff.md)" unless bad.empty?
    File.write(PicorubyUpstream::LOCK, c[:lock])
    system("bundle", "exec", "rake", "refresh", chdir: ROOT) or raise Error, "rake refresh failed"
    %w[picoruby-fpga picoruby-accept].each { |d| FileUtils.rm_rf File.join(ROOT, "build", d) } # 古い版の object を混ぜない
    check(STEPS.keys)
  end

  def check(names)
    own_vendor!
    unknown = names - STEPS.keys
    raise Error, "no step #{unknown.join(' ')} (#{STEPS.keys.join(' ')})" unless unknown.empty?
    steps = run_steps(names)
    c = PicorubyUpstream.compare(base_sha, PicorubyUpstream.locked)
    text, = report(c, steps)
    if c[:old] == c[:new] # 版は同じ: 数だけ書き、レポートは手元に
      File.write(File.join(WORK, "report.md"), text)
      puts "wrote #{RESULTS.delete_prefix("#{ROOT}/")} and tmp/work/picoruby/report.md"
    else puts "wrote #{RESULTS.delete_prefix("#{ROOT}/")} and #{write_report(text, c[:new]).delete_prefix("#{ROOT}/")}"
    end
    bad = steps.reject { |_, s| s[:ok] }.keys
    raise Error, "failed: #{bad.join(', ')}" unless bad.empty?
  end
end
