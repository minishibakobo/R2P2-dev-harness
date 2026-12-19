require "minitest/autorun"
require "tmpdir"
require_relative "gowin"

class ChromaticGowinTest < Minitest::Test
  # Gowin 1.9.12.04 の pnr の報告 (公式 v18.14 の実物から抜いた形)
  RPT = <<~TXT.freeze
    3. Resource Usage Summary

      --------------------------------------------------------------------------------
      Resources                   | Usage                               | Utilization
      --------------------------------------------------------------------------------
      Logic                       | 16234/23040                         |  71%
        --LUT,ALU,ROM16           | 16234(14375 LUT, 1750 ALU, 109 ROM16)| -
        --SSRAM(RAM16)            | 0                                   | -
      Register                    | 8525/23595                          |  37%
        --Logic Register as Latch | 0/23040                             |  0%
        --Logic Register as FF    | 8484/23040                          |  37%
      CLS                         | 10131/11520                         |  88%
      I/O Port                    | 125/191                             |  66%
      I/O Buf                     | 114                                 | -
      BSRAM                       | 44/56                               | 79%
        --SDPB                    | 30
      DSP                         | 11.5/28                             | 42%
        --MULT12X12               | 9
      ADC                         | 1/1                                 | 100%
      ================================================================================

    5. Clock Resource Usage Summary

      ------------------------------------------
      Clock Resource| Usage         | Utilization
      ------------------------------------------
      PRIMARY       | 8/8           | 100%
      PLLA          | 2/6           | 34%
      ==========================================
  TXT

  TR = <<~HTML.freeze
    <h2><a name="Max_Frequency_Report">Max Frequency Summary:</a></h2>
    <table>
    <tr>
    <th>NO.</th>
    <th>Clock Name</th>
    <th>Constraint</th>
    <th>Actual Fmax</th>
    <th>Logic Level</th>
    <th>Entity</th>
    </tr>
    <tr>
    <td>1</td>
    <td>sclk</td>
    <td>40.000(MHz)</td>
    <td>123.073(MHz)</td>
    <td>6</td>
    <td>TOP</td>
    </tr>
    <tr>
    <td>4</td>
    <td>pclk</td>
    <td>33.555(MHz)</td>
    <td>43.340(MHz)</td>
    <td>10</td>
    <td>TOP</td>
    </tr>
    </table>
    <h2>Total Negative Slack Summary:</h2>
    <table><tr><td>1</td><td>x</td><td>1.000(MHz)</td><td>2.000(MHz)</td></tr></table>
  HTML

  def test_parse_usage
    u = ChromaticGowin.parse_usage(RPT).to_h { |x| [x.name, [x.used, x.total]] }
    assert_equal [16_234, 23_040], u["Logic"]
    assert_equal [8_525, 23_595], u["Register"]
    assert_equal [10_131, 11_520], u["CLS"]
    assert_equal [44, 56], u["BSRAM"]
    assert_equal [11.5, 28], u["DSP"]
    assert_equal [125, 191], u["I/O Port"]
    assert_equal [2, 6], u["PLLA"]
  end

  def test_parse_fmax_stops_at_next_section
    c = ChromaticGowin.parse_fmax(TR)
    assert_equal %w[sclk pclk], c.map(&:name)
    assert_in_delta 123.073, c[0].fmax_mhz
    assert_in_delta 33.555, c[1].constraint_mhz
  end

  def test_report_reads_pnr_dir
    Dir.mktmpdir do |d|
      FileUtils.mkdir_p File.join(d, "impl", "pnr")
      File.write(File.join(d, "impl", "pnr", "evt1_x2.rpt.txt"), RPT)
      File.write(File.join(d, "impl", "pnr", "evt1_x2_tr_content.html"), TR)
      lines = ChromaticGowin.format_report(ChromaticGowin.report(d))
      assert(lines.any? { |l| l.include?("BSRAM") && l.include?("44") })
      assert(lines.any? { |l| l.include?("DSP") && l.include?("11.5") })
      assert(lines.any? { |l| l.include?("Fmax pclk") })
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

  def text_timing_tree(dir, on)
    FileUtils.mkdir_p File.join(dir, "impl")
    File.write(File.join(dir, "impl", "evt1_x2_process_config.json"), "{\n    \"Generate_Plain_Text_Timing_Report\": #{on},\n}\n")
    File.write(File.join(dir, "build_options.tcl"),
               "foreach {key option} {\n    Generate_Post_Place_File gen_posp\n    Generate_Plain_Text_Timing_Report gen_text_timing_rpt\n    JTAG use_jtag_as_gpio\n} {\n}\n")
  end

  def test_drop_text_timing_option_removes_only_that_mapping
    Dir.mktmpdir do |dir|
      text_timing_tree(dir, false)
      ChromaticGowin.drop_text_timing_option!(dir)
      tcl = File.read(File.join(dir, "build_options.tcl"))
      refute_includes tcl, "gen_text_timing_rpt"
      assert_includes tcl, "    Generate_Post_Place_File gen_posp\n    JTAG use_jtag_as_gpio\n"
    end
  end

  def test_drop_text_timing_option_refuses_when_the_report_is_on
    Dir.mktmpdir do |dir|
      text_timing_tree(dir, true)
      assert_raises(ChromaticGowin::Error) { ChromaticGowin.drop_text_timing_option!(dir) }
      assert_includes File.read(File.join(dir, "build_options.tcl")), "gen_text_timing_rpt"
    end
  end

  def test_ssh_commands
    c = ChromaticGowin.ssh_commands("/b/esp32t", host: "vm", remote: "r")
    assert_equal ["rsync", "-a", "--delete", "/b/esp32t/", "vm:r/"], c[0]
    assert_equal ["ssh", "vm", "cd r && gw_sh build.tcl"], c[1]
    assert_equal ["rsync", "-a", "vm:r/impl/", "/b/esp32t/impl/"], c[2]
  end
end
