# 定数の cache (OP_GETCONST): 同じ場所で何度も読んだ定数を、変えた後に古い値で答えないこと。16 行より多い定数も
A = 1
class Reader
  def a = A
  def b = B
  def deep = Deep::X
  def self.missing(n) = Missing
  def self.const_missing(n) = "missing #{n} #{@count = (@count || 0) + 1}"
end
r = Reader.new
3.times { print r.a, " " }
puts
# 近い所に同じ名前の定数を置くと、外の物を隠す
class Reader
  A = 2
end
3.times { print r.a, " " }
puts
Reader.send(:remove_const, :A)
puts r.a
Object.send(:remove_const, :A)
puts((r.a rescue "gone"))
Object.const_set(:A, 3)
puts r.a
# const_missing の答えは覚えない
3.times { puts Reader.missing(0) }
# include と prepend で見つかる所が変わる
module One
  B = :one
end
module Two
  B = :two
end
class Reader
  include One
end
2.times { p r.b }
class Reader
  include Two
end
2.times { p r.b }
# class 文と module 文で隠す
class Outer
  def k = Klass
  def m = Mod
end
class Klass; end
module Mod; end
o = Outer.new
2.times { p o.k, o.m }
class Outer
  class Klass; end
  module Mod; end
end
2.times { p o.k, o.m }
# path の途中の定数
module Deep
  X = 10
end
2.times { p r.deep }
Deep.send(:remove_const, :X)
Deep.const_set(:X, 11)
p r.deep
# 名前の無いクラスの中の定数と GC
5.times do |i|
  c = Class.new { const_set(:Z, "z#{i}"); def self.z = const_get(:Z) }
  p c.z
  GC.start
end
# 行の数より多い定数を回す
C0 = 0; C1 = 1; C2 = 2; C3 = 3; C4 = 4; C5 = 5; C6 = 6; C7 = 7; C8 = 8; C9 = 9
D0 = 10; D1 = 11; D2 = 12; D3 = 13; D4 = 14; D5 = 15; D6 = 16; D7 = 17; D8 = 18; D9 = 19
def sum = C0 + C1 + C2 + C3 + C4 + C5 + C6 + C7 + C8 + C9 + D0 + D1 + D2 + D3 + D4 + D5 + D6 + D7 + D8 + D9
p sum, sum
