require "minitest/autorun"
require "tmpdir"
require_relative "gowin"

class ChromaticGowinTest < Minitest::Test
  # Gowin 1.9.x の pnr の報告の形 (表の区切りは |)。実物で確かめたら置き換える
  RPT = <<~TXT.freeze
    3. Resource Usage Summary

      --------------------------------------------------------------------------------
      Resources                   | Usage                               | Utilization
      --------------------------------------------------------------------------------
      Logic                       | 15,432/23,040                       |  67%
        --LUT,ALU,ROM16           | 15,432(13,000 LUT, 2,432 ALU, 0 ROM16) | -
        --SSRAM(RAM16)            | 0                                   | -
      Register                    | 9,876/23,280                        |  42%
        --Logic Register as Latch | 0/23,040                            |  0%
      I/O Port                    | 120/196                             |  61%
      BSRAM                       | 40/56                               |  71%
      DSP                         | 3/28                                |  11%
      PLL                         | 2/6                                 |  33%
  TXT

  TR = <<~HTML.freeze
    <h2>Max Frequency Summary:</h2>
    <table><tr><th>NO.</th><th>Clock Name</th><th>Constraint</th><th>Actual Fmax</th><th>Logic Level</th><th>Entity</th></tr>
    <tr><td>1</td><td>fClk</td><td>150.000(MHz)</td><td>161.290(MHz)</td><td>6</td><td>TOP</td></tr>
    <tr><td>2</td><td>pClk</td><td>33.554(MHz)</td><td>98.765(MHz)</td><td>9</td><td>TOP</td></tr>
    </table>
    <h2>Total Negative Slack Summary:</h2>
    <table><tr><td>1</td><td>x</td><td>1.000(MHz)</td><td>2.000(MHz)</td></tr></table>
  HTML

  def test_parse_usage
    u = ChromaticGowin.parse_usage(RPT).to_h { |x| [x.name, [x.used, x.total]] }
    assert_equal [15_432, 23_040], u["Logic"]
    assert_equal [9_876, 23_280], u["Register"]
    assert_equal [40, 56], u["BSRAM"]
    assert_equal [3, 28], u["DSP"]
    assert_equal [120, 196], u["I/O Port"]
  end

  def test_parse_fmax_stops_at_next_section
    c = ChromaticGowin.parse_fmax(TR)
    assert_equal %w[fClk pClk], c.map(&:name)
    assert_in_delta 161.29, c[0].fmax_mhz
    assert_in_delta 33.554, c[1].constraint_mhz
  end

  def test_report_reads_pnr_dir
    Dir.mktmpdir do |d|
      FileUtils.mkdir_p File.join(d, "impl", "pnr")
      File.write(File.join(d, "impl", "pnr", "evt1_x2.rpt.txt"), RPT)
      File.write(File.join(d, "impl", "pnr", "evt1_x2_tr_content.html"), TR)
      lines = ChromaticGowin.format_report(ChromaticGowin.report(d))
      assert(lines.any? { |l| l.include?("BSRAM") && l.include?("40") })
      assert(lines.any? { |l| l.include?("Fmax fClk") })
    end
  end

  def test_gw_sh_prefers_env_then_path
    Dir.mktmpdir do |d|
      exe = File.join(d, "gw_sh")
      File.write(exe, "#!/bin/sh\n")
      File.chmod(0o755, exe)
      assert_equal "/x/gw_sh", ChromaticGowin.gw_sh(env: { "GOWIN_SH" => "/x/gw_sh", "PATH" => d })
      assert_equal exe, ChromaticGowin.gw_sh(env: { "PATH" => d }, platform: "x86_64-linux")
    end
  end

  def test_gw_sh_mac_app
    glob = ->(_) { ["/Applications/GowinEDA.app/Contents/Resources/Gowin_EDA/IDE/bin/gw_sh"] }
    assert_match %r{GowinEDA.app}, ChromaticGowin.gw_sh(env: { "PATH" => "" }, platform: "arm64-darwin24", globber: glob)
    assert_nil ChromaticGowin.gw_sh(env: { "PATH" => "" }, platform: "x86_64-linux", globber: glob)
  end

  def test_wrapped
    assert ChromaticGowin.wrapped?("/h/R2P2-dev-harness/tools/chromatic/container/gw_sh")
    refute ChromaticGowin.wrapped?("/opt/gowin/IDE/bin/gw_sh")
  end

  def test_copy_tree_drops_git
    Dir.mktmpdir do |d|
      src = File.join(d, "src")
      FileUtils.mkdir_p File.join(src, "sub", ".git")
      File.write(File.join(src, "build.tcl"), "run all\n")
      File.write(File.join(src, "sub", ".git", "HEAD"), "x")
      dest = ChromaticGowin.copy_tree(src, File.join(d, "out", "esp32t"))
      assert File.file?(File.join(dest, "build.tcl"))
      refute File.exist?(File.join(dest, "sub", ".git"))
      assert File.exist?(File.join(src, "sub", ".git")), "source stays untouched"
    end
  end

  def test_ssh_commands
    c = ChromaticGowin.ssh_commands("/b/esp32t", host: "vm", remote: "r")
    assert_equal ["rsync", "-a", "--delete", "/b/esp32t/", "vm:r/"], c[0]
    assert_equal ["ssh", "vm", "cd r && gw_sh build.tcl"], c[1]
    assert_equal ["rsync", "-a", "vm:r/impl/", "/b/esp32t/impl/"], c[2]
  end
end
