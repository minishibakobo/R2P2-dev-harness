# v2 の合否の物差し (計画 S1、rake fpga:v2:accept)。mruby の test/t の file を host の PicoRuby と参照 v2 で走らせ、
# assert ごとの結果 (OK / KO / Crash / Warn / Skip) を比べる。1 本は shim、assert.rb、tally、test/t の file、report の 5 つの .rb で、
# host は picoruby の -r で前の 4 つを順に読んでから最後の 1 つを走らせる (「a,b,c」の形は file ごとの並行の task になり、出力の順が決まらない)。
# 参照 v2 は同じ 5 つを別々の .mrb にして起動の像の programs に順に並べる。
# 範囲外の assert は fpga/v2/accept/scope.tsv に理由 (乖離表の D 番号) と一緒に書き、理由は assert の本文から確かめる
require "open3"
require "prism"
require "tmpdir"
require_relative "build"

module FpgaV2
  module Accept
    ROOT = Build::ROOT
    MRUBY_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-mruby", "lib", "mruby")
    TEST_DIR = File.join(MRUBY_DIR, "test", "t")
    # test/t の外の gem の test (mruby-test が gem ごとに走らせる test/*.rb)。名前 → file。名前は test/t のものと重ならない
    GEM_TESTS = %w[task queue gc_task].to_h { |n| [n, File.join(MRUBY_DIR, "mrbgems", "mruby-task", "test", "#{n}.rb")] }.merge(
      %w[mruby-random/random mruby-random-urandom/urandom mruby-sleep/sleep_test mruby-strftime/strftime
         mruby-toplevel-ext/toplevel mruby-encoding/encoding mruby-encoding/symbol mruby-string-ext/numeric
         mruby-string-ext/range mruby-string-ext/string mruby-hash-ext/hash mruby-array-ext/array mruby-enum-ext/enum
         mruby-numeric-ext/numeric mruby-math/math mruby-kernel-ext/kernel mruby-objectspace/objectspace mruby-errno/errno mruby-data/data mruby-object-ext/nil mruby-object-ext/object mruby-sprintf/sprintf mruby-metaprog/metaprog mruby-proc-ext/proc mruby-method/method mruby-binding/binding mruby-fiber/fiber mruby-fiber/fiber2 mruby-enumerator/enumerator mruby-enum-lazy/lazy mruby-pack/pack].to_h do |gf|
        gem, file = gf.split("/")
        ["#{gem.delete_prefix('mruby-')}-#{file}", File.join(MRUBY_DIR, "mrbgems", gem, "test", "#{file}.rb")]
      end
    ).freeze
    ACCEPT_DIR = File.join(ROOT, "fpga", "v2", "accept")
    # 参照が先に走らせる helper の init (host では VM の gem の init がする)
    HELPERS_INIT = File.join(ACCEPT_DIR, "helpers_init.rb")
    # host の PicoRuby: mruby の test の C の helper を入れた VM (rake fpga:v2:accept_picoruby)
    PICORUBY_DIR = File.join(ROOT, "build", "picoruby-accept")
    PICORUBY = File.join(PICORUBY_DIR, "bin", "picoruby")
    SCOPE = File.join(ACCEPT_DIR, "scope.tsv")
    # 小さいヒープ (Image::SMALL_HEAP) で host と違ってよい assert (file<TAB>key<TAB>その時の ref の結果)。
    # 範囲内でも、生きている物が pool に収まらない NoMemoryError で結果が変わる (docs/fpga-v2-accept-method.md)
    SCOPE_SMALL = File.join(ACCEPT_DIR, "scope_small.tsv")
    # check_heavy の命令の数の上限 (止まらない時の番人)
    HEAVY_MAX_STEPS = 10_000_000_000
    DEVIATIONS = File.join(ROOT, "docs", "fpga-v2-deviations.md")

    # 範囲外の理由 (乖離表の範囲の行) と、assert の本文に無ければならないもの
    REASONS = {
      "D30" => /\beval\b|compile/,
      "D31" => /Mrbtest\.nofree_cstr|AryShared|__env_set_bidx_eval_count|__gc_add_region_undersized/,
      "D32" => /`/,
      "D33" => /GC\.stat\b|GC\.(generational_mode|step_limit|interval_ratio|step_ratio)/,
      "D34" => /PIO|USB|BOOTSEL|CYW43|BLE/,
      "D116" => /0\.upto\(255\)|100_000\.times|GC\.malloc_threshold = 1$|\[2, 20\]\.each do \|n\|/,
      "D188" => /while i < 500000/
    }.freeze

    Row = Struct.new(:key, :name, :host, :ref, :scope, keyword_init: true)
    Result = Struct.new(:file, :rows, :host_out, :ref_out, :ref_error, :ref_stats, keyword_init: true) do
      def in_scope = rows.reject(&:scope)
      def same = in_scope.count { |r| r.host == r.ref }
      def differ = in_scope.reject { |r| r.host == r.ref }
    end

    module_function

    def names = (Dir[File.join(TEST_DIR, "*.rb")].map { |f| File.basename(f, ".rb") } + GEM_TESTS.keys).sort

    def path(name) = GEM_TESTS.fetch(name) { File.join(TEST_DIR, "#{name}.rb") }

    # only: assert を 1 件だけ走らせる時の、$t_only に名前を入れた .rb (check_heavy)
    def files(name, only: nil)
      [File.join(ACCEPT_DIR, "shim.rb"), File.join(MRUBY_DIR, "test", "assert.rb"), *only, File.join(ACCEPT_DIR, "tally.rb"),
       path(name), File.join(ACCEPT_DIR, "report.rb")]
    end

    # host の出力 (report の Time: の行は時間で変わるので消す)
    def host(name, picoruby:, only: nil)
      *libs, main = files(name, only: only)
      out, = Open3.capture2e("timeout", "120", picoruby, *libs.flat_map { |f| ["-r", f] }, main)
      out.b.lines.reject { |l| l.start_with?("   Time: ") }.join
    end

    # 参照 v2 の出力と記録。止まったら ref_error に理由
    # ROM の mrbc (mruby 4.1.1) が compile できない file は止まった理由に残し (assert は範囲内のまま、host と違う側に数える)、
    # 全体は止めない (test/t の shareable_constant.rb と syntax.rb、2026-12-16)
    # gc_stress: stress の N (D87、起動の後から)。heap_size: estalloc の pool (小さいヒープ、計画 S6 §9.3。nil は普通)
    def ref(name, max_steps:, gc_stress: 0, heap_size: nil, gc_stress_incremental: false, only: nil)
      begin
        progs = [HELPERS_INIT, *files(name, only: only)].map { |f| Build.compile([f]) }
      rescue Image::Error => e
        return ["", "#{e.class}: #{e.message.lines.first(3).join.strip}", { sec: 0, insn: 0, own: 0, trap: 0, heap: 0, gc: 0, stress_alloc: 0 }]
      end
      Build.with_booted(progs, helpers: true, max_steps: max_steps, gc_stress: gc_stress, heap_size: heap_size, gc_stress_incremental: gc_stress_incremental) { |r| run_ref(r) }
    end

    # 起動を済ませた参照を続きから走らせる。insn は起動を含む命令の数、own と sec は起動の後の命令の数と時間
    def run_ref(r)
      boot = r.steps
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      err = nil
      begin
        r.run
      rescue StandardError => e # 参照 v2 に無い所 (Ref::Error) も、参照の不具合も、止まった理由として残す
        err = "#{e.class}: #{e.message}"
      end
      sec = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t
      # 起動のフレームまで捕まらない例外は印字されずに止まる (error.rb の __fpga_throw)。NoMemoryError ならそう書く
      # (小さいヒープで、次の file の task の stack が取れない時、2026-12-21)
      unless r.console.include?("  Total: ")
        exc = r.r32(Layout::IMG[:exc] * Layout::WORD)
        err ||= exc != 0 && exc == r.r32(Layout::IMG[:nomem_err] * Layout::WORD) ? "halted by NoMemoryError" : "halted before report"
      end
      [r.console.dup, err, { sec: sec, insn: r.steps, own: r.steps - boot, trap: r.stats[:trap], heap: r.heap_used, gc: r.stats[:gc], stress_alloc: r.stats[:stress_alloc] }]
    end

    # "@@ <結果> <名前の inspect>" の行 → [[キー, 名前, 結果]]。同じ名前は出た順に #2 #3 を付ける
    def parse(out)
      seen = Hash.new(0)
      out.b.lines.filter_map do |l|
        next unless (m = l.chomp.match(/\A@@ (\w+) (".*")\z/n))

        name = begin
          m[2].dup.force_encoding(Encoding::UTF_8).undump
        rescue StandardError
          m[2]
        end
        seen[name] += 1
        [seen[name] == 1 ? name : "#{name} ##{seen[name]}", name, m[1]]
      end
    end

    # scope.tsv: file、assert の名前 (file 全部は *)、理由の D 番号。# で始まる行と空行は読まない
    def scope
      File.readlines(SCOPE, chomp: true, encoding: "UTF-8").reject { |l| l.empty? || l.start_with?("#") }.map do |l|
        file, name, code = l.split("\t")
        { file: file, name: name, code: code }
      end
    end

    def scope_small
      File.readlines(SCOPE_SMALL, chomp: true, encoding: "UTF-8").reject { |l| l.empty? || l.start_with?("#") }.map do |l|
        file, key, ref = l.split("\t")
        { file: file, key: key, ref: ref }
      end
    end

    # 合否 (docs/fpga-v2-accept-method.md)。範囲内の assert はどれも host と同じでなければならない。
    # differ: 範囲内で host と違う行 (小さいヒープは scope_small.tsv に無いもの)。
    # fixed: 範囲外 (scope.tsv) なのに両方 OK になった行と、scope_small.tsv にあるのに host と同じになった行 (外せる印)。
    # stale: scope_small.tsv にあるのに assert が無い行 (全 file を回した時だけ意味がある)
    # tags: 小さいヒープの時の scope_small の行
    def verdict(results, tags: [])
      tagged = ->(r, row) { tags.any? { |t| t[:file] == r.file && t[:key] == row.key } }
      differ = []
      fixed = []
      results.each do |r|
        r.rows.each do |row|
          if row.scope
            fixed << [r.file, row.key] if row.host == "OK" && row.ref == "OK"
          elsif tagged.(r, row)
            fixed << [r.file, row.key] if row.host == row.ref
          elsif row.host != row.ref
            differ << [r.file, row.key, row.host, row.ref]
          end
        end
      end
      keys = results.flat_map { |r| r.rows.map { |row| [r.file, row.key] } }
      stale = tags.map { |t| [t[:file], t[:key]] } - keys
      { differ: differ, fixed: fixed, stale: stale }
    end

    # assert の本文 (名前を最初の引数にした assert / assert_* の呼び出しを、block ごと)。Prism の木で探す
    def body(file, name)
      AssertFinder.new(name).tap { |f| Prism.parse_file(path(file)).value.accept(f) }.found
    end

    class AssertFinder < Prism::Visitor
      attr_reader :found

      def initialize(name)
        super()
        @name = name
      end

      def visit_call_node(node)
        arg = node.arguments&.arguments&.first
        if !@found && node.receiver.nil? && node.name.to_s.match?(/\Aassert(_[a-z_]+)?\z/) && arg.is_a?(Prism::StringNode) && arg.unescaped == @name
          @found = node.slice
        end
        super
      end
    end

    # scope.tsv の行が正しいか: 理由が乖離表にあり、本文に理由の印がある。間違いの一覧を返す
    def check_scope(rows = scope)
      dev = File.read(DEVIATIONS, encoding: "UTF-8")
      rows.filter_map do |r|
        re = REASONS[r[:code]]
        next "#{r[:file]} #{r[:name]}: unknown reason #{r[:code]}" unless re
        next "#{r[:file]} #{r[:name]}: #{r[:code]} is not in the deviations table" unless dev.include?("| #{r[:code]} |")

        text = r[:name] == "*" ? File.read(path(r[:file]), encoding: "UTF-8") : body(r[:file], r[:name])
        next "#{r[:file]} #{r[:name]}: assert not found" unless text
        next "#{r[:file]} #{r[:name]}: body has no sign of #{r[:code]}" unless text.match?(re)
      end
    end

    def out_of_scope?(rows, file, name)
      rows.any? { |r| r[:file] == file && (r[:name] == "*" || r[:name] == name) }
    end

    # 1 file を host と参照 v2 で走らせて比べる
    def check(name, picoruby:, max_steps: 600_000_000, scope_rows: scope, gc_stress: 0, heap_size: nil, gc_stress_incremental: false)
      h = host(name, picoruby: picoruby)
      r_out, err, st = ref(name, max_steps: max_steps, gc_stress: gc_stress, heap_size: heap_size, gc_stress_incremental: gc_stress_incremental)
      refs = parse(r_out).to_h { |k, _, res| [k, res] }
      rows = parse(h).map do |key, n, res|
        Row.new(key: key, name: n, host: res, ref: refs[key] || "Absent", scope: out_of_scope?(scope_rows, name, n))
      end
      Result.new(file: name, rows: rows, host_out: h, ref_out: r_out, ref_error: err, ref_stats: st)
    end

    # 命令の数の上限で accept が走らせない assert (scope.tsv の D116 の行)
    def heavy = scope.select { |r| r[:code] == "D116" }

    # D116 の assert を 1 件だけ host と参照 v2 で走らせて比べる。同じ file のほかの assert は飛ばす
    def check_heavy(row, picoruby:, max_steps: HEAVY_MAX_STEPS)
      Dir.mktmpdir do |dir|
        only = File.join(dir, "only.rb")
        File.write(only, "$t_only = #{row[:name].dump}\n")
        h = host(row[:file], picoruby: picoruby, only: only)
        r_out, err, st = ref(row[:file], max_steps: max_steps, only: only)
        refs = parse(r_out).to_h { |k, _, res| [k, res] }
        rows = parse(h).map { |key, n, res| Row.new(key: key, name: n, host: res, ref: refs[key] || "Absent", scope: false) }
        Result.new(file: row[:file], rows: rows, host_out: h, ref_out: r_out, ref_error: err, ref_stats: st)
      end
    end
  end
end
