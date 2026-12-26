require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"

class QemuVmTest < Minitest::Test
  VM = File.expand_path("qemu_vm", __dir__)
  HARNESS = File.expand_path("../..", __dir__)

  def setup
    @dir = File.realpath(Dir.mktmpdir("qemu-vm"))
    @bin = File.join(@dir, "bin")
    FileUtils.mkdir_p([@bin, File.join(@dir, "lib"), File.join(@dir, "pt"), File.join(@dir, "t")])
    File.write(File.join(@dir, "t", "main.rb"), "")
    tool("uname", "echo Darwin")
    tool("ruby", "echo host ruby; exit 99")
    tool("container", <<~SH)
      [ "$1" = image ] && exit ${NO_IMAGE:-0}
      for arg; do printf '%s\\n' "$arg"; done
      exit 3
    SH
  end

  def teardown = FileUtils.rm_rf(@dir)

  def tool(name, body)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
  end

  def run_vm(*args, env: {})
    out, err, status = Open3.capture3({ "PATH" => "#{@bin}:/usr/bin:/bin", "HOME" => @dir, "RUBYLIB" => nil }.merge(env), VM, *args, chdir: @dir)
    [out.lines(chomp: true), err, status.exitstatus]
  end

  def values(argv, flag) = argv.each_cons(2).select { |name, _| name == flag }.map(&:last)

  def test_mac_runs_the_same_command_in_the_container
    argv, err, status = run_vm("t/main.rb", "a b", "", env: { "RUBYLIB" => "#{@dir}/lib:lib:#{@dir}/nosuch", "PICO_PICOTEST" => "#{@dir}/pt", "PICO_X" => "1", "SECRET" => "s" })
    assert_equal ["", 3], [err, status]
    assert_equal ["#{HARNESS}/tools/esp32/qemu_vm.rb", "#{@dir}/t/main.rb", "a b", ""], argv.last(4)
    mounts = values(argv, "-v")
    assert_equal [HARNESS, "#{@dir}/.cache/r2p2-esp32-qemu", "#{@dir}/t", "#{@dir}/lib", "#{@dir}/pt"].map { |path| "#{path}:#{path}" }, mounts
    env = values(argv, "-e")
    assert_includes env, "HOME=#{@dir}"
    assert_includes env, "PICO_X"
    assert_includes env, "PICO_PICOTEST"
    refute(env.any? { |name| name.start_with?("SECRET") })
  end

  def test_mac_without_the_image_tells_what_to_run
    out, err, status = run_vm("t/main.rb", env: { "NO_IMAGE" => "1" })
    assert_equal [[], 1], [out, status]
    assert_includes err, "rake esp32:qemu:setup"
  end

  def test_linux_uses_its_own_ruby
    tool("uname", "echo Linux")
    assert_equal [["host ruby"], "", 99], run_vm("t/main.rb")
  end
end
