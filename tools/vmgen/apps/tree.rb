# 木を作って数える: 確保と再帰。群れにならない
class Node
  attr_reader :left, :right
  def initialize(left, right)
    @left = left
    @right = right
  end

  def count = @left ? 1 + @left.count + @right.count : 1
end
def grow(d) = d == 0 ? Node.new(nil, nil) : Node.new(grow(d - 1), grow(d - 1))
t = 0
s = 0
while s < STEPS
  t += grow(7).count
  s += 1
end
puts t
