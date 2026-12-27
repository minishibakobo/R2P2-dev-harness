require "minitest/autorun"
require "tmpdir"
require_relative "cache"

class CacheTest < Minitest::Test
  def setup = @root = File.realpath(Dir.mktmpdir)
  def teardown = FileUtils.rm_rf(@root)

  def tool(name)
    path = File.join(@root, "bin", name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#!/bin/sh\n")
    File.chmod(0o755, path)
  end

  def compiler_env = Cache.compiler_env(path: File.join(@root, "bin"), root: @root, base: "/w")

  def test_compilers_on_the_path_go_through_ccache
    %w[ccache gcc xtensa-esp32s3-elf-gcc].each { |name| tool(name) }
    env = compiler_env
    first = env["PATH"].split(":").first
    assert_equal %w[gcc xtensa-esp32s3-elf-gcc], Dir.children(first).sort
    assert_equal File.join(@root, "bin", "ccache"), File.readlink(File.join(first, "gcc"))
    assert_equal "/w", env["CCACHE_BASEDIR"]
  end

  # 無いと CMake は次に CC を探し、大文字と小文字を区別しない Mac の disk では cc に当たる
  def test_cmake_finds_the_cxx_compiler_beside_cc
    %w[ccache cc c++].each { |name| tool(name) }
    assert_equal %w[c++ cc], Dir.children(compiler_env["PATH"].split(":").first).sort
  end

  def test_nothing_changes_without_ccache
    tool("gcc")
    assert_equal({ "PATH" => File.join(@root, "bin") }, compiler_env)
  end

  def test_a_download_is_fetched_once_and_checked
    sha = Digest::SHA256.hexdigest("ok")
    fetched = 0
    fetch = -> { Cache.download("u", sha, root: @root) { |_, path| fetched += 1; File.write(path, "ok") } }
    assert_equal "ok", File.read(fetch.call)
    fetch.call
    assert_equal 1, fetched
    File.write(fetch.call, "broken")
    fetch.call
    assert_equal 2, fetched
    assert_raises(RuntimeError) { Cache.download("u", "0" * 64, root: @root) { |_, path| File.write(path, "bad") } }
    assert_equal [sha], Dir.children(File.join(@root, "downloads"))
  end
end
