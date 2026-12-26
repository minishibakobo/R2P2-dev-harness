# 生成した C の VM を、PicoRuby の gem (picoruby-vmgen_bench) にする (Ruby コード): ruby tools/vmgen/gem.rb [<出力の directory>]
# 出る物は Ruby も firmware も要らない C だけ: 生成した VM、起動の直後の記憶 (共通の分と、プログラムごとの差)、上流の VM に渡す同じバイトコード。
# iPhone と Mac では R2P2-darwin の repl の build_config に conf.gem で足し、repl に `puts VMGen.bench` と打つ
require_relative "build"
require_relative "../vmbench/styles"
module VmGen
  STEPS = { "while_if" => 41_000, "map_new" => 5_000 }.freeze # ほかは 21,000。短い方は 1,000
  # [表の名前, 書き方, 粒の数, 歩数 2 つ]。粒 1,024 個の行は、群れ (flock_vm.rb) で書き方の順位が入れ替わるかを見る
  GEM_CASES = (STY.keys.map { |k| [k, k, 16, [1000, STEPS.fetch(k, 21_000)]] } + [["each_obj", 4020], ["method", 4020], ["while_if", 420]].map { |k, s| ["#{k}_1k", k, 1024, [20, s]] } +
               # 毎コマ、動かして全部を読む
               [["frame_1k", "each_obj", 1024, [20, 4020], 0], ["frame_whl_1k", "while_if", 1024, [20, 420], 1]]).freeze
  module_function

  def words_c(name, runs, words)
    "static const vmgen_run_t #{name}_runs[] = {#{runs.map { |at, n| "{#{at},#{n}}" }.join(',')}};\n" \
      "static const uint64_t #{name}_words[] = {#{words.map { |w| "0x#{w.to_s(16)}ull" }.join(',')}};\n"
  end

  # 並んだ番地をまとめる
  def runs(at) = at.slice_when { |a, b| b != a + 1 }.map { |r| [r[0], r.size] }

  def gem(dir = File.join(OUT, "picoruby-vmgen_bench"))
    build
    s = FpgaV2::CoreSim
    cases = GEM_CASES.flat_map do |name, k, objects, steps, side|
      steps.map do |n|
        # 上流では画面に出さず、最後の式の値を答えにする
        mrb = FpgaV2::Build.compile_source(frame(k, n, objects, side ? READS.fetch("毎コマ全部を読む")[side] : "").sub(/puts t\n\z/, "puts t unless $vmgen_quiet\nt\n"))
        tmp = FileUtils.mkdir_p("tmp/work/vmgen/gem")[0]
        FpgaV2::Build.with_booted([mrb], max_steps: 0, heap_size: s::HEAP) { |r| s.write_state(r, tmp) }
        mem = Array.new(s::SIZE / 8, 0)
        at = 0
        File.foreach("#{tmp}/start.hex") { |l| l.start_with?("@") ? at = l[1..].hex : (mem[at] = l.hex; at += 1) }
        { name: name, objects: objects, steps: n, mrb: mrb, mem: mem, dev: File.read("#{tmp}/dev.txt").split }
      end
    end
    base = cases[0][:mem]
    at = base.each_index.reject { |i| base[i].zero? }
    o = +"// tools/vmgen/gem.rb の生成物\n#include <stdint.h>\n#include <stddef.h>\ntypedef struct { uint32_t at, n; } vmgen_run_t;\n" \
         "typedef struct { const char *name; int objects, steps; uint32_t dev[10]; uint32_t nruns; const vmgen_run_t *runs; const uint64_t *words; const uint8_t *mrb; size_t mrb_size; } vmgen_case_t;\n"
    r = runs(at)
    o << words_c("vmgen_base", r, at.map { |i| base[i] }) << "#define VMGEN_BASE_RUNS #{r.size}\n#define VMGEN_STYLES #{GEM_CASES.size}\n"
    rows = cases.each_with_index.map do |c, i|
      d = base.each_index.reject { |j| base[j] == c[:mem][j] }
      d = [0] if d.empty?
      dr = runs(d)
      o << words_c("vmgen_c#{i}", dr, d.map { |j| c[:mem][j] }) << "static const uint8_t vmgen_mrb#{i}[] = {#{c[:mrb].bytes.join(',')}};\n"
      "{\"#{c[:name]}\", #{c[:objects]}, #{c[:steps]}, {#{c[:dev].map { |x| "#{x}u" }.join(',')}}, #{dr.size}, vmgen_c#{i}_runs, vmgen_c#{i}_words, vmgen_mrb#{i}, sizeof vmgen_mrb#{i}}"
    end
    o << "static const vmgen_case_t vmgen_cases[] = {\n#{rows.join(",\n")}\n};\n"
    FileUtils.rm_rf dir
    FileUtils.mkdir_p File.dirname(dir)
    FileUtils.cp_r File.join(__dir__, "gem"), dir
    FileUtils.mkdir_p File.join(dir, "include")
    File.write(File.join(dir, "include/vmgen_data.h"), o)
    %w[vm.h vm_body.h].each { |f| FileUtils.cp File.join(__dir__, f), File.join(dir, "include") }
    # 速い道の並べ方 2 つ (c.rb の頭)。どちらが速いかは CPU で変わるので、両方入れて比べる。VM_TAIL にできない所では、同じ物が 2 つになる
    FileUtils.cp File.join(OUT, "vm_gen.c"), File.join(dir, "include/vm_gen.c")
    File.write(File.join(dir, "src/vm_tail.c"), "#define vm_run vmgen_run_tail\n#include \"../include/vm_gen.c\"\n")
    File.write(File.join(dir, "src/vm_goto.c"), "#define VM_GOTO\n#define vm_run vmgen_run_goto\n#include \"../include/vm_gen.c\"\n")
    dir
  end
end
puts VmGen.gem(*ARGV) if $PROGRAM_NAME == __FILE__
