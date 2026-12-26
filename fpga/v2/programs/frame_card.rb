# 枠の控え (rite_v2_core.sv、16 段): 段数の境目の深さからの戻り、戻る前に枠が書き換わる時 (block が変数を抱える、fiber、例外、ensure、stack が伸びる)
def leaf(a, b) = a * 2 + b
def down(n, x) = n == 0 ? leaf(x, 1) : down(n - 1, x + 1) + n
[1, 14, 15, 16, 17, 18, 31, 32, 33, 48].each { |n| puts "#{n} #{down(n, n)}" }

# 深い所で葉だけに入って戻る、を境目の前後で繰り返す
def saw(n, k)
  s = leaf(n, k)
  s += saw(n - 1, k) if n > 0
  s + leaf(k, n)
end
12.upto(20) { |n| puts saw(n, 3) }

# 戻る前に、今の枠と呼んだ側の枠の変数を block が抱える
def keep(n)
  v = n
  f = -> { v += 1 }
  yield f
  leaf(v, f.call)
end
p keep(3) { |f| f.call; keep(5) { |g| g.call } }
def counter(n) = n == 0 ? [] : counter(n - 1) << ->(d) { n += d }
fs = counter(20)
p fs.map { |f| f.call(1) }.sum, fs.map { |f| f.call(1) }.last

# 例外と ensure で、枠を飛び越えて戻る
def boom(n) = n == 0 ? raise("deep") : boom(n - 1) + 1
def guard(n)
  boom(n)
rescue => e
  "#{e.message} #{n}"
ensure
  leaf(n, n)
end
[3, 15, 16, 17, 40].each { |n| puts guard(n) }
def early(n) = [1, 2, 3].each { |x| return x + down(n, 0) if x == 2 }
p early(15), early(16)

# fiber を行き来して、別の枠の並びから戻る
fb = Array.new(3) { |i| Fiber.new { |x| 6.times { |k| x = Fiber.yield(down(14 + i, x) + k) }; :end } }
4.times { |r| puts fb.map { |f| down(3, f.resume(r)) }.join(" ") }

# 戻る途中で stack が伸びる
def wide(n, *a) = n == 0 ? a.size : wide(n - 1, *a, n) + leaf(n, 0)
p wide(40), down(200, 0)

# 引数の並べ直し (数が書き換わる枠) と、block の枠から戻る。境目の前後の深さで
def opt(a, b = 7, *r) = leaf(a, b) + r.size
def yielder(n) = n == 0 ? yield(1) + yield(2, 3) : yielder(n - 1) { |x, y = 5| opt(x, y) + yield(x) } + opt(n)
[0, 3, 14, 15, 16, 17].each { |n| puts yielder(n) { |x, y = 9| opt(x, y, n) } }

# 枠を積まない呼び出し (attr_reader、組み込み) を深い所でしてから戻る: 戻り先だけが書かれて、控えの行は使われない
class Box
  attr_accessor :v
  def initialize(v) = @v = v
  def deep(n) = n == 0 ? v + v.abs : deep(n - 1) + v
  def low(n) = n == 0 ? v : low(n - 1) + v                 # 底は attr_reader だけで、枠を 1 つも積まない
  def method_missing(name, *a) = name == :ghost ? leaf(a.size, v) : super
  def respond_to_missing?(name, _) = name == :ghost
end
box = Box.new(3)
13.upto(19) { |n| puts box.deep(n) + box.ghost(n, n) }
33.upto(34) { |n| puts box.deep(n) }
13.upto(34) { |n| puts box.low(n) }

# 罠を通る命令の後で戻る (文字列、配列、Hash、範囲、定数)。罠の中から例外も
def trapped(n, s)
  t = "#{s}#{n}"
  h = { n => [t, *s.chars] }
  return h[n].size if n == 0
  trapped(n - 1, t[0, 3]) + h[n][0].size + (1..n).to_a.size
end
[2, 15, 16, 17].each { |n| puts trapped(n, "ab") }
def bad(n) = n == 0 ? nil + 1 : bad(n - 1)
[1, 15, 16, 17].each { |n| puts((bad(n) rescue "#{$!.class} #{leaf(n, 1)}")) }
def brk(n) = n == 0 ? [4, 5, 6].each { |x| break x * 2 if x == 5 } : brk(n - 1) + 1
p brk(3), brk(15), brk(16), [1, 2].map { |x| next x * 3 if x == 1; x }
