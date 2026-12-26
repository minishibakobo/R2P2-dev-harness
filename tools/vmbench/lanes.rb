# 32 本を横に並べた時、同じ事を同時にできる割合。種 (初めの値) だけ違う。
#  通訳: 全員が 1 命令ずつ進み、命令の種類ごとに順に実行する (種類の数だけ待つ)。 変換: 全員が同じ所にいる分だけ同時に進む (深い枠、小さい pc を先に)
$:.unshift "."; require_relative "../fpga/v2/core_accept"; require_relative "styles"; include FpgaV2
Build.booted(heap_size: CoreSim::HEAP); K=32
module Tr
  attr_accessor :tr
  def fetch
    i=super; @tr << (i.addr<<1 | (@f.irep >= @heap_start ? 1 : 0)) << @f.addr << r8(i.addr); i
  end
end
def trace(src)=Build.with_booted([Build.compile_source(src)],max_steps:4_000_000_000,heap_size:CoreSim::HEAP){|r| r.extend(Tr); r.tr=[]; r.run; r.tr.pack("N*")}.unpack("N*").each_slice(3).to_a
def interp(ts) = (n=ts.map(&:size).max; slots=0; n.times{|i| slots+=ts.filter_map{|t| t[i]&.[](2)}.uniq.size}; ts.sum(&:size).fdiv(slots*ts.size))
def comp(ts)
  at=[0]*ts.size; slots=0
  loop{ live=(0...ts.size).select{|l| at[l]<ts[l].size}; break if live.empty?
   d=live.map{|l| ts[l][at[l]][1]}.max; c=live.select{|l| ts[l][at[l]][1]==d}; pc=c.map{|l| ts[l][at[l]][0]}.min
   c.each{|l| at[l]+=1 if ts[l][at[l]][0]==pc}; slots+=1 }
  ts.sum(&:size).fdiv(slots*ts.size)
end
# 一番遅れている (進んだ命令の少ない) 物と同じ所にいる全員を進める
def lag(ts)
  at=[0]*ts.size; slots=0
  loop{ live=(0...ts.size).select{|l| at[l]<ts[l].size}; break if live.empty?
   l0=live.min_by{|l| at[l]}; k=ts[l0][at[l0]]; live.each{|l| x=ts[l][at[l]]; at[l]+=1 if x[0]==k[0]&&x[1]==k[1]}; slots+=1 }
  ts.sum(&:size).fdiv(slots*ts.size)
end
def best(ts)=[comp(ts),lag(ts)].max
q=Queue.new; STY.keys.each{|k| q<<k}; ks=(ARGV.empty? ? STY.keys : ARGV)
pids=ks.map{|k| fork{ steps= k=="map_new" ? 2 : 5
 base=trace(prog(k,1,0)).size
 ts=(1..K).map{|s| trace(prog(k,1000+s*37,steps))}
 app=ts.map{|t| t.select{|x| x[0].odd?}}
 puts "%-11s 命令/本 %7d (app %6d) | app だけ: 通訳 %4.0f%% 変換 %4.0f%% | ランタイムも mruby: 通訳 %4.0f%% 変換 %4.0f%%"%[k,ts.sum(&:size)/K,app.sum(&:size)/K,100*interp(app),100*best(app),100*interp(ts),100*best(ts)]}}
pids.each{Process.wait _1}
