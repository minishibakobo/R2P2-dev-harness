# 長い String の列を iv でつなぎ、GC を生き残るかを見る (kernel.rb の「a long chain of Strings through instance variables survives GC」の、
# ヒープに収まる長さ、D188)
# C: none (test)
str_class = Class.new(String) { attr_accessor :nxt }
head = nil
i = 0
GC.disable
begin
  while i < 1000
    s = str_class.new("x")
    s.nxt = head
    head = s
    i += 1
  end
ensure
  GC.enable
end
s = nil
GC.start
n = 0
while head
  head = head.nxt
  n += 1
end
p n
