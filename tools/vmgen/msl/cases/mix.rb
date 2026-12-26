# 試作の検査用の関数 (mruby ソースコードとしても Ruby コードとしても同じ意味)
module Mix
  # 割り算と余り (負の数は床の方へ)、動くシフト、unless、until、elsif、&& || !
  #: (Integer, Integer, Integer) -> Integer
  def self.mix(a, b, n)
    acc = a
    i = 0
    until i >= (n & 31)
      q = acc / (b | 1)
      m = acc % ((b & 0xFF) - 100)
      if q > 1000 && !(m == 0)
        acc = q - m
      elsif q < -1000 || m < -50
        acc = (q ^ m) + i
      else
        acc = acc * 3 + (b >> (i & 7))
      end
      acc = -acc unless acc > -5
      i += 1
    end
    acc << (n & 3)
  end

  # 64 bit をあふれる (CRuby は多倍長、mruby は RangeError か多倍長)。GPU は trap を立てて CPU に返す
  #: (Integer, Integer) -> Integer
  def self.lcg(seed, n)
    s = seed
    i = 0
    while i < n
      s = s * 6364136223846793005 + 1442695040888963407
      i += 1
    end
    s
  end

  # 動くシフトの幅が 0〜63 の外、0 で割る
  #: (Integer, Integer) -> Integer
  def self.edge(a, b)
    (a << b) + (a >> b) + a / b + a % b
  end
end
