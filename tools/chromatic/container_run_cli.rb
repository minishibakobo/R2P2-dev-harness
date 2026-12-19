# tools/chromatic/container/{gw_sh,install.sh} の中身。argv は container_run.rb が組む。
#   ruby container_run_cli.rb <tool> <workdir> <args...>
#   ruby container_run_cli.rb --install <installer dir> <tgz>
require_relative "container_run"

if ARGV[0] == "--install"
  exec(*ChromaticContainer.install_argv(ARGV[1], ARGV[2]))
else
  tool, workdir, *args = ARGV
  exec(*ChromaticContainer.run_argv(tool, args, workdir: workdir))
end
