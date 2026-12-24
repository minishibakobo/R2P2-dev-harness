# 値段を測る負荷 (rake fpga:v2:cost、fpga:v2:mem): while と添字で書いたゲームの形。game_each.rb と同じ動き
class Mover
  attr_reader :x, :y
  attr_accessor :hp
  def initialize(x, y, dx, dy)
    @x = x; @y = y; @dx = dx; @dy = dy; @hp = 3
  end
  def step(w, h)
    @x += @dx
    @y += @dy
    @dx = 0 - @dx if @x < 0 || @x >= w
    @dy = 0 - @dy if @y < 0 || @y >= h
  end
end
enemies = []
i = 0
while i < 16
  enemies << Mover.new(i * 9 % 160, i * 7 % 144, i % 3 - 1, i % 2 + 1); i += 1
end
shots = []
i = 0
while i < 8
  shots << Mover.new(i * 20, 140, 0, -2); i += 1
end
score = 0
f = 0
while f < FRAMES
  i = 0
  while i < 16
    enemies[i].step(160, 144); i += 1
  end
  i = 0
  while i < 8
    s = shots[i]; s.step(160, 144)
    sx = s.x; sy = s.y
    j = 0
    while j < 16
      e = enemies[j]
      d = sx - e.x
      if d < 3 && d > -3
        d = sy - e.y
        if d < 3 && d > -3
          e.hp -= 1; score += 10
        end
      end
      j += 1
    end
    i += 1
  end
  f += 1
end
puts score
