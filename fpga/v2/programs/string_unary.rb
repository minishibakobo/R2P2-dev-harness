# String#+@ / #-@ / #dedup (mruby-string-ext の str_uplus と str_uminus): 凍った物と凍っていない物、String の subclass
a = "abc"
p((+a).equal?(a))
f = "xyz".freeze
b = +f
p [b, b.frozen?, b.equal?(f)]
b << "!"
p b
c = -a
p [c, c.frozen?, c.equal?(a), a.frozen?]
p((-f).equal?(f))
d = a.dedup
p [d.frozen?, d.equal?(a)]
class MyStr < String; end
m = MyStr.new("m").freeze
p [(+m).class, (-MyStr.new("n")).class]
