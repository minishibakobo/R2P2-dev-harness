# 長い String の列を iv でつなぎ、GC を生き残るかを見る (kernel.rb の「a long chain of Strings through instance variables survives GC」の、
# ヒープに収まる長さ、D188)。元の assert は作る間 GC を止めるが、ここでは止めない (GC の stress で、作りかけの列も辿らせる)
# C: none (test)
str_class = Class.new(String) { attr_accessor :nxt }
head = nil
i = 0
while i < 1000
  s = str_class.new("x")
  s.nxt = head
  head = s
  i += 1
end
s = nil
GC.start
n = 0
while head
  head = head.nxt
  n += 1
end
p n
