# 粒 1 個の 1 歩 (tools/vmbench/styles.rb の P#step と同じ計算)。物の欄 x と v の、次の値
module Particle
  #: (Integer, Integer) -> Integer
  def self.next_v(x, v)
    n = x + v
    if n < 0 || n > 1023
      v = -v
    end
    v
  end

  #: (Integer, Integer) -> Integer
  def self.next_x(x, v)
    n = x + v
    if n < 0 || n > 1023
      n = x - v
    end
    n
  end
end
