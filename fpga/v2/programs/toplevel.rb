# main の特異メソッド (public、private、protected、define_method)、Kernel の module_function、Kernel の private のメソッドの可視性、BasicObject の定数
def t(n)
  r = begin; yield.inspect; rescue Exception => e; "#{e.class}: #{e.message}"; end
  puts "#{n}: #{r}"
end
t("itself") { 5.itself }
t("itself2") { Kernel.instance_method(:itself).class }
t("ascii") { ["abc".ascii_only?, "あ".ascii_only?, "".ascii_only?] }
t("Kernel.lambda") { Kernel.lambda { |x| x }.lambda? }
t("Kernel.lambda nb") { Kernel.lambda }
t("Kernel.lambda bad") { Kernel.lambda(&:foo).lambda? }
t("Kernel.lv") { zz = 1; Kernel.local_variables.include?(:zz) }
t("Kernel.gv") { $qq = 1; Kernel.global_variables.include?(:$qq) }
t("autoload pmd") { Kernel.private_method_defined?(:autoload) }
t("autoload? pmd") { Kernel.private_method_defined?(:autoload?) }
t("autoload md") { Kernel.method_defined?(:autoload) }
t("autoload") { autoload(:Zork, "zork") }
t("autoload?") { autoload?(:Zork) }
t("pat") { 5.__pat_values([1]) }
t("pat h") { {a: 1}.__pat_values([:a]) }
t("BO") { BasicObject.const_defined?(:BasicObject) }
t("BO2") { BasicObject::BasicObject }
t("BO3") { BasicObject.constants }
t("BO4") { class BasicObject; BasicObject; end }
t("main sm") { [:define_method, :public, :private, :protected, :inspect, :to_s].map { |m| singleton_class.method_defined?(m, false) } }
t("main smeths") { singleton_methods.map(&:to_s).sort }
private
def pm; 1; end
public
def pb; 2; end
t("priv") { 5.pm }
t("pub") { 5.pb }
t("dm") { define_method(:dmm) { 3 } }
t("dm2") { 5.dmm }
t("dm3") { Object.public_method_defined?(:dmm) }
t("private sym") { private :pb }
t("private sym2") { 5.pb }
t("protected") { protected(:pb) }
t("pub ary") { public([:pb, :pm]) }
t("pub2") { [5.pb, 5.pm] }
t("bad") { private 5 }
t("x.public") { Object.new.public }
