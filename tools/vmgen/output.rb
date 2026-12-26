# 普通の build (検査用の細工の無い VM) の出力が、参照と同じか (Ruby コード): ruby tools/vmgen/output.rb [<プログラム.rb> ...]。無ければ programs の全部
require_relative "build"
module VmGen
  S = FpgaV2::CoreSim unless const_defined?(:S, false)
  def self.outputs(file, dir)
    mrb = FpgaV2::Build.compile_source(File.read(file))
    FileUtils.mkdir_p dir
    want = FpgaV2::Build.with_booted([mrb], max_steps: 0, heap_size: S::HEAP) do |r|
      S.write_state(r, dir)
      r.max = 60_000_000
      r.run
      r.console.b
    rescue FpgaV2::Ref::Error => e
      raise unless e.message.start_with?("step limit")
      nil
    end
    got, err, = Open3.capture3("timeout", "20", File.join(OUT, "vm"), "#{dir}/start.hex", "#{dir}/dev.txt")
    return "too long for the reference" unless want
    got.b == want ? "same" : "differs (#{err.lines.last&.chomp})"
  end
end
if $PROGRAM_NAME == __FILE__
  VmGen.build
  files = ARGV.empty? ? Dir[File.join(VmGen::S::ROOT, "fpga/v2/programs/*.rb")] : ARGV
  $stdout.sync = true
  pids = Array.new(4) { |k| files.each_slice(4).filter_map { |s| s[k] } }.reject(&:empty?).each_with_index.map do |mine, k|
    fork { exit!(mine.map { |f| VmGen.outputs(f, "tmp/work/vmgen/out_#{k}").tap { |r| puts "#{File.basename(f, '.rb')}: #{r}" } }.none? { |r| r.start_with?("differs") }) }
  end
  exit(pids.map { |pid| Process.wait(pid); $?.success? }.all?)
end
