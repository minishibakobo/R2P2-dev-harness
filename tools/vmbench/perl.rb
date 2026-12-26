# Perl を mruby コア (シミュレーション) で走らせる。pl_*: PC で Ruby にした物、onboard_*: 変換器ごと回路で走らせて、出る Ruby を PC の物と比べる
# MRUBY_PL=<mruby_pl の checkout> bundle exec ruby tools/vmbench/perl.rb
$:.unshift "."; require_relative "../fpga/v2/core_accept"; include FpgaV2; require "open3"
P=ENV.fetch("MRUBY_PL"); $:.unshift "#{P}/lib"; require "ppism"
parts=File.read("#{P}/lib/ppism.rb").scan(/require_relative "(ppism\/[^"]+)"/).flatten.reject{|x| x.include?("racc")}
LIB=parts.map{|x| File.read("#{P}/lib/#{x}.rb",encoding:"UTF-8").gsub(/^\s*require(_relative)? .*$/,"").gsub("Kernel.print(s)","$stdout.print(s)")}
RT=parts.zip(LIB).select{|n,_| n=~/runtime|errors|names/}.map(&:last)
CoreSim.sim_bin; Build.booted(heap_size: CoreSim::HEAP)
HOST="build/picoruby-fpga/host/bin/picoruby"
require "fileutils"; FileUtils.mkdir_p "tmp/work/vmbench"
def go(name,src,want,max=60_000_000)
  f="tmp/work/vmbench/#{name}.rb"; File.write(f,src); h,=Open3.capture2e(HOST,f)
  mrb=Build.compile([f]); r=CoreSim.free_run([mrb],"tmp/work/vmbench/#{name}",max: max)
  "%-22s .mrb %6d B  host %s  core %s  %d insns %d cycles (%.2f s @33.55MHz) %s"%[name,mrb.bytesize,h.b==want.b,r.console.b==want.b,r.insns,r.cycles,r.cycles/33.55e6,r.how[0,60]]+((r.console.b==want.b)? "" : "\n   core: #{r.console[0,300].inspect}\n   host: #{h[0,300].inspect}")
end
jobs=%w[hello fizzbuzz closure_counter fib strings].map{|k| pl="#{P}/test/fixtures/#{k}.pl"; w,=Open3.capture2e("perl",pl); ["pl_#{k}",(RT+[Ppism.to_ruby(File.read(pl))]).join("\n"),w]}
%w[hello fizzbuzz fib].each{|k| s=File.read("#{P}/test/fixtures/#{k}.pl",encoding:"UTF-8"); jobs<<["onboard_#{k}",(LIB+[File.read("#{P}/lib/ppism.rb",encoding:"UTF-8").gsub(/^\s*require_relative .*$/,""),"puts Ppism.to_ruby(#{s.dump})"]).join("\n"),Ppism.to_ruby(s)]}
jobs.map{|a| Thread.new{ go(*a) rescue "#{a[0]}: #{$!.class} #{$!.message[0,300]}"}}.each{puts _1.value}
