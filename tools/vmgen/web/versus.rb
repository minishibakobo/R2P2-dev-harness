# 同じ mruby ソースコードを、公式の VM と生成した VM で並べて走らせる、スマホ 1 画面の HTML (Ruby コード)
#   MRUBY_CONFIG=$PWD/tools/vmgen/web/official_build.rb MRUBY_BUILD_DIR=<置き場所> rake   (手を入れていない PicoRuby の checkout の中で。要る物: emcc)
#   OFFICIAL=<置き場所>/vmwasm/lib/libmruby.a ruby tools/vmgen/web/versus.rb [<出力.html>]
# 題材は ../apps と dots.rb。終わりの輪だけ「1 歩ごとに LCD.put」に変え、そこで両方の VM が呼んだ側へ戻る。渡す mruby bytecode は同じ物
ENV["VMGEN_OUT"] ||= File.expand_path("../../../build/vmgen/versus", __dir__)
SRC = File.join(ENV["VMGEN_OUT"], "src")
ENV["VMGEN_HERD"] = File.join(SRC, "*.rb")
require "fileutils"
require "json"
require_relative "demo"

module Versus
  # per: 1 歩に回す輪の数 (短すぎると、歩の出入りの時間を測ってしまう)。lines: 画面に出す、題材の芯
  Topic = Struct.new(:id, :name, :per, :lines, :why)
  TOPICS = [
    Topic.new("dots", "粒を動かして描く", 1, "dots.each { |d| screen[d.cell] = 0 }\ndots.each { |d| d.step }\ndots.each { |d| screen[d.cell] = d.color }", "全部の粒に同じ仕事。each を 1 回の計算にまとめられる"),
    Topic.new("sheep", "状態で動く羊 1000 匹", 1, "flock.each { |a| a.step }  # case、return、定数\nflock.each { |a| map[(a.y >> 4) * 40 +\n  (a.x >> 4)] += 1 if a.state == 0 }", "分かれ道や途中の return があっても、まとめられる"),
    Topic.new("floats", "小数の粒 1000 個", 1, "@vy = (@vy + G) * 0.995\n@x += @vx\n@y += @vy\nreturn if @y <= 200.0", "小数も同じ。公式と 1 桁も違わない答え"),
    Topic.new("pairs", "総当たりの当たり判定", 1, "bodies.each { |a|\n  bodies.each { |b| d = a.x - b.x\n    a.near += 1 if d > -9 && d < 9 } }", "内側の each を、外の物ごとにまとめる"),
    Topic.new("touch", "球 1 つと的 1000 個", 1, "targets.each { |t| t.touch(bx, by) }\n# dx * dx + dy * dy < @r * @r", "全部の的に同じ仕事"),
    Topic.new("few", "3 個だけの each", 100, "pads = Array.new(3) { ... }\npads.each { |p| p.step }", "個数が少ないと、まとめる支度の分だけ差が縮む"),
    Topic.new("picky", "当たりを配列に集める", 1, "hits = []\nshots.each { |a| hits << a if a.x > 200 }", "配列が伸びるので、まとめられない。1 個ずつの勝負"),
    Topic.new("fib", "再帰だけ", 1, "def fib(n)\n  return n if n < 2\n  fib(n - 1) + fib(n - 2)\nend", "物も each も無い。命令を 1 つずつ通訳する速さの勝負"),
    Topic.new("tree", "木を作って捨てる", 1, "def grow(d) = d == 0 ? Node.new(nil, nil) :\n  Node.new(grow(d - 1), grow(d - 1))\nt += grow(7).count", "物を作る道と片付けが、まだ公式より重い"),
    Topic.new("words", "文字列とハッシュ", 100, "w = words[s % 10] + (s % 7).to_s\ncount[w] = (count[w] || 0) + 1", "公式は手で磨いた C。こちらは mruby の写しから作った C")
  ].freeze
  OFF = %w[off_load off_step off_picture off_sum malloc free].freeze
  D = WebDemo
  module_function

  # 終わりの輪を、終わらない輪に
  def endless(t)
    return File.read(File.join(__dir__, "dots.rb")) if t.id == "dots"
    src = File.read(File.join(__dir__, "../apps/#{t.id}.rb"))
    head, tail = src.split("while s < STEPS\n")
    body = tail[/\A.*?^  s \+= 1\n/m] or raise t.id
    "#{head}while true\n#{body}  LCD.put(0, 0, 1)#{" if s % #{t.per} == 0" if t.per > 1}\nend\n"
  end

  def build(html)
    FileUtils.mkdir_p SRC
    FileUtils.rm_f Dir[ENV["VMGEN_HERD"]]
    TOPICS.each { |t| File.write(File.join(SRC, "#{t.id}.rb"), endless(t)) }
    gen = File.join(D::OUT, "vm_gen.c")
    VmGen.put(gen, VmGen::C.new(VmGen.profile(D::S.ucode), herd: VmGen::FlockVm.new(VmGen.herd_sources)).source)
    D.layout
    mine = Thread.new { D.wasm(gen) }
    theirs = Thread.new { official(ENV.fetch("OFFICIAL")) }
    all = TOPICS.map { |t| D.start("#{SRC}/#{t.id}.rb") }
    raise "the devices differ" unless all.map(&:last).uniq.size == 1
    # 全部に共通の語と、題材ごとの残り (片方だけ 0 の語も入れる)
    keys = all.map { |w, _| w.keys }.reduce(:|)
    base = keys.select { |k| all.map { |w, _| w[k] }.uniq.size == 1 }.to_h { |k| [k, all[0][0][k]] }
    rest = keys - base.keys
    data = { mine: mine.value, theirs: theirs.value, dev: all[0][1], base: D.pack(base),
             topics: TOPICS.zip(all).map { |t, (w, _)| t.to_h.merge(memory: D.pack(rest.to_h { |k| [k, w[k] || 0] }), code: Base64.strict_encode64(FpgaV2::Build.compile_source(File.read("#{SRC}/#{t.id}.rb")))) } }
    File.write(File.join(D::OUT, "versus.json"), JSON.generate(data))
    File.write(html, File.read(File.join(__dir__, "versus.html")).sub("/*DATA*/null") { JSON.generate(data).gsub("</", "<\\/") })
    puts "#{html}: #{File.size(html) / 1024} KB"
  end

  def official(lib)
    out = File.join(D::OUT, "official.wasm")
    system("emcc", "-O2", "-fwasm-exceptions", "-sSUPPORT_LONGJMP=wasm", lib, "-o", out, "--no-entry", "-sSTANDALONE_WASM", "-sALLOW_MEMORY_GROWTH=1", "-sEXPORTED_FUNCTIONS=#{OFF.map { |e| "_#{e}" }.join(',')}") || raise("emcc failed")
    Base64.strict_encode64(Zlib.gzip(File.binread(out), level: 9))
  end
end
Versus.build(ARGV[0] || File.join(WebDemo::OUT, "versus.html")) if $PROGRAM_NAME == __FILE__
