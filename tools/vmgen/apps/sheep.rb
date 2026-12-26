# 羊の群れ: 状態で動きが変わる。定数、case、早い return、値を返すメソッド (群れになる)
WIDTH = 639
HEIGHT = 479
class Sheep
  attr_reader :x, :y, :state
  def initialize(x, y, dx, dy, state)
    @x = x
    @y = y
    @dx = dx
    @dy = dy
    @state = state
    @tired = 0
  end

  def outside? = @x < 0 || @x > WIDTH || @y < 0 || @y > HEIGHT
  def speed = @tired > 40 ? 1 : 3

  def turn
    @dx, @dy = -@dy, @dx
    nil
  end

  def step
    case @state
    when 0
      @tired -= 1
      @state = 1 if @tired < 1
      return
    when 1
      @x += @dx * speed
      @y += @dy * speed
      @tired += 1
    else
      @x += @dx
    end
    if outside?
      @x -= @dx * 4
      @y -= @dy * 4
      turn
    end
    @state = 0 if @tired > 90
  end
end
flock = Array.new(1000) { |i| Sheep.new(i * 13 % 640, i * 7 % 480, 1 - i % 3, i % 2, i % 3) }
map = Array.new(1200, 0)
s = 0
while s < STEPS
  flock.each { |a| a.step }
  flock.each { |a| map[(a.y >> 4) * 40 + (a.x >> 4)] += 1 if a.state == 0 }
  s += 1
end
t = 0
map.each { |c| t = (t * 31 + c) & 65535 }
flock.each { |a| t = (t * 31 + a.x * 3 + a.y) & 65535 }
puts t
