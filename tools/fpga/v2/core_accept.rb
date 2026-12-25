# mruby の test (accept) と比べるプログラムを、起動の直後から v2 のコアの回路だけで最後まで走らせ、出力を参照と比べる (rake fpga:v2:core_accept)。
# 参照の出力は host と同じことを accept が見ている。命令ごとの突き合わせ (core_test) は短い区間なので、奥の方の道はここが見る。
# 記憶は 5 MB の pool、いつも 1 cycle で答える。時刻は参照と同じ板のモデルなので、出力は同じになるはず
require_relative "accept"
require_relative "core_sim"
require_relative "../parallel"

module FpgaV2
  module CoreAccept
    DIR = File.join(CoreSim::BUILD, "accept")
    PROGRAMS = File.join(CoreSim::ROOT, "fpga", "v2", "programs")
    # 起動の後の命令の上限。参照が走った数に、この分だけ足す
    MARGIN = 1_000_000
    Result = Struct.new(:name, :ok, :text, :insns, :cycles, keyword_init: true)

    module_function

    def names = Accept.names + Dir[File.join(PROGRAMS, "*.rb")].map { |f| "programs/#{File.basename(f, '.rb')}" }.sort

    def programs(name)
      return [Build.compile_source(File.read(File.join(PROGRAMS, "#{File.basename(name)}.rb")))] if name.start_with?("programs/")
      [Accept::HELPERS_INIT, *Accept.files(name)].map { |f| Build.compile([f]) }
    end

    # 子を fork する前に親で済ませておく物
    def prepare(names)
      CoreSim.sim_bin
      Build.booted(heap_size: CoreSim::HEAP, helpers: true) unless names.all? { |n| n.start_with?("programs/") }
      Build.booted(heap_size: CoreSim::HEAP) if names.any? { |n| n.start_with?("programs/") }
    end

    def check(name)
      helpers = !name.start_with?("programs/")
      progs = programs(name)
      want, insns = Build.with_booted(progs, max_steps: 4_000_000_000, heap_size: CoreSim::HEAP, helpers: helpers) do |r|
        boot = r.steps
        r.run
        [r.console, r.steps - boot]
      end
      dir = File.join(DIR, name.tr("/", "_"))
      got = CoreSim.free_run(progs, dir, max: insns + MARGIN, helpers: helpers)
      same = got.console == want.b
      File.binwrite(File.join(dir, "core.txt"), got.console)
      File.binwrite(File.join(dir, "ref.txt"), want)
      text = "#{got.how}#{" / the output differs: #{difference(got.console, want.b)}" unless same}"
      Result.new(name: name, ok: same && got.how.start_with?("halted"), text: text, insns: got.insns, cycles: got.cycles)
    rescue Ref::Error, Image::Error => e
      Result.new(name: name, ok: false, text: "#{e.class}: #{e.message.lines.first(2).join.strip}", insns: 0, cycles: 0)
    end

    def difference(got, want)
      a, b = got.lines, want.lines
      i = (0..b.size).find { |k| a[k] != b[k] }
      i ? "line #{i + 1}: #{a[i].inspect} want #{b[i].inspect}" : "#{a.size - b.size} more line(s)"
    end
  end
end
