# 引数の受け方: Array#[] / []= / push の引数の数と frozen、*rest のメソッドと Proc (vm.c の vm_op_enter)
# C: none (test)
p [].method(:[]).arity, [].method(:[]=).arity, [].method(:push).arity, [].method(:push).parameters, [].method(:[]).parameters, [].method(:first).arity
def t; yield; rescue => e; p [e.class, e.message, e.backtrace&.size]; end
a = [1]
t { a.[]() }; t { a.[](1,2,3) }; t { a.[]=(1) }; t { a.[]=(1,2,3,4) }; t { a.freeze.push(1) }; t { a.push }
b = [1]; p b.push, b.push(2), b.push(3, 4), b.push(nil), b.push(*[5, 6]), b.append(7), b.send(:push, 8), b.method(:push).call(9), b.public_send(:[], 0, 2)
p b, b.slice(1, 2), b.slice(0)
def r(a, b = 5, *c, &d) = [a, b, c, d&.call]
p r(1), r(1, 2), r(1, 2, 3), r(1, 2, 3, 4) { 9 }, r(*(1..20)) { 8 }
def s(*z, k: 1) = [z, k]
p s, s(1), s(1, k: 2), s({ k: 3 })
def u(*z) = z
p u, u(1), u(1, 2), u(a: 1), u(1, "b" => 2), u(*(1..16)), u([1, 2]), u(nil)
pr = proc { |x, *y| [x, y] }; p pr.call(1), pr.call([1, 2, 3]), pr.call(1, 2, 3), lambda { |x, *y| [x, y] }.call(1, 2, 3)
