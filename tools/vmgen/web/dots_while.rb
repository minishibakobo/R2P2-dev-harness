# dots.rb と同じ計算を、物をやめて、欄ごとの配列を while で手回し (mruby ソースコード)。「速くしたければこう書く」の定石
screen = Array.new(76800, 0)
xs = []
ys = []
vxs = []
vys = []
ups = []
colors = []
r = 1
i = 0
while i < 12345678
  r = (r * 1103515245 + 12345) & 2147483647
  vx = ((r >> 12) % 97) - 48
  r = (r * 1103515245 + 12345) & 2147483647
  up = 120 + (r >> 12) % 161
  r = (r * 1103515245 + 12345) & 2147483647
  t = (r >> 12) % (up * 2 / 3) # もう何コマ飛んでいるか
  xs << 10240 + vx * t
  ys << 15359 - up * t + 3 * t * (t + 1) / 2
  vxs << vx
  vys << 3 * t - up
  ups << up
  colors << 1 + (up - 120) * 6 / 161
  i += 1
end
n = i
while true
  i = 0
  while i < n
    screen[(ys[i] >> 6) * 320 + (xs[i] >> 6)] = 0
    i += 1
  end
  i = 0
  while i < n
    x = xs[i]
    y = ys[i]
    vx = vxs[i]
    vy = vys[i] + 3
    x += vx
    y += vy
    if x < 0 || x > 20479
      vx = -vx
      vxs[i] = vx
      x += vx + vx
    end
    if y > 15359
      x = 10240
      y = 15359
      vy = -ups[i]
    end
    if y < 0
      y = 0
      vy = 0
    end
    xs[i] = x
    ys[i] = y
    vys[i] = vy
    i += 1
  end
  i = 0
  while i < n
    screen[(ys[i] >> 6) * 320 + (xs[i] >> 6)] = colors[i]
    i += 1
  end
  LCD.put(0, 0, 1)
end
