# 同じ計算の 5 通りの書き方を、C の VM と AOT で測る。PICORUBY=<build_config.rb で作った picoruby> ruby tools/vmbench/cpu.rb (ほかの物を走らせずに)
# 粒 1 個を 1 歩進める値段。CPU: 命令 (callgrind) と時間、AOT: 時間
require_relative "styles"; require "open3"; B="tmp/work/vmbench"; PR=ENV.fetch("PICORUBY"); require "fileutils"; FileUtils.mkdir_p "#{B}/s"; SP="vendor/spinel/bin/spinel"
now=->{Process.clock_gettime(Process::CLOCK_MONOTONIC)}
wall=->(*c){ 5.times.map{t=now[]; o,s=Open3.capture2e(*c); raise o[0,300] unless s.success?; [now[]-t,o] }.min_by(&:first) }
ir=->(f,n){ out="#{B}/cg.#{File.basename(f)}"; o,=Open3.capture2e("valgrind","--tool=callgrind","--callgrind-out-file=#{out}",PR,f); o[/Collected : (\d+)/,1].to_i }
STY.keys.map{|k| Thread.new{ a,b=[200,1200].map{|n| f="#{B}/s/cg_#{k}_#{n}.rb"; File.write(f,prog(k,1,n)); ir[f,n]}; [k,(b-a)/16000.0]}}.map(&:value).each{|k,v| puts "IR %-11s %8.1f"%[k,v]}
STY.keys.each{|k| f=[2000,22000].map{|n| p="#{B}/s/w_#{k}_#{n}.rb"; File.write(p,prog(k,1,n)); p}; x=f.map{|p| wall[PR,p]}; print "WALL %-11s C-VM %7.1f ns "%[k,(x[1][0]-x[0][0])*1e9/(16*20000)]
 g=[2000000,22000000].map{|n| p="#{B}/s/a_#{k}_#{n}.rb"; File.write(p,prog(k,1,n)); o,s=Open3.capture2e(SP,p,"-o",p.sub(".rb",".bin"),"-O","3"); s.success? ? p.sub(".rb",".bin") : (puts "AOT #{o[0,200]}"; nil)}
 if g.all? then y=g.map{|p| wall["./"+p]}; puts "AOT %6.2f ns"%((y[1][0]-y[0][0])*1e9/(16*20000000)) end}
