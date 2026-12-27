# ホストで使う物を作る build_config (rakelib/test.rake)。MRUBY_ROOT は vendor/picoruby の Rakefile が定義する。
#
#   picoruby-test  picotest を回す VM。upstream の build_config を読み込み、ハーネスの gem を足す。
#                  upstream の内容は複製しない (複製すると upstream の変更に追従できず、静かに古くなる)
#   mrbc           板へ送る .mrb を作る。板の VM は MRB_INT32 なので、整数の幅を合わせる

load "#{MRUBY_ROOT}/build_config/picoruby-test.rb"

MRuby.targets.fetch("picoruby-test").instance_eval do
  Dir[File.expand_path("../gems/*/mrbgem.rake", __dir__)].sort.each { |path| gem gemdir: File.dirname(path) }
end

MRuby::Build.new("mrbc") do |conf|
  conf.toolchain :gcc
  conf.cc.defines << "MRB_INT32"
  conf.build_mrbc_exec
  conf.disable_libmruby
end
