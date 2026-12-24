# rite_core の表の検査: メソッド、名前、レジスタ、枠、クラス、object、ivar を、普通のゲームより多く使い、結果を画面に出して host と比べる
# (使った数は rake fpga:rite:check が出す。上限は fpga/rtl/rite_core.sv の「表の大きさ」)
class Shape0
  def initialize(px, py)
    @px = px
    @py = py
    @tag0 = px * 10 + py
  end

  def area0
    @px * @py + 0
  end

  def tag
    @tag0
  end
end

class Shape1
  def initialize(px, py)
    @px = px
    @py = py
    @tag1 = px * 10 + py
  end

  def area1
    @px * @py + 1
  end

  def tag
    @tag1
  end
end

class Shape2
  def initialize(px, py)
    @px = px
    @py = py
    @tag2 = px * 10 + py
  end

  def area2
    @px * @py + 2
  end

  def tag
    @tag2
  end
end

class Shape3
  def initialize(px, py)
    @px = px
    @py = py
    @tag3 = px * 10 + py
  end

  def area3
    @px * @py + 3
  end

  def tag
    @tag3
  end
end

class Shape4
  def initialize(px, py)
    @px = px
    @py = py
    @tag4 = px * 10 + py
  end

  def area4
    @px * @py + 4
  end

  def tag
    @tag4
  end
end

class Shape5
  def initialize(px, py)
    @px = px
    @py = py
    @tag5 = px * 10 + py
  end

  def area5
    @px * @py + 5
  end

  def tag
    @tag5
  end
end

def depth(n)
  return 0 if n == 0
  1 + depth(n - 1)
end

def out(x, y, v)
  LCD.put(x, y, v & 255)
end

def step0(value0)
  value0 * 2 + 0
end

def step1(value1)
  value1 * 3 + 1
end

def step2(value2)
  value2 * 4 + 2
end

def step3(value3)
  value3 * 5 + 3
end

def step4(value4)
  value4 * 6 + 4
end

def step5(value5)
  value5 * 7 + 5
end

def step6(value6)
  value6 * 8 + 6
end

def step7(value7)
  value7 * 9 + 7
end

def step8(value8)
  value8 * 10 + 8
end

def step9(value9)
  value9 * 11 + 9
end

# top-level の局所変数を 45 個
var0 = 3
var1 = 10
var2 = 17
var3 = 24
var4 = 31
var5 = 38
var6 = 45
var7 = 52
var8 = 59
var9 = 66
var10 = 73
var11 = 80
var12 = 87
var13 = 94
var14 = 101
var15 = 108
var16 = 115
var17 = 122
var18 = 129
var19 = 136
var20 = 143
var21 = 150
var22 = 157
var23 = 164
var24 = 171
var25 = 178
var26 = 185
var27 = 192
var28 = 199
var29 = 206
var30 = 213
var31 = 220
var32 = 227
var33 = 234
var34 = 241
var35 = 248
var36 = 255
var37 = 262
var38 = 269
var39 = 276
var40 = 283
var41 = 290
var42 = 297
var43 = 304
var44 = 311
sleep_ms 4
out(0, 0, var0)
out(1, 0, var1)
out(2, 0, var2)
out(3, 0, var3)
out(4, 0, var4)
sleep_ms 4
out(5, 0, var5)
out(6, 0, var6)
out(7, 0, var7)
out(8, 0, var8)
out(9, 0, var9)
sleep_ms 4
out(10, 0, var10)
out(11, 0, var11)
out(12, 0, var12)
out(13, 0, var13)
out(14, 0, var14)
sleep_ms 4
out(15, 0, var15)
out(16, 0, var16)
out(17, 0, var17)
out(18, 0, var18)
out(19, 0, var19)
sleep_ms 4
out(0, 1, var20)
out(1, 1, var21)
out(2, 1, var22)
out(3, 1, var23)
out(4, 1, var24)
sleep_ms 4
out(5, 1, var25)
out(6, 1, var26)
out(7, 1, var27)
out(8, 1, var28)
out(9, 1, var29)
sleep_ms 4
out(10, 1, var30)
out(11, 1, var31)
out(12, 1, var32)
out(13, 1, var33)
out(14, 1, var34)
sleep_ms 4
out(15, 1, var35)
out(16, 1, var36)
out(17, 1, var37)
out(18, 1, var38)
out(19, 1, var39)
sleep_ms 4
out(0, 2, var40)
out(1, 2, var41)
out(2, 2, var42)
out(3, 2, var43)
out(4, 2, var44)
sleep_ms 4

# 枠を 11 段まで積む
out(0, 3, depth(10))
sleep_ms 4
out(0, 4, step0(var0))
out(1, 4, step1(var1))
out(2, 4, step2(var2))
sleep_ms 4
out(3, 4, step3(var3))
out(4, 4, step4(var4))
out(5, 4, step5(var5))
sleep_ms 4
out(6, 4, step6(var6))
out(7, 4, step7(var7))
out(8, 4, step8(var8))
sleep_ms 4
out(9, 4, step9(var9))
sleep_ms 4

# object を 30 個 (GC は無いので作った分だけ使う)
i = 0
while i < 5
  s = Shape0.new(i, 0 + 2)
  out(i, 5, s.area0)
  out(i + 5, 5, s.tag)
  i += 1
  sleep_ms 4
end
i = 0
while i < 5
  s = Shape1.new(i, 1 + 2)
  out(i, 5, s.area1)
  out(i + 5, 5, s.tag)
  i += 1
  sleep_ms 4
end
i = 0
while i < 5
  s = Shape2.new(i, 2 + 2)
  out(i, 5, s.area2)
  out(i + 5, 5, s.tag)
  i += 1
  sleep_ms 4
end
i = 0
while i < 5
  s = Shape3.new(i, 3 + 2)
  out(i, 5, s.area3)
  out(i + 5, 5, s.tag)
  i += 1
  sleep_ms 4
end
i = 0
while i < 5
  s = Shape4.new(i, 4 + 2)
  out(i, 5, s.area4)
  out(i + 5, 5, s.tag)
  i += 1
  sleep_ms 4
end
i = 0
while i < 5
  s = Shape5.new(i, 5 + 2)
  out(i, 5, s.area5)
  out(i + 5, 5, s.tag)
  i += 1
  sleep_ms 4
end
