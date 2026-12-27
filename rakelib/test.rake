namespace :test do
  desc "Run the plain-Ruby tests of tools/ (no board needed)"
  task :tools do
    files = Dir[File.join(HARNESS_ROOT, "tools", "**", "*_test.rb")].sort
    jobs = files.to_h { |path| [path.delete_prefix("#{HARNESS_ROOT}/tools/").delete_suffix(".rb").tr("/", "-"), ["bundle", "exec", RbConfig.ruby, path]] }
    logs = File.join(BUILD_DIR, "test", "tools")
    failed = Parallel.run(jobs, log_dir: logs)
    # 1 件も走らなかった file も、minitest は 0 で終わる
    empty = jobs.keys.reject { |name| File.read(File.join(logs, "#{name}.log")).match?(/^[1-9]\d* runs, [1-9]\d* assertions/) } - failed
    raise "failed: #{failed.join(', ')}" unless failed.empty?
    raise "no test ran in: #{empty.join(', ')}" unless empty.empty?
  end

  desc "RuboCop (Lint only) on the code that runs on CRuby"
  task(:lint) { sh "bundle", "exec", "rubocop", "--format", "simple" }

  desc "Run the harness gems' picotest on the host (no board needed)"
  task host: :host_tools do
    require picotest_path
    ENV["RUBY"] = host_vm_path
    tmpdir = File.join(BUILD_DIR, "test")
    FileUtils.mkdir_p tmpdir

    raise "no harness gems found" if HARNESS_GEMS.empty?

    failed = HARNESS_GEMS.reject do |name|
      puts "\n=== #{name} ==="
      gem_dir = File.join(HARNESS_ROOT, "gems", name)
      runner = Picotest::Runner.new(File.join(gem_dir, "test"), tmpdir: tmpdir, require_name: require_name_of(name), load_path: gem_dir)
      # 1 件も走らなくても、run は 0 (失敗なし) を返す
      runner.run.zero? && runner.instance_variable_get(:@result).values.sum { |result| result["success_count"] }.positive?
    end
    raise "picotest failed: #{failed.join(', ')}" unless failed.empty?
  end

  desc "Compile the mruby sources that run on a board: the examples and the *_app.rb that rake sends"
  task mruby: :host_tools do
    out_dir = File.join(BUILD_DIR, "test", "mruby")
    FileUtils.mkdir_p out_dir
    %w[examples/**/*.rb tools/*/*_app.rb].each do |glob|
      sources = Dir[File.join(HARNESS_ROOT, glob)].sort
      raise "no #{glob}" if sources.empty?

      sources.each { |path| sh host_mrbc_path, "-o", File.join(out_dir, "#{File.basename(path, '.rb')}.mrb"), path }
    end
  end
end

desc "Build the host's PicoRuby: the VM that runs picotest, and the mrbc for the boards"
task host_tools: :setup do
  config = File.join(HARNESS_ROOT, "build_config", "host-test.rb")
  inputs = BuildInputs.collect(trees: [PICORUBY_SRC], files: [config, *harness_gem_files], compilers: %w[gcc])
  inputs.build(File.join(host_build_dir, "inputs.json"), -> { [host_vm_path, host_mrbc_path] }, clean: -> { FileUtils.rm_rf host_build_dir }) do
    vendor_rake({ "PICORB_DEBUG" => "1", "MRUBY_CONFIG" => config, "MRUBY_BUILD_DIR" => host_build_dir }, "all")
  end
end

# 置き場所を platform で分ける。Mac の host と container は同じ harness root を見るので、
# 分けないと、片方が作った実行 file をもう片方が起動しようとする。
def host_build_dir = File.join(BUILD_DIR, "host", RUBY_PLATFORM)
def host_vm_path = File.join(host_build_dir, "picoruby-test", "bin", "picoruby")
# 板へ送る .mrb を作る。firmware と同じ commit で、整数の幅も板と同じ
def host_mrbc_path = File.join(host_build_dir, "mrbc", "bin", "mrbc")
def picotest_path = File.join(PICORUBY_SRC, "mrbgems", "picoruby-picotest", "mrblib", "picotest.rb")

def require_name_of(gem_name)
  source = File.read(File.join(HARNESS_ROOT, "gems", gem_name, "mrbgem.rake"), encoding: "UTF-8")
  source[/require_name\s*=\s*['"]([^'"]+)['"]/, 1] or raise "#{gem_name}/mrbgem.rake sets no require_name"
end
