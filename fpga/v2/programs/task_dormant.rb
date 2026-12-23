# 止まった task の context の余りを返す所 (D140): 最後まで走った task、待ちの途中や深い呼び出しの中で止められた task、自分を止めた task、
# fiber の中で止まった task。止まった後も、task の中で作った closure の変数と、task の結果が読めること
# C: none (test)
def deep(n, &b) = n == 0 ? b.call : deep(n - 1, &b) + 1
kept = []
done = (0...20).map do |i|
  Task.new(name: "t#{i}") do
    a = i * 10
    b = "s#{i}"
    kept << -> { a += 1; [a, b] }
    deep(i) { Task.pass; i }
  end
end
done.each(&:join)
p done.map(&:value), done.map(&:status).uniq
GC.start
p kept.map(&:call).last(3), kept.map(&:call).last(3)

# ほかの task に止められる (浅い所、深い所)
log = []
[0, 3, 60].each do |n|
  held = nil
  victim = Task.new do
    x = "v#{n}"
    deep(n) { y = x + "!"; held = -> { x << "."; [x, y] }; Task.pass while true }
  end
  killer = Task.new { Task.pass; victim.terminate; log << victim.status; log << (victim.value.nil? ? :nil : victim.value.class) }
  killer.join
  GC.start
  log << held.call << held.call
  victim.suspend
  log << victim.status
  victim.resume
  Task.pass
  log << victim.status << held.call
  victim.close
  GC.start
  log << held.call
end
log.each { |l| p l }

# 自分を止める、例外で終わる、fiber の中で止まったまま止められる
z = nil
me = Task.new { v = [1, 2]; z = -> { v << v.size; v }; deep(5) { Task.current.terminate; Task.pass; p :never }; p :never }
bad = Task.new { deep(4) { raise ArgumentError, "in the deep" } }
fib = Task.new { Fiber.new { w = 7; z2 = -> { w += 1 }; kept << z2; Task.pass while true }.resume }
killer = Task.new { Task.pass; Task.pass; fib.terminate }
[me, bad, killer].each(&:join)
GC.start
p me.status, z.call, z.call, bad.value.class, bad.value.message, fib.status, kept.last.call, kept.last.call

# 大きい stack の task を多く作っても続く
sum = 0
6.times { |j| (0...10).map { |i| Task.new { v = deep(12) { i + j }; sum += v } }.each(&:join) }
p sum
