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
