# rite_mem (命令とデータの cache と PSRAM の口) のシミュレーション。上流の PSRAM の口は model (fpga/tb/psram_ctrl_model.sv)
require "fileutils"
require "open3"

module FpgaRiteMem
  ROOT = File.expand_path("../..", __dir__)
  BUILD = File.join(ROOT, "build/fpga/rite_mem")
  RTL = %w[rite_mem_port rite_icache rite_dcache rite_mem].map { |n| "fpga/rtl/#{n}.sv" }.freeze
  TB = %w[fpga/tb/psram_ctrl_model.sv fpga/tb/rite_mem_tb.sv].freeze
  CLK_HZ = 33_554_432

  module_function

  def sim_bin
    out = File.join(BUILD, "verilator/rite_mem_tb")
    srcs = (RTL + TB).map { |f| File.join(ROOT, f) }
    return out if File.file?(out) && srcs.all? { |s| File.mtime(s) <= File.mtime(out) }

    FileUtils.rm_rf File.dirname(out)
    FileUtils.mkdir_p BUILD
    o, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", "-j", "0", "--Mdir", File.dirname(out), "--top-module", "rite_mem_tb", "-o", "rite_mem_tb", *srcs)
    raise "verilator failed:\n#{o}" unless st.success?
    out
  end

  def sim(*args)
    o, st = Open3.capture2e(sim_bin, *args)
    [o, st.success?]
  end

  Wait = Struct.new(:insns, :data, :i_miss, :i_wait, :d_miss, :writebacks, :d_wait, keyword_init: true) do
    def per_insn = (i_wait + d_wait).fdiv(insns)
  end

  def trace(file, video: false)
    o, ok = sim("+TRACE=#{file}", *(video ? ["+VIDEO=1"] : []))
    raise "simulation failed:\n#{o}" unless ok
    n = o[/^trace: .*/].scan(/\d+/).map(&:to_i)
    Wait.new(**Wait.members.zip(n).to_h)
  end
end
