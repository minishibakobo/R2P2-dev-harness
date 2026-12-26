# 総勘定元帳の検査 (Ruby コード): 残高が今のマイクロ命令と予算に合い、文書が今の仕訳から作った物で、PL の合計が合う
require "minitest/autorun"
require_relative "ledger"
require_relative "../synth"

class FpgaV2LedgerTest < Minitest::Test
  L = FpgaV2::Ledger
  def book = L.load
  def pl = JSON.parse(File.read(L::PL))
  def all = pl.flat_map { |kind, jobs| jobs.map { |k, s| ["#{kind} #{k}", s] } }

  def test_the_balance_is_the_current_microcode
    assert_equal FpgaV2::Ucode.build.code.size, book.balance[:words], "post the change to fpga/v2/ledger.rb"
  end

  def test_the_limits_are_the_budget
    budget = FpgaSynth::TARGETS.fetch("rite_v2_sys")[:budget][:gw5a]
    assert_equal budget, L::LIMITS.slice(*budget.keys)
    L::LIMITS.each { |k, lim| assert_operator book.balance[k], :<=, lim, k }
  end

  def test_the_totals_agree
    all.each do |k, s|
      assert_equal s["booked"], s["kinds"].values.sum, k
      assert_equal s["booked"], s["app"] + s["firmware"], k
      assert_equal s["booked"], s["lines"], k
      assert_equal s["booked"], s["waits"].sum, k
    end
  end

  # 最後に測った物が、最後の仕訳の数
  def test_the_work_is_the_last_measurement
    pl["ideal"].each { |k, s| assert_equal book.work.fetch(k.to_sym), s["cycles"], k }
  end

  def test_the_document_is_current = assert_equal(book.document(pl), File.read(L::DOC, encoding: "UTF-8"), "rake fpga:v2:ledger")

  def test_a_bad_posting_stops
    b = book
    assert_raises(ArgumentError) { b.entry("small-helpers", "x", "again", state: :adopted) }
    assert_raises(ArgumentError) { b.entry("x", "x", "typo", state: :adopted, luts: 3) }
  end
end
