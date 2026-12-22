# Errno の表の全部の行に届くこと (upstream の test は NOERROR と EPERM だけを見る)。
# host の OS で番号と文が変わる物 (EAGAIN ほか) は使わない
puts Errno.const_defined?("E2BIG"), Errno.const_defined?(:ENOENT), Errno.const_defined?(:NOPE)
puts Errno.constants.size
puts [:EQFULL, :ERFKILL, :EPERM, :NOPE].map { |n| Errno.constants.include?(n) }.inspect
puts Errno::ENOENT.inspect, Errno::E2BIG::Errno, Errno::EDOOFUS.inspect
[2, 7, 22, 32].each do |n|
  e = SystemCallError.new("x", n)
  puts "#{e.class} #{e.errno} #{e.message}"
end
puts SystemCallError.new(2).class, Errno::ENOENT.new.message
begin
  Errno::NOPE
rescue NameError => e
  puts e.message
end
begin
  SystemCallError._sys_fail(2)
rescue Errno::ENOENT => e
  puts e.inspect
end
