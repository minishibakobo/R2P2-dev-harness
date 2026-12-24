# 64bit の Integer の検査: 演算の結果を 1 バイトずつ画面のマス (y が演算、x が下からのバイト) に出し、host と並べて比べる。
# 桁あふれと 0 除算は、回路では例外でなく error で止まるので、ここでは起こさない (演算器の端の値は rite_int_tb が見る)
def show(y, v)
  x = 0
  while x < 8
    LCD.put(x, y, v & 255)
    v = v >> 8
    x += 1
  end
  sleep_ms 4 # host は計算に時間を数えないので、回路の計算が 1 ms を超える前に時刻を揃える (host の sleep は 4 ms 刻み)
end

def flag(x, y, b)
  LCD.put(x, y, b ? 1 : 2)
end

# 整数の literal: LOADI32 と、pool の INT64 (LOADL)。間に文字列は無いが、正と負を混ぜて pool を辿らせる
big = 0x123456789ABCDEF0
neg = -0x7EDCBA9876543211
mid = 1_000_000_007
low = -2_000_000_000
show(0, big)
show(1, neg)
show(2, mid)
show(3, low)

# 四則 (32bit の境をまたぐ桁上げと借り)
show(0, 0xFFFFFFFF + 1)
show(1, 0x100000000 - 1)
show(2, mid * mid)
show(3, low * mid)
show(4, big / mid)
show(5, neg / mid)
show(6, neg % mid)
show(7, big % low)
show(8, 7 / -2)

# bit 演算とシフト (負の幅は向きが変わる)
show(0, big ^ neg)
show(1, ~big)
show(2, big | 0xFF)
show(3, neg >> 40)
show(4, 1 << 62)
show(5, neg << -4)
show(6, mid >> -20)
show(7, neg >> 100)
show(8, -1 << 63)

# 比較: 下の 32bit だけが違う、上だけが違う、符号が違う
a = 0x100000001
b = 0x200000001
flag(10, 0, a < b)
flag(11, 0, a > b)
flag(12, 0, a == b)
flag(13, 0, a <= a)
flag(14, 0, neg < 1)
flag(15, 0, neg >= big)
flag(16, 0, a >= 0x100000002)
flag(17, 0, a - 1 == 0x100000000)

# 続けて計算する: 階乗、最大公約数、線形合同法
n = 1
f = 1
while n <= 20
  f *= n
  n += 1
end
show(0, f)
p1 = 1_000_000_007 * 600
p2 = 1_000_000_007 * 1001
while p2 != 0
  t = p1 % p2
  p1 = p2
  p2 = t
end
show(1, p1)
s = 20261224
i = 0
loop do
  s = (s * 6364136 + 1442695040888963) & 0xFFFFFFFFFF
  show(i % 9, s)
  i += 1
  sleep_ms 8
end
