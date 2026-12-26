# マイクロ命令から C の VM を作って build する (Ruby コード)。ruby tools/vmgen/build.rb [profile]
# profile を付けると、programs と tools/vmbench の書き方を走らせて、命令ごとによく通る行を数え、profile.tsv を書き直す
require "fileutils"
require "open3"
require_relative "c"
require_relative "flock_vm"
module VmGen
  OUT = ENV.fetch("VMGEN_OUT", File.join(FpgaV2::CoreSim::ROOT, "build/vmgen")) # VMGEN_OUT: 作業場所を分けて並べて進める時
  PROFILE = File.join(__dir__, "profile.tsv")
  FLAGS = %w[-O2 -fno-strict-aliasing -fwrapv -ffp-contract=off -DMEM_BYTES].freeze # -ffp-contract=off: 小数の掛け算と足し算を 1 度に丸めない (mruby と同じ答え)。MEM_BYTES: 記憶のバイトの並び (vm_body.h)
  module_function

  def put(file, text) = (File.write(file, text) unless File.file?(file) && File.read(file) == text)

  def cc(name, gen, *more, cc: ENV.fetch("CC", "cc"), flags: FLAGS)
    out = File.join(OUT, name)
    srcs = [gen, *Dir[File.join(__dir__, "*.{c,h}")]]
    return out if File.file?(out) && srcs.all? { |s| File.mtime(s) <= File.mtime(out) }
    o, st = Open3.capture2e(cc, "-std=gnu11", *flags, *more, "-I", __dir__, "-o", out, gen, File.join(__dir__, "main.c"))
    raise "cc failed:\n#{o[0, 4000]}" unless st.success?
    out
  end

  # 行は label で書く (手順が変わって番号がずれても使える)
  def profile(ucode)
    return {} unless File.file?(PROFILE)
    File.foreach(PROFILE, chomp: true).reject { |l| l.start_with?("#") }.each_with_object({}) do |l, h|
      op, at, n = l.split("\t")
      name, off = at.split("+")
      row = ucode.labels[name.to_sym] or next
      (h[FpgaV2::Ops::NUM.fetch(op)] ||= {})[row + off.to_i] = n.to_i
    end
  end

  # 群れにできる each を探すプログラム。VM は走らせる app に合わせて作るので、app の mruby ソースコードを VMGEN_HERD (glob) で渡す
  def herd_sources = Dir[ENV["VMGEN_HERD"].to_s].sort.map { |f| File.read(f) } + STY.keys.map { |k| prog(k, 1, 1) } + READS.values.product(%w[each_obj method]).map { |r, k| frame(k, 1, 16, r[0]) }

  # [普通の物, 参照の列と比べる物]
  def build
    FileUtils.mkdir_p OUT
    gen = File.join(OUT, "vm_gen.c")
    put(gen, C.new(profile(FpgaV2::CoreSim.ucode), herd: FlockVm.new(herd_sources)).source)
    [["vm"], ["vm_trace", "-DVM_TRACE"]].map { |name, *more| Thread.new { cc(name, gen, *more) } }.map(&:value)
  end

  def count(sources, dir)
    FileUtils.mkdir_p [OUT, dir]
    gen = File.join(OUT, "vm_count_gen.c")
    put(gen, C.new.source)
    bin = cc("vm_count", gen, "-DVM_COUNT")
    sum = Hash.new { |h, k| h[k] = Hash.new(0) }
    sources.each_slice((sources.size / 4.0).ceil).map.with_index { |part, k|
      r, w = IO.pipe
      pid = fork do
        r.close
        mine = Hash.new(0)
        part.each do |src|
          FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(src)], max_steps: 0, heap_size: FpgaV2::CoreSim::HEAP) { |ref| FpgaV2::CoreSim.write_state(ref, FileUtils.mkdir_p("#{dir}/#{k}")[0]) }
          _, e, = Open3.capture3(bin, "#{dir}/#{k}/start.hex", "#{dir}/#{k}/dev.txt")
          e.scan(/^row (\d+) (\d+) (\d+)/) { |a| op, row, n = a.map(&:to_i); mine[[op, row]] += n }
        end
        w << Marshal.dump(mine.to_a)
        w.close
        exit!(0)
      end
      w.close
      [pid, Thread.new { r.read }]
    }.each { |pid, t| Marshal.load(t.value).each { |(op, row), n| sum[op][row] += n }; Process.wait(pid) }
    u = FpgaV2::CoreSim.ucode
    File.write(PROFILE, "# ruby tools/vmgen/build.rb profile の生成物: 命令、手順の行、通った数。速い道に入れる行を選ぶ (答えには関わらない)\n" + sum.sort.flat_map { |op, rows|
      top = rows.values.max
      rows.select { |_, n| n * 2000 >= top }.sort.map { |row, n| "#{FpgaV2::Ops::NAMES[op]}\t#{u.where(row)[/\A\S+/]}\t#{n}\n" }
    }.join)
  end
end
if $PROGRAM_NAME == __FILE__
  if ARGV[0] == "profile"
    require_relative "../vmbench/styles"
    VmGen.count(Dir[File.join(FpgaV2::CoreSim::ROOT, "fpga/v2/programs/*.rb")].sort.map { |f| File.read(f) } + STY.keys.map { |k| prog(k, 1, 2000) }, "tmp/work/vmgen/count")
  end
  puts VmGen.build
end
