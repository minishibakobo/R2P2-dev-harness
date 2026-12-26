# arm64 (Apple 向けの設定の clang) で作った VM の出力が、x86-64 の VM と同じか (Ruby コード)。並べ方 2 つとも: ruby tools/vmgen/arm/output.rb <状態の directory> ...
# 状態は start.hex と dev.txt (flock_vm_check.rb、output.rb が残す)。先にその VM を build しておく (VMGEN_OUT)。要る物は count.sh と同じ
require "open3"
OUT = ENV.fetch("VMGEN_OUT", "build/vmgen")
bins = { "tail" => [], "goto" => ["-DVM_GOTO"] }.map do |name, more|
  Thread.new do
    system("clang", "--target=aarch64-linux-gnu", "-mcpu=apple-m1", "-std=gnu11", "-w", "-O2", "-fno-strict-aliasing", "-fwrapv", "-ffp-contract=off", "-DMEM_BYTES", "-Itools/vmgen", *more, "-static",
           "-fuse-ld=/usr/bin/aarch64-linux-gnu-ld", "-o", "#{OUT}/arm_#{name}", "#{OUT}/vm_gen.c", "tools/vmgen/main.c") || raise("clang failed")
    [name, "#{OUT}/arm_#{name}"]
  end
end.map(&:value)
text = ->(*cmd, dir) { Open3.capture3("timeout", "60", *cmd, "#{dir}/start.hex", "#{dir}/dev.txt").then { |o, e, _| [o.b, e[/^\w+/]] } }
bad = ARGV.each_slice(4).flat_map { |part| part.map { |dir| Thread.new { want = text.("#{OUT}/vm", dir); bins.reject { |_, b| text.("qemu-aarch64", b, dir) == want }.map { |n, _| "#{dir} #{n}" } } }.flat_map(&:value) }
puts bad.empty? ? "same: #{ARGV.size} programs, #{bins.map(&:first).join(' and ')}" : "DIFFERS: #{bad.join(', ')}"
exit bad.empty?
