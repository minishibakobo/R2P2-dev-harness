# 添字の命令 (GETIDX、GETIDX0、SETIDX) の近道: 答えてよい型と範囲、子クラス、再定義、frozen、例外 (vm.c の vm_op_getidx / vm_op_setidx、mrb_state.idx_class)
# C: none (test)
def try
  yield
rescue => e
  p [e.class, e.message]
end
a = [10, 20, 30]
p a[0], a[2], a[3], a[-1], a[-3], a[-4], a[1..], a[0, 2], [][0]
a[1] = :x
a[-1] = nil
a[5] = "far"
p a, (a[0] = 7)
try { a[-9] = 1 }
try { a[nil] }
try { a["1"] = 2 }
p a[1.9]
f = [1, 2].freeze
try { f[0] = 9 }
try { f[7] = 9 }
p f[1], f

h = Hash.new { |hash, k| hash[k] = "made #{k}" }
h[:a] = 1
p h[:a], h[0], h["s"], h
try { h.freeze[:zz] = 1 }
s = "héllo"
p s[0], s[1], s[-1], s[9], s["ll"], s["zz"], s[1..2], s[1, 3], s[:a.to_s]
s[0] = "J"
s["llo"] = "y"
p s
try { s[20] = "x" }
try { s[0] = 5 }
try { "frozen".freeze[0] = "x" }

# 子クラスと特異メソッドは自分の [] を呼ぶ
class Loud < Array
  def [](i) = "loud #{super}"
  def []=(i, v)
    super(i, [v])
  end
end
l = Loud.new
l[0] = 1
p l[0], l
o = [1, 2]
def o.[](i) = "single #{i}"
p o[1], o[0], [1, 2][1]

# 再定義すると近道をやめ、元に戻すとまた答える
def pick(x, i) = x[i]
def put(x, i, v) = x[i] = v
class Array
  alias_method :orig_get, :[]
  alias_method :orig_set, :[]=
  def [](*i) = "redefined #{i.inspect}"
  def []=(i, v)
    orig_set(i, [v, v])
  end
end
b = [1, 2, 3]
put(b, 0, 9)
p pick(b, 1), b.orig_get(0)
class Array
  alias_method :[], :orig_get
  alias_method :[]=, :orig_set
end
put(b, 0, 8)
p pick(b, 0), pick(b, 1)
module Pre
  def [](k) = [:pre, super]
end
Hash.prepend(Pre)
p({ 1 => 2 }[1], pick({ a: 3 }, :a))
class String
  def [](*) = "S"
end
p "abc"[1], "abc"[0]
