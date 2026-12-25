# firmware の値段を参照の上で測る (rake fpga:v2:cost): 1 回の操作の命令の数と、ゲームの形の負荷の 1 frame の命令の数。どちらも firmware と GC の分を含む。
# rake fpga:v2:mem は、負荷の間の記憶の読み書きの列を書き出して rite_mem (cache と PSRAM の口) の回路に流し、待ちを測る
require_relative "build"

module FpgaV2
  module Cost
    LOADS = File.expand_path("../../../fpga/v2/loads", __dir__)
    SETUP = <<~RUBY
      a = [1, 2, 3]
      h = { 1 => 2, k: 3 }
      s = "abc"
      class P
        attr_accessor :v
        def initialize = @v = 1
        def g = @v
        def st = @v = 2
        def m(x) = x
        def k(x: 1) = x
        def r(*z) = z
      end
      o = P.new
      x = nil
    RUBY
    OPS = ["", "o.m(1)", "a[1]", "a[1] = 5", "h[:k]", "o.v", "o.g", "o.st", "x = [1, 2]", "o.r(1)", "a.push(1); a.pop", "a.each { |q| }", "s + s", "s[1]",
           "i.to_s", "x = \"\#{i}\"", "P.new", "o.k(x: 1)", "1.5 * i"].freeze

    module_function

    def insns(src, max_steps: 4_000_000_000)
      Build.with_booted([Build.compile_source(src)], max_steps: max_steps) do |r|
        b = r.steps
        r.run
        r.steps - b
      end
    end

    # 2,000 回と 12,000 回の差から 1 回あたり (輪の分は引く)
    def ops
      Build.booted
      per = OPS.map { |op| Thread.new { ->(n) { insns("#{SETUP}i = 0\nwhile i < #{n}\n#{op}\ni += 1\nend") }.then { |f| (f.(12_000) - f.(2_000)) / 10_000.0 } } }.map(&:value)
      OPS.zip(per).drop(1).to_h { |op, v| [op, v - per[0]] }
    end

    def load_source(name, frames) = File.read(File.join(LOADS, "#{name}.rb"), encoding: "UTF-8").sub("FRAMES", frames.to_s)
    def loads = Dir[File.join(LOADS, "*.rb")].map { |f| File.basename(f, ".rb") }.sort

    # 20 frame と 1 frame の差から 1 frame あたり
    def frame(name) = (insns(load_source(name, 20)) - insns(load_source(name, 1))) / 19

    # 記憶の読み書きを書き留める。レジスタの窓、呼び出しの枠、像の見出し (mrb_state) は回路の中に置くので除く
    class Tap
      SIZE = { U8: 0, u16: 1, U16: 1, U32: 2, S32: 2, U64: 3, S64: 3, F64: 3 }.freeze
      attr_accessor :on
      attr_reader :log

      def initialize(mem, ref)
        @m = mem
        @ref = ref
        @log = []
        @on = false
      end

      # 参照の pool は 8 MB から。板では像 (約 2.1 MB) の後ろ、3 MB から
      def phys(a) = a >= Image::POOL_BASE ? a - Image::POOL_BASE + (3 << 20) : a
      def iv(n) = @ref.instance_variable_get(n)

      def note(a, size, write)
        return if a < Layout::IMG_WORDS * Layout::WORD || (a >= iv(:@stbase) && a < iv(:@stend))
        return if a < iv(:@ciend) && a >= @m.get_value(:U32, iv(:@ctx) + Layout::CTX_CIBASE)
        return [a, a + 4].each { |x| note(x, 2, write) } if size == 3 && a % 8 != 0

        @log << ((write ? 1 << 30 : 0) | size << 28 | phys(a))
      end

      def insn(a) = @log << (1 << 31 | phys(a))
      def bulk(a, n, write) = (a.step(a + n - 1, 4) { |x| note(x & -4, 2, write) } if @on && n.positive?)

      def get_value(type, a)
        note(a, SIZE.fetch(type), false) if @on
        @m.get_value(type, a)
      end

      def set_value(type, a, v)
        note(a, SIZE.fetch(type), true) if @on
        @m.set_value(type, a, v)
      end

      def get_string(a, n) = (bulk(a, n, false); @m.get_string(a, n))
      def set_string(s, a, *rest) = (bulk(a, rest[0] || s.bytesize, true); @m.set_string(s, a, *rest))
      def clear(v, a, n) = (bulk(a, n, true); @m.clear(v, a, n))
      def respond_to_missing?(name, priv = false) = @m.respond_to?(name, priv)
      def method_missing(name, ...) = @m.public_send(name, ...)
    end

    module TapFetch
      def fetch
        on = @m.on
        @m.on = false
        i = super
        @m.on = on
        @m.insn(i.addr) if on
        i
      end
    end

    # 負荷の skip 命令の後の n 命令の列を file に。rite_mem_tb の +TRACE の形。番地と命令の数
    def trace(name, file, skip:, count:)
      Build.with_booted([Build.compile_source(load_source(name, 100_000))], max_steps: 4_000_000_000) do |r|
        go = lambda do |n|
          r.max = r.steps + n
          r.run
        rescue Ref::Error => e
          raise unless e.message.start_with?("step limit")
        end
        go.(skip)
        tap = Tap.new(r.instance_variable_get(:@m), r)
        r.instance_variable_set(:@m, tap)
        r.extend(TapFetch) # native の program は使えないので、ここから CRuby で走る
        tap.on = true
        go.(count)
        tap.on = false
        File.write(file, tap.log.map { |w| format("%08x\n", w) }.join)
        tap.log.size
      end
    end
  end
end
