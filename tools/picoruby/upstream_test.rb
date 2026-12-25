require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "upstream"

# 写し元の C の取り出し (網は使わない)
class PicorubyUpstreamTest < Minitest::Test
  U = PicorubyUpstream
  C = <<~'SRC'
    #define TWICE(x) \
      ((x) * 2)
    static int helper(int a);
    /* helper(1) { } */
    static int
    helper(int a)
    {
      char c = '}'; const char *s = "}{";
      return a ? TWICE(a) : 0;
    }
    int other(void) { return helper(1); }
    struct pair { int a; struct { int b; } in; };
    typedef struct { int z; } point;
      CASE(OP_NOP, Z) { NEXT; }
      CASE(OP_MOVE, BB) { regs[a] = regs[b]; NEXT; }
      L_RAISE:
        goto x;
  SRC

  def one(name, **o) = U.definition(C, name, **o)&.join("\n")

  def test_a_function_is_its_whole_body_and_nothing_else
    assert_match(/\A\s*static int\s+helper\(int a\).*return a \? TWICE\(a\) : 0;\s*\}\z/m, one("helper"))
    refute_includes one("helper"), "other"
  end

  def test_macros_structs_typedefs_and_opcodes
    assert_includes one("TWICE"), "((x) * 2)"
    assert_match(/\Astruct pair \{.*\}\z/, one("pair"))
    assert_equal "typedef struct { int z; } point;", one("point")
    assert_includes one("OP_NOP"), "NEXT"
    refute_includes one("OP_NOP"), "regs"
    assert_includes one("L_RAISE"), "goto x"
  end

  def test_a_name_that_is_gone_is_nil = assert_nil(one("missing"))

  # rake picoruby:c: submodule の中の file は、その版が指す submodule の commit から取る
  def test_bodies_come_from_the_commit_of_the_submodule
    Dir.mktmpdir do |d|
      git = ->(*a) { U.git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", *a, dir: d) }
      git.("init", "-q")
      FileUtils.mkdir_p File.join(d, "src")
      File.write(File.join(d, "src/x.c"), C)
      git.("add", ".")
      git.("commit", "-qm", "x")
      vers = { "" => { dir: "/nonexistent", new: "HEAD" }, U::MRUBY => { dir: d, new: "HEAD" } }
      real = U.method(:versions)
      U.define_singleton_method(:versions) { |*| vers }
      got = U.bodies("src/x.c", %w[helper missing], "any")
      assert_match(/\Astatic int\nhelper\(int a\)\n\{/, got["helper"])
      assert_nil got["missing"]
    ensure
      U.define_singleton_method(:versions, real) if real
    end
  end

  def test_a_ruby_def
    src = "class A\n  def go(x)\n    if x\n      1\n    end\n  end\n\n  def stop; end\nend\n"
    assert_equal ["  def go(x)\n    if x\n      1\n    end\n  end"], U.definition(src, "go", ruby: true)
  end

  def test_the_lock_names_a_commit_and_rake_reads_it
    assert_match(/\A\h{40}\z/, U.locked)
    assert_includes File.read(File.join(U::ROOT, "Rakefile")), "picoruby.lock"
  end

  # 注釈は mruby か picoruby の置き場に読み替えられ、よく知った物が入っている
  def test_annotations_cover_the_firmware
    anns = U.annotations
    assert_operator anns.size, :>, 2000
    assert_equal "#{U::MRUBY}/src/vm.c", U.full_path("src/vm.c")
    assert_equal "mrbgems/picoruby-gpio/src/gpio.c", U.full_path("picoruby-gpio/src/gpio.c")
    assert(anns.any? { |a| a.path == "src/gc.c" && a.owner.include?("__fpga_gc_mark") })
  end
end
