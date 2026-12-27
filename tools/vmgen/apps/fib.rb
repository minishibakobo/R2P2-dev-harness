# 再帰: メソッドの呼び出しだけ。物も each も無い
def fib(n)
  return n if n < 2
  fib(n - 1) + fib(n - 2)
end
s = 0
t = 0
while s < STEPS
  t += fib(12)
  s += 1
end
puts t
