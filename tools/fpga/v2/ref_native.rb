# 参照 v2 を native で走らせる道具 (Ruby コード、CRuby だけが読む)。
#
# ref.rb は 1 つのソースで、CRuby がそのまま走らせることも、Spinel (matz の AOT compiler、tools/fpga/v2/setup_spinel.sh) で native に
# することもできる。Spinel が build してあれば、Ref#run と Ref#boot は状態 (記憶とレジスタ) を native の process に渡し、走り終えた状態を
# 受け取る (ref_state.rb)。呼ぶ側からは CRuby で走らせたのと同じに見える (ref_native_test.rb が記憶の中身まで比べる)。
# Spinel が無ければ CRuby で走る (遅いが、結果は同じ)。計画: docs/superpowers/plans/2026-12-23-fpga-v2-ref-speed.md
#
# native にするのは、道具だけの変種 (VARIANTS) まで。test が Ref の method を差し替えた物は CRuby で走る。
require "digest"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "ref_state"

module FpgaV2
  class Ref
    # ref の CRuby 側に持つもの (計画 S2b: 回路のレジスタ・cache・定数の番地と、数える欄だけ。機械の状態は記憶の中)。ref_test が確かめる。
    # ref.rb に置かないのは、変数の名前の symbol があるだけで Spinel がその変数の型を決められなくなるため
    CRUBY_STATE = %i[
      @m @max @steps @console @stats @cache @heap_start @ctx @stbase @stend @ciend @core @prim_of @main @entry @object @f
      @sym_ids @dcache @pc_next @jumped @board @ai @fpga_syms @run_insns
      @n_insn @n_prim @n_call @n_hit @n_trap @arena_max @n_op_trap @opsyms @sym_missing
    ].freeze

    module Native
      ROOT = File.expand_path("../../..", __dir__)
      SPINEL = File.join(ROOT, "vendor", "spinel", "bin", "spinel")
      OUT_DIR = File.join(ROOT, "build", "fpga", "v2ref")
      # native にするソース。layout.rb と ref_consts.rb は RefConsts.spinel_source が代わりになる
      SOURCES = %w[ref ref_state board ops gc_edges gc_check stack_move].freeze
      # --no-bigint: 64bit を越える Integer を作らない。越える計算 (ref.rb は先に調べる) は、黙って丸めずに例外で止まる
      # -O 3 と cc の inline の上限: 記憶の読み書き (範囲の検査と byte の並べ替え) を、呼ぶ所へ開かせる
      OPTIONS = ["--no-bigint", "-O", "3", "--cc=cc --param inline-unit-growth=1000 --param max-inline-insns-auto=300 --param max-inline-insns-single=600 " \
                 "--param large-function-growth=2000 --param large-stack-frame-growth=5000"].freeze
      # Ref に足した module の並び → native の class の名前と、足す file
      VARIANTS = {
        [] => ["Ref", nil],
        [:GcCheck] => ["CheckedRef", "gc_check"],
        [:StackMove] => ["MovedRef", "stack_move"]
      }.freeze

      module_function

      def spinel? = File.executable?(SPINEL)

      # Spinel が無い: 遅い理由が分かるように、process で 1 度だけ知らせて CRuby で走る
      def missing
        warn "v2 reference: no Spinel, running on CRuby (same results, 25 to 35 times slower). To build it: tools/fpga/v2/setup_spinel.sh" unless @told
        @told = true
        nil
      end

      # この参照を走らせる native の program の path。無ければ nil (CRuby で走らせる)
      def program(ref)
        return nil unless ref.instance_of?(Ref)
        return missing unless spinel?

        mods = ref.singleton_class.ancestors.take_while { |m| m != RunNative } - [ref.singleton_class, Layout]
        names = mods.map { |m| m.name.to_s.split("::").last.to_s.to_sym }
        VARIANTS.key?(names) ? build(names.first, *VARIANTS[names]) : nil
      end

      # 変種の class klass (Ref に module mod を足した物) の program (同じソースと Spinel なら作り直さない)
      def build(mod, klass, file)
        @programs ||= {}
        @programs[klass] ||= begin
          files = SOURCES.to_h { |f| ["#{f}.rb", File.read(File.join(__dir__, "#{f}.rb"), encoding: "UTF-8")] }
          files["ref_consts.rb"] = RefConsts.spinel_source
          files["layout.rb"] = "require_relative \"ref_consts\"\n"
          files["main.rb"] = main(mod, klass, file)
          version, = Open3.capture2(SPINEL, "--version")
          key = Digest::SHA256.hexdigest([version, OPTIONS, files.sort].inspect)[0, 16]
          compile(files, File.join(OUT_DIR, "#{klass}-#{key}"))
        end
      end

      def main(mod, klass, file)
        variant = "require_relative \"#{file}\"\nmodule FpgaV2\n  class #{klass} < Ref\n    include #{mod}\n  end\nend\n" if file
        <<~RUBY
          require_relative "ref"
          require_relative "ref_state"
          #{variant}
          dir = ARGV[0].to_s
          ref = FpgaV2::#{klass}.new(File.binread(File.join(dir, "mem")), gc_check: #{mod == :GcCheck})
          ref.load_state(dir)
          err = ""
          begin
            ARGV[1].to_s == "boot" ? ref.boot : ref.run
          rescue StandardError => e
            err = "\#{e.class}\\n\#{e.message}"
          end
          ref.dump_state(dir)
          File.binwrite(File.join(dir, "err"), err)
        RUBY
      end

      # 並んだ process が同時に作っても壊れないように、lock を取り、別の名前で作ってから置き換える
      def compile(files, out)
        return out if File.executable?(out)

        FileUtils.mkdir_p(OUT_DIR)
        File.open(File.join(OUT_DIR, "lock"), "w") do |lock|
          lock.flock(File::LOCK_EX)
          next if File.executable?(out)

          Dir.mktmpdir do |dir|
            files.each { |f, text| File.write(File.join(dir, f), text) }
            log, st = Open3.capture2e(SPINEL, File.join(dir, "main.rb"), "-o", File.join(dir, "ref"), *OPTIONS)
            raise Error, "Spinel could not compile the reference:\n#{log}" unless st.success?

            FileUtils.cp(File.join(dir, "ref"), "#{out}.tmp")
            File.rename("#{out}.tmp", out)
          end
        end
        out
      end

      # 状態を渡して走らせ、受け取る。native の中で上がった例外は、同じ class と message でここから上げる
      def call(ref, program, what)
        Dir.mktmpdir do |dir|
          ref.dump_state(dir)
          log, st = Open3.capture2e(program, dir, what)
          raise Error, "the native reference stopped with #{st.inspect}: #{log}" unless st.success? && File.file?(File.join(dir, "err"))

          ref.load_state(dir)
          klass, message = File.binread(File.join(dir, "err")).force_encoding(Encoding::UTF_8).split("\n", 2)
          raise Object.const_get(klass), message if klass
        end
      end
    end

    # Ref の前に置く: native で走らせられるなら走らせる。Native とは別の module にする (Native の道具の名前が Ref の method を覆わないように)
    module RunNative
      def run
        program = Native.program(self) or return super
        Native.call(self, program, "run")
        @console
      end

      def boot
        program = Native.program(self) or return super
        Native.call(self, program, "boot")
        self
      end
    end
    prepend RunNative
  end
end
