def digit(d)
  if d < 10
    48 + d
  else
    55 + d
  end
end

def put_hex(n)
  LCD.put(0, 2, digit((n >> 12) & 15))
  LCD.put(1, 2, digit((n >> 8) & 15))
  LCD.put(2, 2, digit((n >> 4) & 15))
  LCD.put(3, 2, digit(n & 15))
end

def set_period(psg, t)
  psg.send_reg(0, t & 255)
  psg.send_reg(1, (t >> 8) & 15)
  put_hex(t)
end

LCD.put(0, 0, 80)
LCD.put(1, 0, 83)
LCD.put(2, 0, 71)
LCD.put(3, 0, 32)
LCD.put(4, 0, 84)
LCD.put(5, 0, 79)
LCD.put(6, 0, 78)
LCD.put(7, 0, 69)

psg = PSG::Driver.new(:pwm, left: 0, right: 1)
psg.mute(0, 0)
psg.send_reg(8, 15)
sleep_ms 4

led = GPIO.new(28, GPIO::OUT)
a = GPIO.new(0, GPIO::IN)
b = GPIO.new(1, GPIO::IN)
sleep_ms 4
one = 1
@period = 0

loop do
  if a.read == 1
    want = 107
  elsif b.read == 1
    want = 190
  else
    want = 142
  end
  unless want == @period
    @period = want
    set_period(psg, want)
  end
  if a.read == 1
    led.write(0)
  else
    led.write(1)
  end
  sleep_ms 20
end
