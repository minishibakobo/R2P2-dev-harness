# 粒の噴水を、生成した VM ごと 1 枚の HTML にする (Ruby コード): ruby tools/vmgen/web/demo.rb [<出力.html>]
# mruby ソースコードは dots.rb (物と each) と dots_while.rb (配列と while)。記憶は 64 MB にして、起動の直後の中身を差分で持つ。要る物: emcc
require "base64"
require "zlib"
ENV["VMGEN_OUT"] ||= File.expand_path("../../../build/vmgen/web", __dir__)
ENV["VMGEN_HERD"] ||= File.join(__dir__, "dots.rb")
require_relative "../../fpga/v2/core_sim"
FpgaV2::Image.send(:remove_const, :MEM_SIZE)
FpgaV2::Image.const_set(:MEM_SIZE, 64 << 20)
FpgaV2::CoreSim.send(:remove_const, :HEAP)
FpgaV2::CoreSim.const_set(:HEAP, (64 << 20) - FpgaV2::Image::POOL_BASE)
FpgaV2::CoreSim.send(:remove_const, :SIZE)
FpgaV2::CoreSim.const_set(:SIZE, 64 << 20)
require_relative "../build"

module WebDemo
  L = FpgaV2::Layout
  S = FpgaV2::CoreSim
  OUT = VmGen::OUT
  EXPORTS = %w[web_reset web_words web_count web_frame web_runs web_gave_up web_picture web_sum malloc free].freeze
  module_function

  # [0 でない語の {番地 => 語}, 装置の状態]
  def start(name)
    mrb = FpgaV2::Build.compile_source(File.read(File.expand_path(name, __dir__)))
    FpgaV2::Build.with_booted([mrb], max_steps: 0, heap_size: S::HEAP) do |r|
      words = S.board_memory(r).unpack("Q>*")
      dev = %i[@out @dir @pull_up @pull_down @drive @level @ticks @irq @rng].map { |v| r.board.instance_variable_get(v) }
      [words.each_with_index.reject { |w, _| w.zero? }.to_h { |w, i| [i, w] }, [*dev, r.instance_variable_get(:@run_insns)]]
    end
  end

  # {番地, 数, 語 ...} の並びにして縮める
  def pack(words)
    out = +"".b
    words.sort.slice_when { |a, b| b[0] != a[0] + 1 }.each { |run| out << [run[0][0], run.size].pack("V2") << run.flat_map { |_, w| [w >> 32, w & 0xFFFF_FFFF] }.pack("V*") }
    Base64.strict_encode64(Zlib.gzip(out, level: 9))
  end

  def layout = File.write(File.join(OUT, "web_layout.h"), <<~C)
    #define WEB_WORDS #{S::SIZE / 8}
    #define WEB_CELLS 76800
    #define WEB_HEAPS #{L::IMG.fetch(:gc_heaps) * L::WORD}
    #define WEB_HP_NEXT #{L::HP_NEXT}
    #define WEB_HP_OBJECTS #{L::HP_OBJECTS}
    #define WEB_PAGE_SLOTS #{L::MRB_HEAP_PAGE_SIZE}
    #define WEB_SLOT #{L::SLOT}
    #define WEB_TT_ARRAY #{L::TT[:ARRAY]}
    #define WEB_A_LEN #{L::A_LEN}
    #define WEB_A_PTR #{L::A_PTR}
  C

  def wasm(gen)
    system("emcc", "-O2", "-fno-strict-aliasing", "-fwrapv", "-ffp-contract=off", "-w", "-DVM_SLICE", "-I#{__dir__}/..", "-I#{OUT}", gen, "#{__dir__}/web.c", "-o", "#{OUT}/vm.wasm", "--no-entry", "-sSTANDALONE_WASM",
           "-sALLOW_MEMORY_GROWTH=1", "-sEXPORTED_FUNCTIONS=#{EXPORTS.map { |e| "_#{e}" }.join(',')}") || raise("emcc failed")
    Base64.strict_encode64(Zlib.gzip(File.binread("#{OUT}/vm.wasm"), level: 9))
  end

  def build(html)
    FileUtils.mkdir_p OUT
    gen = File.join(OUT, "vm_gen.c")
    herd = VmGen::FlockVm.new(VmGen.herd_sources)
    VmGen.put(gen, VmGen::C.new(VmGen.profile(S.ucode), herd: herd).source)
    layout
    wasm = Thread.new { wasm(gen) }
    (each, dev), (loop_, dev2) = %w[dots.rb dots_while.rb].map { |f| start(f) }
    raise "the devices differ" unless dev == dev2
    # 共通の分と、プログラムごとに違う語 (片方だけ 0 の語も入れる)
    both = each.select { |k, v| loop_[k] == v }
    parts = { base: both, each: each.reject { |k, v| both[k] == v }, while: loop_.reject { |k, v| both[k] == v } }
    page = File.read(File.join(__dir__, "page.html"))
    data = { wasm: wasm.value, dev: dev, **parts.transform_values { |w| pack(w) }, sources: { each: File.read("#{__dir__}/dots.rb"), while: File.read("#{__dir__}/dots_while.rb") } }
    require "json"
    File.write(html, page.sub("/*DATA*/null") { JSON.generate(data).gsub("</", "<\\/") })
    puts "#{html}: #{File.size(html) / 1024} KB (wasm #{File.size("#{OUT}/vm.wasm") / 1024} KB)"
  end
end
WebDemo.build(ARGV[0] || File.join(WebDemo::OUT, "dots.html")) if $PROGRAM_NAME == __FILE__
