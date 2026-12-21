require_relative "../test_helper"
require_relative "host_gcov"

class FpgaV2HostGcovTest < Minitest::Test
  HG = FpgaV2::HostGcov

  # gcov は vendor/picoruby の rake の MRUBY_BUILD_DIR を cwd と記録し、file を `../mrbgems/…` と書く
  def test_source_reads_relative_names_from_vendor_picoruby
    skip_without_vendor!
    want = File.join(FpgaV2::Inventory::MRUBY_DIR, "src", "array.c")
    assert_equal want, HG.source("../mrbgems/picoruby-mruby/lib/mruby/src/array.c", HG::DIR)
    assert_equal want, HG.source(want, "/")
  end

  # vendor/picoruby の外 (build の dir が作る gem_init.c、system の header) は測らない
  def test_source_ignores_files_outside_vendor_picoruby
    assert_nil HG.source("/usr/include/stdio.h", "/")
    assert_nil HG.source("host/mrbgems/mruby-fiber/gem_init.c", HG::DIR)
  end
end
