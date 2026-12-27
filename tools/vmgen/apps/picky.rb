# 当たった物を配列へ集める each: 配列が伸びるので、群れにできない
class Shot
  attr_reader :x
  def initialize(x)
    @x = x
  end
end
shots = Array.new(256) { |i| Shot.new(i * 37 % 256) }
hits = nil
s = 0
while s < STEPS
  hits = []
  shots.each { |a| hits << a if a.x > 200 }
  s += 1
end
puts hits.size
