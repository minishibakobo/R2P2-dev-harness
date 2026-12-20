# Lean 4 で書いた mruby の Integer (MRB_INT64) の意味と証明 (fpga/lean、L トラックの L0)。
#
# 証明は `lake build` が検査する (warning は error にしてあるので、`sorry` が残れば build が落ちる)。
# lake は PATH にあればそれを使う。無ければ tools/fpga/lean/lake (Mac は Apple container、Linux は docker / podman、
# elan と toolchain は volume の中) を使う。Mac に elan は入れない。FPGA_LEAN_LAKE=<path> で差し替えられる。
# `fpga:lean:check` は vectors/int64.txt の全行を host の oracle (build/picoruby-fpga/bin/picoruby) の結果と比べる
# (tools/fpga/lean_vectors_test.rb。oracle が無ければその比較だけ skip)。`rake fpga:test` にはまだ入れていない。
require "fileutils"
require "rbconfig"

FPGA_LEAN_DIR     = File.join(HARNESS_ROOT, "fpga", "lean")
FPGA_LEAN_VECTORS = File.join(FPGA_LEAN_DIR, "vectors", "int64.txt")
FPGA_LEAN_WRAPPER = File.join(HARNESS_ROOT, "tools", "fpga", "lean", "lake")
FPGA_LEAN_TEST    = File.join(HARNESS_ROOT, "tools", "fpga", "lean_vectors_test.rb")

def fpga_lean_lake
  return ENV["FPGA_LEAN_LAKE"] if ENV["FPGA_LEAN_LAKE"] && !ENV["FPGA_LEAN_LAKE"].empty?

  on_path = ENV["PATH"].to_s.split(File::PATH_SEPARATOR).any? do |dir|
    path = File.join(dir, "lake")
    File.file?(path) && File.executable?(path)
  end
  on_path ? "lake" : FPGA_LEAN_WRAPPER
end

# fpga/lean の中で lake を回す。引数の path は fpga/lean からの相対 (container では /work に載る)
def fpga_lake(*args)
  sh fpga_lean_lake, *args, chdir: FPGA_LEAN_DIR
end

namespace :fpga do
  namespace :lean do
    desc "Check the Lean proofs of mruby's Integer semantics (lake build in fpga/lean; host lake, or a container)"
    task :build do
      fpga_lake "build"
    end

    desc "Regenerate fpga/lean/vectors/int64.txt from the Lean definitions (lake exe vectors)"
    task :vectors do
      fpga_lake "exe", "vectors", "vectors/int64.txt"
      puts "wrote #{FPGA_LEAN_VECTORS.sub("#{HARNESS_ROOT}/", '')} (#{File.readlines(FPGA_LEAN_VECTORS).size} lines)"
    end

    desc "Lean proofs build, the committed vectors are what Lean prints now, and the host picoruby oracle (and a CRuby model) agrees with every vector"
    task check: :build do
      fresh = File.join(FPGA_LEAN_DIR, ".lake", "vectors-check.txt")
      fpga_lake "exe", "vectors", ".lake/vectors-check.txt"
      unless File.exist?(FPGA_LEAN_VECTORS) && FileUtils.identical?(fresh, FPGA_LEAN_VECTORS)
        raise "fpga/lean/vectors/int64.txt is stale (or missing). Run `rake fpga:lean:vectors` and commit it"
      end
      puts "vectors are up to date"
      sh RbConfig.ruby, FPGA_LEAN_TEST
    end
  end
end
