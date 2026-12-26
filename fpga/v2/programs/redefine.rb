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
