# 帳簿 (rake fpga:v2:ledger) の仕事の 1 つ: new、文字列、Array、Hash、小数を混ぜた物 (mruby ソースコード)
class P
  attr_accessor :v
  def initialize; @v = 1; @a = 2; end
end
ar = [1, 2, 3]
h = { k: 3 }
i = 0
while i < TIMES
  o = P.new
  s = i.to_s
  ar.push(i); ar.pop
  t = "#{s}x"
  h[:k] = i
  h[:k]
  x = 1.5 * i
  y = [i, 2]
  i += 1
end
