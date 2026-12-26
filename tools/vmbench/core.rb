# 同じ物を、mruby コア (シミュレーション、記憶の待ち無し) で測る: bundle exec ruby tools/vmbench/core.rb
$:.unshift "."; require_relative "../fpga/v2/core_accept"; require_relative "styles"; include FpgaV2
CoreSim.sim_bin; Build.booted(heap_size: CoreSim::HEAP)
STY.keys.map{|k| [k,Thread.new{ [20,120].map{|n| CoreSim.free_run([Build.compile_source(prog(k,1,n))],"tmp/work/vmbench/f_#{k}_#{n}",max:20_000_000)}}]}.each{|k,t| a,b=t.value; puts "FPGA %-11s %7.1f insns %7.1f cycles  %s"%[k,(b.insns-a.insns)/1600.0,(b.cycles-a.cycles)/1600.0,b.how]}
