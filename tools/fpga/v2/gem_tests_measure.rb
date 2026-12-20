# mruby の gem の test (mrbgems/*/test/*.rb) を accept と同じ形で host と参照 v2 に走らせ、gem ごとに数える (測るだけ、accept は変えない)
# 使い方: ruby tools/fpga/v2/gem_tests_measure.rb [出力の tsv]。cloud の 4 core で約 97 分 (2026-12-20)。結果の写しは fpga/v2/inventory/mruby_gem_tests.tsv
require_relative "accept"
require_relative "inventory"
require_relative "../parallel"
require_relative "../converter"
A = FpgaV2::Accept
on_host = FpgaV2::Inventory.host_gems
files = Dir[File.join(A::MRUBY_DIR, "mrbgems", "*", "test", "*.rb")].sort.reject { |f| f.include?("/mruby-task/") }
files = files.select { |f| on_host.include?(f[%r{mrbgems/([^/]+)/test}, 1]) } if ENV["HOST_ONLY"]
tests = files.to_h { |f| ["#{f[%r{mrbgems/([^/]+)/test}, 1]}/#{File.basename(f, '.rb')}", f] }
A.singleton_class.send(:define_method, :path) { |name| tests.fetch(name) { File.join(A::TEST_DIR, "#{name}.rb") } }
pico = FpgaConverter.default_picoruby
res = FpgaParallel.map(tests.keys, timing: "gt") { |n| A.check(n, picoruby: pico, scope_rows: []) }
out = ["gem/file\tasserts\tsame\thost_ok\tref_error"]
res.each do |r|
  out << [r.file, r.rows.size, r.same, r.rows.count { |x| x.host == "OK" }, r.ref_error.to_s[0, 80]].join("\t")
end
File.write(ARGV[0] || "tmp/work/mruby_gem_tests.tsv", out.join("\n") + "\n")
by_gem = res.group_by { |r| r.file.split("/").first }
by_gem.sort.each { |g, rs| puts format("%-28s %5d asserts %5d same %5d host OK  %s", g, rs.sum { |r| r.rows.size }, rs.sum(&:same), rs.sum { |r| r.rows.count { |x| x.host == "OK" } }, on_host.include?(g) ? "" : "(not on host)") }
puts "total: #{res.sum { |r| r.rows.size }} asserts, #{res.sum(&:same)} same, #{res.sum { |r| r.rows.count { |x| x.host == 'OK' } }} OK on host"
