# 試作の検査 (Ruby コード): 変えられない書き方を、黙って別の意味にせず、行つきで断るか
require_relative "rb2msl"
CASES = {
  "Float の引数" => "#: (Float, Integer) -> Integer\ndef f(a, n)\n  n\nend\n",
  "配列" => "#: (Integer) -> Integer\ndef f(n)\n  a = [1, 2]\n  n\nend\n",
  "メソッド呼び出し" => "#: (Integer) -> Integer\ndef f(n)\n  n.abs\nend\n",
  "ブロック" => "#: (Integer) -> Integer\ndef f(n)\n  s = 0\n  n.times { |i| s += i }\n  s\nend\n",
  "整数を条件に" => "#: (Integer) -> Integer\ndef f(n)\n  n = 1 if n\n  n\nend\n",
  "入れる前に読む" => "#: (Integer) -> Integer\ndef f(n)\n  if n > 0\n    x = 1\n  end\n  x\nend\n",
  "小数の定数" => "#: (Integer) -> Integer\ndef f(n)\n  n * 1.5\nend\n",
  "64 bit を超える定数" => "#: (Integer) -> Integer\ndef f(n)\n  n + 9223372036854775808\nend\n",
  "途中の return" => "#: (Integer) -> Integer\ndef f(n)\n  return 0 if n < 0\n  n\nend\n",
  "文字列" => "#: (Integer) -> Integer\ndef f(n)\n  s = \"a\"\n  n\nend\n",
  "引数の数が違う" => "#: (Integer, Integer) -> Integer\ndef f(n)\n  n\nend\n",
}.freeze
bad = 0
CASES.each do |name, src|
  Rb2Msl.convert(src)
  bad += 1
  puts "NOT REFUSED: #{name}"
rescue Rb2Msl::Error => e
  puts "refused (#{name}): #{e.message}"
end
puts bad.zero? ? "ALL REFUSED (#{CASES.size})" : "FAILED"
exit(bad.zero? ? 0 : 1)
