# VM の中の群れ (flock_vm.rb) が、1 個ずつの時と同じか (Ruby コード): ruby tools/vmgen/flock_vm_check.rb
# でたらめな物の並びを作る mruby ソースコードを書き出し、参照と、命令の列、終わりの記憶の全部、出力を比べる。群れとして走った数と、降りた数も数える
# 途中でメソッドを定義し直す、private にする、特異メソッドを付ける、整数の演算を差し替える、も入れる: 群れのままだと答えが違う
#
# 時刻の割り込みは、参照でも VM でも起こさない: each を 1 度に済ませるので、命令の数で数える時刻は参照と合わない
require_relative "../fpga/v2/board"
FpgaV2::Board.send(:remove_const, :INSNS_PER_TICK)
FpgaV2::Board.const_set(:INSNS_PER_TICK, 1 << 30)
ENV["VMGEN_OUT"] ||= File.expand_path("../../build/vmgen/herd_check", __dir__)
require_relative "msl/flock_check"
require_relative "check"
require_relative "output"

module FlockVmCheck
  RNG = Random.new(20261227)
  ROUNDS = 6
  PLACES = { "一番外" => ["", "BODY", ""], "def の中" => ["def work(ps, g)\n  w = 1\n", "BODY", "end\n"], "ブロックの中のブロック" => ["def work(ps, g)\n  [0].each { |z| y = z\n", "BODY", "  }\nend\n"] }.freeze
  ODD = ["9223372036854775807", "-9223372036854775807 - 1", "4611686018427387904", "nil", '"s"', "1.5", "0"].freeze
  # 途中で変える物。後の each は、新しい定義で走らないといけない
  TWISTS = [
    ["def の定義し直し", "class K\n def x=(v)\n  @x = v + 1\n end\n def step\n  @x += 1000\n end\n def go\n  @x -= 5\n end\nend\n"],
    ["private", "class K\n private :x if K.method_defined?(:x)\n private :step if K.method_defined?(:step)\nend\n"],
    ["整数の %", "class Integer\n def %(o)\n  7\n end\nend\n"],
    ["整数の -@", "class Integer\n def -@\n  77\n end\nend\n"],
    ["整数の !=", "class Integer\n def !=(o)\n  true\n end\nend\n"],
    ["配列の length", "class Array\n def length\n  1\n end\nend\n"],
    ["配列の each", "class Array\n def each\n  yield self[0]\n  self\n end\nend\n"],
    ["モジュールの prepend", "module Over\n def x\n  5\n end\n def step\n  @x = 5\n end\n def go\n  @x = 6\n end\nend\nclass K\n prepend Over\nend\n"]
  ].freeze

  # 外の変数へ書く each (順に回す) と、違う each が続く形 (||| で区切る。列を使い回す)
  MORE = [
    ["合計", "attr_accessor :x, :v", "|p| g = (g * 31 + p.x) & 65535"],
    ["動かしながら数える", "attr_accessor :x, :v", "|p| p.x += p.v; if p.x > 500; g += 1; p.v -= g; end"],
    ["前の物の値を渡す", "attr_accessor :x, :v", "|p| n = p.x; p.x = g; g = n"],
    ["動かして、読む", "attr_accessor :x, :v\n def step; n = @x + @v; if n < 0 || n > 1023; @v = -@v; n = @x + @v; end; @x = n; end", "|p| p.step ||| |p| g = (g * 31 + p.x) & 65535"],
    ["読んでから、別の欄を動かす", "attr_accessor :x, :v", "|p| g = (g + p.v) & 1023 ||| |p| p.x = p.x + 1 ||| |p| p.v = p.v - p.x"],
    ["途中の each だけが降りる", "attr_accessor :x, :v", "|p| p.x += 1 ||| |p| g += p.x / (p.v & 7) ||| |p| p.v += 1"],
    ["足し込みがあふれる", "attr_accessor :x, :v", "|p| p.v += 1 ||| |p| g = g * 3 + p.x * p.x"],
    ["外の配列に描く", "attr_accessor :x, :v", "|p| board[(p.x >> 4) & 63] = p.v ||| |p| p.x += p.v ||| |p| board[(p.x >> 5) & 63] += 1"],
    ["外の配列を読む", "attr_accessor :x, :v", "|p| p.v += board[p.x & 31] ||| |p| g = (g + board[p.v]) & 65535"],
    ["描いて、途中で降りる", "attr_accessor :x, :v", "|p| board[p.x & 15] += 1; board[(p.v & 7) + 29] += p.x"],
    ["合計してから、同じ欄を動かす", "attr_accessor :x, :v", "|p| g = (g + p.x) & 65535 ||| |p| p.x += 1"],
    ["回している配列へ書く、途中で降りる", "attr_accessor :x, :v", "|p| if p.x > 900; ps[p.v & 3] = g; end; g += 1"]
  ].freeze
  # 混ぜる違うクラスは、同じ名前で違う事をする
  OTHER = " def x=(v)\n  @x = v.to_s\n end\n def step\n  @x = 1\n end\n def go\n  @x = 2\n end\n"

  # 続けて呼ぶ each の間に 1 度だけする事。余計な呼び出しがあると、そこで列が書き戻されて検査にならないので、1 つのプログラムに 1 つ、じかに書く
  MIX = ["got = one.x\nputs got\n", "ps[0] = one\n", "ps = other\n", "puts ps[0].show\n", "ps.push(one)\n", "GC.start\n", "g += 1\n", "one.x = 5\n", "board.freeze\n", "LCD.put(1, 2, g & 63)\n", "g = board[1] + board[-1]\n", "board[2] = 9\nboard[3] = nil\n", "other[0] = one\nps = other\n"].freeze

  module_function

  def value(range, wild) = wild && RNG.rand(40).zero? ? ODD.sample(random: RNG) : RNG.rand(range).to_s

  def flock(wild, n = RNG.rand(1..24))
    o = Array.new(n) { "#{wild && RNG.rand(60).zero? ? 'Other' : 'K'}.new(#{value(0..1023, wild)}, #{value(-63..64, wild)})" }
    s = "ps = [#{o.join(', ')}]\n"
    s << "ps[#{RNG.rand(n)}] = ps[#{RNG.rand(n)}]\n" if wild && RNG.rand(6).zero?
    s << "ps[#{RNG.rand(n)}].freeze\n" if wild && RNG.rand(10).zero?
    s << "ps.reverse!\n" if RNG.rand(3).zero?
    s << "def (ps[#{RNG.rand(n)}]).step\n @x = 3\nend\n" if wild && RNG.rand(10).zero?
    s << "ps[#{RNG.rand(n)}].drop_v\n" if wild && RNG.rand(12).zero?
    s
  end

  # 1 本のプログラム。round は each を 1 度呼び、結果と例外を出す
  def program(body, block, place, twist, mix)
    mix = "puts ps[0].show\n" if mix.include?(".x") && !body.include?("attr_accessor")
    head, mid, tail = PLACES.fetch(place)
    klass = ->(n) { "class #{n}\n def initialize(x, v)\n  @x = x\n  @v = v\n end\n def show\n  [@x, @v].inspect\n end\n def drop_v\n  remove_instance_variable(:@v)\n end\n #{body}\nend\n" }
    # 続けて呼ぶ (答えは列に置いたまま)。途中の 1 回で、読む、配列を変える、GC、外の変数を変える
    each = "board = Array.new(40, 7)\nboard[35] = nil\none = ps[-1]\nother = ps.reverse\nother.pop\nagain = 0\nbegin\nwhile again < 4\n#{block.split(' ||| ').map { |b| "ps.each { #{b} }\n" }.join}if again == 1\n#{mix}end\nagain += 1\nend\nrescue => e\nputs e.class\nend\nputs g\nputs board.inspect\n"
    # 群れは枠を積まないので、stack を広げる (確保する) 時期が参照とずれる。意味には関わらないので、先に深く呼んで、広げ終えておく
    round = "deep(30)\nbegin\n#{place == '一番外' ? each : "work(ps, g)\n"}rescue => e\n puts e.class\nend\nputs ps.map { |p| p.is_a?(Integer) ? p : p.show }.join(' ')\n"
    # each は 1 か所: 一番外の時も、輪の中の同じブロックを何度も通る
    data = Array.new(ROUNDS) { |i| "when #{i}\n#{i == 3 ? flock(true, 150) : flock(i > 1)}" }.join
    "def deep(n)\n  n > 0 ? deep(n - 1) : 0\nend\n" + klass["K"] + klass["Other"].sub(/end\n\z/, "#{OTHER}end\n") + (place == "一番外" ? "" : head + mid.sub("BODY", "  #{each}") + tail) +
      "g = 3\nps = nil\nturn = 0\nwhile turn < #{ROUNDS}\ncase turn\n#{data}end\n#{round}#{round.sub('puts ps', "g += 1\nputs ps")}if turn == #{ROUNDS / 2}\n#{twist}end\nturn += 1\nend\n"
  end

  # ids: 走らせる番号 (無ければ全部)
  def run(ids)
    cases = FlockCheck::CASES.each_with_index.flat_map { |(name, body, block, _), c| PLACES.keys.each_with_index.map { |place, p| [name, place, *TWISTS[(c * 3 + p) % TWISTS.size], body, block] } }
    # 残りの差し替えは、それが効く書き方で
    cases += TWISTS.each_with_index.map { |(t, src), i| ["差し替え", "一番外", t, src, "attr_accessor :x, :v", i.even? ? "|p| p.x = -p.x + p.v % 5" : "|p| if p.x != p.v; p.x = -p.v; end"] }
    cases += MORE.each_with_index.flat_map { |(name, body, block), c| PLACES.keys.each_with_index.map { |place, p| [name, place, *TWISTS[(c + p * 3) % TWISTS.size], body, block] } }
    dir = "tmp/work/vmgen/herd_check"
    FileUtils.mkdir_p "#{dir}/plain"
    FileUtils.rm_f Dir["#{dir}/**/*.rb"]
    files = cases.each_with_index.map { |(_, place, _, src, body, block), i| format("#{dir}/%02d.rb", i).tap { |f| File.write(f, program(body, block, place, src, MIX[i % MIX.size])) } }
    # 登録するのは、変える前と後の両方
    cases.each_with_index { |(_, place, _, _, body, block), i| File.write(format("#{dir}/plain/%02d.rb", i), program(body, block, place, "", MIX[i % MIX.size])) }
    ENV["VMGEN_HERD"] = "#{dir}/{,plain/}*.rb"
    VmGen.build
    $stdout.sync = true
    pids = Array.new(4) { |k| files.each_index.select { |i| i % 4 == k && (ids.empty? || ids.include?(i)) } }.map do |mine|
      fork do
        bad = mine.count do |i|
          # 参照の != は firmware の中で使い捨ての配列を作る (本家の C は作らない)。群れは作らないので、確保した番地がずれる: 出力だけを比べる
          said = cases[i][5].include?("!=") ? "same (output only) to the end" : VmGen.check(File.read(files[i]), "#{dir}/#{i}", skip: 0, count: 20_000_000)
          out = VmGen.outputs(files[i], "#{dir}/#{i}")
          _, err, = Open3.capture3(File.join(VmGen::OUT, "vm"), "#{dir}/#{i}/start.hex", "#{dir}/#{i}/dev.txt")
          herd = err[/^herd .*/] || "herd 0 runs"
          ok = said.start_with?("same") && said.end_with?("to the end") && out == "same" && herd.match?(cases[i][0].match?(/例外|途中で降りる/) ? /gave up/ : /^herd [1-9]/) # ほとんど (全部) 降りる書き方もある
          puts "#{ok ? 'ok' : 'NG'} #{i} #{cases[i][0]} / #{cases[i][1]} / #{cases[i][2]}: #{said.lines.last&.strip}, output #{out}, #{herd}"
          !ok
        end
        exit!(bad.zero?)
      end
    end
    pids.map { |pid| Process.wait(pid); $?.success? }.all?
  end
end
if $PROGRAM_NAME == __FILE__
  ok = FlockVmCheck.run(ARGV.map(&:to_i))
  puts ok ? "ALL OK" : "FAILED"
  exit ok
end
