# accept (rake fpga:v2:accept) の正の出力を取る host の picoruby。fpga-tools.rb の VM に、mruby の test の C の helper
# (fpga/v2/accept/host_gem) を足したもの。変換器と oracle は helper の無い fpga-tools.rb の VM を使う
#
# (rake fpga:v2:accept_picoruby が build/picoruby-accept に作る)
load File.expand_path("fpga-tools.rb", __dir__)
MRuby.targets["host"].gem File.expand_path("../fpga/v2/accept/host_gem", __dir__)
