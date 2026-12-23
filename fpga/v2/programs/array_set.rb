# Array の集合の演算 (mruby-array-ext の ary_memb): 8 個を超えると khash の set を使う。
# 結果のほかに、要素の hash と eql? を呼ぶ回数も C と同じになる (bucket の辿り方が同じなら同じ)
class SetElem
  attr_reader :v
  def initialize(v)
    @v = v
  end

  def hash
    $hash_calls += 1
    $on_hash.call(self) if $on_hash
    @v.hash
  end

  def eql?(o)
    $eql_calls += 1
    o.is_a?(SetElem) && @v == o.v
  end
end

$on_hash = nil
ops = {
  "-" => ->(a, b) { a - b }, "|" => ->(a, b) { a | b }, "&" => ->(a, b) { a & b },
  "difference" => ->(a, b) { a.difference(b, b) }, "union" => ->(a, b) { a.union(b, a) },
  "intersection" => ->(a, b) { a.intersection(b, a, b) }, "intersect?" => ->(a, b) { a.intersect?(b) },
  "uniq" => ->(a, b) { a.uniq }, "uniq!" => ->(a, b) { a.dup.uniq! }
}
[4, 8, 9, 15, 40].each do |n|
  a = Array.new(n) { |i| SetElem.new(i % (n / 2 + 1)) }
  b = Array.new(n) { |i| SetElem.new(i + n / 4) }
  ops.each do |name, op|
    $hash_calls = $eql_calls = 0
    r = op.call(a, b)
    r = r.map { |e| e.v } if r.is_a?(Array)
    puts "#{n} #{name} hash=#{$hash_calls} eql=#{$eql_calls} #{r.inspect}"
  end
end

# 整数、文字列、混ざった型、凍った配列
a = (0...50).map { |i| i * 7 % 23 }
b = (0...30).map { |i| (i * 3).to_s } + [1, 2.0, nil, :a, [1, 2], 5]
p a.uniq, (a | b), (a & b), (a - b.freeze), (b & b.reverse), [1.0, 1].cycle.first(12).uniq

# 途中の例外で抜けた後も、同じ演算ができる
$hash_calls = 0
$on_hash = ->(e) { raise "stop at #{e.v}" if e.v == 7 }
c = Array.new(12) { |i| SetElem.new(i) }
d = Array.new(12) { |i| SetElem.new(i + 3) }
ops.each do |name, op|
  begin
    op.call(c, d)
    puts "#{name} no raise"
  rescue => e
    puts "#{name} #{e.message}"
  end
end

# hash の中で引数と受け手を空にしても、写しが鍵を生かす
ops.each do |name, op|
  x = Array.new(12) { |i| SetElem.new(i) }
  y = Array.new(12) { |i| SetElem.new(i + 3) }
  $on_hash = ->(e) { (x.clear; y.clear; GC.start) if e.v == 5 }
  r = op.call(x, y)
  r = r.map { |e| e.v } if r.is_a?(Array)
  puts "#{name} #{r.inspect}"
end
