# upload / run が板に置く物を決める。
# .rb のまま送ると、板の上で prism が compile して heap を食い、NoMemoryError で落ちる (DualKey で実測)。
# そこで、firmware と同じ PicoRuby の mrbc で .mrb にして送る。
require "fileutils"
require "open3"

module Mrbc
  class Error < StandardError; end

  Payload = Struct.new(:local, :remote, keyword_init: true)

  module_function

  # remote: 板での path。nil なら /home/<file 名>
  # raw_rb: .rb をそのまま送る (HARNESS_SEND_RB=1)
  def prepare(src, remote:, mrbc:, out_dir:, raw_rb: false, compile_fn: method(:run_mrbc))
    ext = File.extname(src)
    remote ||= "/home/#{File.basename(src)}"
    return Payload.new(local: src, remote: remote) if raw_rb || ext == ".mrb"
    raise Error, "#{src}: expected a .rb or .mrb file" unless ext == ".rb"

    unless mrbc && File.executable?(mrbc)
      raise Error, "mrbc not found at #{mrbc.inspect} (rake host_tools builds it; HARNESS_SEND_RB=1 sends the .rb as source)"
    end

    FileUtils.mkdir_p(out_dir)
    out = File.join(out_dir, File.basename(src, ".rb") + ".mrb")
    ok, output = compile_fn.call(mrbc, src, out)
    raise Error, "mrbc failed on #{src}:\n#{output}" unless ok && File.file?(out)

    Payload.new(local: out, remote: remote.sub(/\.rb\z/, ".mrb"))
  end

  def run_mrbc(mrbc, src, out)
    output, status = Open3.capture2e(mrbc, "-o", out, src)
    [status.success?, output]
  end
end
