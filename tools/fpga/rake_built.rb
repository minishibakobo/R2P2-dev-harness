# usage: ruby tools/fpga/rake_built.rb 'fpga:v2:accept[module]' ['fpga:v2:check' ...]
# rake のタスクを、fpga:picoruby と fpga:v2:accept_picoruby (vendor に firmware-patches を当てて host の picoruby を build し直す) を飛ばして回す。
# host の picoruby (build/picoruby-fpga、build/picoruby-accept) が build 済みの時に使う。git worktree は vendor/ と build/ を main checkout への
# symlink で共有するので、worktree で plain `rake` を回すと、共有の vendor に patch を当て、別の作業の build と取り合う
require "rake"
Rake.application.init("rake", [])
Rake.application.load_rakefile
%w[fpga:picoruby fpga:v2:accept_picoruby].each { |t| Rake::Task[t].clear_actions }
ARGV.each { |t| Rake.application.invoke_task(t) }
