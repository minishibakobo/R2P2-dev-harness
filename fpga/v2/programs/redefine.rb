# 整数の演算の再定義: 変えた演算だけが新しい答えになり、ほかの演算は元のまま (コアの近道は演算ごとに見る)
def all(a, b) = [a + b, a - b, a * b, a / b, a == b, a < b, a <= b, a > b, a >= b, a + 1, a - 1]
def turn(n)
  i = n
  s = 0
  while i > 0
    s += i if i >= 3
    i -= 1
  end
  s
end
p all(7, 2), turn(10)
class Integer
  alias_method :old_mul, :*
  def *(o) = "mul #{self} #{o}"
end
p all(7, 2), turn(10)
class Integer
  def *(o) = old_mul(o)
  alias_method :old_gt, :>
  def >(o) = old_gt(o) ? "yes" : nil
end
p all(7, 2), turn(10)
class Integer
  alias_method :old_plus, :+
  def +(o) = old_plus(o).old_plus(1000)
end
p all(7, 2), turn(10)
class Integer
  alias_method :+, :old_plus
  alias_method :>, :old_gt
  alias_method :*, :old_mul
end
p all(7, 2), turn(10)
# 再定義がある間の、桁あふれと、整数でない物
class Integer
  def /(o) = "div"
end
BIG = 4611686018427387904
def over(a, b)
  r = []
  r << (a + b rescue "over")
  r << (a - b rescue "over")
  r << (b - a rescue "over")
  r << (a + 1 rescue "over")
  r << (b - 1 rescue "over")
  r
end
p over(BIG, BIG), over(BIG, -BIG), over(BIG + (BIG - 1), -BIG - BIG), over(-1, 1)
p over(1.5, 2), over("a", "b"), over(nil, 1)
def step(x, up)
  up ? x += 1 : x -= 1
  x
rescue => e
  e.class
end
MAX = BIG + (BIG - 1)
p step(MAX, true), step(-MAX - 1, false), step(5, true), step("s", false), step(1.5, true)
p 7 / 2, 6 * 7, (BIG * 4 rescue "over"), 1.5 < 2, 3 > 2.5
