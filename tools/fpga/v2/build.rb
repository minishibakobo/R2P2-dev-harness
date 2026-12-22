# v2 の firmware と起動の像を作り、参照で走らせる道具 (rake fpga:v2:run、テスト)。
require "open3"
require "tmpdir"
require_relative "image"
require_relative "ref"
require_relative "../converter"
require_relative "../corpus"

module FpgaV2
  module Build
    ROOT = File.expand_path("../../..", __dir__)
    FIRMWARE_DIR = File.join(ROOT, "fpga", "firmware")

    module_function

    def mrbc = FpgaCorpus.default_mrbc

    def firmware_sources = Dir[File.join(FIRMWARE_DIR, "*.rb")].sort

    # .rb (1つか複数) を mrbc で1つの .mrb に。debug は -g (irep の debug 情報、backtrace の file と line。
    # host の picoruby が .rb を読む時と同じ。mruby の mrblib と firmware は debug 情報無しで build する)
    def compile(sources, debug: true)
      Dir.mktmpdir do |dir|
        out = File.join(dir, "out.mrb")
        o, st = Open3.capture2e(mrbc, *(debug ? ["-g"] : []), "-o", out, *sources)
        raise Image::Error, "mrbc failed:\n#{o}" unless st.success?
        File.binread(out)
      end
    end

    def firmware = compile(firmware_sources, debug: false)

    # mruby の mrblib (mruby ソースコード、そのまま)。mruby の tasks/mrblib.rake と同じく名前の順に 1 つの .mrb に
    MRBLIB_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-mruby", "lib", "mruby", "mrblib")
    # mruby の core の gem の mrblib (mrb_init_mrbgems の順、host の build の gem_init.c と同じ)。gem の C は firmware に写す。
    # IO と Dir と Method の gem は、それぞれの C (と板のデバイス) を写す時に足す (計画 S5-7、S7)
    MRBLIB_GEMS_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-mruby", "lib", "mruby", "mrbgems")
    MRBLIB_GEMS = %w[mruby-errno mruby-task mruby-proc-ext mruby-method mruby-data mruby-toplevel-ext mruby-object-ext mruby-numeric-ext mruby-kernel-ext mruby-string-ext mruby-array-ext
                     mruby-hash-ext mruby-sprintf mruby-enum-ext mruby-enumerator mruby-enum-lazy].freeze
    # 板の gem (PicoRuby の gem、core の gem の後)。C は firmware に写す (計画 S7-1、S7-2)。並びは host の build の gem_init.c の順。
    # gem の mrblib は mruby の lib/mruby/gem.rb と同じく mrblib/**/*.rb を名前の順に
    BOARD_GEMS_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems")
    MRBLIB_BOARD_GEMS = %w[picoruby-mruby picoruby-require picoruby-env picoruby-io-console picoruby-machine picoruby-time picoruby-yaml picoruby-random picoruby-base64 picoruby-json
                           picoruby-marshal picoruby-logger picoruby-regexp picoruby-picotest picoruby-gpio
                           picoruby-midibase picoruby-midibase-mml picoruby-uri picoruby-picooptparse].freeze
    def mrblib_sources
      Dir[File.join(MRBLIB_DIR, "*.rb")].sort + MRBLIB_GEMS.flat_map { |g| Dir[File.join(MRBLIB_GEMS_DIR, g, "mrblib", "**", "*.rb")].sort } +
        MRBLIB_BOARD_GEMS.flat_map { |g| Dir[File.join(BOARD_GEMS_DIR, g, "mrblib", "**", "*.rb")].sort }
    end
    # gem の require の名前 (mrbgem.rake の spec.require_name。無い gem は名前から picoruby- を除いたもの)
    REQUIRE_NAMES = { "picoruby-io-console" => "io/console" }.freeze
    # C を (一部でも) firmware に写した mruby の gem で、mrblib の無いもの
    C_GEMS = %w[mruby-pack mruby-random mruby-random-urandom mruby-encoding mruby-objectspace mruby-metaprog mruby-math mruby-fiber mruby-binding].freeze
    # require が見る gem の表 (picoruby-require の mrbgem.rake の collect_gems と templates/mruby/picogem_init.c.erb)。
    # picoruby- の gem の後に mruby- の gem、それぞれ host の build の順。firmware の __fpga_prebuilt_gems と同じであること
    HOST_GEM_ORDER = %w[mruby-errno mruby-task mruby-proc-ext mruby-method mruby-pack mruby-random mruby-random-urandom mruby-binding mruby-data mruby-toplevel-ext mruby-object-ext mruby-numeric-ext mruby-kernel-ext
                        mruby-string-ext mruby-encoding mruby-array-ext mruby-hash-ext mruby-sprintf mruby-objectspace mruby-metaprog mruby-math mruby-fiber mruby-enum-ext mruby-enumerator mruby-enum-lazy].freeze
    def prebuilt_gems
      mgems = HOST_GEM_ORDER & (MRBLIB_GEMS + C_GEMS)
      MRBLIB_BOARD_GEMS.map { |g| REQUIRE_NAMES.fetch(g) { g.delete_prefix("picoruby-") } } + mgems.map { |g| g.delete_prefix("mruby-") }
    end
    def mrblib = compile(mrblib_sources, debug: false)

    def image(programs, gc_stress: 0, gc_stress_boot: false, heap_size: nil, gc_stress_incremental: false)
      Image.new(firmware: firmware, mrblib: mrblib, programs: programs, gc_stress: gc_stress, gc_stress_boot: gc_stress_boot,
                heap_size: heap_size, gc_stress_incremental: gc_stress_incremental).build
    end

    # stress が効いているか (計画 S6 §9.2): GC の数 (stat gc) が max(1, E / N の半分) 以上。E は stress が始まってからの枠の確保 (stat stress_alloc)
    # rake の gc_stress の引数: 数は N、"inc" は incremental の stress (確保ごとに 1 step、N = 1)。[N, incremental か]
    def stress_arg(a) = a.to_s == "inc" ? [1, true] : [a.to_i, false]

    def stress_gc_ok?(stats, n) = stats[:gc].to_i >= [1, stats[:stress_alloc].to_i / n / 2].max

    # プログラム (.rb の中身) を .mrb に (file の名前は一時の prog.rb)
    def compile_source(src)
      Dir.mktmpdir do |dir|
        rb = File.join(dir, "prog.rb")
        File.write(rb, src)
        compile([rb])
      end
    end

    # プログラム (.rb の中身) を走らせてコンソールの出力を返す
    def run_source(src, max_steps: 100_000_000, gc_stress: 0, gc_stress_boot: false, heap_size: nil, gc_stress_incremental: false)
      ref = Ref.new(image([compile_source(src)], gc_stress: gc_stress, gc_stress_boot: gc_stress_boot, heap_size: heap_size,
                          gc_stress_incremental: gc_stress_incremental), max_steps: max_steps,
                    gc_check: !heap_size.nil?)
      [ref.run, ref]
    end
  end
end
