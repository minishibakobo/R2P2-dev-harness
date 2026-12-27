require_relative "../tools/common/mrbc"
require_relative "../tools/common/board_port"
require_relative "../tools/common/device_lock"

# upload / run が板に置くものを決める。既定は mrbc で .mrb に compile して送る
# (実機で prism が .rb を compile すると heap を食い NoMemoryError になる。
# docs/spec.md §7)。HARNESS_SEND_RB=1 で .rb をそのまま送る。
def prepare_payload(src, remote)
  raw = ENV["HARNESS_SEND_RB"] == "1"
  Rake::Task[:host_tools].invoke unless raw || File.extname(src) == ".mrb"
  Mrbc.prepare(src, remote: remote, mrbc: host_mrbc_path, out_dir: File.join(BUILD_DIR, "mrb"), raw_rb: raw)
rescue Mrbc::Error => e
  raise e.message
end

# 板の serial / USB を触る task はコマンド単位で board の lock を持つ。
# 中で呼ぶ tool (tmo.rb 越しの pmput.rb 等) は環境変数で再入して通る。
def with_board(target, &block)
  DeviceLock.synchronize(target) do
    BoardPort.all(target)
    block.call
  end
rescue DeviceLock::Timeout => e
  raise e.message
end
