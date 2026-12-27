# 3 個だけの each: 群れの支度の方が、仕事より大きいかもしれない
class Pad
  attr_reader :x
  def initialize(x, vx)
    @x = x
    @vx = vx
  end

  def step
    @x += @vx
    @vx = -@vx if @x < 0 || @x > 255
  end
end
pads = Array.new(3) { |i| Pad.new(i * 40, i + 1) }
s = 0
while s < STEPS
  pads.each { |p| p.step }
  s += 1
end
puts pads.map { |p| p.x }.join(",")
