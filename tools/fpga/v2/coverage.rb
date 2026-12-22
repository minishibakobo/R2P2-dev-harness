# v2 のカバー率 (issue #30、rake fpga:v2:coverage)。host にあるメソッドと定数 (fpga/v2/inventory.tsv、host の reflection の行) を、
# 参照 v2 の像の上で名前で引き、あるかどうかを数える。名前があるかだけを見る (動きが同じかは accept と gem_accept で見る)。
#   - 引く program (mruby ソースコード) をここで作り、host の PicoRuby と参照 v2 の両方で走らせる。host で全部 "y" になることが物差しの確かめ
#   - 結果は fpga/v2/inventory/coverage.tsv (行ごと) と、gem ごとの要約を出す
#   - y: ある / n: 持ち主はあるが名前が無い / noowner: 持ち主のクラス (モジュール) が無い / err: 引く途中で例外
#     (参照 v2 に private_method_defined? が無い間は、priv の行は err になる)
require_relative "build"
require_relative "../parallel"

module FpgaV2
  module Coverage
    ROOT = Build::ROOT
    INVENTORY = File.join(ROOT, "fpga", "v2", "inventory.tsv")
    OUT = File.join(ROOT, "fpga", "v2", "inventory", "coverage.tsv")
    SLICE = 40 # 1 つの def に入れる行の数 (mrbc の飛び先の幅に収める)
    CHUNK = 160 # 参照 v2 の 1 本に入れる行の数。並べて回すために分ける (起動の分は 1 本ごとにかかる)
    MAX_STEPS = 3_000_000_000

    module_function

    # inventory.tsv の行 → [[kind, owner, name, gem], ...]
    def rows(path = INVENTORY)
      File.readlines(path, chomp: true, encoding: "UTF-8").reject { |l| l.start_with?("#") || l.empty? }.map do |l|
        f = l.split("\t")
        [f[0], f[1], f[2], f[4].to_s]
      end
    end

    def check_expr(kind, name)
      case kind
      when "pub", "prot" then "m.method_defined?(#{name.to_sym.inspect})"
      when "priv" then "m.private_method_defined?(#{name.to_sym.inspect})"
      when "sing" then "m.respond_to?(#{name.to_sym.inspect})"
      when "spriv" then "m.respond_to?(#{name.to_sym.inspect}, true)"
      when "const" then "m.const_defined?(#{name.inspect})"
      else raise ArgumentError, "unknown kind #{kind}"
      end
    end

    # 行を引いて "番号<TAB>結果" を 1 行ずつ出す mruby ソースコード
    def probe_source(rows)
      out = +"$main = self\n"
      out << "def __owner(n); c = Object; n.split(\"::\").each { |x| return nil unless c.const_defined?(x); c = c.const_get(x) }; c; end\n"
      rows.each_slice(SLICE).with_index do |slice, j|
        out << "def __probe#{j}\n"
        slice.each_with_index do |(kind, owner, name), k|
          i = j * SLICE + k
          own = owner == "main" ? "$main" : "__owner(#{owner.inspect})"
          out << "begin; m = #{own}; puts(\"#{i}\\t\" + (m.nil? ? \"noowner\" : (#{check_expr(kind, name)}) ? \"y\" : \"n\")); " \
                 "rescue => e; puts \"#{i}\\terr\"; end\n"
        end
        out << "end\n__probe#{j}\n"
      end
      out
    end

    # "番号<TAB>結果" の行 → {番号 => 結果}
    def parse(text)
      text.b.lines.each_with_object({}) do |l, h|
        i, v = l.chomp.split("\t")
        h[i.to_i] = v if i =~ /\A\d+\z/
      end
    end

    def run_host(src, picoruby:)
      Dir.mktmpdir do |d|
        f = File.join(d, "probe.rb")
        File.write(f, src)
        out, = Open3.capture2e("env", "-i", picoruby, f)
        parse(out)
      end
    end

    # 行を CHUNK ずつに分けて参照 v2 で並べて回す。返す物は run_ref と同じ (番号は rows の通し)
    def run_ref_all(rows)
      base = [Build.firmware, Build.mrblib]
      outs = FpgaParallel.map(rows.each_slice(CHUNK).each_with_index.to_a) { |part, _| run_ref(probe_source(part), base) }
      res = outs.each_with_index.flat_map { |(h, _), j| h.map { |i, v| [j * CHUNK + i, v] } }.to_h
      [res, outs.filter_map(&:last).first]
    end

    def run_ref(src, base = [Build.firmware, Build.mrblib])
      firmware, mrblib = base
      Dir.mktmpdir do |d|
        f = File.join(d, "probe.rb")
        File.write(f, src)
        img = Image.new(firmware: firmware, mrblib: mrblib, programs: [Build.compile([f])]).build
        r = Ref.new(img, max_steps: MAX_STEPS)
        err = nil
        begin
          r.run
        rescue StandardError => e
          err = "#{e.class}: #{e.message[0, 200]}"
        end
        [parse(r.console), err]
      end
    end

    # gem の欄 ("-" と空は core、複数の gem は空白で並ぶ) → 要約の区分
    def group(gem)
      gem.empty? || gem == "-" ? "(core)" : gem
    end

    # {区分 => {結果 => 数}}
    def summary(rows, res)
      t = Hash.new { |h, k| h[k] = Hash.new(0) }
      rows.each_with_index { |(_, _, _, gem), i| t[group(gem)][res[i] || "absent"] += 1 }
      t
    end

    def tsv(rows, res)
      head = "# v2 のカバー率 (rake fpga:v2:coverage が作る。手で書かない)。kind<TAB>owner<TAB>name<TAB>gem<TAB>結果 (y / n / noowner / err / absent)\n"
      head + rows.each_with_index.map { |(k, o, n, g), i| [k, o, n, g, res[i] || "absent"].join("\t") }.join("\n") + "\n"
    end
  end
end
