led = GPIO.new(28, GPIO::OUT)
button = GPIO.new(0, GPIO::IN)
loop do
  led.write(button.read)
  sleep_ms 20
end
