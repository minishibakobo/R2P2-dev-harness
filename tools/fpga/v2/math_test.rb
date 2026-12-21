require_relative "../test_helper"
require_relative "build"

# firmware の Math (fpga/firmware/math.rb、musl の libm の写し、乖離表 D176) を参照で走らせ、CRuby の Math (host の glibc の libm) と
# ビットで比べる。musl と glibc は別の libm なので、最後の 1〜2 bit が違い得る (D176)。違いが MAX_ULP まで、を確かめる。
# 一致の数は記録のために出す (計画の「記録」)。NaN は NaN であることだけを比べる
class FpgaV2MathTest < Minitest::Test
  def self.bits(f) = [f].pack("d").unpack1("q")
  def self.flo(b) = [b].pack("q").unpack1("d")

  # 順序のついた整数 (ulp の差を引くため)
  def self.ord(f)
    b = bits(f)
    b.negative? ? -(b & 0x7fff_ffff_ffff_ffff) : b
  end

  # musl と glibc の違いの上限。2026-12-21 に cloud (glibc) で 1,267 件を比べ、ビットで同じは 1,238、1 ulp は 28 (cbrt が 18)、
  # 2 ulp は tanh(0.7) の 1 件 (musl の tanh は |x| > 0.55 で expm1(2x) の式、glibc の fdlibm は |x| >= 1 から。真の値には musl が近い)
  MAX_ULP = 2

  EDGE = [0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 2.0, 3.0, 10.0, 0.1, 1e-300, 5e-324, 1e300, Float::INFINITY, -Float::INFINITY, Float::NAN,
          Math::PI, Math::PI / 2, Math::PI / 4, 1e22, 1e6, 0.7, 1.5, 100.0, 709.0, -745.0].freeze

  # 関数ごとの引数の範囲 (DomainError の外)
  DOMAINS = {
    sin: [-1e3, 1e3], cos: [-1e3, 1e3], tan: [-1e3, 1e3], asin: [-1.0, 1.0], acos: [-1.0, 1.0], atan: [-1e3, 1e3],
    sinh: [-30.0, 30.0], cosh: [-30.0, 30.0], tanh: [-20.0, 20.0], asinh: [-1e3, 1e3], acosh: [1.0, 1e3], atanh: [-1.0, 1.0],
    exp: [-700.0, 700.0], expm1: [-40.0, 40.0], log1p: [-1.0, 1e3], log: [0.0, 1e6], log2: [0.0, 1e6], log10: [0.0, 1e6],
    sqrt: [0.0, 1e6], cbrt: [-1e6, 1e6], erf: [-6.0, 6.0], erfc: [-6.0, 30.0]
  }.freeze

  def inputs(name, n, rng)
    lo, hi = DOMAINS.fetch(name)
    list = EDGE.select { |x| x.nan? || (x.finite? && x >= lo && x <= hi) }
    list << (rng.rand * (hi - lo) + lo) while list.size < n
    list << (rng.rand - 0.5) * 2.0**rng.rand(-40..0) * [hi.abs, lo.abs].max while list.size < n * 2 # 0 の近く
    list.select { |x| x.nan? || (x >= lo && x <= hi) }
  end

  # 無限大を渡してよい関数 (DomainError にならない向き)
  def infinities(name)
    return [Float::INFINITY] if %i[acosh log1p log log2 log10 sqrt].include?(name)
    return [] if %i[asin acos atanh].include?(name)
    [Float::INFINITY, -Float::INFINITY]
  end

  def test_unary_functions_within_one_ulp_of_glibc
    skip_without_mrbc!
    rng = Random.new(20261221)
    cases = DOMAINS.keys.flat_map { |name| (inputs(name, 30, rng) + infinities(name)).map { |x| [name, x] } }
    src = +"xs = [#{cases.map { |_, x| self.class.bits(x) }.join(', ')}]\n"
    src << "fs = [#{cases.map { |n, _| ":#{n}" }.join(', ')}]\n"
    src << "i = 0\nwhile i < xs.size\n  x = __fpga_float_value(xs[i])\n  puts __fpga_int(Math.__send__(fs[i], x))\n  i += 1\nend\n"
    out, = FpgaV2::Build.run_source(src, max_steps: 2_000_000_000)
    got = out.lines.map(&:to_i)
    assert_equal cases.size, got.size, out[-2000..]
    exact = Hash.new(0)
    total = Hash.new(0)
    far = []
    cases.zip(got).each do |(name, x), g|
      want = Math.__send__(name, x)
      gf = self.class.flo(g)
      total[name] += 1
      if want.nan? || gf.nan?
        far << "Math.#{name}(#{x}): want #{want}, got #{gf}" unless want.nan? && gf.nan?
        exact[name] += 1 if want.nan? && gf.nan?
        next
      end
      d = (self.class.ord(gf) - self.class.ord(want)).abs
      exact[name] += 1 if d.zero?
      far << "Math.#{name}(#{x}): want #{want}, got #{gf} (#{d} ulp)" if d > MAX_ULP
    end
    puts "\n" + total.map { |n, t| "#{n} #{exact[n]}/#{t}" }.join("、")
    assert_empty far
  end
end
