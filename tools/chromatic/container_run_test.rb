require "minitest/autorun"
require_relative "container_run"

class ChromaticContainerTest < Minitest::Test
  def test_runtime_by_platform
    assert_equal "container", ChromaticContainer.runtime(env: {}, platform: "arm64-darwin24")
    assert_equal "docker", ChromaticContainer.runtime(env: {}, platform: "x86_64-linux")
    assert_equal "podman", ChromaticContainer.runtime(env: { "CHROMATIC_CONTAINER" => "podman" }, platform: "x86_64-linux")
  end

  def test_mac_run_argv
    a = ChromaticContainer.run_argv("gw_sh", ["build.tcl"], workdir: "/w", env: {}, platform: "arm64-darwin24")
    assert_equal ["container", "run", "--rm", "--arch", "amd64", "--rosetta", "-m", "8G", "-c", Etc.nprocessors.to_s], a[0, 10]
    assert_includes a.each_cons(2).to_a, ["-v", "gowin:/opt/gowin"]
    assert_includes a.each_cons(2).to_a, ["-v", "/w:/work"]
    assert_equal %w[r2p2-gowin gowin-run gw_sh build.tcl], a.last(4)
    refute_includes a, "--device"
  end

  def test_linux_run_argv
    a = ChromaticContainer.run_argv("gw_sh", ["build.tcl"], workdir: "/w", env: {}, platform: "x86_64-linux")
    assert_equal ["docker", "run", "--rm", "--platform", "linux/amd64", "--memory", "8g", "--cpus", Etc.nprocessors.to_s], a[0, 9]
  end

  def test_license_dir_is_mounted_read_only
    a = ChromaticContainer.run_argv("gw_sh", [], workdir: "/w", env: { "GOWIN_LICENSE" => "/home/u/lic/gowin.lic" }, platform: "x86_64-linux")
    assert_includes a.each_cons(2).to_a, ["-v", "/home/u/lic:/opt/gowin-license:ro"]
    assert_includes a.each_cons(2).to_a, ["-e", "GOWIN_LICENSE_FILE=/opt/gowin-license/gowin.lic"]
  end

  def test_mac_address
    a = ChromaticContainer.run_argv("gw_sh", [], workdir: "/w", env: { "GOWIN_MAC" => "02:42:ac:11:00:02" }, platform: "x86_64-linux")
    assert_includes a.each_cons(2).to_a, ["--mac-address", "02:42:ac:11:00:02"]
    a = ChromaticContainer.run_argv("gw_sh", [], workdir: "/w", env: { "GOWIN_MAC" => "02:42:ac:11:00:02" }, platform: "arm64-darwin24")
    assert_includes a.each_cons(2).to_a, ["--network", "default,mac=02:42:ac:11:00:02"]
    refute_includes a, "--mac-address"
    assert_raises(ChromaticContainer::Error) do
      ChromaticContainer.run_argv("gw_sh", [], workdir: "/w", env: { "GOWIN_MAC" => "nope" }, platform: "x86_64-linux")
    end
  end

  def test_install_argv
    a = ChromaticContainer.install_argv("/inst", "Gowin_V1.9.12.03_linux.tar.gz", env: {}, platform: "x86_64-linux")
    assert_includes a.each_cons(2).to_a, ["-v", "/inst:/inst:ro"]
    assert_match(/tar -xzf \/inst\/Gowin_V1.9.12.03_linux.tar.gz -C \/opt\/gowin/, a.last)
  end

  def test_build_argv
    assert_equal %w[container build --arch amd64 -t r2p2-gowin d], ChromaticContainer.build_argv(env: {}, platform: "arm64-darwin", dir: "d")
    assert_equal %w[docker build --platform linux/amd64 -t r2p2-gowin d], ChromaticContainer.build_argv(env: {}, platform: "x86_64-linux", dir: "d")
  end
end
