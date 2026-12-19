def digit(d)
  if d < 10
    48 + d
  else
    55 + d
  end
end

def put_count(n)
  LCD.put(0, 2, digit((n >> 12) & 15))
  LCD.put(1, 2, digit((n >> 8) & 15))
  LCD.put(2, 2, digit((n >> 4) & 15))
  LCD.put(3, 2, digit(n & 15))
end

def put_key(x, pin, ch)
  if pin.read == 1
    LCD.put(x, 4, ch)
  else
    LCD.put(x, 4, 46)
  end
end

LCD.put(0, 0, 82)
LCD.put(1, 0, 73)
LCD.put(2, 0, 84)
LCD.put(3, 0, 69)
LCD.put(4, 0, 32)
LCD.put(5, 0, 67)
LCD.put(6, 0, 79)
LCD.put(7, 0, 82)
LCD.put(8, 0, 69)

led = GPIO.new(28, GPIO::OUT)
a = GPIO.new(0, GPIO::IN)
sleep_ms 4
b = GPIO.new(1, GPIO::IN)
sel = GPIO.new(2, GPIO::IN)
start = GPIO.new(3, GPIO::IN)
up = GPIO.new(4, GPIO::IN)
sleep_ms 4
down = GPIO.new(5, GPIO::IN)
left = GPIO.new(6, GPIO::IN)
right = GPIO.new(7, GPIO::IN)
menu = GPIO.new(8, GPIO::IN)
sleep_ms 4
one = 1
@n = 0

loop do
  put_count(@n)
  put_key(0, a, 65)
  put_key(1, b, 66)
  put_key(2, sel, 115)
  put_key(3, start, 83)
  put_key(4, up, 85)
  put_key(5, down, 68)
  put_key(6, left, 76)
  put_key(7, right, 82)
  put_key(8, menu, 77)
  if a.read == 1
    led.write(0)
  else
    led.write(1)
  end
  @n = @n + one
  sleep_ms 20
end
