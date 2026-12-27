# 文字列とハッシュ: 数でない仕事。群れにならない
words = %w[ruby mruby pico perl apple fpga metal each while block]
count = {}
s = 0
while s < STEPS
  w = words[s % 10] + (s % 7).to_s
  count[w] = (count[w] || 0) + 1
  s += 1
end
puts count.keys.sort.join(" "), count.values.sort.join(" ")
