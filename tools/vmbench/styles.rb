# 同じ計算 (粒 16 個が 0..1023 で跳ね返る) を 5 通りの書き方で。答えは全部同じ。SEED と STEPS を埋める
HEAD=<<'R'
r = SEED
px = []
pv = []
i = 0
while i < 16
  r = (r * 1103 + 12345) & 65535
  px << (r & 1023)
  r = (r * 1103 + 12345) & 65535
  pv << ((r >> 4) & 127) - 63
  i += 1
end
R
STY={
"each_obj"=>["class P\n attr_accessor :x, :v\n def initialize(x, v)\n  @x = x\n  @v = v\n end\nend\n","ps = []\ni = 0\nwhile i < 16\n  ps << P.new(px[i], pv[i])\n  i += 1\nend\n",
"ps.each do |p|\n    n = p.x + p.v\n    if n < 0 || n > 1023\n      p.v = -p.v\n      n = p.x + p.v\n    end\n    p.x = n\n  end\n","t = 0\nps.each { |p| t = (t * 31 + p.x) & 65535 }\n"],
"method"=>["class P\n attr_reader :x\n def initialize(x, v)\n  @x = x\n  @v = v\n end\n def step\n  n = @x + @v\n  if n < 0 || n > 1023\n   @v = -@v\n   n = @x + @v\n  end\n  @x = n\n end\nend\n","ps = []\ni = 0\nwhile i < 16\n  ps << P.new(px[i], pv[i])\n  i += 1\nend\n",
"ps.each { |p| p.step }\n","t = 0\nps.each { |p| t = (t * 31 + p.x) & 65535 }\n"],
"while_if"=>["","","i = 0\n  while i < 16\n    x = px[i]\n    v = pv[i]\n    n = x + v\n    if n < 0 || n > 1023\n      v = -v\n      pv[i] = v\n      n = x + v\n    end\n    px[i] = n\n    i += 1\n  end\n","t = 0\npx.each { |x| t = (t * 31 + x) & 65535 }\n"],
"branchless"=>["","","i = 0\n  while i < 16\n    x = px[i]\n    v = pv[i]\n    n = x + v\n    f = 1 - (((n >> 20) | ((1023 - n) >> 20)) & 2)\n    v = v * f\n    pv[i] = v\n    px[i] = x + v\n    i += 1\n  end\n","t = 0\npx.each { |x| t = (t * 31 + x) & 65535 }\n"],
"map_new"=>["","ps = px.zip(pv)\n","ps = ps.map do |x, v|\n    n = x + v\n    if n < 0 || n > 1023\n      [x - v, -v]\n    else\n      [n, v]\n    end\n  end\n","t = 0\nps.each { |x, v| t = (t * 31 + x) & 65535 }\n"]}
def prog(st,seed,steps)=(a,b,c,d=STY[st]; a+HEAD.sub("SEED",seed.to_s)+b+"s = 0\nwhile s < #{steps}\n  "+c+"  s += 1\nend\n"+d+"puts t\n")
# 動かした後に、毎コマする事 (描く代わり)。[物の側, 配列の側]
READS = {
  "動かすだけ" => ["", ""],
  "毎コマ 1 個を読む" => ["t = (t + ps[3].x) & 65535\n", "t = (t + px[3]) & 65535\n"],
  "毎コマ全部を読む" => ["ps.each { |p| t = (t * 31 + p.x) & 65535 }\n", "i = 0\n  while i < 16\n    t = (t * 31 + px[i]) & 65535\n    i += 1\n  end\n"],
  # 1,024 マスの画面に 1 個ずつ点を打ち、1 マス見て、消す
  "毎コマ全部を描いて消す" => ["ps.each { |p| screen[p.x] = 1 }\n  t = (t * 3 + screen[512]) & 65535\n  ps.each { |p| screen[p.x] = 0 }\n",
                    "i = 0\n  while i < 16\n    screen[px[i]] = 1\n    i += 1\n  end\n  t = (t * 3 + screen[512]) & 65535\n  i = 0\n  while i < 16\n    screen[px[i]] = 0\n    i += 1\n  end\n"]
}.freeze

def frame(style, steps, n, read)
  prog(style, 1, steps).sub("s = 0\n", "t = 0\nscreen = Array.new(1024, 0)\ns = 0\n").sub("  s += 1\nend\n") { "  #{read}#{$&}" }.sub("t = 0\nps.each", "ps.each").sub("t = 0\npx.each", "px.each").gsub("i < 16", "i < #{n}")
end
