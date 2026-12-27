require "minitest/autorun"
require "stringio"
require "open3"
require "tmpdir"
require_relative "qemu_board"

class QemuBoardTest < Minitest::Test
  MARK = "\u0001abc "
  BOOT = "ESP-ROM:esp32s3-20210327\r\nboot\r\nLoading app.rb\r\n"

  def console(*chunks)
    @out = StringIO.new
    @err = StringIO.new
    QemuBoard::Console.new(MARK, out: @out, err: @err).tap { |c| chunks.each { |chunk| c.feed(chunk) } }
  end

  def test_only_the_scripts_output
    c = console("#{BOOT}#{MARK}begin\r\nhi\r\nno newline#{MARK}end 3\r\n$> ")
    assert_equal "hi\nno newline", @out.string
    assert_equal "", @err.string
    assert_equal 3, c.status
    assert_nil c.crash
  end

  def test_any_split_gives_the_same_output
    whole = "#{BOOT}#{MARK}begin\r\nあ\r\nx\r#{MARK}raise boom (RuntimeError)\r\n\tapp:1\r\n#{MARK}end 1\r\n".b
    (1..7).each do |size|
      c = console(*whole.scan(/.{1,#{size}}/mn))
      assert_equal "あ\nx\r".b, @out.string.b
      assert_equal "boom (RuntimeError)\n\tapp:1\n", @err.string
      assert_equal 1, c.status
    end
  end

  def test_output_is_not_kept_back
    console("#{MARK}begin\r\nwaiting")
    assert_equal "waiting", @out.string
  end

  def test_crash
    assert_nil console(BOOT, "#{MARK}begin\r\n", "Rebooting...\r\n").crash
    assert_match(/Guru/, console(BOOT, "Guru Meditation Error: x\r\n").crash)
    assert_match(/Guru/, console(BOOT, "#{MARK}begin\r\nGuru Meditation Error: x\r\n").crash)
    refute_nil console(BOOT, "#{MARK}begin\r\n", BOOT).crash
  end

  def test_boot_quotes_what_it_embeds
    env = { "RUBYLIB" => "/a:/b c", "PICO_X" => "it's \\ \#{1}", "RUBY" => "vm", "HOME" => "/root" }
    source = QemuBoard.boot("/s.rb", ["a'b", "日本"], env, mark: MARK, now: Time.at(5))
    assert RubyVM::InstructionSequence.compile(source)
    assert_includes source, %q(ENV['PICO_X'] = 'it\\'s \\\\ #{1}')
    assert_includes source, %q(['a\\'b', '日本'])
    assert_includes source, "['/a', '/b c'].each"
    assert_includes source, "set_hwclock(5)"
    refute_includes source, "/root"
  end

  def test_mismatch
    a, b = "a" * 40, "b" * 40
    assert_nil QemuBoard.mismatch({}, a)
    assert_nil QemuBoard.mismatch({ "PICO_PICORUBY_REVISION" => a }, a)
    message = QemuBoard.mismatch({ "PICO_PICORUBY_REVISION" => b }, a)
    [a, b, "rake esp32:qemu:setup"].each { |text| assert_includes message, text }
  end

  # qemu_pins.rb か qemu_build.rb を変えて pack を忘れると、cloud の setup が build になり、5分を超えてキャッシュされなくなる
  def test_the_committed_firmware_is_of_this_version
    assert File.file?(QemuBoard::FIRMWARE), "rake esp32:qemu:setup esp32:qemu:check esp32:qemu:pack を回し、#{QemuBoard::FIRMWARE} を commit する"
    revision, status = Open3.capture2("tar", "-xJOf", QemuBoard::FIRMWARE, "picoruby-revision")
    assert status.success?
    assert_equal QemuPins::PICORUBY.sha, revision
  end

  def test_bundler_stays_on_the_host
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(["#{dir}/gem/bundler", "#{dir}/lib"])
      ["main.rb", "gem/bundler/setup.rb", "gem/bundler.rb", "lib/a.rb"].each { |f| File.write("#{dir}/#{f}", "") }
      assert_equal ["#{dir}/main.rb", "#{dir}/lib/a.rb"], QemuBoard.files("#{dir}/main.rb", { "RUBYLIB" => "#{dir}/gem:#{dir}/lib" })
    end
  end

  def test_files
    Dir.mktmpdir do |dir|
      %w[main.rb lib/a.rb lib/n/b.rb pt/t.rb other.rb].each do |name|
        FileUtils.mkdir_p(File.dirname("#{dir}/#{name}"))
        File.write("#{dir}/#{name}", "")
      end
      found = QemuBoard.files("#{dir}/main.rb", { "RUBYLIB" => "#{dir}/lib:#{dir}/lib", "PICO_PICOTEST" => "#{dir}/pt" })
      json, found = found.partition { |path| path == "#{QemuBoard::RUNTIME}/json/json.rb" }
      assert_operator json.size, :<=, 1 # setup の後だけある
      assert_equal %w[lib/a.rb lib/n/b.rb main.rb pt/t.rb], found.map { |path| path.delete_prefix("#{dir}/") }.sort
    end
  end
end
