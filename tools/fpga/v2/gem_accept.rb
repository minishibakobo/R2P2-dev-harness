# 板の gem の test を host の PicoRuby と参照 v2 で走らせて比べる (計画 S7-2、rake fpga:v2:gem_accept)。
# gem の test/*_test.rb の test のクラスごとに、picotest の Runner (picoruby-picotest/mrblib/picotest/runner.rb の run_test) と
# 同じ並びの script を 1 本作り (require、test の file、test_* ごとに current_test= / setup / 本体 / finish_test、区切りと JSON)、
# host と参照 v2 で同じ中身を走らせる。Runner の頭の $LOAD_PATH、require の上書き、PICOTEST_COMPAT は入れない
# (gem は起動で読まれていて、require は false を返す)。host は env -i で走らせる (板に環境は無い)。
# 比べるのは test のメソッドごとの印字 (. F E S) と、JSON の failures / exceptions / skipped のうちそのメソッドの所
require "json"
require "open3"
require "tmpdir"
require_relative "build"

module FpgaV2
  module GemAccept
    ROOT = Build::ROOT
    GEMS_DIR = Build::BOARD_GEMS_DIR
    ACCEPT_DIR = File.join(ROOT, "fpga", "v2", "accept")
    SCOPE = File.join(ACCEPT_DIR, "gem_scope.tsv")
    # 対象の gem (計画 S7-2: C を写した require と env、mrblib だけの json・uri・picooptparse。S7-3: Machine の時間を写した midibase と midibase-mml。S7-4: base64 の C。S7-5: mruby-pack の C と、それを使う yaml と marshal。
    # S7-8: picoruby-time の C、mruby-random の C と picoruby-random、picotest の Double の C を使う logger。S7-9: picoruby-regexp の C。picoruby-gpio の C (gcov で test が届かないと分かった、2026-12-21)。picoruby-machine の sleep の C (D110)。picoruby-psg の C (D191))
    GEMS = %w[picoruby-require picoruby-env picoruby-time picoruby-yaml picoruby-random picoruby-base64 picoruby-json picoruby-marshal picoruby-logger picoruby-regexp picoruby-gpio picoruby-machine picoruby-midibase picoruby-psg
              picoruby-midibase-mml picoruby-uri picoruby-picooptparse].freeze
    # 印字の中の今の時刻 (Time#to_s の形、logger の行が書く)。板の時計は 1970 から数え host は実時間なので、両方で伏せて比べる (D160)
    NOW = /-?\d{4,}-\d\d-\d\d \d\d:\d\d:\d\d (?:UTC|[+-]\d{4})/n
    SEPARATOR = "----\n"
    # 範囲外の理由 (乖離表の範囲の行) と、test の本文に無ければならないもの
    REASONS = {
      "D30" => /\beval\b/,
      "D106" => /\bFile\b|\bDir\b|__dir__|require_relative|\$LOAD_PATH/,
      "D160" => /\bTime\.now\b/,
      # 板に SIGINT を捕まえる物が無い (Machine.__trap_sigint は false)
      "D190" => /objects_per_call/, # 1 回の呼び出しが作る物の数
      "D110" => /SIGINT|__trap_sigint|voice_write, voice, 200/, # 後の物は sleep_ms の間に uptime_us が進むのを待つ (host は進まない)
      # 参照 v2 の命令の数の上限に収まらない後戻り (regexp の engine の上限 1,000 万 step を 3 回)
      "D116" => /\(x\+x\+\)\+y|backtracking limit/,
    }.freeze
    DEVIATIONS = File.join(ROOT, "docs", "fpga-v2-deviations.md")

    Row = Struct.new(:key, :host, :ref, :scope, keyword_init: true)
    Result = Struct.new(:gem, :klass, :rows, :host_out, :ref_out, :ref_error, :ref_stats, keyword_init: true) do
      def in_scope = rows.reject(&:scope)
      def same = in_scope.count { |r| r.host == r.ref }
    end

    module_function

    def require_name(gem) = gem.delete_prefix("picoruby-")
    def test_files(gem) = Dir[File.join(GEMS_DIR, gem, "test", "*_test.rb")].sort

    # test の file の中の test のクラスと test_* (file に書かれた順)
    def classes(src)
      list = []
      src.each_line do |l|
        if (m = l.match(/^\s*class\s+(\w+)\s*<\s*Picotest::Test\b/))
          list << [m[1], []]
        elsif (m = l.match(/^\s*def\s+(test_\w+)/)) && !list.empty?
          list.last[1] << m[1]
        end
      end
      list
    end

    # Runner の run_test が作る script と同じ並び
    def script(gem, path, klass, tests)
      s = +"require 'picotest' # pre-built gem\n"
      s << "\n# library to require\nrequire '#{require_name(gem)}'\n"
      s << "\n# test file to load\n# >>> embedded from #{path}\n#{File.read(path, encoding: "UTF-8")}# <<< embedded from #{path}\n"
      s << "\nmy_test = #{klass}.new\nputs\nprint 'From #{path}:'\n"
      tests.each do |t|
        s << "puts\nprint '  #{klass}##{t} '\nmy_test.current_test = '#{t}'\nbegin\n  my_test.setup\n  my_test.#{t}\n" \
             "rescue Picotest::Skip => e\n  my_test.report_skip({method: '#{t}', reason: e.message})\n" \
             "rescue => e\n  my_test.report_exception({method: '#{t}', raise_message: e.message})\n" \
             "ensure\n  my_test.finish_test\nend\n"
      end
      s << "puts\nputs \"----\"\nputs JSON.generate(my_test.result)\n"
    end

    def host(script_path, picoruby:)
      out, = Open3.capture2e("env", "-i", "timeout", "120", picoruby, script_path)
      out.b
    end

    def ref(script_path, max_steps:)
      prog = Build.compile([script_path])
      Build.with_booted([prog], max_steps: max_steps) { |r| run_ref(r) }
    end

    # 起動を済ませた参照を続きから走らせる (sec は起動の後の時間、insn は起動を含む命令の数)
    def run_ref(r)
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      err = nil
      begin
        r.run
      rescue StandardError => e
        err = "#{e.class}: #{e.message}"
      end
      sec = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t
      err ||= "halted before the result" unless r.console.include?(SEPARATOR)
      [r.console.dup.b, err, { sec: sec, insn: r.steps }]
    end

    # 出力 → { "Klass#test_x" => "印字 | そのメソッドの failures / exceptions / skipped" }
    def parse(out, klass)
      head, json = out.split(SEPARATOR.b, 2)
      marks = {}
      head.to_s.each_line do |l|
        m = l.chomp.match(/\A  (#{klass}#test_\w+) (.*)\z/n) or next
        marks[m[1]] = m[2].gsub(/\e\[\d+m/n, "").gsub(NOW, "<now>")
      end
      result = begin
        JSON.parse(json.to_s.dup.force_encoding(Encoding::UTF_8).lines.first.to_s)
      rescue JSON::ParserError
        {}
      end
      marks.to_h do |key, mark|
        meth = key.split("#", 2)[1]
        detail = %w[failures exceptions skipped].flat_map do |k|
          (result[k] || []).select { |e| e["method"] == meth }.map { |e| "#{k}: #{e.inspect}" }
        end
        [key, ([mark] + detail).join(" | ")]
      end
    end

    # gem_scope.tsv: gem、test の名前 (Klass#test_x、全部は *)、理由の D 番号。# で始まる行と空行は読まない
    def scope
      return [] unless File.exist?(SCOPE)

      File.readlines(SCOPE, chomp: true, encoding: "UTF-8").reject { |l| l.empty? || l.start_with?("#") }.map do |l|
        gem, name, code = l.split("\t")
        { gem: gem, name: name, code: code }
      end
    end

    # test の本文 (def test_x の行から、同じ字下げの end まで)
    def body(gem, key)
      klass, meth = key.split("#", 2)
      return class_body(gem, klass) if meth == "*"
      test_files(gem).each do |path|
        lines = File.readlines(path, encoding: "UTF-8")
        i = lines.index { |l| l =~ /\A(\s*)def #{Regexp.escape(meth)}\b/ } or next
        indent = lines[i][/\A\s*/]
        j = (i + 1...lines.size).find { |k| lines[k] =~ /\A#{indent}end\b/ } || lines.size - 1
        return lines[i..j].join
      end
      nil
    end

    # test のクラスの本文 (class の行から、同じ字下げの end まで)。`Klass#*` の行 (setup や teardown が理由の印を持ち、クラスの
    # test が全部範囲外) の印を探す所
    def class_body(gem, klass)
      test_files(gem).each do |path|
        lines = File.readlines(path, encoding: "UTF-8")
        i = lines.index { |l| l =~ /\A(\s*)class #{Regexp.escape(klass)}\b/ } or next
        indent = lines[i][/\A\s*/]
        j = (i + 1...lines.size).find { |k| lines[k] =~ /\A#{indent}end\b/ } || lines.size - 1
        return lines[i..j].join
      end
      nil
    end

    # gem_scope.tsv の行が正しいか: 理由が乖離表にあり、本文に理由の印がある。間違いの一覧を返す
    def check_scope(rows = scope)
      dev = File.read(DEVIATIONS, encoding: "UTF-8")
      rows.filter_map do |r|
        re = REASONS[r[:code]]
        next "#{r[:gem]} #{r[:name]}: unknown reason #{r[:code]}" unless re
        next "#{r[:gem]} #{r[:name]}: #{r[:code]} is not in the deviations table" unless dev.include?("| #{r[:code]} |")

        text = body(r[:gem], r[:name])
        next "#{r[:gem]} #{r[:name]}: test not found" unless text
        next "#{r[:gem]} #{r[:name]}: body has no sign of #{r[:code]}" unless text.match?(re)
      end
    end

    # 範囲外のうち本文を走らせない理由。D116 は参照 v2 の命令の数の上限に収まらず、走らせると CRuby では数時間かかる
    NOT_RUN = %w[D116].freeze

    def not_run?(rows, gem, key) = rows.any? { |r| NOT_RUN.include?(r[:code]) && r[:gem] == gem && r[:name] == key }

    def out_of_scope?(rows, gem, key) = rows.any? { |r| r[:gem] == gem && (r[:name] == "*" || r[:name] == key || r[:name] == "#{key.split("#", 2)[0]}#*") }

    # D116 は参照が遅いための範囲外なので、native で走れる時は範囲に入れる (最長の RegexpBackrefTest で 51 億命令)
    def active_scope(native: Ref::Native.spinel?) = native ? scope.reject { |r| r[:code] == "D116" } : scope

    # 1 つの gem の test のクラスを全部、host と参照 v2 で走らせて比べる
    def check(gem, picoruby:, max_steps: 10_000_000_000, scope_rows: active_scope)
      test_files(gem).flat_map do |path|
        classes(File.read(path, encoding: "UTF-8")).map do |klass, all|
          tests = all.reject { |t| not_run?(scope_rows, gem, "#{klass}##{t}") }   # host と参照の両方で走らせない
          Dir.mktmpdir do |dir|
            sp = File.join(dir, "#{klass}.rb")
            File.write(sp, script(gem, path, klass, tests))
            h = host(sp, picoruby: picoruby)
            r_out, err, st = ref(sp, max_steps: max_steps)
            refs = parse(r_out, klass)
            rows = parse(h, klass).map do |key, v|
              Row.new(key: key, host: v, ref: refs[key] || "Absent", scope: out_of_scope?(scope_rows, gem, key))
            end
            Result.new(gem: gem, klass: klass, rows: rows, host_out: h, ref_out: r_out, ref_error: err, ref_stats: st)
          end
        end
      end
    end
  end
end
