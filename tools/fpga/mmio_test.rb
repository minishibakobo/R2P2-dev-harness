require "minitest/autorun"
require_relative "mmio"
require_relative "v2/layout"

# 装置の番地の正本 (tools/fpga/mmio.rb) と、そこから取る物 (SV の package、v2 の layout.rb)、docs/spec.md の表が揃っていること
class FpgaMmioTest < Minitest::Test
  SPEC = File.join(FpgaMmio::ROOT, "docs", "spec.md")

  def test_package_is_generated_from_the_table
    assert_equal FpgaMmio.pkg, File.read(FpgaMmio::PKG, encoding: "UTF-8"), "fpga/rtl/rite_mmio_pkg.sv is stale: run rake fpga:rite:hex"
  end

  def test_v2_layout_takes_the_same_addresses
    %w[GPIO_OUT GPIO_DIR GPIO_IN GPIO_PULL_UP GPIO_PULL_DOWN TIMER_TICKS WFI IRQ RNG].each do |n|
      assert_equal FpgaMmio.const_get(n), FpgaV2::Layout.const_get("MMIO_#{n}"), n
    end
    assert_equal FpgaMmio::BASE, FpgaV2::Layout::MMIO_BASE
    assert_equal FpgaMmio::IRQ_TICK, FpgaV2::Layout::MMIO_IRQ_TICK
  end

  # docs/spec.md §10「Chromatic の装置の番地」の表の行 (| 0x0400_0000 | `MMIO_GPIO_OUT` | ...) と正本が同じ
  def test_spec_table_matches
    text = File.read(SPEC, encoding: "UTF-8")
    section = text[/^### Chromatic の装置の番地.*?(?=^### )/m] or flunk "no address table in docs/spec.md"
    rows = section.scan(/^\| 0x([0-9A-F]{4})_([0-9A-F]{4}) \| `MMIO_([A-Z_]+)` \|/).map { |hi, lo, n| [n, "#{hi}#{lo}".hex] }
    assert_equal FpgaMmio::TABLE.to_a, rows
  end

  def test_addresses_are_distinct_words_above_the_base
    addrs = FpgaMmio::TABLE.values
    assert_equal addrs.uniq, addrs
    assert(addrs.all? { |a| a >= FpgaMmio::BASE && (a % 4).zero? })
  end
end
