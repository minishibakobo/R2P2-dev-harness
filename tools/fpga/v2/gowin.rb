# v2 の束ねた回路 (rite_v2_sys) だけを Gowin で合成し、大きさと Fmax を測る project を作る (Ruby コード)。板には載せない。
# 1 つの dir にそろえるので、Gowin のある機械へ写して `gw_sh build.tcl` だけでも回せる。
# 設定は、公式の chromatic_fpga の process_config.json と同じ値 (板に載せる時の合成と、同じ条件で測るため)
require "fileutils"
require_relative "core_sim"
require_relative "../../chromatic/gowin"

module FpgaV2
  module GowinProject
    module_function

    ROOT = File.expand_path("../../..", __dir__)
    DIR = File.join(ROOT, "build/fpga/v2gowin")
    TOP = "rite_v2_synth_top"
    RTL = %w[rite_mmio_pkg rite_v2_int rite_v2_window rite_v2_fetch rite_v2_core rite_icache rite_dcache rite_mem_port rite_mem rite_v2_sys].freeze
    DEVICE = "set_device GW5A-EV25UG256CC1/I0 -device_version A"
    OPTIONS = { top_module: TOP, output_base_name: "v2", verilog_std: "sysv2017", rw_check_on_ram: 1, map_option: 1, timing_driven: 1, place_option: 0, route_option: 1,
                clock_route_order: 1, route_maxfan: 23, replicate_resources: 0, correct_hold_violation: 1, convert_sdp32_36_to_sdp16_18: 1, looplimit: 2000 }.freeze
    PERIOD = 1e9 / 33_554_432 # ns。xclk はその 2 倍の速さで、同じ PLL から来る (2 つの間の道も測る)

    # 回路の数と、マイクロ命令、像の番地を、今のソースから
    def write(dir = DIR)
      FileUtils.rm_rf dir
      FileUtils.mkdir_p File.join(dir, "src")
      hex, pkg = CoreSim.write_ucode
      FileUtils.cp [hex, pkg], File.join(dir, "src")
      FileUtils.cp RTL.map { |n| File.join(ROOT, "fpga/rtl/#{n}.sv") }, File.join(dir, "src")
      top = File.read(File.join(ROOT, "fpga/rtl/#{TOP}.sv"), encoding: "UTF-8")
      top.sub!("rite_v2_sys sys (", "rite_v2_sys #(.UCODE(\"src/ucode.hex\"), .BOP_ADDR(32'd#{Layout::IMG.fetch(:bop_redefined) * Layout::WORD})) sys (") or raise Error, "no rite_v2_sys in #{TOP}.sv"
      File.write(File.join(dir, "src/#{TOP}.sv"), top)
      File.write(File.join(dir, "src/v2.sdc"), format("create_clock -name clk -period %.3f [get_ports {clk}]\ncreate_clock -name xclk -period %.3f [get_ports {xclk}]\n", PERIOD, PERIOD / 2))
      File.write(File.join(dir, "build.tcl"), tcl)
      dir
    end

    def sources = ["rite_v2_ucode_pkg", *RTL, TOP].map { |n| "src/#{n}.sv" } # package が先

    def tcl
      ["cd [file dirname [info script]]", *sources.map { |f| "add_file -type verilog #{f}" }, "add_file -type sdc src/v2.sdc", DEVICE,
       *OPTIONS.map { |k, v| "set_option -#{k} #{v}" }, "run all"].join("\n") << "\n"
    end

    class Error < StandardError; end
  end
end
