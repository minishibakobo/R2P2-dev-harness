def period(n)
  if n == 1
    159
  elsif n == 2
    142
  elsif n == 3
    119
  elsif n == 4
    106
  elsif n == 5
    95
  elsif n == 6
    80
  elsif n == 7
    71
  elsif n == 8
    60
  elsif n == 9
    478
  elsif n == 10
    568
  elsif n == 11
    716
  elsif n == 12
    638
  elsif n == 13
    568
  elsif n == 14
    716
  elsif n == 15
    638
  else
    478
  end
end

def mel(s)
  if s == 0
    3
  elsif s == 2
    5
  elsif s == 4
    6
  elsif s == 6
    5
  elsif s == 8
    4
  elsif s == 10
    5
  elsif s == 12
    3
  elsif s == 16
    2
  elsif s == 18
    3
  elsif s == 20
    5
  elsif s == 22
    3
  elsif s == 24
    2
  elsif s == 28
    1
  elsif s == 30
    2
  elsif s == 32
    2
  elsif s == 34
    3
  elsif s == 36
    4
  elsif s == 38
    5
  elsif s == 40
    7
  elsif s == 42
    6
  elsif s == 44
    5
  elsif s == 46
    4
  elsif s == 48
    1
  elsif s == 50
    4
  elsif s == 52
    6
  elsif s == 54
    4
  elsif s == 56
    5
  elsif s == 58
    6
  elsif s == 60
    8
  elsif s == 64
    5
  elsif s == 66
    7
  elsif s == 68
    5
  elsif s == 70
    3
  elsif s == 72
    2
  elsif s == 74
    3
  elsif s == 76
    5
  elsif s == 78
    4
  elsif s == 80
    3
  elsif s == 82
    2
  elsif s == 84
    3
  elsif s == 86
    7
  elsif s == 88
    8
  elsif s == 90
    7
  elsif s == 92
    5
  elsif s == 96
    4
  elsif s == 98
    6
  elsif s == 100
    4
  elsif s == 102
    1
  elsif s == 104
    2
  elsif s == 106
    4
  elsif s == 108
    6
  elsif s == 109
    7
  elsif s == 110
    6
  elsif s == 112
    5
  elsif s == 114
    3
  elsif s == 116
    6
  elsif s == 118
    8
  elsif s == 120
    6
  elsif s == 122
    5
  elsif s == 124
    3
  else
    0
  end
end

def col(n)
  if n < 3
    1
  elsif n < 5
    3
  elsif n < 7
    5
  else
    7
  end
end

def cell(r, o, n, blank, mark)
  unless o == n
    LCD.put(col(o), r, blank) unless o == 0
    LCD.put(col(n), r, mark) unless n == 0
  end
end

def word(x, y, a, b, c, d, e)
  one = 1
  LCD.put(x, y, a)
  x = x + one
  LCD.put(x, y, b)
  x = x + one
  LCD.put(x, y, c)
  x = x + one
  LCD.put(x, y, d)
  x = x + one
  LCD.put(x, y, e)
end

def bcd(x, y, v)
  word(x, y, 48 + ((v >> 12) & 15), 48 + ((v >> 8) & 15), 48 + ((v >> 4) & 15), 48 + (v & 15), 32)
end

def up(v)
  one = 1
  v = v + one
  if (v & 15) == 10
    v = 6 + v
    if (v & 240) == 160
      v = 96 + v
      if (v & 3840) == 2560
        v = 1536 + v
        v = v & 4095 if (v >> 12) == 10
      end
    end
  end
  v
end

def scroll(n)
  unless @q7 == 0
    @cb = 0
    bcd(11, 4, 0)
    word(11, 6, 77, 73, 83, 83, 32)
  end
  cell(0, @q0, n, 32, 111)
  cell(1, @q1, @q0, 32, 111)
  cell(2, @q2, @q1, 32, 111)
  cell(3, @q3, @q2, 32, 111)
  cell(4, @q4, @q3, 32, 111)
  cell(5, @q5, @q4, 32, 111)
  cell(6, @q6, @q5, 32, 111)
  cell(7, @q7, @q6, 45, 79)
  @q7 = @q6
  @q6 = @q5
  @q5 = @q4
  @q4 = @q3
  @q3 = @q2
  @q2 = @q1
  @q1 = @q0
  @q0 = n
end

def judge(psg, sub, w)
  h = 0
  unless @q7 == 0
    c = col(@q7)
    m = 8
    m = 1 if c == 1
    m = 2 if c == 3
    m = 4 if c == 5
    if (w & m) == m
      if (@v & m) == 0
        @q7 = 0
        LCD.put(c, 7, 45)
        h = 2
        h = 1 if sub < 3
      end
    end
  end
  if h == 0
    if 2 < sub
      unless @q6 == 0
        c = col(@q6)
        m = 8
        m = 1 if c == 1
        m = 2 if c == 3
        m = 4 if c == 5
        if (w & m) == m
          if (@v & m) == 0
            @q6 = 0
            LCD.put(c, 6, 32)
            h = 2
            h = 1 if sub == 5
          end
        end
      end
    end
  end
  unless h == 0
    psg.send_reg(10, 16)
    psg.send_reg(13, 0)
    if h == 1
      word(11, 6, 71, 82, 69, 65, 84)
      @sc = up(@sc)
    else
      word(11, 6, 71, 79, 79, 68, 32)
    end
    @sc = up(@sc)
    bcd(11, 1, @sc)
    @cb = up(@cb)
    bcd(11, 4, @cb)
  end
  @v = w
end

word(11, 0, 83, 67, 79, 82, 69)
word(11, 3, 67, 79, 77, 66, 79)
LCD.put(1, 8, 60)
LCD.put(3, 8, 62)
LCD.put(5, 8, 66)
LCD.put(7, 8, 65)
LCD.put(1, 7, 45)
LCD.put(3, 7, 45)
LCD.put(5, 7, 45)
LCD.put(7, 7, 45)
one = 1
st = 0
while st < 9
  LCD.put(9, st, 124)
  st = st + one
end

psg = PSG::Driver.new(:pwm, left: 0, right: 1)
psg.mute(0, 0)
psg.mute(1, 0)
psg.mute(2, 0)
psg.send_reg(7, 28)
psg.send_reg(6, 8)
psg.send_reg(11, 44)
psg.send_reg(12, 1)
sleep_ms 4

k0 = GPIO.new(6, GPIO::IN)
k1 = GPIO.new(7, GPIO::IN)
k2 = GPIO.new(1, GPIO::IN)
k3 = GPIO.new(0, GPIO::IN)
sleep_ms 4

@sc = 0
@cb = 0
bcd(11, 1, 0)
bcd(11, 4, 0)
song = 0
t = 20

while true
  word(1, 2, 60, 32, 62, 32, 32)
  word(1, 5, 66, 32, 32, 32, 32)
  word(1, 6, 65, 58, 71, 79, 32)
  go = 0
  pw = 15
  draw = 1
  while go == 0
    if draw == 1
      word(1, 1, 83, 79, 78, 71, 49 + (song >> 6))
      if t == 20
        word(1, 4, 78, 79, 82, 77, 32)
      else
        word(1, 4, 70, 65, 83, 84, 32)
      end
      draw = 0
    end
    w = k0.read
    w = 2 + w if k1.read == 1
    w = 4 + w if k2.read == 1
    w = 8 + w if k3.read == 1
    if (w & 1) == 1
      unless song == 0
        song = 0
        draw = 1
      end
    end
    if (w & 2) == 2
      if song == 0
        song = 64
        draw = 1
      end
    end
    if (w & 4) == 4
      if (pw & 4) == 0
        if t == 20
          t = 16
        else
          t = 20
        end
        draw = 1
      end
    end
    if (w & 8) == 8
      go = 1 if (pw & 8) == 0
    end
    pw = w
    sleep_ms 20
  end

  st = 1
  while st < 7
    word(1, st, 32, 32, 32, 32, 32)
    st = st + one
  end
  word(11, 6, 32, 32, 32, 32, 32)
  @q0 = 0
  @q1 = 0
  @q2 = 0
  @q3 = 0
  @q4 = 0
  @q5 = 0
  @q6 = 0
  @q7 = 0
  @v = 15
  @sc = 0
  @cb = 0
  bcd(11, 1, 0)
  bcd(11, 4, 0)

  st = 0
  sub = 0
  gate = 2
  while st < 136
    if sub == 0
      s = (57 + st) & 63
      n = 0
      n = mel((st & 63) + song) if st < 128
      scroll(n)
      n = 0
      n = mel(s + song) if 6 < st
      if n == 0
        gate = gate + one
        psg.send_reg(8, 0) if gate == 2
      else
        p = period(n)
        psg.send_reg(0, p & 255)
        psg.send_reg(1, p >> 8)
        psg.send_reg(8, 12)
        gate = 0
      end
      p = s & 3
      if p == 0
        p = period(9 + (s >> 4) + (song >> 4))
        psg.send_reg(2, p & 255)
        psg.send_reg(3, p >> 8)
        psg.send_reg(9, 10)
      elsif p == 2
        psg.send_reg(9, 0)
      end
    end

    w = k0.read
    w = 2 + w if k1.read == 1
    w = 4 + w if k2.read == 1
    w = 8 + w if k3.read == 1
    judge(psg, sub, w)

    sleep_ms t
    sub = sub + one
    if sub == 6
      sub = 0
      st = st + one
    end
  end
  psg.send_reg(8, 0)
  psg.send_reg(9, 0)
end
