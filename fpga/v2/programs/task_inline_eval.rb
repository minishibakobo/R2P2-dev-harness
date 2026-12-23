# C が自分のフレームを block やメソッドに置き換える def (instance_eval、class_eval、instance_exec、send ほか) の中で task を切り替える (D184)。
# 切り替えの頼み (Task.pass、sleep、join) と時間切れの両方。外に本当の C の関数の境目 (Class.new の block) があれば今まで通り切り替えない
# C: none (test)
def report(t)
  v = t.value
  puts v.is_a?(Exception) ? "#{v.class}: #{v.message}" : v.inspect
end
module M; end
class K
  def pass_twice(x) = (Task.pass; Task.pass; [:m, x])
end
order = []
ts = [
  Task.new { r = 1.instance_eval { Task.pass; self + 7 }; order << r; r },
  Task.new { r = :sym.instance_eval { Task.pass; [self, 8] }; order << r; r },
  Task.new { r = "s".instance_exec(1, k: 2) { |a, k:| Task.pass; [self, a, k] }; order << r; r },
  Task.new { r = M.class_eval { Task.pass; def self.made = 5; made }; order << r; r },
  Task.new { r = K.new.send(:pass_twice, 3); order << r; r },
  Task.new { r = K.new.public_send(:instance_eval) { Task.pass; pass_twice(4) }; order << r; r },
  Task.new { r = K.instance_method(:pass_twice).bind_call(K.new, 5); order << r; r },
  Task.new { r = K.new.method(:pass_twice).call(6); order << r; r },
  Task.new { 1.instance_eval { Task.pass; raise ArgumentError, "in the block" } },
  Task.new { 1.instance_eval { sleep_ms 8; [:slept, self] } },
  Task.new { 1.instance_eval { Task.new { Task.pass; 21 }.join } },
  Task.new { Class.new { 1.instance_eval { Task.pass } } },
  Task.new { 1.instance_eval { Class.new { Task.pass } } }
]
ts.each { |t| t.join }
ts.each { |t| report t }
p order

# 時間切れ: block の中のループが timeslice を越えると、ほかの task が割り込む
log = []
a = Task.new { 1.instance_eval { 3.times { |k| log << [:a, k]; i = 0; i += 1 while i < 20_000 } }; log << :a_end }
b = Task.new { K.new.instance_exec { 3.times { |k| log << [:b, k]; i = 0; i += 1 while i < 20_000 } }; log << :b_end }
a.join
b.join
p log
