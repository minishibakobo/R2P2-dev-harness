# 群れの答えが、1 個ずつの時と同じか (Ruby コード): ruby tools/vmgen/msl/flock_check.rb
# でたらめな物の並び (あふれる数、nil、文字列、凍った物、同じ物が 2 度、違うクラスを混ぜる) で、each と、欄の全部、例外の種類と文、例外の後に残る状態を比べる。
# それから、群れにしてはいけない書き方を全部断るか
require_relative "herd_run"
require_relative "../../vmbench/styles"

module FlockCheck
  RNG = Random.new(20261226)
  # [名前, クラスの本体, ブロックの文字列, 外の変数]
  CASES = [
    ["each の中に直に", "attr_accessor :x, :v", "|p| n = p.x + p.v; if n < 0 || n > 1023; p.v = -p.v; n = p.x + p.v; end; p.x = n", {}],
    ["メソッドに", "def step; n = @x + @v; if n < 0 || n > 1023; @v = -@v; n = @x + @v; end; @x = n; end", "|p| p.step", {}],
    ["外の変数 (重力)、メソッドを 2 つ、引数", "def fall(g) = @v += g\n def go; @x += @v; end", "|p| p.fall(g); p.go", { g: 3 }],
    ["割り算と余り、値を返すメソッド", "attr_accessor :x, :v\n def cell = @x / @v", "|p| p.x = p.cell * 7 + p.x % p.v", {}],
    ["輪", "attr_accessor :x, :v", "|p| k = 0; while k < (p.v & 15); p.x = p.x * 3 + k; k += 1; end", {}],
    ["途中まで書いて例外", "attr_accessor :x, :v", "|p| p.v += 1; p.x = p.x / (p.v & 3)", {}]
  ].freeze
  # 群れにしてはいけない物
  REFUSED = {
    "外の変数に足す" => "|p| t += p.x", "出力" => "|p| puts p.x", "ほかの物" => "|p| q.x = p.x", "配列" => "|p| p.x = a[p.v]", "確保" => "|p| p.x = [p.v]",
    "2 つ目の引数" => "|p, i| p.x = i", "break" => "|p| break if p.x > 3", "無いメソッド" => "|p| p.fly", "物を値に" => "|p| p.x = p", "書けない欄" => "|p| p.w = 1"
  }.freeze

  module_function

  def odd = [2**63 - 1, -(2**63), 2**62, nil, "s", 2**70, 1.5, 0].sample(random: RNG)

  def flock(klass, other, n, wild)
    objs = Array.new(n) do
      o = (wild && RNG.rand(60).zero? ? other : klass).allocate
      o.instance_variable_set(:@x, wild && RNG.rand(25).zero? ? odd : RNG.rand(0..1023))
      o.instance_variable_set(:@v, wild && RNG.rand(25).zero? ? odd : RNG.rand(-63..64))
      o
    end
    objs[RNG.rand(n)] = objs[RNG.rand(n)] if wild && RNG.rand(8).zero?
    objs[RNG.rand(n)].freeze if wild && RNG.rand(8).zero?
    objs
  end

  def state(objs) = objs.map { |o| [o.class, o.instance_variable_get(:@x), o.instance_variable_get(:@v)] }
  def copy(objs) = (seen = {}; objs.map { |o| seen[o.object_id] ||= o.clone })
  def outcome = (yield; nil) rescue ["#{$!.class}", $!.message.gsub(/0x\h+/, "")]

  def run
    good = CASES.each_with_index.all? do |(name, body, block, outer), c|
      TOPLEVEL_BINDING.eval("class Kc#{c}\n #{body}\nend\nclass Other#{c}\n #{body}\nend")
      klass, other = Object.const_get("Kc#{c}"), Object.const_get("Other#{c}")
      herd = Herd.new("class Kc#{c}\n #{body}\nend\n#{outer.map { |k, v| "#{k} = #{v}\n" }.join}ps.each { #{block} }", "Kc#{c}")
      outer.each { |k, v| TOPLEVEL_BINDING.local_variable_set(k, v) }
      work = TOPLEVEL_BINDING.eval("proc { #{block} }")
      runs = raised = redone = 0
      same = 400.times.all? do |i|
        a = flock(klass, other, RNG.rand(1..60), i > 40)
        b = copy(a)
        ea = outcome { 3.times { a.each(&work) } }
        eb = outcome { 3.times { herd.each(b, herd.made.outer.map { |o| outer.fetch(o) }, &work); redone += herd.redone.to_i } }
        runs += 1
        raised += 1 if ea
        ea == eb && state(a) == state(b) || (warn("#{name}: differs\n #{ea.inspect}\n #{eb.inspect}"); false)
      end
      puts "#{name}: #{same ? 'same' : 'DIFFERS'} (#{runs} flocks, #{raised} raised, #{redone} objects redone)"
      same
    end
    let = REFUSED.select do |_, block|
      Flock.compile("class K\n attr_accessor :x, :v\n attr_reader :w\nend\nt = 0\nq = a = nil\nps.each { #{block} }", "K")
      true
    rescue Flock::Error
      false
    end
    puts "refused #{REFUSED.size - let.size} of #{REFUSED.size}#{" (ACCEPTED: #{let.keys.join(', ')})" unless let.empty?}"
    good && let.empty?
  end

  # 粒 1 個を 1 歩で何 ns か (CPU の 1 core、列だけの計算。物から列へ写す分は入らない)。書く先と入れ替えながら回す
  def speed
    herd = Herd.new(prog("each_obj", 1, 10), "P")
    [16, 256, 4096, 65_536, 1_048_576].each do |n|
      a = [Array.new(n) { RNG.rand(0..1023) }.pack("q*"), Array.new(n) { RNG.rand(-63..64) }.pack("q*")]
      b = a.map(&:dup)
      trap = "\0".b * n
      reps = (40_000_000 / n).clamp(40, 20_000)
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      reps.times { herd.run.call(*a, *b, trap, nil, 0, n); a, b = b, a }
      puts format("%9d objects  %.2f ns", n, (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1e9 / reps / n)
    end
  end
end
if $PROGRAM_NAME == __FILE__
  ok = FlockCheck.run
  FlockCheck.speed
  puts ok ? "ALL OK" : "FAILED"
  exit ok
end
