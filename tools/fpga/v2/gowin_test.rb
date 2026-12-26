require "minitest/autorun"
require "open3"
require "tmpdir"
require_relative "gowin"

# Gowin で測る project (gowin.rb)。Gowin が無くても分かる所だけ: file がそろい、package が先で、回路として読める
class FpgaV2GowinTest < Minitest::Test
  def test_the_project_is_whole
    skip "verilator is not here" unless system("which verilator > /dev/null 2>&1")
    Dir.mktmpdir do |d|
      dir = FpgaV2::GowinProject.write(File.join(d, "p"))
      files = File.read(File.join(dir, "build.tcl")).scan(/^add_file -type verilog (\S+)/).flatten
      assert_equal "src/rite_v2_ucode_pkg.sv", files.first
      assert_equal Dir[File.join(dir, "src/*.sv")].map { |f| "src/#{File.basename(f)}" }.sort, files.sort
      top = File.read(File.join(dir, "src/rite_v2_synth_top.sv"), encoding: "UTF-8")
      assert_includes top, ".BOP_ADDR(32'd#{FpgaV2::Layout::IMG.fetch(:bop_redefined) * 4})"
      out, st = Open3.capture2e("verilator", "--lint-only", "-Wno-fatal", "--top-module", "rite_v2_synth_top", *files, chdir: dir)
      assert st.success?, out
    end
  end
end
