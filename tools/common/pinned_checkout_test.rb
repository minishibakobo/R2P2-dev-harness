require "minitest/autorun"
require "tmpdir"
require_relative "pinned_checkout"

class PinnedCheckoutTest < Minitest::Test
  def setup
    @root = File.realpath(Dir.mktmpdir)
    @cache = Cache::ROOT
    silence { Cache.const_set(:ROOT, File.join(@root, "cache")) }
    @upstream = File.join(@root, "upstream")
    @dir = File.join(@root, "vendor", "it")
    FileUtils.mkdir_p(@upstream)
    git("init", "-q")
    git("config", "uploadpack.allowAnySHA1InWant", "true")
    @old = commit("a.txt" => "1\n", "b.txt" => "1\n")
    @new = commit("a.txt" => "2\n")
  end

  def teardown
    silence { Cache.const_set(:ROOT, @cache) }
    FileUtils.rm_rf(@root)
  end

  def silence
    verbose, $VERBOSE = $VERBOSE, nil
    yield
  ensure
    $VERBOSE = verbose
  end

  def git(*args) = PinnedCheckout.git!(@upstream, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", *args)

  def commit(files)
    files.each { |name, text| File.write(File.join(@upstream, name), text) }
    git("add", ".")
    git("commit", "-q", "-m", "x")
    git("rev-parse", "HEAD").strip
  end

  def patch(from, to)
    File.join(@root, "p.patch").tap do |path|
      File.write(path, "--- a/b.txt\n+++ b/b.txt\n@@ -1 +1 @@\n-#{from}\n+#{to}\n")
    end
  end

  def checkout(sha, **options) = PinnedCheckout.ensure!(url: @upstream, sha: sha, dir: @dir, **options)
  def read(name) = File.read(File.join(@dir, name))

  def test_moves_to_the_commit_and_then_does_nothing
    assert checkout(@old)
    assert_equal "1\n", read("a.txt")
    refute checkout(@old)
    assert checkout(@new)
    assert_equal "2\n", read("a.txt")
  end

  def test_patches_are_part_of_the_checkout
    assert checkout(@old, patches: [patch(1, 5)])
    assert_equal "5\n", read("b.txt")
    refute checkout(@old, patches: [patch(1, 5)])
    assert checkout(@old, patches: [patch(1, 6)]), "a changed patch is applied again, from the clean commit"
    assert_equal "6\n", read("b.txt")
    assert checkout(@new)
    assert_equal "1\n", read("b.txt")
  end

  def test_a_hand_edit_is_kept_and_stops_a_move
    checkout(@old)
    File.write(File.join(@dir, "a.txt"), "mine\n")
    refute checkout(@old)
    assert_raises(PinnedCheckout::Error) { checkout(@new) }
    assert_equal "mine\n", read("a.txt")
  end

  def test_a_checkout_made_by_someone_else_is_not_moved
    PinnedCheckout.git!(@root, "clone", "-q", @upstream, @dir)
    assert PinnedCheckout.foreign?(@dir)
    assert_raises(PinnedCheckout::Error) { checkout(@old) }
    assert_equal "2\n", read("a.txt")
    FileUtils.rm_rf(@dir)
    checkout(@old)
    refute PinnedCheckout.foreign?(@dir)
  end

  def test_submodules_are_taken_by_path_and_nested
    inner = @upstream
    outer = File.join(@root, "outer")
    env = { "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "protocol.file.allow", "GIT_CONFIG_VALUE_0" => "always" }
    env.each { |key, value| ENV[key] = value }
    2.times do
      FileUtils.mkdir_p(outer)
      PinnedCheckout.git!(outer, "init", "-q")
      %w[sub unused].each { |name| PinnedCheckout.git!(outer, "submodule", "--quiet", "add", "--name", "named-#{name}", inner, name) }
      @upstream = outer
      git("commit", "-q", "-m", "x")
      inner, outer = outer, File.join(@root, "outermost")
    end
    checkout(git("rev-parse", "HEAD").strip, submodules: { "sub" => ["sub"] })
    assert_equal "2\n", read("sub/sub/a.txt")
    refute File.exist?(File.join(@dir, "unused", ".git"))
    refute File.exist?(File.join(@dir, "sub", "unused", ".git"))
  ensure
    env.each_key { |key| ENV.delete(key) }
  end

  def test_a_second_checkout_does_not_need_the_upstream
    checkout(@old)
    FileUtils.rm_rf([@dir, @upstream])
    assert checkout(@old)
    assert_equal "1\n", read("a.txt")
    assert_raises(PinnedCheckout::Error) { checkout(@new) }
  end

  def test_an_interrupted_move_is_finished_by_the_next_one
    checkout(@old)
    assert_raises(PinnedCheckout::Error) { checkout(@new, patches: [patch(9, 5)]) }
    assert checkout(@new)
    assert_equal "2\n", read("a.txt")
  end
end
