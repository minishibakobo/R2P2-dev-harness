# Gowin EDA (gw_sh) で Chromatic の top を合成する道具。
#
# gw_sh の置き場所は 3 通り (docs/superpowers/plans/2026-12-16-chromatic-rite.md の「Gowin の回し方」):
#   1. ホスト: GOWIN_SH=<path>、PATH の gw_sh、Mac は /Applications の Gowin の .app の中
#   2. container: tools/chromatic/container を PATH に足すと包みの gw_sh が効く (Mac は Apple container、Linux は docker / podman)
#   3. ssh: GOWIN_HOST=<ssh 先> (QEMU の Linux VM など) に rsync して回す
# 報告 (impl/pnr/*.rpt.txt と *_tr_content.html) から LUT・REG・BSRAM・DSP・Fmax を読み、資源の関所に使う。
require "fileutils"
require "shellwords"
require_relative "pins"

module ChromaticGowin
  class Error < StandardError; end

  Usage = Struct.new(:name, :used, :total, keyword_init: true) do
    def percent = total.to_i.zero? ? nil : (used * 100.0 / total)
  end
  Clock = Struct.new(:name, :constraint_mhz, :fmax_mhz, keyword_init: true)
  Report = Struct.new(:usage, :clocks, keyword_init: true)

  RESOURCES = ["Logic", "Register", "CLS", "BSRAM", "DSP", "I/O Port", "PLLA"].freeze
  MAC_GLOBS = ["/Applications/Gowin*.app/Contents/Resources/Gowin_EDA/IDE/bin/gw_sh",
               "/Applications/Gowin*.app/Contents/Resources/IDE/bin/gw_sh",
               "/Applications/Gowin*/IDE/bin/gw_sh"].freeze

  module_function

  # 使う gw_sh の path か nil。env の GOWIN_SH > PATH > Mac の .app
  def gw_sh(env: ENV, platform: RUBY_PLATFORM, globber: Dir.method(:glob))
    return env["GOWIN_SH"] if env["GOWIN_SH"] && !env["GOWIN_SH"].empty?
    found = env["PATH"].to_s.split(File::PATH_SEPARATOR).map { |d| File.join(d, "gw_sh") }
                       .find { |p| File.file?(p) && File.executable?(p) }
    return found if found
    return nil unless platform.include?("darwin")
    MAC_GLOBS.flat_map { |g| globber.call(g) }.sort.last
  end

  # gw_sh が container の包み (tools/chromatic/container/gw_sh) か
  def wrapped?(path)
    path && File.expand_path(path).end_with?(File.join("tools", "chromatic", "container", "gw_sh"))
  end

  # 公式の esp32t の木を dest に写す (.git は写さない)。vendor は汚さない
  def copy_tree(src, dest)
    FileUtils.rm_rf dest
    FileUtils.mkdir_p File.dirname(dest)
    FileUtils.cp_r src, dest, preserve: true
    Dir.glob(File.join(dest, "**", ".git"), File::FNM_DOTMATCH).each { |g| FileUtils.rm_rf g }
    dest
  end

  TEXT_TIMING_MAP = /^[ \t]*Generate_Plain_Text_Timing_Report[ \t]+gen_text_timing_rpt[ \t]*\n/

  def drop_text_timing_option!(esp32t)
    cfg = File.read(File.join(esp32t, "impl", "evt1_x2_process_config.json"))
    if cfg.match?(/"Generate_Plain_Text_Timing_Report"\s*:\s*true/)
      raise Error, "Generate_Plain_Text_Timing_Report is on, but gw_sh 1.9.12.04 has no -gen_text_timing_rpt"
    end
    path = File.join(esp32t, "build_options.tcl")
    File.write(path, File.read(path).sub(TEXT_TIMING_MAP, ""))
  end

  def pnr_dir(esp32t) = File.join(esp32t, "impl", "pnr")
  def fs_path(esp32t) = File.join(pnr_dir(esp32t), "#{ChromaticPins::OUTPUT_BASE}.fs")
  def bin_path(esp32t) = File.join(pnr_dir(esp32t), "#{ChromaticPins::OUTPUT_BASE}.bin")

  # ssh で回す時の手順 (rsync で送る → gw_sh build.tcl → impl/ を戻す)
  def ssh_commands(esp32t, host:, remote:, gw_sh: "gw_sh")
    [["rsync", "-a", "--delete", "#{esp32t}/", "#{host}:#{remote}/"],
     ["ssh", host, "cd #{remote.shellescape} && #{gw_sh.shellescape} build.tcl"],
     ["rsync", "-a", "#{host}:#{remote}/impl/", File.join(esp32t, "impl/")]]
  end

  # ---- 報告の読み取り。形は Gowin 1.9.x の pnr の報告。実物の最初の 1 本で確かめる (C0)
  def report(esp32t)
    rpt = Dir[File.join(pnr_dir(esp32t), "*.rpt.txt")].first
    tr = Dir[File.join(pnr_dir(esp32t), "*_tr_content.html")].first
    Report.new(usage: rpt ? parse_usage(File.read(rpt)) : [], clocks: tr ? parse_fmax(File.read(tr)) : [])
  end

  # "Resource Usage Summary" の表から、Logic / Register / BSRAM / DSP ... の used/total
  def parse_usage(text)
    RESOURCES.filter_map do |name|
      line = text.each_line.find { |l| l =~ /^\s*#{Regexp.escape(name)}\s*\|/ }
      next unless line && line =~ /\|\s*([\d,.]+)\s*\/\s*([\d,]+)/
      used = Regexp.last_match(1).delete(",")
      Usage.new(name: name, used: used.include?(".") ? used.to_f : used.to_i, total: Regexp.last_match(2).delete(",").to_i)
    end
  end

  # 時間の報告 (HTML) の "Max Frequency Summary" の行: 番号、clock、制約 (MHz)、実際の Fmax (MHz)、...
  def parse_fmax(html)
    text = html.gsub(/\s*\n\s*/, "").gsub(%r{</t[dh]>}i, "\t").gsub(%r{</tr>}i, "\n").gsub(/<[^>]+>/, "").gsub("&nbsp;", " ")
    sec = text.split(/Max Frequency Summary/i, 2)[1]
    return [] unless sec
    sec = sec.split(/Total Negative Slack|Detail Timing Paths|Timing Exceptions/i, 2)[0]
    sec.each_line.filter_map do |l|
      cells = l.split("\t").map(&:strip).reject(&:empty?)
      next unless cells.size >= 4 && cells[0] =~ /\A\d+\z/
      mhz = cells[2..].filter_map { |c| c[/([\d.]+)\s*\(?MHz/i, 1]&.to_f }
      next if mhz.size < 2
      Clock.new(name: cells[1], constraint_mhz: mhz[0], fmax_mhz: mhz[1])
    end
  end

  def format_report(r)
    lines = r.usage.map { |u| format("  %-9s %7s / %-7d %5.1f%%", u.name, u.used, u.total, u.percent || 0) }
    lines += r.clocks.map { |c| format("  Fmax %-24s %8.3f MHz (constraint %.3f)", c.name, c.fmax_mhz, c.constraint_mhz) }
    lines.empty? ? ["  (no report found)"] : lines
  end
end
