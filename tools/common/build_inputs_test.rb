require "minitest/autorun"
require "tmpdir"
require_relative "build_inputs"

class BuildInputsTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @tree = File.join(@dir, "tree")
    @source = File.join(@dir, "gem.rb")
    @compiler = File.join(@dir, "cc")
    @output = File.join(@dir, "out")
    @record = File.join(@dir, "record.json")
    @env = {}
    @settings = {}
    write(@source, "1")
    write(File.join(@tree, "a.c"), "1")
    write(File.join(@tree, ".gitignore"), "*.o\n")
    git("init", "-q")
    commit
    self.compiler_version = 1
    @builds = []
    assert build
    refute build
    @builds.clear
  end

  def teardown = FileUtils.rm_rf(@dir)

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def git(*args) = BuildInputs.git(@tree, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", *args)

  def commit
    git("add", ".")
    git("commit", "-q", "-m", "x")
  end

  def compiler_version=(version)
    write(@compiler, "#!/bin/sh\necho #{version}\n")
    File.chmod(0o755, @compiler)
  end

  def build(files: [@source], output: "built")
    inputs = BuildInputs.collect(trees: [@tree], files: files, compilers: [@compiler], settings: @settings, env: @env)
    inputs.build(@record, -> { Dir[@output] }, clean: -> { @builds << :clean }) do
      @builds << :build
      File.write(@output, output) if output
    end
  end

  # 入力の種類ごとに 1 つずつ変え、作り直すことと、次は省くことを見る
  def assert_rebuilds(*steps, **options)
    assert build(**options), "a changed input must rebuild"
    assert_equal steps, @builds
    refute build(**options)
  end

  def test_the_commit = (write(File.join(@tree, "a.c"), "2"); commit; assert_rebuilds(:clean, :build))
  def test_a_patch_on_the_tree = (write(File.join(@tree, "a.c"), "2"); assert_rebuilds(:clean, :build))
  def test_a_new_file_in_the_tree = (write(File.join(@tree, "b.c"), "1"); assert_rebuilds(:clean, :build))
  def test_the_compiler = (self.compiler_version = 2; assert_rebuilds(:clean, :build))
  def test_a_variable_that_changes_the_build = (@env["CFLAGS"] = "-O0"; assert_rebuilds(:clean, :build))
  def test_a_setting = (@settings = { defaults: "spiram" }; assert_rebuilds(:clean, :build))
  def test_a_replaced_output = (File.write(@output, "someone else's"); assert_rebuilds(:clean, :build))
  def test_a_lost_output = (File.delete(@output); assert_rebuilds(:clean, :build))

  def test_an_input_that_appeared
    write(other = File.join(@dir, "other.rb"), "1")
    assert_rebuilds(:clean, :build, files: [@source, other])
  end

  # 中身だけが変わった時は続きから build する。mtime が古いままでも、道具が気づくように触る
  def test_a_changed_source_continues_and_is_newer_than_the_old_output
    write(@source, "2")
    File.utime(Time.at(0), Time.at(0), @source)
    assert_rebuilds(:build)
    assert_operator File.mtime(@source), :>, Time.at(0)
  end

  def test_a_new_mtime_alone_does_not_rebuild
    FileUtils.touch(@source, mtime: Time.now + 100)
    refute build
  end

  def test_build_outputs_and_ignored_files_in_the_tree_are_not_inputs
    write(File.join(@tree, "build", "x"), "1")
    write(File.join(@tree, "a.o"), "1")
    refute build
  end

  def test_a_failed_build_is_not_remembered
    write(@source, "2")
    inputs = BuildInputs.collect(trees: [@tree], files: [@source], compilers: [@compiler], env: @env)
    assert_raises(IOError) { inputs.build(@record, -> { [@output] }, clean: -> {}) { raise IOError } }
    assert build
    File.delete(@output)
    assert_raises(RuntimeError) { build(output: nil) }
  end

  def test_no_input_files_is_an_error
    assert_raises(ArgumentError) { build(files: []) }
  end
end
