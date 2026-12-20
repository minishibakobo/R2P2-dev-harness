# picoruby-regexp: String のメソッドの mrblib の loop を、C の関数から呼ばれた所で回す (vm.c の mrb_exec_irep の cipush の道)
s = "a-b-c"
p s.send(:gsub, /-/) { |m| "+" }
p s.send(:sub, /b/) { |m| m.upcase }
p s.public_send(:gsub, /[abc]/, "a" => "1", "b" => "2")
r = []
s.send(:scan, /[a-z]/) { |m| r << m }
p r
p [s, "x-y"].map { |t| t.send(:gsub, /-/) { "_" } }
t = "q-r".dup
t.send(:gsub!, /-/) { $~[0] * 2 }
p t
p $~ && $~[0]
