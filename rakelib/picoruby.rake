# 上流の PicoRuby に追随する (skill r2p2-v2)。版は picoruby.lock
namespace :picoruby do
  desc "Compare picoruby.lock with upstream: commits, tests, patches, and every ported C function (`# C:` annotations) that changed (rake picoruby:diff[ref]). Does not touch vendor/"
  task :diff, [:ref] do |_, args|
    require_relative "../tools/picoruby/update"
    PicorubyUpdate.diff(args[:ref] || "HEAD")
  end

  desc "Print C functions (macros, structs) of the locked version, or of ref (rake \"picoruby:c[src/kernel.c,recursive_p+same_method_p]\", rake \"picoruby:c[picoruby-gpio/src/mruby/gpio.c,pin_num,<sha>]\")"
  task :c, [:path, :names, :ref] do |_, args|
    require_relative "../tools/picoruby/upstream"
    PicorubyUpstream.bodies(args[:path], args[:names].to_s.split(/[ +]/), args[:ref] || PicorubyUpstream.locked).each { |n, body| puts "/* #{args[:path]} #{n} */", body || "(not found)" }
  end

  desc "Move picoruby.lock and vendor/ to upstream (rake picoruby:update[ref]), run every check and write docs/picoruby-updates/<date>-<sha>.md"
  task :update, [:ref] do |_, args|
    require_relative "../tools/picoruby/update"
    PicorubyUpdate.update(args[:ref] || "HEAD")
  end

  desc "Run the checks on the locked version again and rewrite the report (rake picoruby:check, or some steps: rake picoruby:check[accept+core])"
  task :check, [:steps] do |_, args|
    require_relative "../tools/picoruby/update"
    PicorubyUpdate.check(args[:steps].to_s.empty? ? PicorubyUpdate::STEPS.keys : args[:steps].split(/[ +]/))
  end
end
