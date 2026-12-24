# 世代別 GC (minor GC) と、枠の中に置く短い配列・文字列。古い (major を生き延びた) 物に新しい物を入れ、ごみを作って minor を何度も走らせても残ること
class Holder
  attr_accessor :a, :b
  def initialize
    @a = nil
  end

  def set(v)
    @c = v
  end

  def c = @c
end

def churn(n)
  i = 0
  while i < n
    [i, "g#{i}", { i => [i] }]
    i += 1
  end
end

old_ary = [1]
old_hash = { k: 1 }
old_obj = Holder.new
old_str = "s"
held = nil
old_proc = ->(v) { held = v }
$old_gv = [nil, nil]
nest = [[nil, nil], [nil]]
GC.start
8.times do |r|
  old_ary << [r, "a#{r}"]
  old_hash[r] = "h#{r}"
  old_obj.a = ["iv#{r}"]
  old_obj.b = { r => "b#{r}" }
  old_obj.set("c" * (r + 36)) # 枠の中 (39 バイトまで) と外
  old_proc.call(["up", r.to_s])
  $old_gv[r % 2] = "gv#{r}"
  nest[0][r % 2] = [r, [r]]
  nest[1][0] = Holder.new
  nest[1][0].a = "in#{r}"
  old_str << "x#{r}" * 3
  churn(500)
  p old_ary.last, old_hash[r], old_obj.a, old_obj.b, old_obj.c.size, held, $old_gv, nest[0], nest[1][0].a, old_str
end
p old_ary, old_hash

# 枠の中と外を行き来する
a = []
b = nil
[1, 2, 3, 5, 9].each do |n|
  a = []
  n.times { |i| a << "e#{i}" }
  b = a.dup
  churn(50)
  a.unshift(:h)
  p a, b, a.size, b.pop, b.shift, b
  a.replace([1, 2])
  a.concat([3, 4])
  p a
end
["", "a", "a" * 38, "a" * 39, "a" * 40, "a" * 41].each do |s|
  t = s.dup
  t << "z"
  u = s + "yy"
  churn(50)
  w = "q" * 60
  w.replace(s)
  w << "w"
  t2 = "short"
  t2.replace(u)
  p s.size, t, u, w, t2, s[0, 39] == s, s.succ.size, t.slice!(0, 3), t
end
def rest(*a) = a
def rest2(x, *a, y) = [x, a, y]
def rkw(*a, **k, &b) = [a, k, b ? b.call : nil]
blk = proc { |*v| v }
blk2 = proc { |x, *v| [x, v] }
p rest, rest(1), rest(1, 2), rest(1, 2, 3), rest2(1, 2), rest2(1, 2, 3, 4), rest([1, 2])
p blk.call, blk.call(1), blk.call([1, 2]), blk.call([1], 2), blk.call(1, 2, 3)
p blk2.call(1), blk2.call([1, 2, 3]), blk2.call(1, 2), blk2.call([1], 2), blk2.call([])
p rkw, rkw(1), rkw(1, 2, 3), rkw(k: 1), rkw(1, k: 2) { 3 }, rkw({ a: 1 }), rkw(*[1, 2], **{})
f = Holder.new
f.a = 1
f.freeze
begin
  f.a = 2
rescue => e
  p e.class, f.a
end
begin
  f.set(3)
rescue => e
  p e.class, f.c
end
p 3.method(:<).call(4), 3.send(:<=, 3), 3.send(:>, 4.5), 3.send(:>=, 2), (3.send(:<, "a") rescue "err")
p [[2, 1], [1, 5], [1, 2.5], [1]].sort, ([1, "a"] <=> [1, 2]), ([1] <=> 3), [3, "x"].send(:[], -1), [1, 2].send(:[], 5), [1, 2, 3].send(:[], 1.9)
p 0.to_s, -12.to_s, 255.to_s(16), (-255).to_s(2), (2**62).to_s(36), (-(2**62) * 2).to_s, 5.to_s(3), 100.to_s(4)

GC.generational_mode = false
churn(300)
old_ary << "nogen"
p GC.generational_mode, old_ary.last
GC.generational_mode = true
churn(300)
old_ary << "gen"
churn(1500)
p GC.generational_mode, old_ary.last(2), old_hash.size
