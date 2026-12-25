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
    def compile(sources, debug: true, chdir: Dir.pwd)
      Dir.mktmpdir do |dir|
        out = File.join(dir, "out.mrb")
        o, st = Open3.capture2e(mrbc, *(debug ? ["-g"] : []), "-o", out, *sources, chdir: chdir)
        raise Image::Error, "mrbc failed:\n#{o}" unless st.success?
        File.binread(out)
      end
    end

    # accept の参照の像にだけ足す、mruby の test の C の helper の写し (fpga/v2/accept/helpers.rb)
    HELPERS = File.join(ROOT, "fpga", "v2", "accept", "helpers.rb")

    def firmware(helpers: false) = compile(firmware_sources + (helpers ? [HELPERS] : []), debug: false)

    # mruby の mrblib (mruby ソースコード、そのまま)。mruby の tasks/mrblib.rake と同じく名前の順に 1 つの .mrb に
    MRBLIB_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-mruby", "lib", "mruby", "mrblib")
    # mruby の core の gem の mrblib (mrb_init_mrbgems の順、host の build の gem_init.c と同じ)。gem の C は firmware に写す。
    # IO と Dir と Method の gem は、それぞれの C (と板のデバイス) を写す時に足す (計画 S5-7、S7)
    MRBLIB_GEMS_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-mruby", "lib", "mruby", "mrbgems")
    MRBLIB_GEMS = %w[mruby-errno mruby-task mruby-proc-ext mruby-method mruby-data mruby-toplevel-ext mruby-object-ext mruby-numeric-ext mruby-kernel-ext mruby-string-ext mruby-array-ext
                     mruby-hash-ext mruby-sprintf mruby-enum-ext mruby-enumerator mruby-enum-lazy].freeze
    # 板の gem (PicoRuby の gem、core の gem の後)。C は firmware に写す (計画 S7-1、S7-2)。並びは host の build の gem_init.c の順。
    # gem の mrblib は mruby の lib/mruby/gem.rb と同じく mrblib/**/*.rb を名前の順に
    # picoruby-lcd は fpga/gems/ にあり、mrblib は無い (C は fpga/firmware/lcd.rb)
    BOARD_GEMS_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems")
    MRBLIB_BOARD_GEMS = %w[picoruby-mruby picoruby-require picoruby-env picoruby-io-console picoruby-machine picoruby-time picoruby-yaml picoruby-random picoruby-base64 picoruby-json
                           picoruby-marshal picoruby-logger picoruby-regexp picoruby-picotest picoruby-gpio
                           picoruby-midibase picoruby-psg picoruby-midibase-mml picoruby-uri picoruby-picooptparse picoruby-lcd].freeze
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

    def image(programs, gc_stress: 0, gc_stress_boot: false, heap_size: nil, gc_stress_incremental: false, helpers: false)
      Image.new(firmware: firmware(helpers: helpers), mrblib: mrblib, programs: programs, gc_stress: gc_stress, gc_stress_boot: gc_stress_boot,
                heap_size: heap_size, gc_stress_incremental: gc_stress_incremental).build
    end

    # stress が効いているか (計画 S6 §9.2): GC の数 (stat gc) が max(1, E / N の半分) 以上。E は stress が始まってからの枠の確保 (stat stress_alloc)
    # rake の gc_stress の引数: 数は N、"inc" は incremental の stress (確保ごとに 1 step、N = 1)、"minor" は確保ごとに minor GC。[N, true か :minor か false]
    def stress_arg(a) = { "inc" => [1, true], "minor" => [1, :minor] }.fetch(a.to_s) { [a.to_i, false] }

    def stress_gc_ok?(stats, n) = stats[:gc].to_i >= [1, stats[:stress_alloc].to_i / n / 2].max

    # プログラム (.rb の中身) を .mrb に (file の名前は一時の prog.rb)
    def compile_source(src)
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "prog.rb"), src)
        compile(["prog.rb"], chdir: dir) # 名前は .mrb に入る。一時の dir が入ると、走らせるたびに記憶の中身が変わる
      end
    end

    # 起動 (約 2,000 万命令、accept の全数の約 3 割) を 1 回で済ませる: 同じ設定の像を起動だけ走らせた参照を持っておき、
    # プログラムごとに fork した子で続きを走らせる。親の参照は起動の直後のまま残る。
    # 並べる時は fork する前に親で booted を呼んでおく (子で呼ぶと子ごとに起動する)
    BOOT_LOCK = Mutex.new # 並べた test の thread が同時に起動や fork をしない
    def booted(heap_size: nil, gc_stress: 0, gc_stress_incremental: false, helpers: false)
      BOOT_LOCK.synchronize do
        @booted ||= {}
        @booted[[heap_size, gc_stress, gc_stress_incremental, helpers]] ||=
          Ref.new(image([], heap_size: heap_size, gc_stress: gc_stress, gc_stress_incremental: gc_stress_incremental, helpers: helpers),
                  gc_check: !heap_size.nil?).boot
      end
    end

    # booted の続きを programs で走らせる。ブロックは子の中で参照を受け取り、Marshal で返せる値を返す
    def with_booted(programs, max_steps:, **opts)
      ref = booted(**opts)
      r = pid = nil
      BOOT_LOCK.synchronize do # ほかの thread の子が、この pipe の書く側を持ったまま残らない
        r, w = IO.pipe
        pid = fork do
          r.close
          out = begin
            ref.programs = programs
            ref.max = max_steps
            [:ok, yield(ref)]
          rescue Exception => e # rubocop:disable Lint/RescueException -- 子の中の何が起きても親に届ける
            [:error, "#{e.class}: #{e.message}"]
          end
          w.binmode.write(Marshal.dump(out))
          w.close
          exit!(0)
        end
        w.close
      end
      data = r.binmode.read
      r.close
      Process.wait(pid)
      raise Ref::Error, "the reference process exited with #{$?.inspect} and no result" if data.empty?
      kind, value = Marshal.load(data)
      raise Ref::Error, value if kind == :error
      value
    end

    # プログラム (.rb の中身) を起動済みの参照の続きで走らせ、コンソールの出力だけを返す (参照の中身も見る時は run_source)
    def output(src, max_steps: 100_000_000, **opts) = with_booted([compile_source(src)], max_steps: max_steps, **opts, &:run)

    # プログラム (.rb の中身) を走らせてコンソールの出力と参照を返す (起動から通して走らせる)
    def run_source(src, max_steps: 100_000_000, gc_stress: 0, gc_stress_boot: false, heap_size: nil, gc_stress_incremental: false)
      ref = Ref.new(image([compile_source(src)], gc_stress: gc_stress, gc_stress_boot: gc_stress_boot, heap_size: heap_size,
                          gc_stress_incremental: gc_stress_incremental), max_steps: max_steps,
                    gc_check: !heap_size.nil?)
      [ref.run, ref]
    end
  end
end
