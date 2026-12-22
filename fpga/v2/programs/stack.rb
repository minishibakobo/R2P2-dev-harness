# task と fiber の stack が伸びる所: 深い再帰、ブロックの再帰、長い引数の並び、fiber の引数、入れ子の配列の inspect、SystemStackError
def f(n) = n == 0 ? 0 : 1 + f(n - 1)
puts f(100), f(450)

def g(n, &b) = n == 0 ? b.call(n) : [n].each { |x| g(x - 1, &b) }
g(30) { |x| puts x }

x = 5
down = ->(n) { n == 0 ? x += 1 : down.(n - 1) }
down.(60)
puts x # 伸ばした stack の上の env の値

def v(*a, k: 1, &b) = [a.size, k, b&.call]
a = (1..2000).to_a
p v(*a), v(*a, k: 3) { 7 }
p a.values_at(*a).size, [].push(*a).size
p send(:v, *a, k: 2)

fb = Fiber.new do |*q|
  r = Fiber.yield q.size
  puts r
  f(80)
end
p fb.resume(*a), fb.resume(:z)

n = []
40.times { n = [n] }
puts n.inspect, n.flatten.size

def r(n) = r(n + 1)
begin
  r(0)
rescue SystemStackError => e
  puts e.class
end
Fiber.new do
  r(0)
rescue SystemStackError => e
  puts e.class
end.resume
