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
  else
    638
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
        psg.send_reg(10, 16)
        psg.send_reg(13, 0)
        if sub < 3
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
    end
  end
  @v = w
end

@q0 = 0
@q1 = 0
@q2 = 0
@q3 = 0
@q4 = 0
@q5 = 0
@q6 = 0
@q7 = 0
@v = 0
@sc = 0
@cb = 0

word(11, 0, 83, 67, 79, 82, 69)
word(11, 3, 67, 79, 77, 66, 79)
bcd(11, 1, 0)
bcd(11, 4, 0)
LCD.put(1, 8, 60)
LCD.put(3, 8, 62)
LCD.put(5, 8, 66)
LCD.put(7, 8, 65)
LCD.put(1, 7, 45)
LCD.put(3, 7, 45)
LCD.put(5, 7, 45)
LCD.put(7, 7, 45)
one = 1
r = 0
while r < 9
  LCD.put(9, r, 124)
  r = r + one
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

s = 57
a = 0
sub = 0
gate = 2

while true
  if sub == 0
    scroll(mel(a))
    if @q7 == 0
      gate = gate + one
      psg.send_reg(8, 0) if gate == 2
    else
      p = period(@q7)
      psg.send_reg(0, p & 255)
      psg.send_reg(1, p >> 8)
      psg.send_reg(8, 12)
      gate = 0
    end
    b = s & 3
    if b == 0
      p = period(9 + (s >> 4))
      psg.send_reg(2, p & 255)
      psg.send_reg(3, p >> 8)
      psg.send_reg(9, 10)
    elsif b == 2
      psg.send_reg(9, 0)
    end
  end

  w = k0.read
  w = 2 + w if k1.read == 1
  w = 4 + w if k2.read == 1
  w = 8 + w if k3.read == 1
  judge(psg, sub, w)

  sleep_ms 20
  sub = sub + one
  if sub == 6
    sub = 0
    s = s + one
    s = 0 if s == 64
    a = a + one
    a = 0 if a == 64
  end
end
