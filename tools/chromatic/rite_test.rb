require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "rite"

class ChromaticRiteTest < Minitest::Test
  OFFICIAL = File.expand_path("../../vendor/chromatic_fpga/esp32t", __dir__)
  COPIED = %w[evt1_x2.gprj impl/evt1_x2_process_config.json src/top.v src/board/evt1_x2/evt1_x2.sdc src/rtl/BSP/system_monitor.sv].freeze
  ROM = "52\n49\n".freeze

  def setup
    skip "vendor/chromatic_fpga is not there (rake chromatic:setup)" unless File.directory?(OFFICIAL)
  end

  def tree(dir)
    COPIED.each do |f|
      FileUtils.mkdir_p File.dirname(File.join(dir, f))
      FileUtils.cp File.join(OFFICIAL, f), File.join(dir, f)
    end
    dir
  end

  def read(dir, file) = File.read(File.join(dir, file))

  def test_overlay_passes_the_invariants_and_makes_the_edits
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      assert_empty ChromaticInvariants.violations(d, rite: true)
      top = read(d, "src/top.v")
      assert_equal 1, top.scan("chromatic_rite_emu u_emu_system_top(").size
      assert_equal 0, top.scan(/\bemu_system_top\s+u_emu_system_top/).size
      assert_includes top, ".latched_cart_rst_n (latched_cart_rst_n),\n        .rite_led(rite_led)\n    );"
      assert_includes top, "wire [2:0]  rite_led;"
      assert_equal [18, 12], ChromaticInvariants.version(read(d, "src/rtl/BSP/system_monitor.sv"))
      assert_equal ROM, read(d, "src/rite/rom.hex")
      assert_equal File.read(ChromaticFont::HEX), read(d, "src/rite/font8x16.hex")
    end
  end

  TOP_REMOVED = [".latched_cart_rst_n (latched_cart_rst_n)", "FPGA_LED_B <= 1'd0; //1'd0;", "FPGA_LED_B <= 1'd1;", "FPGA_LED_B <= 1'd1;",
                 "FPGA_LED_B <= 1'd1;", "FPGA_LED_B <= 1'd1;", "FPGA_LED_G <= 1'd0;", "FPGA_LED_G <= 1'd0;//1'd0;", "FPGA_LED_G <= 1'd1;",
                 "FPGA_LED_G <= 1'd1;", "FPGA_LED_G <= secondCounter[4];", "FPGA_LED_R <= 1'd0;", "FPGA_LED_R <= 1'd0;",
                 "FPGA_LED_R <= 1'd0; //1'd0;", "FPGA_LED_R <= 1'd1;", "FPGA_LED_R <= 1'd1;", "emu_system_top u_emu_system_top(", "end",
                 "end else begin", "end else if (LED_Green) begin", "end else if (LED_Red) begin", "end else if (LED_Yellow) begin",
                 "if (LED_White) begin"].freeze
  TOP_ADDED = [".latched_cart_rst_n (latched_cart_rst_n),", ".rite_led(rite_led)", "FPGA_LED_B <= rite_led[0];", "FPGA_LED_G <= rite_led[1];",
               "FPGA_LED_R <= rite_led[2];", "chromatic_rite_emu u_emu_system_top(", "wire [2:0]  rite_led;"].freeze

  def line_changes(before, after)
    tb = before.lines.map(&:strip).tally
    ta = after.lines.map(&:strip).tally
    removed = tb.flat_map { |l, n| [l] * [n - ta.fetch(l, 0), 0].max }
    added = ta.flat_map { |l, n| [l] * [n - tb.fetch(l, 0), 0].max }
    [removed.sort, added.sort]
  end

  def test_top_changes_exactly_the_instance_the_led_port_and_the_led_colors
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      assert_equal [TOP_REMOVED, TOP_ADDED], line_changes(read(OFFICIAL, "src/top.v"), read(d, "src/top.v"))
    end
  end

  def test_project_lists_the_package_before_the_core_and_everything_before_top
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      paths = read(d, "evt1_x2.gprj").scan(/<File path="([^"]+)"/).flatten
      rite = paths.grep(%r{\Asrc/rite/})
      assert_equal %w[rite_image_pkg.sv rite_mmio_pkg.sv rite_int_pkg.sv rite_ram.sv rite_rom.sv rite_int.sv rite_core.sv rite_mmio.sv chromatic_rite_video.sv chromatic_rite_psg.sv chromatic_rite_emu.sv rom.hex font8x16.hex], rite.map { |p| File.basename(p) }
      assert_operator paths.index(rite.last), :<, paths.index("src/top.v")
      rite.each { |p| assert File.file?(File.join(d, p)), p }
    end
  end

  def test_each_edit_raises_when_its_text_is_missing_or_repeated
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      assert_raises(RuntimeError) { ChromaticRite.edit_top!(d) }
    end
    Dir.mktmpdir do |d|
      tree(d)
      path = File.join(d, "src/top.v")
      File.write(path, File.read(path) + "    emu_system_top u_emu_system_top(\n")
      err = assert_raises(RuntimeError) { ChromaticRite.edit_top!(d) }
      assert_match(/matches 2 times/, err.message)
    end
  end

  def test_sdc_drops_only_the_two_cartridge_to_cpu_exceptions
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      before = File.readlines(File.join(OFFICIAL, "src/board/evt1_x2/evt1_x2.sdc"))
      after = File.readlines(File.join(d, "src/board/evt1_x2/evt1_x2.sdc"))
      assert_equal 2, (before - after).size
      assert((before - after).all? { |l| l.start_with?("set_multicycle_path") && l.include?("u_emu_system_top/u_cart/CART_DIN_r1_") })
      assert_empty after - before
    end
  end

  def test_sdc_constraining_inside_the_emu_is_refused
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      sdc = File.join(d, "src/board/evt1_x2/evt1_x2.sdc")
      File.write(sdc, File.read(sdc) + "set_false_path -from [get_regs {u_emu_system_top/u_gb/x}]\n")
      assert(ChromaticInvariants.violations(d, rite: true).any? { |b| b.include?("sdc") })
    end
  end

  def test_official_top_is_not_a_rite_top
    Dir.mktmpdir do |d|
      bad = ChromaticInvariants.rite_violations(tree(d))
      assert(bad.any? { |b| b.include?("instantiate chromatic_rite_emu") })
      assert(bad.any? { |b| b.include?("rite_led") })
    end
  end

  def test_rite_reset_must_follow_power_good
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      wrapper = File.join(d, "src/rite/chromatic_rite_emu.sv")
      File.write(wrapper, File.read(wrapper).gsub("POWER_GOOD", "reset_n"))
      assert(ChromaticInvariants.violations(d, rite: true).any? { |b| b.include?("POWER_GOOD") })
    end
  end

  def test_power_chain_into_the_wrapper_must_stay
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      path = File.join(d, "src/top.v")
      File.write(path, File.read(path).sub(".POWER_GOOD(cartridge_ready)", ".POWER_GOOD(1'b1)"))
      assert(ChromaticInvariants.violations(d, rite: true).any? { |b| b.include?("POWER_GOOD(cartridge_ready)") })
    end
  end

  def test_esp32_and_charger_lines_must_stay_untouched
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      path = File.join(d, "src/top.v")
      File.write(path, File.read(path).sub("assign CHG_EN_FPGA = 1'b1;", "assign CHG_EN_FPGA = 1'b0;"))
      assert(ChromaticInvariants.violations(d, rite: true).any? { |b| b.include?("CHG_EN_FPGA") })
    end
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      path = File.join(d, "src/top.v")
      File.write(path, File.read(path).sub("ESP32_EN <= 0;", "ESP32_EN <= 1;"))
      assert(ChromaticInvariants.violations(d, rite: true).any? { |b| b.include?("ESP32_EN") })
    end
  end

  def test_led_lock_branch_must_stay_all_off
    Dir.mktmpdir do |d|
      ChromaticRite.apply!(tree(d), rom_hex: ROM)
      path = File.join(d, "src/top.v")
      File.write(path, File.read(path).sub("FPGA_LED_G <= 1'b1;  ", "FPGA_LED_G <= 1'b0;  "))
      assert(ChromaticInvariants.violations(d, rite: true).any? { |b| b.include?("~lock_o") })
    end
  end

  def testbench_output
    skip "verilator is not installed" unless system("which verilator > /dev/null 2>&1")
    skip "fpga/rite/lcd.hex is not there" unless File.file?(File.join(ChromaticRite::ROOT, "fpga/rite/lcd.hex"))
    self.class.instance_variable_get(:@testbench) || self.class.instance_variable_set(:@testbench, ChromaticRite.testbench)
  end

  def test_wrapper_testbench_passes_on_verilator
    assert_includes testbench_output, "PASS chromatic_rite_emu_tb"
  end

  def grid_at(ms)
    grid = Array.new(ChromaticFont::ROWS) { Array.new(ChromaticFont::COLS, 0x20) }
    File.readlines(File.join(ChromaticRite::ROOT, "fpga/rite/lcd.pins"), chomp: true).each do |l|
      kind, at, x, y, c = l.split
      next unless kind == "lcd" && at.to_i <= ms
      grid[y.to_i][x.to_i] = c.to_i & 0xff if x.to_i < ChromaticFont::COLS && y.to_i < ChromaticFont::ROWS
    end
    grid
  end

  def test_wrapper_frame_is_the_grid_the_host_log_puts_on_the_screen
    out = testbench_output
    row_ms = out.scan(/^ROW (\d+) (\d+)$/).map { |r, ms| [r.to_i, ms.to_i] }.to_h
    lines = out.scan(/^LINE (\d+) ([0-9a-f]+)$/).to_h { |n, hex| [n.to_i, hex.scan(/.{4}/).map { |p| p.to_i(16) }] }
    assert_equal (0..8).to_a, row_ms.keys
    assert_equal (0...ChromaticFont::HEIGHT).to_a, lines.keys
    assert(lines.values.all? { |l| l.size == ChromaticFont::WIDTH })
    assert_operator row_ms.values_at(0, 1, 2, 3, 4).max, :<, 12, "rows 0 to 4 must be read before the first counter update"
    row_ms.each do |r, ms|
      expected = ChromaticFont.render(grid_at(ms))
      16.times { |i| assert_equal expected[r * 16 + i], lines[r * 16 + i], "row #{r} line #{i} at ms #{ms}" }
    end
    assert_equal "RITE CORE", grid_at(row_ms[0])[0][0, 9].pack("C*")
    assert_equal [ChromaticFont::BG, ChromaticFont::FG], lines.values.flatten.uniq.sort
  end
end
