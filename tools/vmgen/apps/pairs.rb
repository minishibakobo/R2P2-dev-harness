# 全部の組を比べる: each の中の each。ほかの物を見るので、群れにならない
class Body
  attr_reader :x
  attr_accessor :near
  def initialize(x)
    @x = x
    @near = 0
  end
end
bodies = Array.new(32) { |i| Body.new(i * 97 % 256) }
s = 0
while s < STEPS
  bodies.each do |a|
    bodies.each do |b|
      d = a.x - b.x
      a.near += 1 if d > -9 && d < 9
    end
  end
  s += 1
end
puts bodies.map { |b| b.near }.join(",")
