# 時間切れ (timeslice) でだけ譲る task。走る命令が板の時刻を進め、tick の割り込みが切り替えを立てる (D100)
# C: none (test)
log = []
t = Task.new do
  begin
    i = 0
    i += 1 while true
  rescue ArgumentError => e
    log << [:rescue, e.message]
  ensure
    log << :ensure
  end
  log << :after
end
Task.new { sleep_ms 20; t.raise(ArgumentError, "stop") }
t.join
p log
order = []
# 計算は呼び出しの無いループにする (stack_test はフレームを積むたびに stack を移すので、ブロックを何万回も呼ぶと遅い)
a = Task.new { 3.times { |k| order << [:a, k]; i = 0; i += 1 while i < 20_000 } }
b = Task.new { 3.times { |k| order << [:b, k]; i = 0; i += 1 while i < 20_000 } }
a.join; b.join
p order
