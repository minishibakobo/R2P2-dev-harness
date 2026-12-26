# microcode_cop.rb の検査 (Ruby コード)。rubocop が無い所 (gem を入れない CI) では skip
require "minitest/autorun"
require "json"
require "open3"
begin
  require_relative "microcode_cop"
rescue LoadError
  nil
end

class FpgaV2MicrocodeCopTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)
  FILE = File.join(ROOT, "fpga/firmware/class.rb")
  GOOD = File.read(FILE, encoding: "UTF-8")

  def setup = defined?(RuboCop::Cop::Fpga::Microcode) || skip("no rubocop")

  # 1 か所だけ変えた class.rb を調べる → [行, 説明]
  def offenses(from = nil, to = nil)
    src = from ? GOOD.sub(from) { to } : GOOD
    refute_equal GOOD, src if from
    config = RuboCop::Config.new("AllCops" => { "TargetRubyVersion" => 3.4 })
    cop = RuboCop::Cop::Fpga::Microcode.new(config)
    source = RuboCop::ProcessedSource.new(src, 3.4, FILE, parser_engine: :parser_prism)
    RuboCop::Cop::Commissioner.new([cop], [], raise_error: true).investigate(source).offenses.map { |o| [o.line, o.message] }
  end

  def line(text) = GOOD.lines.index { |l| l.include?(text) } + 1

  def test_the_firmware_is_clean = assert_empty(offenses)

  def test_a_call_that_cannot_become_microcode_is_shown_on_its_line
    text = "i = __fpga_and(i + 1, capa - 1)"
    assert_equal [line(text)], offenses(text, "i = (i + 1) / capa").map(&:first)
  end

  def test_a_wrong_annotation_is_shown_on_its_line
    text = "#: %a{place:microcode} (Integer t, Integer sym) -> Integer"
    assert_equal [line(text)], offenses(text, text.sub("microcode", "microcod")).map(&:first)
    got = offenses(text, text.sub("-> Integer", "-> bool"))
    assert_equal 1, got.size
    assert_includes got[0][1], "the annotation says"
  end

  # 前の間違いが、次に調べる時に残らない
  def test_an_error_does_not_stay
    refute_empty offenses("place:microcode", "place:microcod")
    assert_empty offenses
  end

  # エディターが話す LSP で、保存していない中身の間違いが届く
  def test_the_language_server_reports_unsaved_text
    bad = GOOD.sub("i = __fpga_and(i + 1, capa - 1)", "i = (i + 1) / capa")
    uri = "file://#{FILE}"
    messages = [
      { id: 1, method: "initialize", params: { processId: nil, rootUri: "file://#{ROOT}", capabilities: {} } },
      { method: "initialized", params: {} },
      { method: "textDocument/didOpen", params: { textDocument: { uri: uri, languageId: "ruby", version: 1, text: GOOD } } },
      { method: "textDocument/didChange", params: { textDocument: { uri: uri, version: 2 }, contentChanges: [{ text: bad }] } },
      { id: 2, method: "shutdown" }, { method: "exit" }
    ].map { |m| JSON.generate({ jsonrpc: "2.0" }.merge(m)) }
    input = messages.map { |m| "Content-Length: #{m.bytesize}\r\n\r\n#{m}" }.join
    out, = Open3.capture2e(RbConfig.ruby, Gem.bin_path("rubocop", "rubocop"), "--lsp", stdin_data: input, chdir: ROOT)
    found = out.b.scan(/\{"method":.*?"jsonrpc":"2\.0"\}/n).filter_map { |m| JSON.parse(m.force_encoding("UTF-8")) rescue nil }
               .select { |m| m["method"] == "textDocument/publishDiagnostics" }.map { |m| m["params"]["diagnostics"].map { |d| d["range"]["start"]["line"] + 1 } }
    assert_equal [[], [line("i = __fpga_and(i + 1, capa - 1)")]], found, out[0, 2000]
  end
end
