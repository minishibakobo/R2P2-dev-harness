# accept の正 (host の PicoRuby、mruby の C) のどこにテストが届いたかを gcov で測る (docs/fpga-v2-accept-method.md の「テストの範囲」)。
# build_config/fpga-accept.rb の VM (fpga-tools.rb に test の C の helper を足したもの) を `--coverage -O0` で別の dir (build/picoruby-gcov) に build し、accept と gem_accept の
# host 側だけを走らせ、gcov の JSON (`gcov --json-format --stdout`) を C の file と関数ごとに足す。
# firmware の def の `# C: <file> <関数>` 注記から、テストが C に届かない def を出す。
# 測るのは host の C の実行で、firmware の実行ではない。範囲外の assert も host では走るので、その分も数に入る
require "json"
require "open3"
require "tmpdir"
require_relative "accept"
require_relative "gem_accept"
require_relative "annotations"

module FpgaV2
  module HostGcov
    ROOT = Build::ROOT
    DIR = File.join(ROOT, "build", "picoruby-gcov")
    OUT = File.join(ROOT, "build", "fpga", "v2gcov")
    PICORUBY = File.join(DIR, "bin", "picoruby")

    Fn = Struct.new(:file, :name, :line, :count, :lines, :lines_hit, :branches, :branches_hit, keyword_init: true)

    module_function

    def reset = Dir[File.join(DIR, "**", "*.gcda")].each { |f| File.delete(f) }

    # accept の 1 file を host で走らせる (出力は捨てる。数は .gcda に溜まる)
    def run_accept(name) = Accept.host(name, picoruby: PICORUBY)

    # gem_accept の 1 gem の test のクラスを全部 host で走らせる (D116 の走らせない test は gem_accept と同じく除く)
    def run_gem(gem)
      GemAccept.test_files(gem).each do |path|
        GemAccept.classes(File.read(path, encoding: "UTF-8")).each do |klass, all|
          tests = all.reject { |t| GemAccept.not_run?(GemAccept.scope, gem, "#{klass}##{t}") }
          Dir.mktmpdir do |dir|
            sp = File.join(dir, "#{klass}.rb")
            File.write(sp, GemAccept.script(gem, path, klass, tests))
            GemAccept.host(sp, picoruby: PICORUBY)
          end
        end
      end
    end

    # .gcda ごとに gcov の JSON を読み、元の C の file (絶対 path) と関数ごとの行と分岐の数にする。
    # 同じ header の関数 (static inline) は .gcda ごとに出るので、行ごとに数を足してから関数にまとめる
    def functions
      line_counts = Hash.new { |h, k| h[k] = Hash.new(0) } # [file, fn] → line → count
      branch_counts = Hash.new { |h, k| h[k] = Hash.new(0) } # [file, fn] → [line, i] → count
      starts = {}
      Dir[File.join(DIR, "**", "*.gcda")].sort.each do |gcda|
        out, st = Open3.capture2("gcov", "--json-format", "--stdout", "--branch-probabilities", "-o", File.dirname(gcda), gcda,
                                 chdir: Build::ROOT, err: File::NULL)
        next unless st.success?

        out.each_line do |l|
          next if l.strip.empty?

          doc = JSON.parse(l)
          doc["files"].each do |f|
            file = source(f["file"], doc["current_working_directory"])
            next unless file

            f["functions"].each { |fn| starts[[file, fn["name"]]] ||= fn["start_line"] }
            f["lines"].each do |ln|
              next unless (fn = ln["function_name"])

              key = [file, fn]
              line_counts[key][ln["line_number"]] += ln["count"]
              ln["branches"].each_with_index { |b, i| branch_counts[key][[ln["line_number"], i]] += b["count"] }
            end
          end
        end
      end
      line_counts.map do |(file, name), lines|
        br = branch_counts[[file, name]]
        Fn.new(file: file, name: name, line: starts[[file, name]], count: lines.values.max,
               lines: lines.size, lines_hit: lines.count { |_, c| c.positive? }, branches: br.size, branches_hit: br.count { |_, c| c.positive? })
      end
    end

    # gcov の file の名前 → vendor/picoruby の中の絶対 path (それ以外は nil)。
    # vendor/picoruby の rake は MRUBY_BUILD_DIR を cwd と記録するので、`../mrbgems/…` は vendor/picoruby から読む
    def source(name, cwd)
      [File.expand_path(name, cwd), File.join(Inventory::VENDOR, name.sub(%r{\A(?:\.\./)+}, ""))]
        .find { |p| p.start_with?("#{Inventory::VENDOR}/") && File.file?(p) }
    end

    # firmware の def と、その写し元の C の関数の測った数。C の関数が host で build されていない (posix 以外の port など) 物は nil
    def firmware_defs(fns)
      by = fns.to_h { |f| [[File.realpath(f.file), f.name], f] }
      Annotations.defs.filter_map do |d|
        next unless d.ann

        path, name, = Annotations.parse(d.ann)
        next unless name && path && File.file?(path)

        [d, by[[File.realpath(path), name]]]
      end
    end
  end
end
