# 特異クラスの特異クラス: 元のクラスの特異メソッドが、物の特異クラスからも届く
class Foo; def self.x; :meta; end; end
class Bar < Foo; end
o = Foo.new
s = o.singleton_class
p((s.x rescue $!.class))
b = Bar.new
def b.y; :y; end
p((b.singleton_class.x rescue $!.class))
class << o
  def self.z; :z; end
end
p o.singleton_class.z
p s.singleton_class.superclass == Foo.singleton_class
p Foo.singleton_class.singleton_class.superclass == Object.singleton_class.singleton_class
m = Module.new { def self.q; :q; end }
p m.q, m.singleton_class.singleton_class.superclass == Module.singleton_class
module Mix; def mixed; :mixed; end; end
o.extend(Mix)
p o.mixed, o.singleton_class.singleton_class.superclass == Foo.singleton_class
c = o.clone
p c.mixed, (c.singleton_class.x rescue $!.class)
p s.class, s.instance_of?(Class), s.singleton_class.class
