# 遊べるエミュレーターを作る道具 (Ruby コード)。参照 v2 (ref.rb) を Spinel と emscripten で wasm にし、起動を済ませた状態とプログラムを
# 1 枚の HTML に入れる。ブラウザで開けば、画面・音・ボタンで遊べる (rake fpga:v2:play)。
#
# - エンジン (build/fpga/v2emu/engine-<key>.js): wasm を抱えた JS。作るには Spinel (setup_spinel.sh) と emcc (apt の emscripten) が要る
# - ページ (build/fpga/v2emu/<app>.html): エンジン + 起動の状態 + .mrb。emu/page.html の {{...}} を置き換える
require "digest"
require "etc"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require "zlib"
require_relative "build"

module FpgaV2
  module Emu
    ROOT = Build::ROOT
    SRC = File.join(ROOT, "tools", "fpga", "v2", "emu")
    OUT = File.join(ROOT, "build", "fpga", "v2emu")
    SPINEL = File.join(ROOT, "vendor", "spinel")
    RUNTIME = File.join(SPINEL, "lib", "wasm32-emscripten", "libspinel_rt.a")
    PSG = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-psg")
    FONT = File.join(ROOT, "fpga", "boards", "chromatic", "font8x16.hex")
    CFLAGS = ["-include", File.join(SRC, "int64.h"), "-Wno-int-to-pointer-cast", "-Wno-pointer-to-int-cast"].freeze
    # 名前は emscripten 3.1.6 (Ubuntu 24.04 の apt) の物
    LINK = %w[-O3 -ffp-contract=off -fno-delete-null-pointer-checks -w -DSP_INT_OVERFLOW_MODE_RAISE -sSUPPORT_LONGJMP=emscripten -sTOTAL_STACK=8MB
              -sALLOW_MEMORY_GROWTH -sINITIAL_MEMORY=134217728 -sSINGLE_FILE=1 -sFORCE_FILESYSTEM=1 -sMODULARIZE=1 -sEXPORT_NAME=createEmu
              -sEXPORTED_RUNTIME_METHODS=FS,HEAPU32 -sENVIRONMENT=web,node -lm].freeze
    class Error < StandardError; end

    module_function

    def emcc? = system("emcc --version", out: File::NULL, err: File::NULL) == true

    def sh(*cmd, chdir: ROOT)
      out, st = Open3.capture2e(*cmd, chdir: chdir)
      raise Error, "#{cmd.first(3).join(' ')} failed:\n#{out[-4000..] || out}" unless st.success?

      out
    end

    # Spinel に渡すソース (native の参照と同じ物と、emu.rb)
    def sources
      n = Ref::Native
      files = n::SOURCES.to_h { |f| ["#{f}.rb", File.read(File.join(ROOT, "tools", "fpga", "v2", "#{f}.rb"))] }
      files.merge("ref_consts.rb" => RefConsts.spinel_source, "layout.rb" => "require_relative \"ref_consts\"\n", "emu.rb" => File.read(File.join(SRC, "emu.rb")))
    end

    # wasm を抱えた JS の path (同じソースなら作り直さない)
    def engine
      files = sources
      c = File.read(File.join(SRC, "emu.c"))
      key = Digest::SHA256.hexdigest([files.sort, c, CFLAGS, LINK, File.read(File.join(SRC, "int64.h"))].inspect)[0, 16]
      out = File.join(OUT, "engine-#{key}.js")
      return out if File.file?(out)
      raise Error, "Spinel is missing. Run tools/fpga/v2/setup_spinel.sh" unless Ref::Native.spinel?
      raise Error, "emcc is missing. Install it in the container (apt-get install -y emscripten), not on the Mac" unless emcc?

      FileUtils.mkdir_p(OUT)
      unless File.file?(RUNTIME)
        sh("make", "-j#{Etc.nprocessors}", "EMCC=emcc #{CFLAGS.join(' ')}", RUNTIME.delete_prefix("#{SPINEL}/"), chdir: SPINEL)
      end
      Dir.mktmpdir do |dir|
        files.each { |f, text| File.write(File.join(dir, f), text) }
        sh(Ref::Native::SPINEL, File.join(dir, "emu.rb"), "-c", "-o", File.join(dir, "emu.gen.c"), "--no-bigint", "--force")
        File.write(File.join(dir, "emu.gen.c"), noinline(File.read(File.join(dir, "emu.gen.c"))))
        FileUtils.cp(File.join(SRC, "emu.c"), dir)
        lib = File.join(SPINEL, "lib")
        sh("emcc", *CFLAGS, "-I#{lib}", "-I#{lib}/regexp", "-I#{PSG}/include", File.join(dir, "emu.c"), File.join(PSG, "ports", "common", "psg.c"), RUNTIME, *LINK, "-o", File.join(dir, "engine.js"))
        FileUtils.cp(File.join(dir, "engine.js"), "#{out}.tmp")
      end
      File.rename("#{out}.tmp", out)
      out
    end

    # 命令の loop (advance) を、例外を受ける frame の中に開かせない (emu.rb の頭)
    def noinline(c)
      n = 0
      c = c.gsub(/^static (?:inline )?(?=[\w \*]+ sp_\w*Ref_advance\()/) { n += 1; "static __attribute__((noinline)) " }
      raise Error, "Ref#advance is not in the generated C" if n.zero?

      c
    end

    def gz(bytes) = [Zlib.gzip(bytes, level: 9)].pack("m0")

    # 起動を済ませた状態 (ref_state.rb の 3 つの file)。中は gzip の base64
    def state(until_ms: nil, stim: [])
      Build.with_booted([], max_steps: 0) do |r|
        r.board = Board.new(until_ms: until_ms, stim: stim)
        Dir.mktmpdir do |dir|
          r.dump_state(dir)
          %w[mem state console].to_h { |f| [f, gz(File.binread(File.join(dir, f)))] }
        end
      end
    end

    # app (.rb か .mrb) の遊べる HTML を書いて path を返す
    def page(app)
      name = File.basename(app, ".*")
      mrb = File.extname(app) == ".mrb" ? File.binread(app) : Build.compile([app])
      values = { "TITLE" => name, "ENGINE" => File.read(engine).gsub("</script", "<\\/script"), "STATE" => JSON.generate(state),
                 "PROGRAM" => [mrb].pack("m0"), "FONT" => [[File.read(FONT).split.join].pack("H*")].pack("m0") }
      html = File.read(File.join(SRC, "page.html")).gsub(/\{\{(\w+)\}\}/) { values.fetch($1) }
      path = File.join(OUT, "#{name}.html")
      FileUtils.mkdir_p(OUT)
      File.write(path, html)
      path
    end

    # wasm の中で app を until_ms まで走らせた列 (pin / lcd / psg の行) と、命令の数、1 秒に走った命令の数。node で走らせる
    Run = Struct.new(:lines, :steps, :speed, keyword_init: true)
    def run(app, stim: [], until_ms: 2000)
      js = engine
      Dir.mktmpdir do |dir|
        state(until_ms: until_ms, stim: stim).each { |f, b| File.binwrite(File.join(dir, f), Zlib.gunzip(b.unpack1("m0"))) }
        File.binwrite(File.join(dir, "prog"), Build.compile([app]))
        lines = sh("node", File.join(SRC, "run.js"), js, dir).lines(chomp: true)
        stat = lines.grep(/\Astat /).last.to_s.split
        Run.new(lines: lines.grep(/\A(pin|lcd|psg|out|error) /), steps: stat[1].to_i, speed: stat[2].to_i)
      end
    end
  end
end
