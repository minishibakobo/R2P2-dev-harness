# firmware: mruby-math の C (mrbgems/mruby-math/src/math.c) と、それが呼ぶ libm の関数 (D176)。
# libm (C の sin、exp ほか) は板の C の library で、mruby の C の外にある。firmware は musl 1.2.5 の src/math の写しで、
# double の演算は soft-float の helper (D50)。exp、log、log2 は glibc と同じ表の版 (ARM の optimized-routines)、ほかは fdlibm 系。
# sqrt は正しく丸めた値 (1 つに決まる) を整数の開平で出す。値は double のビット (64bit の2の補数の Integer)。
# C の double の配列 (rem_pio2 の y[2]、__rem_pio2_large の f / q / fq / iq) は temp_alloc の記憶 (D84) に 8 バイトずつ置く
class Object
  # --- libm の helper (D176)

  # 表の i 番目 (8 バイト、big endian)。表は sym のメソッドの irep の pool で、行ごとに 1 つの 8 バイトの文字列
  # (mrbc は並べた文字列の literal を行ごとの pool に置き、同じ文字列は 1 つにまとめるので、表の中の値は全部違うこと)
  # C: none (D176)
  def __fpga_libm_tab(sym, i)
    pr = __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(sym)), -4) # L:IMG_object_class 可視性の bit を除く
    ir = __fpga_ld32(pr + 8) # L:P_BODY
    a = __fpga_lo(__fpga_ldv(__fpga_ld32(ir + 20) + i * 16)) # L:I_POOL L:VALUE
    __fpga_or(__fpga_shl(__fpga_ld32(a), 32), __fpga_ld32(a + 4))
  end

  # 多項式の係数の表 (__fpga_libm_consts) の i 番目
  # C: none (D176)
  def __fpga_libm_c(i)
    __fpga_libm_tab(:__fpga_libm_consts, i)
  end

  # c[i] + z*(c[i+1] + z*(... + z*c[i+n-1])) (C の入れ子の多項式と同じ順で丸める)。c は __fpga_libm_consts
  # C: none (D176)
  def __fpga_libm_poly(z, i, n)
    k = i + n - 1
    acc = __fpga_libm_c(k)
    while k > i
      k -= 1
      acc = __fpga_f64_add(__fpga_libm_c(k), __fpga_f64_mul(z, acc))
    end
    acc
  end

  # C の double の配列の読み書き (temp_alloc の記憶、D84)
  # C: none (D176)
  def __fpga_libm_ld64(p, i)
    __fpga_or(__fpga_shl(__fpga_ld32(p + i * 8), 32), __fpga_ld32(p + i * 8 + 4))
  end

  # C: none (D176)
  def __fpga_libm_st64(p, i, v)
    __fpga_st32(p + i * 8, __fpga_hi(v))
    __fpga_st32(p + i * 8 + 4, __fpga_lo(v))
  end

  # C の (int)i (mrb_int の下 32bit を符号付きで)
  # C: none (D176)
  def __fpga_libm_int32(i)
    i = __fpga_and(i, 4294967295)
    i >= 2147483648 ? i - 4294967296 : i
  end

  # (int64_t)x >> n (算術 shift)
  # C: none (D176)
  def __fpga_libm_sar(x, n)
    return __fpga_shr(x, n) if x >= 0
    -1 - __fpga_shr(-1 - x, n)
  end

  # --- musl src/math の写し

  # 写し元: musl src/math/scalbn.c scalbn
  # C: none (D176)
  def __fpga_libm_scalbn(x, n)
    y = x
    if n > 1023
      y = __fpga_f64_mul(y, 9214364837600034816) # 0x1p1023
      n -= 1023
      if n > 1023
        y = __fpga_f64_mul(y, 9214364837600034816) # 0x1p1023
        n -= 1023
        n = 1023 if n > 1023
      end
    elsif n < -1022
      y = __fpga_f64_mul(y, 243194379878006784) # 0x1p-1022 * 0x1p53
      n += 969
      if n < -1022
        y = __fpga_f64_mul(y, 243194379878006784) # 0x1p-969
        n += 969
        n = -1022 if n < -1022
      end
    end
    __fpga_f64_mul(y, __fpga_shl(1023 + n, 52))
  end

  # 正しく丸めた平方根 (C の sqrt、x86 の sqrtsd)。仮数を 2 bit ずつ開いて 57 bit の根と余りの有無を出し、pack で丸める
  # C: none (D176)
  def __fpga_libm_sqrt(x)
    ax = __fpga_and(x, 9223372036854775807)
    return __fpga_f64_add(x, x) if ax > 9218868437227405312 # NaN
    return x if ax == 0 # ±0
    return -2251799813685248 if x < 0 # 負は既定の NaN
    return x if ax == 9218868437227405312 # +inf
    e = __fpga_shr(x, 52)
    m = __fpga_and(x, 4503599627370495)
    if e == 0
      e = 1
    else
      m += 4503599627370496
    end
    while m < 4503599627370496 # 非正規化数は仮数の頭を 2^52 に
      m = __fpga_shl(m, 1)
      e -= 1
    end
    e -= 1075 # x = m * 2^e
    if __fpga_and(e, 1) == 1
      m = __fpga_shl(m, 1)
      e -= 1
    end
    # m * 2^60 (114 bit まで) の平方根を 2 bit ずつ。根は 2^57 未満、余りは根の 2 倍まで
    root = 0
    rem = 0
    p = 56
    while p >= 0
      sh = 2 * p - 60
      rem = __fpga_or(__fpga_shl(rem, 2), sh >= 0 ? __fpga_and(__fpga_shr(m, sh), 3) : 0)
      t = __fpga_or(__fpga_shl(root, 2), 1)
      if rem >= t
        rem -= t
        root = __fpga_or(__fpga_shl(root, 1), 1)
      else
        root = __fpga_shl(root, 1)
      end
      p -= 1
    end
    root = __fpga_or(root, 1) if rem > 0 # 捨てた桁が 0 でない印 (sticky)
    __fpga_f64_pack(false, (e - 60) / 2, root)
  end

  # 写し元: musl src/math/exp.c specialcase
  # C: none (D176)
  def __fpga_libm_exp_special(tmp, sbits, ki)
    if __fpga_and(ki, 2147483648) == 0
      scale = __fpga_u64_sub(sbits, 4544132024016830464) # 1009 << 52
      return __fpga_f64_mul(9151314442816847872, __fpga_f64_add(scale, __fpga_f64_mul(scale, tmp))) # 0x1p1009
    end
    scale = __fpga_u64_add(sbits, 4602678819172646912) # 1022 << 52
    y = __fpga_f64_add(scale, __fpga_f64_mul(scale, tmp))
    if __fpga_f64_cmp(y, 4607182418800017408) < 0 # 1.0
      lo = __fpga_f64_add(__fpga_f64_sub(scale, y), __fpga_f64_mul(scale, tmp))
      hi = __fpga_f64_add(4607182418800017408, y) # 1.0
      lo = __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(4607182418800017408, hi), y), lo) # 1.0
      y = __fpga_f64_sub(__fpga_f64_add(hi, lo), 4607182418800017408) # 1.0
      y = 0 if __fpga_f64_cmp(y, 0) == 0 # WANT_ROUNDING: -0 を +0 に
    end
    __fpga_f64_mul(4503599627370496, y) # 0x1p-1022
  end

  # 写し元: musl src/math/exp.c exp
  # C: none (D176)
  def __fpga_libm_exp(x)
    abstop = __fpga_and(__fpga_shr(x, 52), 2047)
    if abstop < 969 || abstop >= 1032 # top12(0x1p-54) と top12(512.0)
      return __fpga_f64_add(4607182418800017408, x) if abstop < 969 # 1.0
      if abstop >= 1033 # top12(1024.0)
        return 0 if x == -4503599627370496 # -Infinity
        return __fpga_f64_add(4607182418800017408, x) if abstop >= 2047 # 1.0
        return __fpga_f64_mul(1152921504606846976, 1152921504606846976) if x < 0 # __math_uflow(0)
        return __fpga_f64_mul(8070450532247928832, 8070450532247928832) # __math_oflow(0)
      end
      abstop = 0
    end
    z = __fpga_f64_mul(__fpga_libm_tab(:__fpga_libm_exp_head, 0), x) # InvLn2N
    kd = __fpga_f64_add(z, __fpga_libm_tab(:__fpga_libm_exp_head, 1)) # Shift
    ki = kd
    kd = __fpga_f64_sub(kd, __fpga_libm_tab(:__fpga_libm_exp_head, 1))
    r = __fpga_f64_add(__fpga_f64_add(x, __fpga_f64_mul(kd, __fpga_libm_tab(:__fpga_libm_exp_head, 2))), __fpga_f64_mul(kd, __fpga_libm_tab(:__fpga_libm_exp_head, 3)))
    idx = 2 * __fpga_and(ki, 127)
    top = __fpga_shl(ki, 45)
    tail = __fpga_libm_tab(:__fpga_libm_exp_tab, idx)
    sbits = __fpga_u64_add(__fpga_libm_tab(:__fpga_libm_exp_tab, idx + 1), top)
    r2 = __fpga_f64_mul(r, r)
    tmp = __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(tail, r), __fpga_f64_mul(r2, __fpga_f64_add(__fpga_libm_c(0), __fpga_f64_mul(r, __fpga_libm_c(1))))),
               __fpga_f64_mul(__fpga_f64_mul(r2, r2), __fpga_f64_add(__fpga_libm_c(2), __fpga_f64_mul(r, __fpga_libm_c(3)))))
    return __fpga_libm_exp_special(tmp, sbits, ki) if abstop == 0
    __fpga_f64_add(sbits, __fpga_f64_mul(sbits, tmp))
  end

  # pow の表 (pow_data.c の tab) の行 i の番地。行は C の struct と同じ 32 バイト {invc, pad, logc, logctail} (big endian)。
  # 同じ値の行が 2 つある (c = 1.0) ので、使われない pad に行の番号を入れて全部違う文字列にする
  # C: none (D176)
  def __fpga_libm_pow_row(i)
    pr = __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(:__fpga_libm_pow_tab)), -4) # L:IMG_object_class 可視性の bit を除く
    __fpga_lo(__fpga_ldv(__fpga_ld32(__fpga_ld32(pr + 8) + 20) + i * 16)) # L:P_BODY L:I_POOL L:VALUE
  end

  # 0 でない有限の double のビットが、整数でなければ 0、奇数なら 1、偶数なら 2
  # 写し元: musl src/math/pow.c checkint
  # C: none (D176)
  def __fpga_libm_checkint(iy)
    e = __fpga_and(__fpga_shr(iy, 52), 2047)
    return 0 if e < 1023
    return 2 if e > 1075 # 0x3ff + 52
    return 0 if __fpga_and(iy, __fpga_shl(1, 1075 - e) - 1) > 0
    __fpga_and(iy, __fpga_shl(1, 1075 - e)) == 0 ? 2 : 1
  end

  # 写し元: musl src/math/pow.c specialcase。k < 0 の掛け算は 2 度使うので、gcc は fma にまとめない
  # C: none (D176)
  def __fpga_libm_pow_special(tmp, sbits, ki)
    if __fpga_and(ki, 2147483648) == 0
      scale = __fpga_u64_sub(sbits, 4544132024016830464) # 1009 << 52
      return __fpga_f64_mul(9151314442816847872, __fpga_f64_fma(scale, tmp, scale)) # 0x1p1009
    end
    scale = __fpga_u64_add(sbits, 4602678819172646912) # 1022 << 52
    st = __fpga_f64_mul(scale, tmp)
    y = __fpga_f64_add(scale, st)
    if __fpga_f64_cmp(__fpga_and(y, 9223372036854775807), 4607182418800017408) < 0 # fabs(y) < 1.0
      one = __fpga_f64_cmp(y, 0) < 0 ? -4616189618054758400 : 4607182418800017408 # -1.0 1.0
      lo = __fpga_f64_add(__fpga_f64_sub(scale, y), st)
      hi = __fpga_f64_add(one, y)
      lo = __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(one, hi), y), lo)
      y = __fpga_f64_sub(__fpga_f64_add(hi, lo), one)
      y = __fpga_and(scale, -9223372036854775807 - 1) if __fpga_f64_cmp(y, 0) == 0 # 0 の符号を直す
    end
    __fpga_f64_mul(4503599627370496, y) # 0x1p-1022
  end

  # x ** y。写し元: musl src/math/pow.c pow (log_inline と exp_inline を中に開いた、glibc の e_pow.c と同じ ARM の optimized-routines)。
  # fma の在る CPU の道 (__FP_FAST_FMA) を、gcc が -ffp-contract=fast で fma にまとめる所も含めて写すので、結果は host の glibc とビットで同じ
  # C: none (D176)
  def __fpga_libm_pow(x, y)
    ix = x
    topx = __fpga_u64_shr(x, 52)
    ey = __fpga_and(__fpga_shr(y, 52), 2047)
    neg = false # sign_bias
    if topx == 0 || topx >= 2047 || ey < 958 || ey >= 1086 # top12(0x1p-65) と top12(0x1p63)
      ax = __fpga_and(x, 9223372036854775807)
      ay = __fpga_and(y, 9223372036854775807)
      if ay == 0 || ay >= 9218868437227405312 # zeroinfnan(iy)
        return 4607182418800017408 if ay == 0 || x == 4607182418800017408 # 1.0
        return __fpga_f64_add(x, y) if ax > 9218868437227405312 || ay > 9218868437227405312
        return 4607182418800017408 if ax == 4607182418800017408 # 1.0
        return 0 if (ax < 4607182418800017408) == (y >= 0) # |x| < 1 で y = 無限大、|x| > 1 で y = -無限大
        return 9218868437227405312 # y * y
      end
      if ax == 0 || ax >= 9218868437227405312 # zeroinfnan(ix)
        x2 = __fpga_f64_mul(x, x)
        x2 = __fpga_xor(x2, -9223372036854775807 - 1) if x < 0 && __fpga_libm_checkint(y) == 1
        return y < 0 ? __fpga_f64_div(4607182418800017408, x2) : x2 # 1.0
      end
      if x < 0
        yint = __fpga_libm_checkint(y)
        return -2251799813685248 if yint == 0 # __math_invalid
        neg = yint == 1
        ix = ax
      end
      if ey < 958 || ey >= 1086
        return 4607182418800017408 if ix == 4607182418800017408 # 1.0
        return ix > 4607182418800017408 ? __fpga_f64_add(4607182418800017408, y) : __fpga_f64_sub(4607182418800017408, y) if ey < 958 # 1.0
        return (ix > 4607182418800017408) == (y >= 0) ? 9218868437227405312 : 0 # __math_oflow(0) __math_uflow(0)
      end
      if ix < 4503599627370496 # 非正規化数
        ix = __fpga_f64_mul(ix, 4841369599423283200) # 0x1p52
        ix -= 234187180623265792 # 52 << 52
      end
    end

    # log_inline: hi + tail = log(ix)
    tmp = __fpga_u64_sub(ix, 4604531861337669632) # OFF
    row = __fpga_libm_pow_row(__fpga_and(__fpga_u64_shr(tmp, 45), 127))
    kd = __fpga_f64_from_int(__fpga_libm_sar(tmp, 52))
    z = __fpga_u64_sub(ix, __fpga_and(tmp, -4503599627370496))
    r = __fpga_f64_fma(z, __fpga_libm_ld64(row, 0), -4616189618054758400) # invc -1.0
    t1 = __fpga_f64_fma(kd, __fpga_libm_tab(:__fpga_libm_pow_head, 0), __fpga_libm_ld64(row, 2)) # Ln2hi logc
    t2 = __fpga_f64_add(t1, r)
    lo1 = __fpga_f64_fma(kd, __fpga_libm_tab(:__fpga_libm_pow_head, 1), __fpga_libm_ld64(row, 3)) # Ln2lo logctail
    lo2 = __fpga_f64_add(__fpga_f64_sub(t1, t2), r)
    ar = __fpga_f64_mul(__fpga_libm_tab(:__fpga_libm_pow_head, 2), r)
    ar2 = __fpga_f64_mul(r, ar)
    ar3 = __fpga_f64_mul(r, ar2)
    hi = __fpga_f64_add(t2, ar2)
    lo3 = __fpga_f64_fma(ar, r, __fpga_xor(ar2, -9223372036854775807 - 1))
    lo4 = __fpga_f64_add(__fpga_f64_sub(t2, hi), ar2)
    p = __fpga_f64_fma(r, __fpga_libm_tab(:__fpga_libm_pow_head, 8), __fpga_libm_tab(:__fpga_libm_pow_head, 7))
    p = __fpga_f64_fma(ar2, p, __fpga_f64_fma(r, __fpga_libm_tab(:__fpga_libm_pow_head, 6), __fpga_libm_tab(:__fpga_libm_pow_head, 5)))
    p = __fpga_f64_fma(ar2, p, __fpga_f64_fma(r, __fpga_libm_tab(:__fpga_libm_pow_head, 4), __fpga_libm_tab(:__fpga_libm_pow_head, 3)))
    lo = __fpga_f64_fma(ar3, p, __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(lo1, lo2), lo3), lo4))
    lx = __fpga_f64_add(hi, lo)
    tail = __fpga_f64_add(__fpga_f64_sub(hi, lx), lo)
    ehi = __fpga_f64_mul(y, lx)
    elo = __fpga_f64_fma(y, tail, __fpga_f64_fma(y, lx, __fpga_xor(ehi, -9223372036854775807 - 1)))

    # exp_inline: exp(ehi + elo) に符号を付ける
    sign = neg ? -9223372036854775807 - 1 : 0
    abstop = __fpga_and(__fpga_shr(ehi, 52), 2047)
    if abstop < 969 || abstop >= 1032 # top12(0x1p-54) と top12(512.0)
      return __fpga_or(sign, __fpga_f64_add(4607182418800017408, ehi)) if abstop < 969 # 1.0
      return __fpga_or(sign, ehi < 0 ? 0 : 9218868437227405312) if abstop >= 1033 # top12(1024.0) __math_uflow __math_oflow
      abstop = 0
    end
    shift = __fpga_libm_tab(:__fpga_libm_exp_head, 1)
    ki = __fpga_f64_fma(ehi, __fpga_libm_tab(:__fpga_libm_exp_head, 0), shift) # InvLn2N
    kd = __fpga_f64_sub(ki, shift)
    r = __fpga_f64_fma(kd, __fpga_libm_tab(:__fpga_libm_exp_head, 2), ehi) # NegLn2hiN
    r = __fpga_f64_add(__fpga_f64_fma(kd, __fpga_libm_tab(:__fpga_libm_exp_head, 3), r), elo) # NegLn2loN
    idx = 2 * __fpga_and(ki, 127)
    top = __fpga_shl(neg ? ki + 262144 : ki, 45) # SIGN_BIAS
    sbits = __fpga_u64_add(__fpga_libm_tab(:__fpga_libm_exp_tab, idx + 1), top)
    r2 = __fpga_f64_mul(r, r)
    tmp = __fpga_f64_fma(r2, __fpga_f64_fma(r, __fpga_libm_c(1), __fpga_libm_c(0)), __fpga_f64_add(r, __fpga_libm_tab(:__fpga_libm_exp_tab, idx)))
    tmp = __fpga_f64_fma(__fpga_f64_mul(r2, r2), __fpga_f64_fma(r, __fpga_libm_c(3), __fpga_libm_c(2)), tmp)
    return __fpga_libm_pow_special(tmp, sbits, ki) if abstop == 0
    __fpga_f64_fma(sbits, tmp, sbits)
  end

  # 写し元: musl src/math/log.c log
  # C: none (D176)
  def __fpga_libm_log(x)
    ix = x
    top = __fpga_shr(x, 48)
    if ix >= 4606619468846596096 && ix < 4607473789381378048 # 1.0 - 0x1p-4 と 1.0 + 0x1.09p-4
      return 0 if ix == 4607182418800017408 # 1.0
      r = __fpga_f64_sub(x, 4607182418800017408) # 1.0
      r2 = __fpga_f64_mul(r, r)
      r3 = __fpga_f64_mul(r, r2)
      y = __fpga_f64_mul(r3, __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(__fpga_libm_c(12), __fpga_f64_mul(r, __fpga_libm_c(13))), __fpga_f64_mul(r2, __fpga_libm_c(14))),
                        __fpga_f64_mul(r3, __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(__fpga_libm_c(15), __fpga_f64_mul(r, __fpga_libm_c(16))), __fpga_f64_mul(r2, __fpga_libm_c(17))),
                                      __fpga_f64_mul(r3, __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(__fpga_libm_c(18), __fpga_f64_mul(r, __fpga_libm_c(19))), __fpga_f64_mul(r2, __fpga_libm_c(20))),
                                                    __fpga_f64_mul(r3, __fpga_libm_c(21))))))))
      w = __fpga_f64_mul(r, 4728779608739020800) # 0x1p27
      rhi = __fpga_f64_sub(__fpga_f64_add(r, w), w)
      rlo = __fpga_f64_sub(r, rhi)
      w = __fpga_f64_mul(__fpga_f64_mul(rhi, rhi), __fpga_libm_c(11))
      hi = __fpga_f64_add(r, w)
      lo = __fpga_f64_add(__fpga_f64_sub(r, hi), w)
      lo = __fpga_f64_add(lo, __fpga_f64_mul(__fpga_f64_mul(__fpga_libm_c(11), rlo), __fpga_f64_add(rhi, r)))
      y = __fpga_f64_add(y, lo)
      return __fpga_f64_add(y, hi)
    end
    if top < 16 || top >= 32752
      return __fpga_f64_div(-4616189618054758400, 0) if __fpga_shl(ix, 1) == 0 # __math_divzero(1)
      return x if ix == 9218868437227405312 # Infinity
      return __fpga_f64_div(__fpga_f64_sub(x, x), __fpga_f64_sub(x, x)) if __fpga_and(top, 32768) != 0 || __fpga_and(top, 32752) == 32752 # __math_invalid
      ix = __fpga_f64_mul(x, 4841369599423283200) # 0x1p52
      ix -= 234187180623265792 # 52 << 52
    end
    tmp = __fpga_u64_sub(ix, 4604367669032910848) # OFF
    i = __fpga_and(__fpga_u64_shr(tmp, 45), 127)
    k = __fpga_libm_sar(tmp, 52)
    iz = __fpga_u64_sub(ix, __fpga_and(tmp, -4503599627370496))
    invc = __fpga_libm_tab(:__fpga_libm_log_tab, 2 * i)
    logc = __fpga_libm_tab(:__fpga_libm_log_tab, 2 * i + 1)
    r = __fpga_f64_mul(__fpga_f64_sub(__fpga_f64_sub(iz, __fpga_libm_tab(:__fpga_libm_log_tab2, 2 * i)), __fpga_libm_tab(:__fpga_libm_log_tab2, 2 * i + 1)), invc)
    kd = __fpga_f64_from_int(k)
    w = __fpga_f64_add(__fpga_f64_mul(kd, __fpga_libm_c(4)), logc)
    hi = __fpga_f64_add(w, r)
    lo = __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(w, hi), r), __fpga_f64_mul(kd, __fpga_libm_c(5)))
    r2 = __fpga_f64_mul(r, r)
    y = __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(lo, __fpga_f64_mul(r2, __fpga_libm_c(6))),
                  __fpga_f64_mul(__fpga_f64_mul(r, r2), __fpga_f64_add(__fpga_f64_add(__fpga_libm_c(7), __fpga_f64_mul(r, __fpga_libm_c(8))), __fpga_f64_mul(r2, __fpga_f64_add(__fpga_libm_c(9), __fpga_f64_mul(r, __fpga_libm_c(10))))))),
             hi)
    y
  end

  # 写し元: musl src/math/log2.c log2
  # C: none (D176)
  def __fpga_libm_log2(x)
    ix = x
    top = __fpga_shr(x, 48)
    if ix >= 4606800540372828160 && ix < 4607381812656734208 # 1.0 - 0x1.5b51p-5 と 1.0 + 0x1.6ab2p-5
      return 0 if ix == 4607182418800017408 # 1.0
      r = __fpga_f64_sub(x, 4607182418800017408) # 1.0
      rhi = __fpga_and(r, -4294967296)
      rlo = __fpga_f64_sub(r, rhi)
      hi = __fpga_f64_mul(rhi, __fpga_libm_c(22))
      lo = __fpga_f64_add(__fpga_f64_mul(rlo, __fpga_libm_c(22)), __fpga_f64_mul(r, __fpga_libm_c(23)))
      r2 = __fpga_f64_mul(r, r)
      r4 = __fpga_f64_mul(r2, r2)
      p = __fpga_f64_mul(r2, __fpga_f64_add(__fpga_libm_c(30), __fpga_f64_mul(r, __fpga_libm_c(31))))
      y = __fpga_f64_add(hi, p)
      lo = __fpga_f64_add(lo, __fpga_f64_add(__fpga_f64_sub(hi, y), p))
      lo = __fpga_f64_add(lo, __fpga_f64_mul(r4, __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(__fpga_libm_c(32), __fpga_f64_mul(r, __fpga_libm_c(33))), __fpga_f64_mul(r2, __fpga_f64_add(__fpga_libm_c(34), __fpga_f64_mul(r, __fpga_libm_c(35))))),
                                  __fpga_f64_mul(r4, __fpga_f64_add(__fpga_f64_add(__fpga_libm_c(36), __fpga_f64_mul(r, __fpga_libm_c(37))), __fpga_f64_mul(r2, __fpga_f64_add(__fpga_libm_c(38), __fpga_f64_mul(r, __fpga_libm_c(39)))))))))
      return __fpga_f64_add(y, lo)
    end
    if top < 16 || top >= 32752
      return __fpga_f64_div(-4616189618054758400, 0) if __fpga_shl(ix, 1) == 0 # __math_divzero(1)
      return x if ix == 9218868437227405312 # Infinity
      return __fpga_f64_div(__fpga_f64_sub(x, x), __fpga_f64_sub(x, x)) if __fpga_and(top, 32768) != 0 || __fpga_and(top, 32752) == 32752 # __math_invalid
      ix = __fpga_f64_mul(x, 4841369599423283200) # 0x1p52
      ix -= 234187180623265792 # 52 << 52
    end
    tmp = __fpga_u64_sub(ix, 4604367669032910848) # OFF
    i = __fpga_and(__fpga_u64_shr(tmp, 46), 63)
    k = __fpga_libm_sar(tmp, 52)
    iz = __fpga_u64_sub(ix, __fpga_and(tmp, -4503599627370496))
    invc = __fpga_libm_tab(:__fpga_libm_log2_tab, 2 * i)
    logc = __fpga_libm_tab(:__fpga_libm_log2_tab, 2 * i + 1)
    kd = __fpga_f64_from_int(k)
    r = __fpga_f64_mul(__fpga_f64_sub(__fpga_f64_sub(iz, __fpga_libm_tab(:__fpga_libm_log2_tab2, 2 * i)), __fpga_libm_tab(:__fpga_libm_log2_tab2, 2 * i + 1)), invc)
    rhi = __fpga_and(r, -4294967296)
    rlo = __fpga_f64_sub(r, rhi)
    t1 = __fpga_f64_mul(rhi, __fpga_libm_c(22))
    t2 = __fpga_f64_add(__fpga_f64_mul(rlo, __fpga_libm_c(22)), __fpga_f64_mul(r, __fpga_libm_c(23)))
    t3 = __fpga_f64_add(kd, logc)
    hi = __fpga_f64_add(t3, t1)
    lo = __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(t3, hi), t1), t2)
    r2 = __fpga_f64_mul(r, r)
    r4 = __fpga_f64_mul(r2, r2)
    p = __fpga_f64_add(__fpga_f64_add(__fpga_f64_add(__fpga_libm_c(24), __fpga_f64_mul(r, __fpga_libm_c(25))), __fpga_f64_mul(r2, __fpga_f64_add(__fpga_libm_c(26), __fpga_f64_mul(r, __fpga_libm_c(27))))),
             __fpga_f64_mul(r4, __fpga_f64_add(__fpga_libm_c(28), __fpga_f64_mul(r, __fpga_libm_c(29)))))
    __fpga_f64_add(__fpga_f64_add(lo, __fpga_f64_mul(r2, p)), hi)
  end

  # 写し元: musl src/math/log10.c log10
  # C: none (D176)
  def __fpga_libm_log10(x)
    hx = __fpga_hi(x)
    k = 0
    if hx < 1048576 || hx >= 2147483648
      return __fpga_f64_div(-4616189618054758400, __fpga_f64_mul(x, x)) if __fpga_shl(x, 1) == 0 # -1.0
      return __fpga_f64_div(__fpga_f64_sub(x, x), 0) if hx >= 2147483648
      k -= 54
      x = __fpga_f64_mul(x, 4850376798678024192) # 0x1p54
      hx = __fpga_hi(x)
    elsif hx >= 2146435072
      return x
    elsif hx == 1072693248 && __fpga_lo(x) == 0
      return 0
    end
    hx += 1072693248 - 1072079006 # 0x3ff00000 - 0x3fe6a09e
    k += __fpga_shr(hx, 20) - 1023
    hx = __fpga_and(hx, 1048575) + 1072079006
    x = __fpga_or(__fpga_shl(hx, 32), __fpga_lo(x))
    f = __fpga_f64_sub(x, 4607182418800017408) # 1.0
    hfsq = __fpga_f64_mul(__fpga_f64_mul(4602678819172646912, f), f) # 0.5
    s = __fpga_f64_div(f, __fpga_f64_add(4611686018427387904, f)) # 2.0
    z = __fpga_f64_mul(s, s)
    w = __fpga_f64_mul(z, z)
    t1 = __fpga_f64_mul(w, __fpga_libm_poly(w, 40, 3))
    t2 = __fpga_f64_mul(z, __fpga_libm_poly(w, 43, 4))
    rr = __fpga_f64_add(t2, t1)
    hi = __fpga_and(__fpga_f64_sub(f, hfsq), -4294967296)
    lo = __fpga_f64_add(__fpga_f64_sub(__fpga_f64_sub(f, hi), hfsq), __fpga_f64_mul(s, __fpga_f64_add(hfsq, rr)))
    val_hi = __fpga_f64_mul(hi, 4601495173784928256) # ivln10hi
    dk = __fpga_f64_from_int(k)
    y = __fpga_f64_mul(dk, 4599094494223097856) # log10_2hi
    val_lo = __fpga_f64_add(__fpga_f64_add(__fpga_f64_mul(dk, 4420844829172378422), __fpga_f64_mul(__fpga_f64_add(lo, hi), 4448312028596710869)), __fpga_f64_mul(lo, 4601495173784928256)) # 3.69423907715893078616e-13, 2.50829467116452752298e-11, 4.34294481878168880939e-01
    w = __fpga_f64_add(y, val_hi)
    val_lo = __fpga_f64_add(val_lo, __fpga_f64_add(__fpga_f64_sub(y, w), val_hi))
    __fpga_f64_add(val_lo, w)
  end

  # 写し元: musl src/math/log1p.c log1p
  # C: none (D176)
  def __fpga_libm_log1p(x)
    hx = __fpga_hi(x)
    k = 1
    c = 0
    f = 0
    if hx < 1071284858 || hx >= 2147483648 # 0x3fda827a
      if hx >= 3220176896 # 0xbff00000
        return __fpga_f64_div(x, 0) if x == -4616189618054758400 # -1.0
        return __fpga_f64_div(__fpga_f64_sub(x, x), 0)
      end
      return x if __fpga_and(__fpga_shl(hx, 1), 4294967295) < 2034237440 # 0x3ca00000 << 1
      if hx <= 3218259652 # 0xbfd2bec4
        k = 0
        c = 0
        f = x
      end
    elsif hx >= 2146435072
      return x
    end
    if k != 0
      uf = __fpga_f64_add(4607182418800017408, x) # 1.0
      hu = __fpga_hi(uf)
      hu += 1072693248 - 1072079006
      k = __fpga_shr(hu, 20) - 1023
      if k < 54
        c = k >= 2 ? __fpga_f64_sub(4607182418800017408, __fpga_f64_sub(uf, x)) : __fpga_f64_sub(x, __fpga_f64_sub(uf, 4607182418800017408)) # 1.0
        c = __fpga_f64_div(c, uf)
      else
        c = 0
      end
      hu = __fpga_and(hu, 1048575) + 1072079006
      uf = __fpga_or(__fpga_shl(hu, 32), __fpga_lo(uf))
      f = __fpga_f64_sub(uf, 4607182418800017408) # 1.0
    end
    hfsq = __fpga_f64_mul(__fpga_f64_mul(4602678819172646912, f), f) # 0.5
    s = __fpga_f64_div(f, __fpga_f64_add(4611686018427387904, f)) # 2.0
    z = __fpga_f64_mul(s, s)
    w = __fpga_f64_mul(z, z)
    t1 = __fpga_f64_mul(w, __fpga_libm_poly(w, 40, 3))
    t2 = __fpga_f64_mul(z, __fpga_libm_poly(w, 43, 4))
    rr = __fpga_f64_add(t2, t1)
    dk = __fpga_f64_from_int(k)
    __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(__fpga_f64_add(__fpga_f64_mul(s, __fpga_f64_add(hfsq, rr)), __fpga_f64_add(__fpga_f64_mul(dk, 4461442080421002358), c)), hfsq), f), __fpga_f64_mul(dk, 4604418534311723008)) # 1.90821492927058770002e-10, 6.93147180369123816490e-01
  end

  # 写し元: musl src/math/expm1.c expm1
  # C: none (D176)
  def __fpga_libm_expm1(x)
    hx = __fpga_and(__fpga_hi(x), 2147483647)
    sign = x < 0
    c = 0
    k = 0
    if hx >= 1078159482 # 0x4043687A
      return x if __fpga_f64_nan_p(x)
      return -4616189618054758400 if sign # -1.0
      return __fpga_f64_mul(x, 9214364837600034816) if __fpga_f64_cmp(x, 4649454530587146735) > 0 # o_threshold
    end
    if hx > 1071001154 # 0x3fd62e42
      if hx < 1072734898 # 0x3FF0A2B2
        if sign
          hi = __fpga_f64_add(x, 4604418534311723008) # 6.93147180369123816490e-01
          lo = -4761929956433773450 # -1.90821492927058770002e-10
          k = -1
        else
          hi = __fpga_f64_sub(x, 4604418534311723008) # 6.93147180369123816490e-01
          lo = 4461442080421002358 # 1.90821492927058770002e-10
          k = 1
        end
      else
        k = __fpga_f64_to_int(__fpga_f64_add(__fpga_f64_mul(4609176140021203710, x), sign ? -4620693217682128896 : 4602678819172646912)) # 1.44269504088896338700e+00, -0.5, 0.5
        t = __fpga_f64_from_int(k)
        hi = __fpga_f64_sub(x, __fpga_f64_mul(t, 4604418534311723008)) # 6.93147180369123816490e-01
        lo = __fpga_f64_mul(t, 4461442080421002358) # 1.90821492927058770002e-10
      end
      x = __fpga_f64_sub(hi, lo)
      c = __fpga_f64_sub(__fpga_f64_sub(hi, x), lo)
    elsif hx < 1016070144 # 0x3c900000
      return x
    end
    hfx = __fpga_f64_mul(4602678819172646912, x) # 0.5
    hxs = __fpga_f64_mul(x, hfx)
    r1 = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(hxs, __fpga_libm_poly(hxs, 47, 5))) # 1.0
    t = __fpga_f64_sub(4613937818241073152, __fpga_f64_mul(r1, hfx)) # 3.0
    e = __fpga_f64_mul(hxs, __fpga_f64_div(__fpga_f64_sub(r1, t), __fpga_f64_sub(4618441417868443648, __fpga_f64_mul(x, t)))) # 6.0
    return __fpga_f64_sub(x, __fpga_f64_sub(__fpga_f64_mul(x, e), hxs)) if k == 0
    e = __fpga_f64_sub(__fpga_f64_mul(x, __fpga_f64_sub(e, c)), c)
    e = __fpga_f64_sub(e, hxs)
    return __fpga_f64_sub(__fpga_f64_mul(4602678819172646912, __fpga_f64_sub(x, e)), 4602678819172646912) if k == -1 # 0.5
    if k == 1
      return __fpga_f64_mul(-4611686018427387904, __fpga_f64_sub(e, __fpga_f64_add(x, 4602678819172646912))) if __fpga_f64_cmp(x, -4625196817309499392) < 0 # -2.0, 0.5, -0.25
      return __fpga_f64_add(4607182418800017408, __fpga_f64_mul(4611686018427387904, __fpga_f64_sub(x, e))) # 1.0, 2.0
    end
    twopk = __fpga_shl(1023 + k, 52)
    if k < 0 || k > 56
      y = __fpga_f64_add(__fpga_f64_sub(x, e), 4607182418800017408) # 1.0
      y = k == 1024 ? __fpga_f64_mul(__fpga_f64_mul(y, 4611686018427387904), 9214364837600034816) : __fpga_f64_mul(y, twopk) # 2.0, 0x1p1023
      return __fpga_f64_sub(y, 4607182418800017408) # 1.0
    end
    uf = __fpga_shl(1023 - k, 52)
    return __fpga_f64_mul(__fpga_f64_add(__fpga_f64_sub(x, e), __fpga_f64_sub(4607182418800017408, uf)), twopk) if k < 20 # 1.0
    __fpga_f64_mul(__fpga_f64_add(__fpga_f64_sub(x, __fpga_f64_add(e, uf)), 4607182418800017408), twopk) # 1.0
  end

  # 写し元: musl src/math/__expo2.c __expo2
  # C: none (D176)
  def __fpga_libm_expo2(x, sign)
    scale = 9205357638345293824 # (0x3ff + 2043/2) << 52
    __fpga_f64_mul(__fpga_f64_mul(__fpga_libm_exp(__fpga_f64_sub(x, 4653942887746821515)), __fpga_f64_mul(sign, scale)), scale) # 0x1.62066151add8bp+10
  end

  # 写し元: musl src/math/sinh.c sinh
  # C: none (D176)
  def __fpga_libm_sinh(x)
    h = x < 0 ? -4620693217682128896 : 4602678819172646912 # -0.5, 0.5
    absx = __fpga_and(x, 9223372036854775807)
    w = __fpga_hi(absx)
    if w < 1082535490 # 0x40862e42
      t = __fpga_libm_expm1(absx)
      if w < 1072693248
        return x if w < 1072693248 - 27262976 # 26 << 20
        return __fpga_f64_mul(h, __fpga_f64_sub(__fpga_f64_mul(4611686018427387904, t), __fpga_f64_div(__fpga_f64_mul(t, t), __fpga_f64_add(t, 4607182418800017408)))) # 2.0, 1.0
      end
      return __fpga_f64_mul(h, __fpga_f64_add(t, __fpga_f64_div(t, __fpga_f64_add(t, 4607182418800017408)))) # 1.0
    end
    __fpga_libm_expo2(absx, __fpga_f64_mul(4611686018427387904, h)) # 2.0
  end

  # 写し元: musl src/math/cosh.c cosh
  # C: none (D176)
  def __fpga_libm_cosh(x)
    x = __fpga_and(x, 9223372036854775807)
    w = __fpga_hi(x)
    if w < 1072049730 # 0x3fe62e42
      return 4607182418800017408 if w < 1072693248 - 27262976 # 1.0
      t = __fpga_libm_expm1(x)
      return __fpga_f64_add(4607182418800017408, __fpga_f64_div(__fpga_f64_mul(t, t), __fpga_f64_mul(4611686018427387904, __fpga_f64_add(4607182418800017408, t)))) # 1.0, 2.0
    end
    if w < 1082535490
      t = __fpga_libm_exp(x)
      return __fpga_f64_mul(4602678819172646912, __fpga_f64_add(t, __fpga_f64_div(4607182418800017408, t))) # 0.5, 1.0
    end
    __fpga_libm_expo2(x, 4607182418800017408) # 1.0
  end

  # 写し元: musl src/math/tanh.c tanh
  # C: none (D176)
  def __fpga_libm_tanh(x)
    sign = x < 0
    x = __fpga_and(x, 9223372036854775807)
    w = __fpga_hi(x)
    if w > 1071748074 # 0x3fe193ea
      if w > 1077149696 # 0x40340000
        t = __fpga_f64_sub(4607182418800017408, __fpga_f64_div(0, x)) # 1.0
      else
        t = __fpga_libm_expm1(__fpga_f64_mul(4611686018427387904, x)) # 2.0
        t = __fpga_f64_sub(4607182418800017408, __fpga_f64_div(4611686018427387904, __fpga_f64_add(t, 4611686018427387904))) # 1.0, 2.0
      end
    elsif w > 1070618798 # 0x3fd058ae
      t = __fpga_libm_expm1(__fpga_f64_mul(4611686018427387904, x)) # 2.0
      t = __fpga_f64_div(t, __fpga_f64_add(t, 4611686018427387904)) # 2.0
    elsif w >= 1048576
      t = __fpga_libm_expm1(__fpga_f64_mul(-4611686018427387904, x)) # -2.0
      t = __fpga_f64_div(__fpga_xor(t, -9223372036854775807 - 1), __fpga_f64_add(t, 4611686018427387904)) # 2.0
    else
      t = x
    end
    sign ? __fpga_xor(t, -9223372036854775807 - 1) : t
  end

  # 写し元: musl src/math/asinh.c asinh
  # C: none (D176)
  def __fpga_libm_asinh(x)
    e = __fpga_and(__fpga_shr(x, 52), 2047)
    s = x < 0
    x = __fpga_and(x, 9223372036854775807)
    if e >= 1023 + 26
      x = __fpga_f64_add(__fpga_libm_log(x), 4604418534313441775) # 0.693147180559945309417232121458176568
    elsif e >= 1023 + 1
      x = __fpga_libm_log(__fpga_f64_add(__fpga_f64_mul(4611686018427387904, x), __fpga_f64_div(4607182418800017408, __fpga_f64_add(__fpga_libm_sqrt(__fpga_f64_add(__fpga_f64_mul(x, x), 4607182418800017408)), x)))) # 2.0, 1.0
    elsif e >= 1023 - 26
      x = __fpga_libm_log1p(__fpga_f64_add(x, __fpga_f64_div(__fpga_f64_mul(x, x), __fpga_f64_add(__fpga_libm_sqrt(__fpga_f64_add(__fpga_f64_mul(x, x), 4607182418800017408)), 4607182418800017408)))) # 1.0
    end
    s ? __fpga_xor(x, -9223372036854775807 - 1) : x
  end

  # 写し元: musl src/math/acosh.c acosh
  # C: none (D176)
  def __fpga_libm_acosh(x)
    e = __fpga_and(__fpga_shr(x, 52), 2047)
    if e < 1023 + 1
      xm1 = __fpga_f64_sub(x, 4607182418800017408) # 1.0
      return __fpga_libm_log1p(__fpga_f64_add(xm1, __fpga_libm_sqrt(__fpga_f64_add(__fpga_f64_mul(xm1, xm1), __fpga_f64_mul(4611686018427387904, xm1))))) # 2.0
    end
    return __fpga_libm_log(__fpga_f64_sub(__fpga_f64_mul(4611686018427387904, x), __fpga_f64_div(4607182418800017408, __fpga_f64_add(x, __fpga_libm_sqrt(__fpga_f64_sub(__fpga_f64_mul(x, x), 4607182418800017408)))))) if e < 1023 + 26 # 2.0, 1.0
    __fpga_f64_add(__fpga_libm_log(x), 4604418534313441775) # 0.693147180559945309417232121458176568
  end

  # 写し元: musl src/math/atanh.c atanh
  # C: none (D176)
  def __fpga_libm_atanh(x)
    e = __fpga_and(__fpga_shr(x, 52), 2047)
    s = x < 0
    y = __fpga_and(x, 9223372036854775807)
    if e < 1023 - 1
      if e >= 1023 - 32
        y2 = __fpga_f64_mul(4611686018427387904, y) # 2.0
        y = __fpga_f64_mul(4602678819172646912, __fpga_libm_log1p(__fpga_f64_add(y2, __fpga_f64_div(__fpga_f64_mul(y2, y), __fpga_f64_sub(4607182418800017408, y))))) # 0.5, 1.0
      end
    else
      y = __fpga_f64_mul(4602678819172646912, __fpga_libm_log1p(__fpga_f64_mul(4611686018427387904, __fpga_f64_div(y, __fpga_f64_sub(4607182418800017408, y))))) # 0.5, 2.0, 1.0
    end
    s ? __fpga_xor(y, -9223372036854775807 - 1) : y
  end

  # 写し元: musl src/math/cbrt.c cbrt
  # C: none (D176)
  def __fpga_libm_cbrt(x)
    hx = __fpga_and(__fpga_hi(x), 2147483647)
    return __fpga_f64_add(x, x) if hx >= 2146435072
    if hx < 1048576
      u = __fpga_f64_mul(x, 4850376798678024192) # 0x1p54
      hx = __fpga_and(__fpga_hi(u), 2147483647)
      return x if hx == 0
      hx = hx / 3 + 696219795 # B2
    else
      hx = hx / 3 + 715094163 # B1
    end
    t = __fpga_or(__fpga_and(x, -9223372036854775807 - 1), __fpga_shl(hx, 32))
    r = __fpga_f64_mul(__fpga_f64_mul(t, t), __fpga_f64_div(t, x))
    t = __fpga_f64_mul(t, __fpga_f64_add(__fpga_libm_poly(r, 52, 3), __fpga_f64_mul(__fpga_f64_mul(__fpga_f64_mul(r, r), r), __fpga_libm_poly(r, 55, 2))))
    t = __fpga_and(__fpga_u64_add(t, 2147483648), -1073741824) # 0xffffffffc0000000
    s = __fpga_f64_mul(t, t)
    r = __fpga_f64_div(x, s)
    w = __fpga_f64_add(t, t)
    r = __fpga_f64_div(__fpga_f64_sub(r, t), __fpga_f64_add(w, r))
    __fpga_f64_add(t, __fpga_f64_mul(t, r))
  end

  # 写し元: musl src/math/hypot.c hypot (sq は 2 回とも開いて書く)
  # C: none (D176)
  def __fpga_libm_hypot(x, y)
    ux = __fpga_and(x, 9223372036854775807)
    uy = __fpga_and(y, 9223372036854775807)
    if ux < uy
      t = ux
      ux = uy
      uy = t
    end
    ex = __fpga_shr(ux, 52)
    ey = __fpga_shr(uy, 52)
    x = ux
    y = uy
    return y if ey == 2047
    return x if ex == 2047 || uy == 0
    return __fpga_f64_add(x, y) if ex - ey > 64
    z = 4607182418800017408 # 1.0
    if ex > 1023 + 510
      z = 7759702157959364608 # 0x1p700
      x = __fpga_f64_mul(x, 1454662679640670208) # 0x1p-700
      y = __fpga_f64_mul(y, 1454662679640670208) # 0x1p-700
    elsif ey < 1023 - 450
      z = 1454662679640670208 # 0x1p-700
      x = __fpga_f64_mul(x, 7759702157959364608) # 0x1p700
      y = __fpga_f64_mul(y, 7759702157959364608) # 0x1p700
    end
    xc = __fpga_f64_mul(x, 4728779608772575232) # SPLIT (0x1p27 + 1)
    xh = __fpga_f64_add(__fpga_f64_sub(x, xc), xc)
    xl = __fpga_f64_sub(x, xh)
    hx = __fpga_f64_mul(x, x)
    lx = __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(__fpga_f64_mul(xh, xh), hx), __fpga_f64_mul(__fpga_f64_mul(4611686018427387904, xh), xl)), __fpga_f64_mul(xl, xl)) # 2.0
    yc = __fpga_f64_mul(y, 4728779608772575232) # 134217729.0
    yh = __fpga_f64_add(__fpga_f64_sub(y, yc), yc)
    yl = __fpga_f64_sub(y, yh)
    hy = __fpga_f64_mul(y, y)
    ly = __fpga_f64_add(__fpga_f64_add(__fpga_f64_sub(__fpga_f64_mul(yh, yh), hy), __fpga_f64_mul(__fpga_f64_mul(4611686018427387904, yh), yl)), __fpga_f64_mul(yl, yl)) # 2.0
    __fpga_f64_mul(z, __fpga_libm_sqrt(__fpga_f64_add(__fpga_f64_add(__fpga_f64_add(ly, lx), hy), hx)))
  end

  # --- 三角関数 (musl の fdlibm 系)

  # 写し元: musl src/math/__sin.c __sin
  # C: none (D176)
  def __fpga_libm_ksin(x, y, iy)
    z = __fpga_f64_mul(x, x)
    w = __fpga_f64_mul(z, z)
    r = __fpga_f64_add(__fpga_f64_add(__fpga_libm_c(58), __fpga_f64_mul(z, __fpga_f64_add(__fpga_libm_c(59), __fpga_f64_mul(z, __fpga_libm_c(60))))), __fpga_f64_mul(__fpga_f64_mul(z, w), __fpga_f64_add(__fpga_libm_c(61), __fpga_f64_mul(z, __fpga_libm_c(62)))))
    v = __fpga_f64_mul(z, x)
    return __fpga_f64_add(x, __fpga_f64_mul(v, __fpga_f64_add(__fpga_libm_c(57), __fpga_f64_mul(z, r)))) if iy == 0
    __fpga_f64_sub(x, __fpga_f64_sub(__fpga_f64_sub(__fpga_f64_mul(z, __fpga_f64_sub(__fpga_f64_mul(4602678819172646912, y), __fpga_f64_mul(v, r))), y), __fpga_f64_mul(v, __fpga_libm_c(57)))) # 0.5
  end

  # 写し元: musl src/math/__cos.c __cos
  # C: none (D176)
  def __fpga_libm_kcos(x, y)
    z = __fpga_f64_mul(x, x)
    w = __fpga_f64_mul(z, z)
    r = __fpga_f64_add(__fpga_f64_mul(z, __fpga_libm_poly(z, 63, 3)), __fpga_f64_mul(__fpga_f64_mul(w, w), __fpga_libm_poly(z, 66, 3)))
    hz = __fpga_f64_mul(4602678819172646912, z) # 0.5
    w = __fpga_f64_sub(4607182418800017408, hz) # 1.0
    __fpga_f64_add(w, __fpga_f64_add(__fpga_f64_sub(__fpga_f64_sub(4607182418800017408, w), hz), __fpga_f64_sub(__fpga_f64_mul(z, r), __fpga_f64_mul(x, y)))) # 1.0
  end

  # 写し元: musl src/math/__tan.c __tan
  # C: none (D176)
  def __fpga_libm_ktan(x, y, odd)
    hx = __fpga_hi(x)
    big = __fpga_and(hx, 2147483647) >= 1072010280 # 0x3FE59428
    sign = false
    if big
      sign = hx >= 2147483648
      if sign
        x = __fpga_xor(x, -9223372036854775807 - 1)
        y = __fpga_xor(y, -9223372036854775807 - 1)
      end
      x = __fpga_f64_add(__fpga_f64_sub(4605249457297304856, x), __fpga_f64_sub(4359948597267291143, y)) # pio4、pio4lo
      y = 0
    end
    z = __fpga_f64_mul(x, x)
    w = __fpga_f64_mul(z, z)
    r = __fpga_libm_poly(w, 69, 6)
    v = __fpga_f64_mul(z, __fpga_libm_poly(w, 75, 6))
    s = __fpga_f64_mul(z, x)
    r = __fpga_f64_add(__fpga_f64_add(y, __fpga_f64_mul(z, __fpga_f64_add(__fpga_f64_mul(s, __fpga_f64_add(r, v)), y))), __fpga_f64_mul(s, 4599676419421066595)) # T[0]
    w = __fpga_f64_add(x, r)
    if big
      s = __fpga_f64_from_int(1 - 2 * odd)
      v = __fpga_f64_sub(s, __fpga_f64_mul(4611686018427387904, __fpga_f64_add(x, __fpga_f64_sub(r, __fpga_f64_div(__fpga_f64_mul(w, w), __fpga_f64_add(w, s)))))) # 2.0
      return sign ? __fpga_xor(v, -9223372036854775807 - 1) : v
    end
    return w if odd == 0
    w0 = __fpga_and(w, -4294967296)
    v = __fpga_f64_sub(r, __fpga_f64_sub(w0, x))
    a = __fpga_f64_div(-4616189618054758400, w) # -1.0
    a0 = __fpga_and(a, -4294967296)
    __fpga_f64_add(a0, __fpga_f64_mul(a, __fpga_f64_add(__fpga_f64_add(4607182418800017408, __fpga_f64_mul(a0, w0)), __fpga_f64_mul(a0, v)))) # 1.0
  end

  # __rem_pio2 の |x| が小さい所: x - k*pio2_1 (k は 1〜4、符号は sign)
  # 写し元: musl src/math/__rem_pio2.c __rem_pio2
  # C: none (D176)
  def __fpga_libm_rem_pio2_k(x, yp, sign, k)
    kd = __fpga_f64_from_int(k)
    p1 = __fpga_f64_mul(kd, 4609753056924401664) # k*pio2_1
    p1t = __fpga_f64_mul(kd, 4454258360616903473) # k*pio2_1t
    if sign
      z = __fpga_f64_add(x, p1)
      y0 = __fpga_f64_add(z, p1t)
      __fpga_libm_st64(yp, 0, y0)
      __fpga_libm_st64(yp, 1, __fpga_f64_add(__fpga_f64_sub(z, y0), p1t))
      return 0 - k
    end
    z = __fpga_f64_sub(x, p1)
    y0 = __fpga_f64_sub(z, p1t)
    __fpga_libm_st64(yp, 0, y0)
    __fpga_libm_st64(yp, 1, __fpga_f64_sub(__fpga_f64_sub(z, y0), p1t))
    k
  end

  # x を n*pi/2 + y (y は yp の 2 つの double の和) に分け、n を返す
  # 写し元: musl src/math/__rem_pio2.c __rem_pio2
  # C: none (D176)
  def __fpga_libm_rem_pio2(x, yp)
    sign = x < 0
    ix = __fpga_and(__fpga_hi(x), 2147483647)
    medium = false
    if ix <= 1074752122 # 0x400f6a7a
      if __fpga_and(ix, 1048575) == 598523 # 0x921fb
        medium = true
      elsif ix <= 1073928572 # 0x4002d97c
        return __fpga_libm_rem_pio2_k(x, yp, sign, 1)
      else
        return __fpga_libm_rem_pio2_k(x, yp, sign, 2)
      end
    elsif ix <= 1075594811 # 0x401c463b
      if ix <= 1075183036 # 0x4015fdbc
        return __fpga_libm_rem_pio2_k(x, yp, sign, 3) unless ix == 1074977148 # 0x4012d97c
      else
        return __fpga_libm_rem_pio2_k(x, yp, sign, 4) unless ix == 1075388923 # 0x401921fb
      end
      medium = true
    end
    if medium || ix < 1094263291 # 0x413921fb
      fn = __fpga_f64_sub(__fpga_f64_add(__fpga_f64_mul(x, 4603909380684499075), 4843621399236968448), 4843621399236968448) # invpio2、toint
      n = __fpga_f64_to_int(fn)
      r = __fpga_f64_sub(x, __fpga_f64_mul(fn, 4609753056924401664)) # 1.57079632673412561417e+00
      w = __fpga_f64_mul(fn, 4454258360616903473) # 6.07710050650619224932e-11
      if __fpga_f64_cmp(__fpga_f64_sub(r, w), -4618122579557470952) < 0 # -0x1.921fb54442d18p-1
        n -= 1
        fn = __fpga_f64_sub(fn, 4607182418800017408) # 1.0
        r = __fpga_f64_sub(x, __fpga_f64_mul(fn, 4609753056924401664)) # 1.57079632673412561417e+00
        w = __fpga_f64_mul(fn, 4454258360616903473) # 6.07710050650619224932e-11
      elsif __fpga_f64_cmp(__fpga_f64_sub(r, w), 4605249457297304856) > 0 # 0x1.921fb54442d18p-1
        n += 1
        fn = __fpga_f64_add(fn, 4607182418800017408) # 1.0
        r = __fpga_f64_sub(x, __fpga_f64_mul(fn, 4609753056924401664)) # 1.57079632673412561417e+00
        w = __fpga_f64_mul(fn, 4454258360616903473) # 6.07710050650619224932e-11
      end
      y0 = __fpga_f64_sub(r, w)
      ey = __fpga_and(__fpga_shr(y0, 52), 2047)
      ex = __fpga_shr(ix, 20)
      if ex - ey > 16
        t = r
        w = __fpga_f64_mul(fn, 4454258360616747008) # pio2_2
        r = __fpga_f64_sub(t, w)
        w = __fpga_f64_sub(__fpga_f64_mul(fn, 4297306550709743731), __fpga_f64_sub(__fpga_f64_sub(t, r), w)) # pio2_2t
        y0 = __fpga_f64_sub(r, w)
        ey = __fpga_and(__fpga_shr(y0, 52), 2047)
        if ex - ey > 49
          t = r
          w = __fpga_f64_mul(fn, 4297306550709518336) # pio2_3
          r = __fpga_f64_sub(t, w)
          w = __fpga_f64_sub(__fpga_f64_mul(fn, 4142048980368378305), __fpga_f64_sub(__fpga_f64_sub(t, r), w)) # pio2_3t
          y0 = __fpga_f64_sub(r, w)
        end
      end
      __fpga_libm_st64(yp, 0, y0)
      __fpga_libm_st64(yp, 1, __fpga_f64_sub(__fpga_f64_sub(r, y0), w))
      return n
    end
    if ix >= 2146435072
      __fpga_libm_st64(yp, 0, __fpga_f64_sub(x, x))
      __fpga_libm_st64(yp, 1, __fpga_f64_sub(x, x))
      return 0
    end
    tp = __fpga_temp_alloc(40) # tx[3] と ty[2]
    z = __fpga_or(__fpga_and(x, 4503599627370495), 4710765210229538816) # (0x3ff + 23) << 52
    i = 0
    while i < 2
      tx = __fpga_f64_from_int(__fpga_f64_to_int(z))
      __fpga_libm_st64(tp, i, tx)
      z = __fpga_f64_mul(__fpga_f64_sub(z, tx), 4715268809856909312) # 0x1p24
      i += 1
    end
    __fpga_libm_st64(tp, 2, z)
    i -= 1 while __fpga_f64_cmp(__fpga_libm_ld64(tp, i), 0) == 0
    n = __fpga_libm_rem_pio2_large(tp, tp + 24, __fpga_shr(ix, 20) - (1023 + 23), i + 1)
    if sign
      __fpga_libm_st64(yp, 0, __fpga_xor(__fpga_libm_ld64(tp + 24, 0), -9223372036854775807 - 1))
      __fpga_libm_st64(yp, 1, __fpga_xor(__fpga_libm_ld64(tp + 24, 1), -9223372036854775807 - 1))
      return 0 - n
    end
    __fpga_libm_st64(yp, 0, __fpga_libm_ld64(tp + 24, 0))
    __fpga_libm_st64(yp, 1, __fpga_libm_ld64(tp + 24, 1))
    n
  end

  # 大きい x の Payne-Hanek (double の prec 1 だけ、jk = 4)
  # 写し元: musl src/math/__rem_pio2_large.c __rem_pio2_large
  # C: none (D176)
  def __fpga_libm_rem_pio2_large(xp, yp, e0, nx)
    jk = 4
    jp = jk
    jx = nx - 1
    jv = (e0 - 3) / 24
    jv = 0 if jv < 0
    q0 = e0 - 24 * (jv + 1)
    buf = __fpga_temp_alloc(640) # f[20]、q[20]、fq[20] (double) と iq[20] (int32、8 バイトずつ)
    f = buf
    q = buf + 160
    fq = buf + 320
    iq = buf + 480
    j = jv - jx
    m = jx + jk
    i = 0
    while i <= m
      __fpga_libm_st64(f, i, j < 0 ? 0 : __fpga_f64_from_int(__fpga_libm_tab(:__fpga_libm_ipio2, j)))
      i += 1
      j += 1
    end
    i = 0
    while i <= jk
      fw = 0
      j = 0
      while j <= jx
        fw = __fpga_f64_add(fw, __fpga_f64_mul(__fpga_libm_ld64(xp, j), __fpga_libm_ld64(f, jx + i - j)))
        j += 1
      end
      __fpga_libm_st64(q, i, fw)
      i += 1
    end
    jz = jk
    while true # recompute
      i = 0
      j = jz
      z = __fpga_libm_ld64(q, jz)
      while j > 0
        fw = __fpga_f64_from_int(__fpga_f64_to_int(__fpga_f64_mul(4499096027743125504, z))) # 0x1p-24
        __fpga_libm_st64(iq, i, __fpga_f64_to_int(__fpga_f64_sub(z, __fpga_f64_mul(4715268809856909312, fw)))) # 0x1p24
        z = __fpga_f64_add(__fpga_libm_ld64(q, j - 1), fw)
        i += 1
        j -= 1
      end
      z = __fpga_libm_scalbn(z, q0)
      z = __fpga_f64_sub(z, __fpga_f64_mul(4620693217682128896, __fpga_f64_floor(__fpga_f64_mul(z, 4593671619917905920)))) # 8.0, 0.125
      n = __fpga_f64_to_int(z)
      z = __fpga_f64_sub(z, __fpga_f64_from_int(n))
      ih = 0
      if q0 > 0
        i = __fpga_shr(__fpga_libm_ld64(iq, jz - 1), 24 - q0)
        n += i
        __fpga_libm_st64(iq, jz - 1, __fpga_libm_ld64(iq, jz - 1) - __fpga_shl(i, 24 - q0))
        ih = __fpga_shr(__fpga_libm_ld64(iq, jz - 1), 23 - q0)
      elsif q0 == 0
        ih = __fpga_shr(__fpga_libm_ld64(iq, jz - 1), 23)
      elsif __fpga_f64_cmp(z, 4602678819172646912) >= 0 # 0.5
        ih = 2
      end
      if ih > 0
        n += 1
        carry = 0
        i = 0
        while i < jz
          j = __fpga_libm_ld64(iq, i)
          if carry == 0
            if j != 0
              carry = 1
              __fpga_libm_st64(iq, i, 16777216 - j)
            end
          else
            __fpga_libm_st64(iq, i, 16777215 - j)
          end
          i += 1
        end
        __fpga_libm_st64(iq, jz - 1, __fpga_and(__fpga_libm_ld64(iq, jz - 1), 8388607)) if q0 == 1
        __fpga_libm_st64(iq, jz - 1, __fpga_and(__fpga_libm_ld64(iq, jz - 1), 4194303)) if q0 == 2
        if ih == 2
          z = __fpga_f64_sub(4607182418800017408, z) # 1.0
          z = __fpga_f64_sub(z, __fpga_libm_scalbn(4607182418800017408, q0)) if carry != 0 # 1.0
        end
      end
      break unless __fpga_f64_cmp(z, 0) == 0
      j = 0
      i = jz - 1
      while i >= jk
        j = __fpga_or(j, __fpga_libm_ld64(iq, i))
        i -= 1
      end
      break unless j == 0
      k = 1
      k += 1 while __fpga_libm_ld64(iq, jk - k) == 0
      i = jz + 1
      while i <= jz + k
        __fpga_libm_st64(f, jx + i, __fpga_f64_from_int(__fpga_libm_tab(:__fpga_libm_ipio2, jv + i)))
        fw = 0
        j = 0
        while j <= jx
          fw = __fpga_f64_add(fw, __fpga_f64_mul(__fpga_libm_ld64(xp, j), __fpga_libm_ld64(f, jx + i - j)))
          j += 1
        end
        __fpga_libm_st64(q, i, fw)
        i += 1
      end
      jz += k
    end
    if __fpga_f64_cmp(z, 0) == 0
      jz -= 1
      q0 -= 24
      while __fpga_libm_ld64(iq, jz) == 0
        jz -= 1
        q0 -= 24
      end
    else
      z = __fpga_libm_scalbn(z, 0 - q0)
      if __fpga_f64_cmp(z, 4715268809856909312) >= 0 # 0x1p24
        fw = __fpga_f64_from_int(__fpga_f64_to_int(__fpga_f64_mul(4499096027743125504, z))) # 0x1p-24
        __fpga_libm_st64(iq, jz, __fpga_f64_to_int(__fpga_f64_sub(z, __fpga_f64_mul(4715268809856909312, fw)))) # 0x1p24
        jz += 1
        q0 += 24
        __fpga_libm_st64(iq, jz, __fpga_f64_to_int(fw))
      else
        __fpga_libm_st64(iq, jz, __fpga_f64_to_int(z))
      end
    end
    fw = __fpga_libm_scalbn(4607182418800017408, q0) # 1.0
    i = jz
    while i >= 0
      __fpga_libm_st64(q, i, __fpga_f64_mul(fw, __fpga_f64_from_int(__fpga_libm_ld64(iq, i))))
      fw = __fpga_f64_mul(fw, 4499096027743125504) # 0x1p-24
      i -= 1
    end
    i = jz
    while i >= 0
      fw = 0
      k = 0
      while k <= jp && k <= jz - i
        fw = __fpga_f64_add(fw, __fpga_f64_mul(__fpga_libm_c(110 + k), __fpga_libm_ld64(q, i + k)))
        k += 1
      end
      __fpga_libm_st64(fq, jz - i, fw)
      i -= 1
    end
    fw = 0
    i = jz
    while i >= 0
      fw = __fpga_f64_add(fw, __fpga_libm_ld64(fq, i))
      i -= 1
    end
    __fpga_libm_st64(yp, 0, ih == 0 ? fw : __fpga_xor(fw, -9223372036854775807 - 1))
    fw = __fpga_f64_sub(__fpga_libm_ld64(fq, 0), fw)
    i = 1
    while i <= jz
      fw = __fpga_f64_add(fw, __fpga_libm_ld64(fq, i))
      i += 1
    end
    __fpga_libm_st64(yp, 1, ih == 0 ? fw : __fpga_xor(fw, -9223372036854775807 - 1))
    __fpga_and(n, 7)
  end

  # 写し元: musl src/math/sin.c sin
  # C: none (D176)
  def __fpga_libm_sin(x)
    ix = __fpga_and(__fpga_hi(x), 2147483647)
    if ix <= 1072243195 # 0x3fe921fb
      return x if ix < 1045430272 # 0x3e500000
      return __fpga_libm_ksin(x, 0, 0)
    end
    return __fpga_f64_sub(x, x) if ix >= 2146435072
    yp = __fpga_temp_alloc(16)
    n = __fpga_and(__fpga_libm_rem_pio2(x, yp), 3)
    y0 = __fpga_libm_ld64(yp, 0)
    y1 = __fpga_libm_ld64(yp, 1)
    return __fpga_libm_ksin(y0, y1, 1) if n == 0
    return __fpga_libm_kcos(y0, y1) if n == 1
    return __fpga_xor(__fpga_libm_ksin(y0, y1, 1), -9223372036854775807 - 1) if n == 2
    __fpga_xor(__fpga_libm_kcos(y0, y1), -9223372036854775807 - 1)
  end

  # 写し元: musl src/math/cos.c cos
  # C: none (D176)
  def __fpga_libm_cos(x)
    ix = __fpga_and(__fpga_hi(x), 2147483647)
    if ix <= 1072243195
      return 4607182418800017408 if ix < 1044816030 # 0x3e46a09e
      return __fpga_libm_kcos(x, 0)
    end
    return __fpga_f64_sub(x, x) if ix >= 2146435072
    yp = __fpga_temp_alloc(16)
    n = __fpga_and(__fpga_libm_rem_pio2(x, yp), 3)
    y0 = __fpga_libm_ld64(yp, 0)
    y1 = __fpga_libm_ld64(yp, 1)
    return __fpga_libm_kcos(y0, y1) if n == 0
    return __fpga_xor(__fpga_libm_ksin(y0, y1, 1), -9223372036854775807 - 1) if n == 1
    return __fpga_xor(__fpga_libm_kcos(y0, y1), -9223372036854775807 - 1) if n == 2
    __fpga_libm_ksin(y0, y1, 1)
  end

  # 写し元: musl src/math/tan.c tan
  # C: none (D176)
  def __fpga_libm_tan(x)
    ix = __fpga_and(__fpga_hi(x), 2147483647)
    if ix <= 1072243195
      return x if ix < 1044381696 # 0x3e400000
      return __fpga_libm_ktan(x, 0, 0)
    end
    return __fpga_f64_sub(x, x) if ix >= 2146435072
    yp = __fpga_temp_alloc(16)
    n = __fpga_libm_rem_pio2(x, yp)
    __fpga_libm_ktan(__fpga_libm_ld64(yp, 0), __fpga_libm_ld64(yp, 1), __fpga_and(n, 1))
  end

  # asin と acos の R
  # 写し元: musl src/math/asin.c R
  # C: none (D176)
  def __fpga_libm_asin_r(z)
    p = __fpga_f64_mul(z, __fpga_libm_poly(z, 81, 6))
    q = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(z, __fpga_libm_poly(z, 87, 4))) # 1.0
    __fpga_f64_div(p, q)
  end

  # 写し元: musl src/math/asin.c asin
  # C: none (D176)
  def __fpga_libm_asin(x)
    hx = __fpga_hi(x)
    ix = __fpga_and(hx, 2147483647)
    if ix >= 1072693248
      return __fpga_f64_add(__fpga_f64_mul(x, 4609753056924675352), 4066750463515557888) if __fpga_or(ix - 1072693248, __fpga_lo(x)) == 0 # 1.57079632679489655800e+00, 0x1p-120
      return __fpga_f64_div(0, __fpga_f64_sub(x, x))
    end
    if ix < 1071644672 # 0x3fe00000
      return x if ix < 1045430272 && ix >= 1048576
      return __fpga_f64_add(x, __fpga_f64_mul(x, __fpga_libm_asin_r(__fpga_f64_mul(x, x))))
    end
    z = __fpga_f64_mul(__fpga_f64_sub(4607182418800017408, __fpga_and(x, 9223372036854775807)), 4602678819172646912) # 1.0, 0.5
    s = __fpga_libm_sqrt(z)
    r = __fpga_libm_asin_r(z)
    if ix >= 1072640819 # 0x3fef3333
      x = __fpga_f64_sub(4609753056924675352, __fpga_f64_sub(__fpga_f64_mul(4611686018427387904, __fpga_f64_add(s, __fpga_f64_mul(s, r))), 4364452196894661639)) # 1.57079632679489655800e+00, 2.0, 6.12323399573676603587e-17
    else
      f = __fpga_and(s, -4294967296)
      c = __fpga_f64_div(__fpga_f64_sub(z, __fpga_f64_mul(f, f)), __fpga_f64_add(s, f))
      x = __fpga_f64_sub(__fpga_f64_mul(4602678819172646912, 4609753056924675352), # 0.5, 1.57079632679489655800e+00
               __fpga_f64_sub(__fpga_f64_sub(__fpga_f64_mul(__fpga_f64_mul(4611686018427387904, s), r), __fpga_f64_sub(4364452196894661639, __fpga_f64_mul(4611686018427387904, c))), # 2.0, 6.12323399573676603587e-17
                    __fpga_f64_sub(__fpga_f64_mul(4602678819172646912, 4609753056924675352), __fpga_f64_mul(4611686018427387904, f)))) # 0.5, 1.57079632679489655800e+00, 2.0
    end
    hx >= 2147483648 ? __fpga_xor(x, -9223372036854775807 - 1) : x
  end

  # 写し元: musl src/math/acos.c acos
  # C: none (D176)
  def __fpga_libm_acos(x)
    hx = __fpga_hi(x)
    ix = __fpga_and(hx, 2147483647)
    if ix >= 1072693248
      if __fpga_or(ix - 1072693248, __fpga_lo(x)) == 0
        return __fpga_f64_add(__fpga_f64_mul(4611686018427387904, 4609753056924675352), 4066750463515557888) if hx >= 2147483648 # 2.0, 1.57079632679489655800e+00, 0x1p-120
        return 0
      end
      return __fpga_f64_div(0, __fpga_f64_sub(x, x))
    end
    if ix < 1071644672
      return __fpga_f64_add(4609753056924675352, 4066750463515557888) if ix <= 1012924416 # 0x3c600000
      return __fpga_f64_sub(4609753056924675352, __fpga_f64_sub(x, __fpga_f64_sub(4364452196894661639, __fpga_f64_mul(x, __fpga_libm_asin_r(__fpga_f64_mul(x, x)))))) # 1.57079632679489655800e+00, 6.12323399573676603587e-17
    end
    if hx >= 2147483648
      z = __fpga_f64_mul(__fpga_f64_add(4607182418800017408, x), 4602678819172646912) # 1.0, 0.5
      s = __fpga_libm_sqrt(z)
      w = __fpga_f64_sub(__fpga_f64_mul(__fpga_libm_asin_r(z), s), 4364452196894661639) # 6.12323399573676603587e-17
      return __fpga_f64_mul(4611686018427387904, __fpga_f64_sub(4609753056924675352, __fpga_f64_add(s, w))) # 2.0, 1.57079632679489655800e+00
    end
    z = __fpga_f64_mul(__fpga_f64_sub(4607182418800017408, x), 4602678819172646912) # 1.0, 0.5
    s = __fpga_libm_sqrt(z)
    df = __fpga_and(s, -4294967296)
    c = __fpga_f64_div(__fpga_f64_sub(z, __fpga_f64_mul(df, df)), __fpga_f64_add(s, df))
    w = __fpga_f64_add(__fpga_f64_mul(__fpga_libm_asin_r(z), s), c)
    __fpga_f64_mul(4611686018427387904, __fpga_f64_add(df, w)) # 2.0
  end

  # 写し元: musl src/math/atan.c atan
  # C: none (D176)
  def __fpga_libm_atan(x)
    ix = __fpga_hi(x)
    sign = ix >= 2147483648
    ix = __fpga_and(ix, 2147483647)
    if ix >= 1141899264 # 0x44100000
      return x if __fpga_f64_nan_p(x)
      z = __fpga_f64_add(__fpga_libm_c(94), 4066750463515557888) # 0x1p-120
      return sign ? __fpga_xor(z, -9223372036854775807 - 1) : z
    end
    id = -1
    if ix < 1071382528 # 0x3fdc0000
      return x if ix < 1044381696 # 0x3e400000
    else
      x = __fpga_and(x, 9223372036854775807)
      if ix < 1072889856 # 0x3ff30000
        if ix < 1072037888 # 0x3fe60000
          id = 0
          x = __fpga_f64_div(__fpga_f64_sub(__fpga_f64_mul(4611686018427387904, x), 4607182418800017408), __fpga_f64_add(4611686018427387904, x)) # 2.0, 1.0
        else
          id = 1
          x = __fpga_f64_div(__fpga_f64_sub(x, 4607182418800017408), __fpga_f64_add(x, 4607182418800017408)) # 1.0
        end
      elsif ix < 1073971200 # 0x40038000
        id = 2
        x = __fpga_f64_div(__fpga_f64_sub(x, 4609434218613702656), __fpga_f64_add(4607182418800017408, __fpga_f64_mul(4609434218613702656, x))) # 1.5, 1.0
      else
        id = 3
        x = __fpga_f64_div(-4616189618054758400, x) # -1.0
      end
    end
    z = __fpga_f64_mul(x, x)
    w = __fpga_f64_mul(z, z)
    s1 = __fpga_f64_mul(z, __fpga_libm_poly(w, 99, 6))
    s2 = __fpga_f64_mul(w, __fpga_libm_poly(w, 105, 5))
    return __fpga_f64_sub(x, __fpga_f64_mul(x, __fpga_f64_add(s1, s2))) if id < 0
    z = __fpga_f64_sub(__fpga_libm_c(91 + id), __fpga_f64_sub(__fpga_f64_sub(__fpga_f64_mul(x, __fpga_f64_add(s1, s2)), __fpga_libm_c(95 + id)), x))
    sign ? __fpga_xor(z, -9223372036854775807 - 1) : z
  end

  # 写し元: musl src/math/atan2.c atan2
  # C: none (D176)
  def __fpga_libm_atan2(y, x)
    return __fpga_f64_add(x, y) if __fpga_f64_nan_p(x) || __fpga_f64_nan_p(y)
    ix = __fpga_hi(x)
    lx = __fpga_lo(x)
    iy = __fpga_hi(y)
    ly = __fpga_lo(y)
    return __fpga_libm_atan(y) if __fpga_or(ix - 1072693248, lx) == 0
    m = __fpga_or(__fpga_and(__fpga_shr(iy, 31), 1), __fpga_and(__fpga_shr(ix, 30), 2))
    ix = __fpga_and(ix, 2147483647)
    iy = __fpga_and(iy, 2147483647)
    pi = 4614256656552045848 # 3.1415926535897931160E+00
    if __fpga_or(iy, ly) == 0
      return y if m < 2
      return m == 2 ? pi : __fpga_xor(pi, -9223372036854775807 - 1)
    end
    return __fpga_and(m, 1) == 1 ? __fpga_xor(__fpga_f64_div(pi, 4611686018427387904), -9223372036854775807 - 1) : __fpga_f64_div(pi, 4611686018427387904) if __fpga_or(ix, lx) == 0 # 2.0
    if ix == 2146435072
      if iy == 2146435072
        return __fpga_f64_div(pi, 4616189618054758400) if m == 0 # 4.0
        return __fpga_xor(__fpga_f64_div(pi, 4616189618054758400), -9223372036854775807 - 1) if m == 1 # 4.0
        return __fpga_f64_div(__fpga_f64_mul(4613937818241073152, pi), 4616189618054758400) if m == 2 # 3.0, 4.0
        return __fpga_xor(__fpga_f64_div(__fpga_f64_mul(4613937818241073152, pi), 4616189618054758400), -9223372036854775807 - 1) # 3.0, 4.0
      end
      return 0 if m == 0
      return -9223372036854775807 - 1 if m == 1
      return pi if m == 2
      return __fpga_xor(pi, -9223372036854775807 - 1)
    end
    return __fpga_and(m, 1) == 1 ? __fpga_xor(__fpga_f64_div(pi, 4611686018427387904), -9223372036854775807 - 1) : __fpga_f64_div(pi, 4611686018427387904) if ix + 67108864 < iy || iy == 2146435072 # 64 << 20
    if __fpga_and(m, 2) != 0 && iy + 67108864 < ix
      z = 0
    else
      z = __fpga_libm_atan(__fpga_and(__fpga_f64_div(y, x), 9223372036854775807))
    end
    return z if m == 0
    return __fpga_xor(z, -9223372036854775807 - 1) if m == 1
    return __fpga_f64_sub(pi, __fpga_f64_sub(z, 4368955796522032135)) if m == 2 # pi_lo
    __fpga_f64_sub(__fpga_f64_sub(z, 4368955796522032135), pi) # 1.2246467991473531772E-16
  end

  # --- erf と erfc (musl の fdlibm 系)

  # 写し元: musl src/math/erf.c erfc1
  # C: none (D176)
  def __fpga_libm_erfc1(x)
    s = __fpga_f64_sub(__fpga_and(x, 9223372036854775807), 4607182418800017408) # 1.0
    pp = __fpga_libm_poly(s, 125, 7)
    qq = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(s, __fpga_libm_poly(s, 132, 6))) # 1.0
    __fpga_f64_sub(__fpga_f64_sub(4607182418800017408, 4605786869572042752), __fpga_f64_div(pp, qq)) # erx
  end

  # 写し元: musl src/math/erf.c erfc2
  # C: none (D176)
  def __fpga_libm_erfc2(ix, x)
    return __fpga_libm_erfc1(x) if ix < 1072955392 # 0x3ff40000
    x = __fpga_and(x, 9223372036854775807)
    s = __fpga_f64_div(4607182418800017408, __fpga_f64_mul(x, x)) # 1.0
    if ix < 1074191213 # 0x4006db6d
      rr = __fpga_libm_poly(s, 138, 8)
      ss = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(s, __fpga_libm_poly(s, 146, 8))) # 1.0
    else
      rr = __fpga_libm_poly(s, 154, 7)
      ss = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(s, __fpga_libm_poly(s, 161, 7))) # 1.0
    end
    z = __fpga_and(x, -4294967296)
    __fpga_f64_div(__fpga_f64_mul(__fpga_libm_exp(__fpga_f64_sub(__fpga_f64_mul(__fpga_xor(z, -9223372036854775807 - 1), z), 4603241769126068224)), __fpga_libm_exp(__fpga_f64_add(__fpga_f64_mul(__fpga_f64_sub(z, x), __fpga_f64_add(z, x)), __fpga_f64_div(rr, ss)))), x) # 0.5625
  end

  # 写し元: musl src/math/erf.c erf
  # C: none (D176)
  def __fpga_libm_erf(x)
    ix = __fpga_hi(x)
    sign = ix >= 2147483648 ? 1 : 0
    ix = __fpga_and(ix, 2147483647)
    return __fpga_f64_add(__fpga_f64_from_int(1 - 2 * sign), __fpga_f64_div(4607182418800017408, x)) if ix >= 2146435072 # 1.0
    if ix < 1072365568 # 0x3feb0000
      return __fpga_f64_mul(4593671619917905920, __fpga_f64_add(__fpga_f64_mul(4620693217682128896, x), __fpga_f64_mul(4607304166125394793, x))) if ix < 1043333120 # 0x3e300000、efx8
      z = __fpga_f64_mul(x, x)
      r = __fpga_libm_poly(z, 115, 5)
      s = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(z, __fpga_libm_poly(z, 120, 5))) # 1.0
      return __fpga_f64_add(x, __fpga_f64_mul(x, __fpga_f64_div(r, s)))
    end
    y = ix < 1075314688 ? __fpga_f64_sub(4607182418800017408, __fpga_libm_erfc2(ix, x)) : __fpga_f64_sub(4607182418800017408, 4503599627370496) # 0x40180000
    sign == 1 ? __fpga_xor(y, -9223372036854775807 - 1) : y
  end

  # 写し元: musl src/math/erf.c erfc
  # C: none (D176)
  def __fpga_libm_erfc(x)
    ix = __fpga_hi(x)
    sign = ix >= 2147483648 ? 1 : 0
    ix = __fpga_and(ix, 2147483647)
    return __fpga_f64_add(__fpga_f64_from_int(2 * sign), __fpga_f64_div(4607182418800017408, x)) if ix >= 2146435072 # 1.0
    if ix < 1072365568
      return __fpga_f64_sub(4607182418800017408, x) if ix < 1013972992 # 0x3c700000
      z = __fpga_f64_mul(x, x)
      r = __fpga_libm_poly(z, 115, 5)
      s = __fpga_f64_add(4607182418800017408, __fpga_f64_mul(z, __fpga_libm_poly(z, 120, 5))) # 1.0
      y = __fpga_f64_div(r, s)
      return __fpga_f64_sub(4607182418800017408, __fpga_f64_add(x, __fpga_f64_mul(x, y))) if sign == 1 || ix < 1070596096 # 0x3fd00000
      return __fpga_f64_sub(4602678819172646912, __fpga_f64_add(__fpga_f64_sub(x, 4602678819172646912), __fpga_f64_mul(x, y))) # 0.5
    end
    if ix < 1077673984 # 0x403c0000
      return sign == 1 ? __fpga_f64_sub(4611686018427387904, __fpga_libm_erfc2(ix, x)) : __fpga_libm_erfc2(ix, x) # 2.0
    end
    sign == 1 ? __fpga_f64_sub(4611686018427387904, 4503599627370496) : __fpga_f64_mul(4503599627370496, 4503599627370496) # 2.0, 0x1p-1022
  end

  # --- mruby-math の C (math.c)

  # C: mrbgems/mruby-math/src/math.c domain_error
  def __fpga_math_domain_error(func)
    __fpga_raisef(Math::DomainError, "Numerical argument is out of domain - %s", [func])
  end

  # x < lo || x > hi (NaN は偽)
  # C: none (D176)
  def __fpga_math_out(x, lo, hi)
    __fpga_f64_cmp(x, lo) == -1 || __fpga_f64_cmp(x, hi) == 1
  end

  # C: mrbgems/mruby-math/src/math.c math_asin
  def __fpga_math_asin(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("asin") if __fpga_math_out(x, -4616189618054758400, 4607182418800017408) # -1.0, 1.0
    __fpga_float_value(__fpga_libm_asin(x))
  end

  # C: mrbgems/mruby-math/src/math.c math_acos
  def __fpga_math_acos(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("acos") if __fpga_math_out(x, -4616189618054758400, 4607182418800017408) # -1.0, 1.0
    __fpga_float_value(__fpga_libm_acos(x))
  end

  # C: mrbgems/mruby-math/src/math.c math_acosh
  def __fpga_math_acosh(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("acosh") if __fpga_f64_cmp(x, 4607182418800017408) == -1 # 1.0
    __fpga_float_value(__fpga_libm_acosh(x))
  end

  # C: mrbgems/mruby-math/src/math.c math_atanh
  def __fpga_math_atanh(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("atanh") if __fpga_math_out(x, -4616189618054758400, 4607182418800017408) # -1.0, 1.0
    __fpga_float_value(__fpga_libm_atanh(x))
  end

  # C: mrbgems/mruby-math/src/math.c math_log1p
  def __fpga_math_log1p(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("log1p") if __fpga_f64_cmp(x, -4616189618054758400) == -1 # -1.0
    __fpga_float_value(__fpga_libm_log1p(x))
  end

  # log_arg (MRB_USE_BIGINT の無い build では mrb_as_float だけ、shift は 0)
  # C: mrbgems/mruby-math/src/math.c math_log
  def __fpga_math_log(args)
    x = __fpga_as_float(__fpga_aref(args, 0))
    __fpga_math_domain_error("log") if __fpga_f64_cmp(x, 0) == -1
    x = __fpga_f64_add(__fpga_libm_log(x), __fpga_f64_mul(0, __fpga_libm_log(4611686018427387904))) # log(x) + (mrb_float)shift * log(2.0)
    if __fpga_alen(args) == 2
      base = __fpga_as_float(__fpga_aref(args, 1))
      __fpga_math_domain_error("log") if __fpga_f64_cmp(base, 0) == -1
      x = __fpga_f64_div(x, __fpga_f64_add(__fpga_libm_log(base), __fpga_f64_mul(0, __fpga_libm_log(4611686018427387904)))) # 2.0
    end
    __fpga_float_value(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_log2
  def __fpga_math_log2(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("log2") if __fpga_f64_cmp(x, 0) == -1
    __fpga_float_value(__fpga_f64_add(__fpga_libm_log2(x), 0)) # log2(x) + (mrb_float)shift
  end

  # C: mrbgems/mruby-math/src/math.c math_log10
  def __fpga_math_log10(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("log10") if __fpga_f64_cmp(x, 0) == -1
    __fpga_float_value(__fpga_f64_add(__fpga_libm_log10(x), __fpga_f64_mul(0, __fpga_libm_log10(4611686018427387904)))) # log10(x) + (mrb_float)shift * log10(2.0)
  end

  # C: mrbgems/mruby-math/src/math.c math_sqrt
  def __fpga_math_sqrt(v)
    x = __fpga_as_float(v)
    __fpga_math_domain_error("sqrt") if __fpga_f64_cmp(x, 0) == -1
    __fpga_float_value(__fpga_libm_sqrt(x))
  end

  # C: mrbgems/mruby-math/src/math.c math_frexp
  def __fpga_math_frexp(v)
    x = __fpga_as_float(v)
    ee = __fpga_and(__fpga_shr(x, 52), 2047)
    e = 0
    if ee == 0
      return [__fpga_float_value(x), 0] if __fpga_and(x, 9223372036854775807) == 0
      x = __fpga_f64_mul(x, 4895412794951729152) # 0x1p64
      ee = __fpga_and(__fpga_shr(x, 52), 2047)
      e = -64
    end
    return [__fpga_float_value(x), 0] if ee == 2047 # glibc の frexp は無限大と NaN で *e = 0 (musl は触らない)
    x = __fpga_or(__fpga_and(x, -9218868437227405313), 4602678819172646912) # & 0x800fffffffffffff | 0x3fe0000000000000
    [__fpga_float_value(x), e + ee - 1022] # mrb_assoc_new
  end

  # C: mrbgems/mruby-math/src/math.c math_ldexp
  def __fpga_math_ldexp(xv, iv)
    x = __fpga_as_float(xv) # mrb_get_args の f
    i = __fpga_as_int(iv) # mrb_get_args の i
    __fpga_float_value(__fpga_libm_scalbn(x, __fpga_libm_int32(i)))
  end

  # mrb_mruby_math_gem_init の定数 (Math と Math::DomainError は起動の像が作る、D95)
  # C: mrbgems/mruby-math/src/math.c mrb_mruby_math_gem_init
  def __fpga_init_math
    t = __fpga_iv_tbl(__fpga_addr(Math))
    __fpga_tbl_set(t, __fpga_addr(:PI), __fpga_float_value(4614256656552045848)) # 3.141592653589793
    __fpga_tbl_set(t, __fpga_addr(:E), __fpga_float_value(4613303445314885481)) # 2.718281828459045
  end

  # 多項式の係数 (musl の各 file の static const double。名前の並びは math.draft の K の表)
  # C: none (D176)
  def __fpga_libm_consts
    # exp_poly 0、log_ln2 4、log_poly 6、log_poly1 11、log2_inv 22、log2_poly 24、log2_poly1 30、lg_even 40
    # lg_odd 43、expm1_q 47、cbrt_p 52、sin_s 57、cos_c 63、tan_odd 69、tan_even 75、asin_p 81
    # asin_q 87、atan_hi 91、atan_lo 95、atan_even 99、atan_odd 105、pio2_tab 110、erf_pp 115、erf_qq 120
    # erf_pa 125、erf_qa 132、erf_ra 138、erf_sa 146、erf_rb 154、erf_sb 161
    "\x3f\xdf\xff\xff\xff\xff\xfd\xbd" \
    "\x3f\xc5\x55\x55\x55\x55\x54\x3c" \
    "\x3f\xa5\x55\x55\xcf\x17\x2b\x91" \
    "\x3f\x81\x11\x11\x67\xa4\xd0\x17" \
    "\x3f\xe6\x2e\x42\xfe\xfa\x38\x00" \
    "\x3d\x2e\xf3\x57\x93\xc7\x67\x30" \
    "\xbf\xe0\x00\x00\x00\x00\x00\x01" \
    "\x3f\xd5\x55\x55\x55\x51\x30\x5b" \
    "\xbf\xcf\xff\xff\xff\xeb\x45\x90" \
    "\x3f\xc9\x99\xb3\x24\xf1\x01\x11" \
    "\xbf\xc5\x55\x75\xe5\x06\xc8\x9f" \
    "\xbf\xe0\x00\x00\x00\x00\x00\x00" \
    "\x3f\xd5\x55\x55\x55\x55\x55\x77" \
    "\xbf\xcf\xff\xff\xff\xff\xfd\xcb" \
    "\x3f\xc9\x99\x99\x99\x95\xdd\x0c" \
    "\xbf\xc5\x55\x55\x55\x67\x45\xa7" \
    "\x3f\xc2\x49\x24\xa3\x44\xde\x30" \
    "\xbf\xbf\xff\xff\xa4\x42\x3d\x65" \
    "\x3f\xbc\x71\x84\x28\x2a\xd6\xca" \
    "\xbf\xb9\x99\xeb\x43\xb0\x68\xff" \
    "\x3f\xb7\x81\x82\xf7\xaf\xd0\x85" \
    "\xbf\xb5\x52\x13\x75\xd1\x45\xcd" \
    "\x3f\xf7\x15\x47\x65\x20\x00\x00" \
    "\x3d\xe7\x05\xfc\x2e\xef\xa2\x00" \
    "\xbf\xe7\x15\x47\x65\x2b\x83\x39" \
    "\x3f\xde\xc7\x09\xdc\x3a\x04\xbe" \
    "\xbf\xd7\x15\x47\x64\x70\x2f\xfb" \
    "\x3f\xd2\x77\x6c\x50\x03\x4c\x48" \
    "\xbf\xce\xc7\xb3\x28\xea\x92\xbc" \
    "\x3f\xca\x62\x25\xe1\x17\xf9\x2e" \
    "\xbf\xe7\x15\x47\x65\x2b\x82\xfe" \
    "\x3f\xde\xc7\x09\xdc\x3a\x03\xf7" \
    "\xbf\xd7\x15\x47\x65\x2b\x7c\x3f" \
    "\x3f\xd2\x77\x6c\x50\xf0\x5b\xe4" \
    "\xbf\xce\xc7\x09\xdd\x76\x8f\xe5" \
    "\x3f\xca\x61\x76\x1e\xc4\xe7\x36" \
    "\xbf\xc7\x15\x3f\xbc\x64\xa7\x9b" \
    "\x3f\xc4\x84\xd1\x54\xf0\x1b\x4a" \
    "\xbf\xc2\x89\xe4\xa7\x2c\x38\x3c" \
    "\x3f\xc0\xb3\x2f\x28\x5a\xee\x66" \
    "\x3f\xd9\x99\x99\x99\x97\xfa\x04" \
    "\x3f\xcc\x71\xc5\x1d\x8e\x78\xaf" \
    "\x3f\xc3\x9a\x09\xd0\x78\xc6\x9f" \
    "\x3f\xe5\x55\x55\x55\x55\x55\x93" \
    "\x3f\xd2\x49\x24\x94\x22\x93\x59" \
    "\x3f\xc7\x46\x64\x96\xcb\x03\xde" \
    "\x3f\xc2\xf1\x12\xdf\x3e\x52\x44" \
    "\xbf\xa1\x11\x11\x11\x11\x10\xf4" \
    "\x3f\x5a\x01\xa0\x19\xfe\x55\x85" \
    "\xbf\x14\xce\x19\x9e\xaa\xdb\xb7" \
    "\x3e\xd0\xcf\xca\x86\xe6\x52\x39" \
    "\xbe\x8a\xfd\xb7\x6e\x09\xc3\x2d" \
    "\x3f\xfe\x03\xe6\x0f\x61\xe6\x92" \
    "\xbf\xfe\x28\xe0\x92\xf0\x24\x20" \
    "\x3f\xf9\xf1\x60\x4a\x49\xd6\xc2" \
    "\xbf\xe8\x44\xcb\xbe\xe7\x51\xd9" \
    "\x3f\xc2\xb0\x00\xd4\xe4\xed\xd7" \
    "\xbf\xc5\x55\x55\x55\x55\x55\x49" \
    "\x3f\x81\x11\x11\x11\x10\xf8\xa6" \
    "\xbf\x2a\x01\xa0\x19\xc1\x61\xd5" \
    "\x3e\xc7\x1d\xe3\x57\xb1\xfe\x7d" \
    "\xbe\x5a\xe5\xe6\x8a\x2b\x9c\xeb" \
    "\x3d\xe5\xd9\x3a\x5a\xcf\xd5\x7c" \
    "\x3f\xa5\x55\x55\x55\x55\x55\x4c" \
    "\xbf\x56\xc1\x6c\x16\xc1\x51\x77" \
    "\x3e\xfa\x01\xa0\x19\xcb\x15\x90" \
    "\xbe\x92\x7e\x4f\x80\x9c\x52\xad" \
    "\x3e\x21\xee\x9e\xbd\xb4\xb1\xc4" \
    "\xbd\xa8\xfa\xe9\xbe\x88\x38\xd4" \
    "\x3f\xc1\x11\x11\x11\x10\xfe\x7a" \
    "\x3f\x96\x64\xf4\x84\x06\xd6\x37" \
    "\x3f\x6d\x6d\x22\xc9\x56\x03\x28" \
    "\x3f\x43\x44\xd8\xf2\xf2\x65\x01" \
    "\x3f\x14\x7e\x88\xa0\x37\x92\xa6" \
    "\xbe\xf3\x75\xcb\xdb\x60\x53\x73" \
    "\x3f\xab\xa1\xba\x1b\xb3\x41\xfe" \
    "\x3f\x82\x26\xe3\xe9\x6e\x84\x93" \
    "\x3f\x57\xdb\xc8\xfe\xe0\x83\x15" \
    "\x3f\x30\x26\xf7\x1a\x8d\x10\x68" \
    "\x3f\x12\xb8\x0f\x32\xf0\xa7\xe9" \
    "\x3e\xfb\x2a\x70\x74\xbf\x7a\xd4" \
    "\x3f\xc5\x55\x55\x55\x55\x55\x55" \
    "\xbf\xd4\xd6\x12\x03\xeb\x6f\x7d" \
    "\x3f\xc9\xc1\x55\x0e\x88\x44\x55" \
    "\xbf\xa4\x82\x28\xb5\x68\x8f\x3b" \
    "\x3f\x49\xef\xe0\x75\x01\xb2\x88" \
    "\x3f\x02\x3d\xe1\x0d\xfd\xf7\x09" \
    "\xc0\x03\x3a\x27\x1c\x8a\x2d\x4b" \
    "\x40\x00\x2a\xe5\x9c\x59\x8a\xc8" \
    "\xbf\xe6\x06\x6c\x1b\x8d\x01\x59" \
    "\x3f\xb3\xb8\xc5\xb1\x2e\x92\x82" \
    "\x3f\xdd\xac\x67\x05\x61\xbb\x4f" \
    "\x3f\xe9\x21\xfb\x54\x44\x2d\x18" \
    "\x3f\xef\x73\x0b\xd2\x81\xf6\x9b" \
    "\x3f\xf9\x21\xfb\x54\x44\x2d\x18" \
    "\x3c\x7a\x2b\x7f\x22\x2f\x65\xe2" \
    "\x3c\x81\xa6\x26\x33\x14\x5c\x07" \
    "\x3c\x70\x07\x88\x7a\xf0\xcb\xbd" \
    "\x3c\x91\xa6\x26\x33\x14\x5c\x07" \
    "\x3f\xd5\x55\x55\x55\x55\x55\x0d" \
    "\x3f\xc2\x49\x24\x92\x00\x83\xff" \
    "\x3f\xb7\x45\xcd\xc5\x4c\x20\x6e" \
    "\x3f\xb1\x0d\x66\xa0\xd0\x3d\x51" \
    "\x3f\xa9\x7b\x4b\x24\x76\x0d\xeb" \
    "\x3f\x90\xad\x3a\xe3\x22\xda\x11" \
    "\xbf\xc9\x99\x99\x99\x98\xeb\xc4" \
    "\xbf\xbc\x71\xc6\xfe\x23\x16\x71" \
    "\xbf\xb3\xb0\xf2\xaf\x74\x9a\x6d" \
    "\xbf\xad\xde\x2d\x52\xde\xfd\x9a" \
    "\xbf\xa2\xb4\x44\x2c\x6a\x6c\x2f" \
    "\x3f\xf9\x21\xfb\x40\x00\x00\x00" \
    "\x3e\x74\x44\x2d\x00\x00\x00\x00" \
    "\x3c\xf8\x46\x98\x80\x00\x00\x00" \
    "\x3b\x78\xcc\x51\x60\x00\x00\x00" \
    "\x39\xf0\x1b\x83\x80\x00\x00\x00" \
    "\x3f\xc0\x6e\xba\x82\x14\xdb\x68" \
    "\xbf\xd4\xcd\x7d\x69\x1c\xb9\x13" \
    "\xbf\x9d\x2a\x51\xdb\xd7\x19\x4f" \
    "\xbf\x77\xa2\x91\x23\x66\x68\xe4" \
    "\xbe\xf8\xea\xd6\x12\x00\x16\xac" \
    "\x3f\xd9\x77\x79\xcd\xda\xdc\x09" \
    "\x3f\xb0\xa5\x4c\x55\x36\xce\xba" \
    "\x3f\x74\xd0\x22\xc4\xd3\x6b\x0f" \
    "\x3f\x21\x5d\xc9\x22\x1c\x1a\x10" \
    "\xbe\xd0\x9c\x43\x42\xa2\x61\x20" \
    "\xbf\x63\x59\xb8\xbe\xf7\x75\x38" \
    "\x3f\xda\x8d\x00\xad\x92\xb3\x4d" \
    "\xbf\xd7\xd2\x40\xfb\xb8\xc3\xf1" \
    "\x3f\xd4\x5f\xca\x80\x51\x20\xe4" \
    "\xbf\xbc\x63\x98\x3d\x3e\x28\xec" \
    "\x3f\xa2\x2a\x36\x59\x97\x95\xeb" \
    "\xbf\x61\xbf\x38\x0a\x96\x07\x3f" \
    "\x3f\xbb\x3e\x66\x18\xee\xe3\x23" \
    "\x3f\xe1\x4a\xf0\x92\xeb\x6f\x33" \
    "\x3f\xb2\x63\x5c\xd9\x9f\xe9\xa7" \
    "\x3f\xc0\x26\x60\xe7\x63\x35\x1f" \
    "\x3f\x8b\xed\xc2\x6b\x51\xdd\x1c" \
    "\x3f\x88\x8b\x54\x57\x35\x15\x1d" \
    "\xbf\x84\x34\x12\x60\x0d\x64\x35" \
    "\xbf\xe6\x34\x16\xe4\xba\x73\x60" \
    "\xc0\x25\x1e\x04\x41\xb0\xe7\x26" \
    "\xc0\x4f\x30\x0a\xe4\xcb\xa3\x8d" \
    "\xc0\x64\x4c\xb1\x84\x28\x22\x66" \
    "\xc0\x67\x13\x5c\xeb\xcc\xab\xb2" \
    "\xc0\x54\x52\x65\x57\xe4\xd2\xf2" \
    "\xc0\x23\xa0\xef\xc6\x9a\xc2\x5c" \
    "\x40\x33\xa6\xb9\xbd\x70\x76\x87" \
    "\x40\x61\x35\x0c\x52\x6a\xe7\x21" \
    "\x40\x7b\x29\x0d\xd5\x8a\x1a\x71" \
    "\x40\x84\x2b\x19\x21\xec\x28\x68" \
    "\x40\x7a\xd0\x21\x57\x70\x03\x14" \
    "\x40\x5b\x28\xa3\xee\x48\xae\x2c" \
    "\x40\x1a\x47\xef\x8e\x48\x4a\x93" \
    "\xbf\xae\xef\xf2\xee\x74\x9a\x62" \
    "\xbf\x84\x34\x12\x39\xe8\x6f\x4a" \
    "\xbf\xe9\x93\xba\x70\xc2\x85\xde" \
    "\xc0\x31\xc2\x09\x55\x5f\x99\x5a" \
    "\xc0\x64\x14\x5d\x43\xc5\xed\x98" \
    "\xc0\x83\xec\x88\x13\x75\xf2\x28" \
    "\xc0\x90\x04\x61\x6a\x2e\x59\x92" \
    "\xc0\x7e\x38\x4e\x9b\xdc\x38\x3f" \
    "\x40\x3e\x56\x8b\x26\x1d\x51\x90" \
    "\x40\x74\x5c\xae\x22\x1b\x9f\x0a" \
    "\x40\x98\x02\xeb\x18\x9d\x51\x18" \
    "\x40\xa8\xff\xb7\x68\x8c\x24\x6a" \
    "\x40\xa3\xf2\x19\xce\xdf\x3b\xe6" \
    "\x40\x7d\xa8\x74\xe7\x9f\xe7\x63" \
    "\xc0\x36\x70\xe2\x42\x71\x2d\x62"
  end

  # exp_data.c の invln2N、shift、negln2hiN、negln2loN
  # C: none (D176)
  def __fpga_libm_exp_head
    "\x40\x67\x15\x47\x65\x2b\x82\xfe" \
    "\x43\x38\x00\x00\x00\x00\x00\x00" \
    "\xbf\x76\x2e\x42\xfe\xfa\x00\x00" \
    "\xbd\x0c\xf7\x9a\xbc\x9e\x3b\x3a"
  end

  # exp_data.c の tab (2^(k/128) の tail と sbits)
  # C: none (D176)
  def __fpga_libm_exp_tab
    "\x00\x00\x00\x00\x00\x00\x00\x00" \
    "\x3f\xf0\x00\x00\x00\x00\x00\x00" \
    "\x3c\x9b\x3b\x4f\x1a\x88\xbf\x6e" \
    "\x3f\xef\xf6\x3d\xa9\xfb\x33\x35" \
    "\xbc\x71\x60\x13\x9c\xd8\xdc\x5d" \
    "\x3f\xef\xec\x9a\x3e\x77\x80\x61" \
    "\xbc\x90\x5e\x7a\x10\x87\x66\xd1" \
    "\x3f\xef\xe3\x15\xe8\x6e\x7f\x85" \
    "\x3c\x8c\xd2\x52\x35\x67\xf6\x13" \
    "\x3f\xef\xd9\xb0\xd3\x15\x85\x74" \
    "\xbc\x8b\xce\x80\x23\xf9\x8e\xfa" \
    "\x3f\xef\xd0\x6b\x29\xdd\xf6\xde" \
    "\x3c\x60\xf7\x4e\x61\xe6\xc8\x61" \
    "\x3f\xef\xc7\x45\x18\x75\x9b\xc8" \
    "\x3c\x90\xa3\xe4\x5b\x33\xd3\x99" \
    "\x3f\xef\xbe\x3e\xca\xc6\xf3\x83" \
    "\x3c\x97\x9a\xa6\x5d\x83\x7b\x6d" \
    "\x3f\xef\xb5\x58\x6c\xf9\x89\x0f" \
    "\x3c\x8e\xb5\x1a\x92\xfd\xef\xfc" \
    "\x3f\xef\xac\x92\x2b\x72\x47\xf7" \
    "\x3c\x3e\xbe\x3d\x70\x2f\x9c\xd1" \
    "\x3f\xef\xa3\xec\x32\xd3\xd1\xa2" \
    "\xbc\x6a\x03\x34\x89\x90\x6e\x0b" \
    "\x3f\xef\x9b\x66\xaf\xfe\xd3\x1b" \
    "\xbc\x95\x56\x52\x2a\x2f\xbd\x0e" \
    "\x3f\xef\x93\x01\xd0\x12\x5b\x51" \
    "\xbc\x50\x80\xef\x8c\x4e\xea\x55" \
    "\x3f\xef\x8a\xbd\xc0\x6c\x31\xcc" \
    "\xbc\x91\xc9\x23\xb9\xd5\xf4\x16" \
    "\x3f\xef\x82\x9a\xae\xa9\x2d\xe0" \
    "\x3c\x80\xd3\xe3\xe9\x5c\x55\xaf" \
    "\x3f\xef\x7a\x98\xc8\xa5\x8e\x51" \
    "\xbc\x80\x1b\x15\xea\xa5\x93\x48" \
    "\x3f\xef\x72\xb8\x3c\x7d\x51\x7b" \
    "\xbc\x8f\x1f\xf0\x55\xde\x32\x3d" \
    "\x3f\xef\x6a\xf9\x38\x8c\x8d\xea" \
    "\x3c\x8b\x89\x8c\x3f\x13\x53\xbf" \
    "\x3f\xef\x63\x5b\xeb\x6f\xcb\x75" \
    "\xbc\x96\xd9\x9c\x76\x11\xeb\x26" \
    "\x3f\xef\x5b\xe0\x84\x04\x5c\xd4" \
    "\x3c\x9a\xec\xf7\x3e\x3a\x2f\x60" \
    "\x3f\xef\x54\x87\x31\x68\xb9\xaa" \
    "\xbc\x8f\xe7\x82\xcb\x86\x38\x9d" \
    "\x3f\xef\x4d\x50\x22\xfc\xd9\x1d" \
    "\x3c\x8a\x6f\x41\x44\xa6\xc3\x8d" \
    "\x3f\xef\x46\x3b\x88\x62\x8c\xd6" \
    "\x3c\x80\x7a\x05\xb0\xe4\x04\x7d" \
    "\x3f\xef\x3f\x49\x91\x7d\xdc\x96" \
    "\x3c\x96\x8e\xfd\xe3\xa8\xa8\x94" \
    "\x3f\xef\x38\x7a\x6e\x75\x62\x38" \
    "\x3c\x87\x5e\x18\xf2\x74\x48\x7d" \
    "\x3f\xef\x31\xce\x4f\xb2\xa6\x3f" \
    "\x3c\x80\x47\x2b\x98\x1f\xe7\xf2" \
    "\x3f\xef\x2b\x45\x65\xe2\x7c\xdd" \
    "\xbc\x96\xb8\x7b\x3f\x71\x08\x5e" \
    "\x3f\xef\x24\xdf\xe1\xf5\x63\x81" \
    "\x3c\x82\xf7\xe1\x6d\x09\xab\x31" \
    "\x3f\xef\x1e\x9d\xf5\x1f\xde\xe1" \
    "\xbc\x3d\x21\x9b\x1a\x6f\xbf\xfa" \
    "\x3f\xef\x18\x7f\xd0\xda\xd9\x90" \
    "\x3c\x8b\x37\x82\x72\x0c\x0a\xb4" \
    "\x3f\xef\x12\x85\xa6\xe4\x03\x0b" \
    "\x3c\x6e\x14\x92\x89\xce\xcb\x8f" \
    "\x3f\xef\x0c\xaf\xa9\x3e\x2f\x56" \
    "\x3c\x83\x4d\x75\x4d\xb0\xab\xb6" \
    "\x3f\xef\x06\xfe\x0a\x31\xb7\x15" \
    "\x3c\x86\x42\x01\xe2\xac\x74\x4c" \
    "\x3f\xef\x01\x70\xfc\x4c\xd8\x31" \
    "\x3c\x8f\xdd\x39\x5d\xd3\xf8\x4a" \
    "\x3f\xee\xfc\x08\xb2\x64\x16\xff" \
    "\xbc\x86\xa3\x80\x3b\x8e\x5b\x04" \
    "\x3f\xee\xf6\xc5\x5f\x92\x9f\xf1" \
    "\xbc\x92\x4a\xed\xcc\x4b\x50\x68" \
    "\x3f\xee\xf1\xa7\x37\x3a\xa9\xcb" \
    "\xbc\x99\x07\xf8\x1b\x51\x2d\x8e" \
    "\x3f\xee\xec\xae\x6d\x05\xd8\x66" \
    "\xbc\x71\xd1\xe8\x3e\x94\x36\xd2" \
    "\x3f\xee\xe7\xdb\x34\xe5\x9f\xf7" \
    "\xbc\x99\x19\x19\xb3\xce\x1b\x15" \
    "\x3f\xee\xe3\x2d\xc3\x13\xa8\xe5" \
    "\x3c\x85\x9f\x48\xa7\x2a\x4c\x6d" \
    "\x3f\xee\xde\xa6\x4c\x12\x34\x22" \
    "\xbc\x93\x12\x60\x7a\x28\x69\x8a" \
    "\x3f\xee\xda\x45\x04\xac\x80\x1c" \
    "\xbc\x58\xa7\x8f\x48\x17\x89\x5b" \
    "\x3f\xee\xd6\x0a\x21\xf7\x2e\x2a" \
    "\xbc\x7c\x2c\x9b\x67\x49\x9a\x1b" \
    "\x3f\xee\xd1\xf5\xd9\x50\xa8\x97" \
    "\x3c\x43\x63\xed\x60\xc2\xac\x11" \
    "\x3f\xee\xce\x08\x60\x61\x89\x2d" \
    "\x3c\x96\x66\x09\x3b\x06\x64\xef" \
    "\x3f\xee\xca\x41\xed\x1d\x00\x57" \
    "\x3c\x6e\xcc\xe1\xda\xa1\x03\x79" \
    "\x3f\xee\xc6\xa2\xb5\xc1\x3c\xd0" \
    "\x3c\x93\xff\x8e\x3f\x0f\x12\x30" \
    "\x3f\xee\xc3\x2a\xf0\xd7\xd3\xde" \
    "\x3c\x76\x90\xce\xbb\x7a\xaf\xb0" \
    "\x3f\xee\xbf\xda\xd5\x36\x2a\x27" \
    "\x3c\x93\x1d\xbd\xeb\x54\xe0\x77" \
    "\x3f\xee\xbc\xb2\x99\xfd\xdd\x0d" \
    "\xbc\x8f\x94\x34\x00\x71\xa3\x8e" \
    "\x3f\xee\xb9\xb2\x76\x9d\x2c\xa7" \
    "\xbc\x87\xde\xcc\xdc\x93\xa3\x49" \
    "\x3f\xee\xb6\xda\xa2\xcf\x66\x42" \
    "\xbc\x78\xde\xc6\xbd\x0f\x38\x5f" \
    "\x3f\xee\xb4\x2b\x56\x9d\x4f\x82" \
    "\xbc\x86\x12\x46\xec\x7b\x5c\xf6" \
    "\x3f\xee\xb1\xa4\xca\x5d\x92\x0f" \
    "\x3c\x93\x35\x05\x18\xfd\xd7\x8e" \
    "\x3f\xee\xaf\x47\x36\xb5\x27\xda" \
    "\x3c\x7b\x98\xb7\x2f\x8a\x9b\x05" \
    "\x3f\xee\xad\x12\xd4\x97\xc7\xfd" \
    "\x3c\x90\x63\xe1\xe2\x1c\x54\x09" \
    "\x3f\xee\xab\x07\xdd\x48\x54\x29" \
    "\x3c\x34\xc7\x85\x50\x19\xc6\xea" \
    "\x3f\xee\xa9\x26\x8a\x59\x46\xb7" \
    "\x3c\x94\x32\xe6\x2b\x64\xc0\x35" \
    "\x3f\xee\xa7\x6f\x15\xad\x21\x48" \
    "\xbc\x8c\xe4\x4a\x61\x99\x76\x9f" \
    "\x3f\xee\xa5\xe1\xb9\x76\xdc\x09" \
    "\xbc\x8c\x33\xc5\x3b\xef\x4d\xa8" \
    "\x3f\xee\xa4\x7e\xb0\x3a\x55\x85" \
    "\xbc\x84\x53\x78\x89\x2b\xe9\xae" \
    "\x3f\xee\xa3\x46\x34\xcc\xc3\x20" \
    "\xbc\x93\xce\xdd\x78\x56\x58\x58" \
    "\x3f\xee\xa2\x38\x82\x55\x22\x25" \
    "\x3c\x57\x10\xaa\x80\x7e\x19\x64" \
    "\x3f\xee\xa1\x55\xd4\x4c\xa9\x73" \
    "\xbc\x93\xb3\xef\xbf\x5e\x22\x28" \
    "\x3f\xee\xa0\x9e\x66\x7f\x3b\xcd" \
    "\xbc\x6a\x12\xad\x87\x34\xb9\x82" \
    "\x3f\xee\xa0\x12\x75\x0b\xda\xbf" \
    "\xbc\x63\x67\xef\xb8\x6d\xa9\xee" \
    "\x3f\xee\x9f\xb2\x3c\x65\x1a\x2f" \
    "\xbc\x80\xdc\x3d\x54\xe0\x88\x51" \
    "\x3f\xee\x9f\x7d\xf9\x51\x94\x84" \
    "\xbc\x78\x1f\x64\x7e\x5a\x3e\xcf" \
    "\x3f\xee\x9f\x75\xe8\xec\x5f\x74" \
    "\xbc\x86\xee\x4a\xc0\x8b\x7d\xb0" \
    "\x3f\xee\x9f\x9a\x48\xa5\x81\x74" \
    "\xbc\x86\x19\x32\x1e\x55\xe6\x8a" \
    "\x3f\xee\x9f\xeb\x56\x42\x67\xc9" \
    "\x3c\x90\x9c\xcb\x5e\x09\xd4\xd3" \
    "\x3f\xee\xa0\x69\x4f\xde\x5d\x3f" \
    "\xbc\x7b\x32\xdc\xb9\x4d\xa5\x1d" \
    "\x3f\xee\xa1\x14\x73\xeb\x01\x87" \
    "\x3c\x94\xec\xfd\x54\x67\xc0\x6b" \
    "\x3f\xee\xa1\xed\x01\x30\xc1\x32" \
    "\x3c\x65\xeb\xe1\xab\xd6\x6c\x55" \
    "\x3f\xee\xa2\xf3\x36\xcf\x4e\x62" \
    "\xbc\x88\xa1\xc5\x2f\xb3\xcf\x42" \
    "\x3f\xee\xa4\x27\x54\x3e\x1a\x12" \
    "\xbc\x93\x69\xb6\xf1\x3b\x37\x34" \
    "\x3f\xee\xa5\x89\x99\x4c\xce\x13" \
    "\xbc\x80\x5e\x84\x3a\x19\xff\x1e" \
    "\x3f\xee\xa7\x1a\x46\x23\xc7\xad" \
    "\xbc\x94\xd4\x50\xd8\x72\x57\x6e" \
    "\x3f\xee\xa8\xd9\x9b\x44\x92\xed" \
    "\x3c\x90\xad\x67\x5b\x0e\x8a\x00" \
    "\x3f\xee\xaa\xc7\xd9\x8a\x66\x99" \
    "\x3c\x8d\xb7\x2f\xc1\xf0\xea\xb4" \
    "\x3f\xee\xac\xe5\x42\x2a\xa0\xdb" \
    "\xbc\x65\xb6\x60\x9c\xc5\xe7\xff" \
    "\x3f\xee\xaf\x32\x16\xb5\x44\x8c" \
    "\x3c\x7b\xf6\x83\x59\xf3\x5f\x44" \
    "\x3f\xee\xb1\xae\x99\x15\x77\x36" \
    "\xbc\x93\x09\x1f\xa7\x1e\x3d\x83" \
    "\x3f\xee\xb4\x5b\x0b\x91\xff\xc6" \
    "\xbc\x5d\xa9\xb8\x8b\x6c\x1e\x29" \
    "\x3f\xee\xb7\x37\xb0\xcd\xc5\xe5" \
    "\xbc\x6c\x23\xf9\x7c\x90\xb9\x59" \
    "\x3f\xee\xba\x44\xcb\xc8\x52\x0f" \
    "\xbc\x92\x43\x43\x22\xf4\xf9\xaa" \
    "\x3f\xee\xbd\x82\x9f\xde\x4e\x50" \
    "\xbc\x85\xca\x6c\xd7\x66\x8e\x4b" \
    "\x3f\xee\xc0\xf1\x70\xca\x07\xba" \
    "\x3c\x71\xaf\xfc\x2b\x91\xce\x27" \
    "\x3f\xee\xc4\x91\x82\xa3\xf0\x90" \
    "\x3c\x6d\xd2\x35\xe1\x0a\x73\xbb" \
    "\x3f\xee\xc8\x63\x19\xe3\x23\x23" \
    "\xbc\x87\xc5\x04\x22\x62\x22\x63" \
    "\x3f\xee\xcc\x66\x7b\x5d\xe5\x65" \
    "\x3c\x8b\x1c\x86\xe3\xe2\x31\xd5" \
    "\x3f\xee\xd0\x9b\xec\x4a\x2d\x33" \
    "\xbc\x91\xbb\xd1\xd3\xbc\xbb\x15" \
    "\x3f\xee\xd5\x03\xb2\x3e\x25\x5d" \
    "\x3c\x90\xcc\x31\x9c\xee\x31\xd2" \
    "\x3f\xee\xd9\x9e\x13\x30\xb3\x58" \
    "\x3c\x84\x69\x84\x6e\x73\x5a\xb3" \
    "\x3f\xee\xde\x6b\x55\x79\xfd\xbf" \
    "\xbc\x82\xdf\xcd\x97\x8e\x9d\xb4" \
    "\x3f\xee\xe3\x6b\xbf\xd3\xf3\x7a" \
    "\x3c\x8c\x1a\x77\x92\xcb\x33\x87" \
    "\x3f\xee\xe8\x9f\x99\x5a\xd3\xad" \
    "\xbc\x90\x7b\x8f\x4a\xd1\xd9\xfa" \
    "\x3f\xee\xee\x07\x29\x8d\xb6\x66" \
    "\xbc\x55\xc3\xd9\x56\xdc\xae\xba" \
    "\x3f\xee\xf3\xa2\xb8\x4f\x15\xfb" \
    "\xbc\x90\xa4\x0e\x3d\xa6\xf6\x40" \
    "\x3f\xee\xf9\x72\x8d\xe5\x59\x3a" \
    "\xbc\x68\xd6\xf4\x38\xad\x93\x34" \
    "\x3f\xee\xff\x76\xf2\xfb\x5e\x47" \
    "\xbc\x91\xee\xe2\x6b\x58\x8a\x35" \
    "\x3f\xef\x05\xb0\x30\xa1\x06\x4a" \
    "\x3c\x74\xff\xd7\x0a\x5f\xdd\xcd" \
    "\x3f\xef\x0c\x1e\x90\x4b\xc1\xd2" \
    "\xbc\x91\xbd\xfb\xfa\x92\x98\xac" \
    "\x3f\xef\x12\xc2\x5b\xd7\x1e\x09" \
    "\x3c\x73\x6e\xae\x30\xaf\x0c\xb3" \
    "\x3f\xef\x19\x9b\xdd\x85\x52\x9c" \
    "\x3c\x8e\xe3\x32\x5c\x9f\xfd\x94" \
    "\x3f\xef\x20\xab\x5f\xff\xd0\x7a" \
    "\x3c\x84\xe0\x8f\xd1\x09\x59\xac" \
    "\x3f\xef\x27\xf1\x2e\x57\xd1\x4b" \
    "\x3c\x63\xcd\xaf\x38\x4e\x1a\x67" \
    "\x3f\xef\x2f\x6d\x94\x06\xe7\xb5" \
    "\x3c\x67\x6b\x2c\x6c\x92\x19\x68" \
    "\x3f\xef\x37\x20\xdc\xef\x90\x69" \
    "\xbc\x80\x8a\x18\x83\xcc\xb5\xd2" \
    "\x3f\xef\x3f\x0b\x55\x5d\xc3\xfa" \
    "\xbc\x8f\xad\x5d\x3f\xff\xfa\x6f" \
    "\x3f\xef\x47\x2d\x4a\x07\x89\x7c" \
    "\xbc\x90\x0d\xae\x38\x75\xa9\x49" \
    "\x3f\xef\x4f\x87\x08\x0d\x89\xf2" \
    "\x3c\x74\xa3\x85\xa6\x3d\x07\xa7" \
    "\x3f\xef\x58\x18\xdc\xfb\xa4\x87" \
    "\xbc\x82\x91\x9e\x20\x40\x22\x0f" \
    "\x3f\xef\x60\xe3\x16\xc9\x83\x98" \
    "\x3c\x8e\x5a\x50\xd5\xc1\x92\xac" \
    "\x3f\xef\x69\xe6\x03\xdb\x32\x85" \
    "\x3c\x84\x3a\x59\xac\x01\x6b\x4b" \
    "\x3f\xef\x73\x21\xf3\x01\xb4\x60" \
    "\xbc\x82\xd5\x21\x07\xb4\x3e\x1f" \
    "\x3f\xef\x7c\x97\x33\x7b\x9b\x5f" \
    "\xbc\x89\x2a\xb9\x3b\x47\x0d\xc9" \
    "\x3f\xef\x86\x46\x14\xf5\xa1\x29" \
    "\x3c\x74\xb6\x04\x60\x3a\x88\xd3" \
    "\x3f\xef\x90\x2e\xe7\x8b\x3f\xf6" \
    "\x3c\x83\xc5\xec\x51\x9d\x72\x71" \
    "\x3f\xef\x9a\x51\xfb\xc7\x4c\x83" \
    "\xbc\x8f\xf7\x12\x8f\xd3\x91\xf0" \
    "\x3f\xef\xa4\xaf\xa2\xa4\x90\xda" \
    "\xbc\x8d\xae\x98\xe2\x23\x74\x7d" \
    "\x3f\xef\xaf\x48\x2d\x8e\x67\xf1" \
    "\x3c\x8e\xc3\xbc\x41\xaa\x20\x08" \
    "\x3f\xef\xba\x1b\xee\x61\x5a\x27" \
    "\x3c\x84\x2b\x94\xc3\xa9\xeb\x32" \
    "\x3f\xef\xc5\x2b\x37\x6b\xba\x97" \
    "\x3c\x8a\x64\xa9\x31\xd1\x85\xee" \
    "\x3f\xef\xd0\x76\x5b\x6e\x45\x40" \
    "\xbc\x8e\x37\xba\xe4\x3b\xe3\xed" \
    "\x3f\xef\xdb\xfd\xad\x9c\xbe\x14" \
    "\x3c\x77\x89\x3b\x4d\x91\xcd\x9d" \
    "\x3f\xef\xe7\xc1\x81\x9e\x90\xd8" \
    "\x3c\x53\x05\xc1\x41\x60\xcc\x89" \
    "\x3f\xef\xf3\xc2\x2b\x8f\x71\xf1"
  end

  # log_data.c の tab (invc、logc)
  # C: none (D176)
  def __fpga_libm_log_tab
    "\x3f\xf7\x34\xf0\xc3\xe0\xde\x9f" \
    "\xbf\xd7\xcc\x7f\x79\xe6\x90\x00" \
    "\x3f\xf7\x13\x78\x6a\x2c\xe9\x1f" \
    "\xbf\xd7\x6f\xee\xc2\x0d\x00\x00" \
    "\x3f\xf6\xf2\x60\x08\xfa\xb5\xa0" \
    "\xbf\xd7\x13\xe3\x13\x51\xe0\x00" \
    "\x3f\xf6\xd1\xa6\x1f\x13\x8c\x7d" \
    "\xbf\xd6\xb8\x5b\x38\x28\x78\x00" \
    "\x3f\xf6\xb1\x49\x0b\xc5\xb4\xd1" \
    "\xbf\xd6\x5d\x55\x90\x80\x78\x00" \
    "\x3f\xf6\x91\x47\x33\x2f\x0c\xba" \
    "\xbf\xd6\x02\xd0\x76\x18\x00\x00" \
    "\x3f\xf6\x71\x9f\x18\x22\x42\x23" \
    "\xbf\xd5\xa8\xca\x86\x90\x90\x00" \
    "\x3f\xf6\x52\x4f\x99\xa5\x1e\xd9" \
    "\xbf\xd5\x4f\x43\x56\x03\x50\x00" \
    "\x3f\xf6\x33\x56\xaa\x8f\x24\xc4" \
    "\xbf\xd4\xf6\x37\xc3\x6b\x40\x00" \
    "\x3f\xf6\x14\xb3\x6b\x9d\xdc\x14" \
    "\xbf\xd4\x9d\xa7\xfd\xa8\x50\x00" \
    "\x3f\xf5\xf6\x64\x52\xc6\x5c\x4c" \
    "\xbf\xd4\x45\x92\x39\x89\xa8\x00" \
    "\x3f\xf5\xd8\x67\xb5\x91\x2c\x4f" \
    "\xbf\xd3\xed\xf4\x39\xb0\xb8\x00" \
    "\x3f\xf5\xba\xbc\xcb\x5b\x90\xde" \
    "\xbf\xd3\x96\xce\x44\x8f\x70\x00" \
    "\x3f\xf5\x9d\x61\xf2\xd9\x1a\x78" \
    "\xbf\xd3\x40\x1e\x17\xbd\xa0\x00" \
    "\x3f\xf5\x80\x56\x12\x46\x56\x87" \
    "\xbf\xd2\xe9\xe2\xef\x46\x80\x00" \
    "\x3f\xf5\x63\x97\xce\xe7\x6b\xd3" \
    "\xbf\xd2\x94\x1b\x38\x30\xe0\x00" \
    "\x3f\xf5\x47\x25\xe2\xa7\x7f\x93" \
    "\xbf\xd2\x3e\xc5\x8c\xda\x88\x00" \
    "\x3f\xf5\x2a\xff\x42\x06\x45\x83" \
    "\xbf\xd1\xe9\xe1\x29\x27\x90\x00" \
    "\x3f\xf5\x0f\x22\xdb\xb2\xbd\xdf" \
    "\xbf\xd1\x95\x6d\x2b\x48\xf8\x00" \
    "\x3f\xf4\xf3\x8f\x47\x34\xde\xd7" \
    "\xbf\xd1\x41\x67\x9a\xb9\xf8\x00" \
    "\x3f\xf4\xd8\x43\xcf\xde\x28\x40" \
    "\xbf\xd0\xed\xd0\x94\xef\x98\x00" \
    "\x3f\xf4\xbd\x3e\xc0\x78\xa3\xc8" \
    "\xbf\xd0\x9a\xa5\x18\xdb\x10\x00" \
    "\x3f\xf4\xa2\x7f\xc3\xe0\x25\x8a" \
    "\xbf\xd0\x47\xe6\x52\x63\xb8\x00" \
    "\x3f\xf4\x88\x05\x24\xd4\x84\x34" \
    "\xbf\xcf\xeb\x22\x45\x86\xf0\x00" \
    "\x3f\xf4\x6d\xce\x1b\x19\x2d\x0b" \
    "\xbf\xcf\x47\x4a\x75\x17\xb0\x00" \
    "\x3f\xf4\x53\xd9\xd3\x39\x18\x54" \
    "\xbf\xce\xa4\x44\x3d\x10\x30\x00" \
    "\x3f\xf4\x3a\x27\x44\xb4\x84\x5a" \
    "\xbf\xce\x02\x0d\x44\xe9\xb0\x00" \
    "\x3f\xf4\x20\xb5\x41\x15\xf8\xfb" \
    "\xbf\xcd\x60\xa2\x29\x77\xf0\x00" \
    "\x3f\xf4\x07\x82\xda\x3e\xf4\xb1" \
    "\xbf\xcc\xc0\x01\x04\x95\x90\x00" \
    "\x3f\xf3\xee\x8f\x5d\x57\xfe\x8f" \
    "\xbf\xcc\x20\x29\x56\x89\x10\x00" \
    "\x3f\xf3\xd5\xd9\xa0\x0b\x4c\xe9" \
    "\xbf\xcb\x81\x17\x8d\x81\x10\x00" \
    "\x3f\xf3\xbd\x60\xc0\x10\xc1\x2b" \
    "\xbf\xca\xe2\xc9\xcc\xd3\xd0\x00" \
    "\x3f\xf3\xa5\x24\x2b\x75\xda\xb8" \
    "\xbf\xca\x45\x40\x2e\x12\x90\x00" \
    "\x3f\xf3\x8d\x22\xcd\x9f\xd0\x02" \
    "\xbf\xc9\xa8\x77\x68\x1d\xf0\x00" \
    "\x3f\xf3\x75\x5b\xc5\x84\x7a\x1c" \
    "\xbf\xc9\x0c\x6d\x69\x48\x30\x00" \
    "\x3f\xf3\x5d\xce\x49\xad\x36\xe2" \
    "\xbf\xc8\x71\x20\xa6\x45\xc0\x00" \
    "\x3f\xf3\x46\x79\x98\x4d\xd4\x40" \
    "\xbf\xc7\xd6\x8f\xb4\x14\x30\x00" \
    "\x3f\xf3\x2f\x5c\xce\xff\xcb\x24" \
    "\xbf\xc7\x3c\xb8\x3c\x62\x70\x00" \
    "\x3f\xf3\x18\x77\x75\xa1\x0d\x49" \
    "\xbf\xc6\xa3\x9a\x9b\x37\x60\x00" \
    "\x3f\xf3\x01\xc8\x37\x3e\x39\x90" \
    "\xbf\xc6\x0b\x31\x54\xb7\xa0\x00" \
    "\x3f\xf2\xeb\x4e\xbb\x95\xf8\x41" \
    "\xbf\xc5\x73\x7d\x76\x24\x30\x00" \
    "\x3f\xf2\xd5\x0a\x02\x19\xa9\xd1" \
    "\xbf\xc4\xdc\x7b\x8f\xc2\x30\x00" \
    "\x3f\xf2\xbe\xf9\xa8\xb7\xfd\x2a" \
    "\xbf\xc4\x46\x2c\x51\xd2\x00\x00" \
    "\x3f\xf2\xa9\x1c\x7a\x0c\x1b\xab" \
    "\xbf\xc3\xb0\x8a\xbc\x83\x00\x00" \
    "\x3f\xf2\x93\x72\x60\x14\xb5\x30" \
    "\xbf\xc3\x1b\x99\x6b\x49\x00\x00" \
    "\x3f\xf2\x7d\xfa\x57\x57\xa1\xf5" \
    "\xbf\xc2\x87\x54\x90\xa4\x40\x00" \
    "\x3f\xf2\x68\xb3\x9b\x1d\x3b\xbf" \
    "\xbf\xc1\xf3\xb9\xf8\x79\xa0\x00" \
    "\x3f\xf2\x53\x9d\x83\x8f\xf5\xbd" \
    "\xbf\xc1\x60\xc8\x25\x2c\xa0\x00" \
    "\x3f\xf2\x3e\xb7\xaa\xc9\x08\x3b" \
    "\xbf\xc0\xce\x7f\x57\xf7\x20\x00" \
    "\x3f\xf2\x2a\x01\x2b\xa9\x40\xb6" \
    "\xbf\xc0\x3c\xdc\x49\xfe\xa0\x00" \
    "\x3f\xf2\x15\x79\x96\xcc\x41\x32" \
    "\xbf\xbf\x57\xbd\xbc\x4b\x80\x00" \
    "\x3f\xf2\x01\x20\x1d\xd2\xfc\x9b" \
    "\xbf\xbe\x37\x08\x96\x40\x40\x00" \
    "\x3f\xf1\xec\xf4\x49\x4d\x48\x0b" \
    "\xbf\xbd\x17\x98\x3e\xf9\x40\x00" \
    "\x3f\xf1\xd8\xf5\x52\x8f\x65\x69" \
    "\xbf\xbb\xf9\x67\x4e\xd8\xa0\x00" \
    "\x3f\xf1\xc5\x23\x11\x57\x7e\x7c" \
    "\xbf\xba\xdc\x79\x20\x2f\x60\x00" \
    "\x3f\xf1\xb1\x7c\x74\xcb\x26\xe9" \
    "\xbf\xb9\xc0\xc3\xe7\x28\x80\x00" \
    "\x3f\xf1\x9e\x01\x0c\x2c\x1a\xb6" \
    "\xbf\xb8\xa6\x46\xb3\x72\xc0\x00" \
    "\x3f\xf1\x8a\xb0\x7b\xb6\x70\xbd" \
    "\xbf\xb7\x8d\x01\xb3\xac\x00\x00" \
    "\x3f\xf1\x77\x8a\x25\xef\xbc\xb6" \
    "\xbf\xb6\x74\xf1\x45\x38\x00\x00" \
    "\x3f\xf1\x64\x8d\x35\x4c\x31\xda" \
    "\xbf\xb5\x5e\x0e\x6d\x87\x80\x00" \
    "\x3f\xf1\x51\xb9\x90\x27\x5f\xdd" \
    "\xbf\xb4\x48\x5c\xde\xa1\xe0\x00" \
    "\x3f\xf1\x3f\x0e\xa4\x32\xd2\x4c" \
    "\xbf\xb3\x33\xd9\x4d\x6a\xa0\x00" \
    "\x3f\xf1\x2c\x8b\x72\x10\xf9\xda" \
    "\xbf\xb2\x20\x79\xf8\xc5\x60\x00" \
    "\x3f\xf1\x1a\x30\x28\xec\xb5\x31" \
    "\xbf\xb1\x0e\x46\x98\x62\x20\x00" \
    "\x3f\xf1\x07\xfb\xda\x84\x34\xaf" \
    "\xbf\xaf\xfa\x6c\x6a\xd2\x00\x00" \
    "\x3f\xf0\xf5\xee\x0f\x4e\x6b\xb3" \
    "\xbf\xad\xda\x8d\x4a\x77\x40\x00" \
    "\x3f\xf0\xe4\x06\x5d\x2a\x9f\xce" \
    "\xbf\xab\xbc\xec\xe4\x85\x00\x00" \
    "\x3f\xf0\xd2\x44\x63\x2c\xa5\x21" \
    "\xbf\xa9\xa1\x89\x40\x12\xc0\x00" \
    "\x3f\xf0\xc0\xa7\x7c\xe2\x98\x1a" \
    "\xbf\xa7\x88\x58\x33\x02\xc0\x00" \
    "\x3f\xf0\xaf\x2f\x83\xc6\x36\xd1" \
    "\xbf\xa5\x71\x5e\x67\xd6\x80\x00" \
    "\x3f\xf0\x9d\xdb\x98\xa0\x13\x39" \
    "\xbf\xa3\x5c\x8a\x49\x65\x80\x00" \
    "\x3f\xf0\x8c\xab\xaf\x52\xe7\xdf" \
    "\xbf\xa1\x49\xe3\x64\x15\x40\x00" \
    "\x3f\xf0\x7b\x9f\x2f\x4e\x28\xfb" \
    "\xbf\x9e\x72\xc0\x82\xeb\x80\x00" \
    "\x3f\xf0\x6a\xb5\x8c\x35\x8f\x19" \
    "\xbf\x9a\x55\xf1\x52\x52\x80\x00" \
    "\x3f\xf0\x59\xee\xa5\xec\xf9\x2c" \
    "\xbf\x96\x3d\x62\xcf\x81\x80\x00" \
    "\x3f\xf0\x49\x49\xcd\xd1\x2c\x90" \
    "\xbf\x92\x28\xfb\x8c\xaa\x00\x00" \
    "\x3f\xf0\x38\xc6\xc6\xf0\xad\xa9" \
    "\xbf\x8c\x31\x7b\x20\xf9\x00\x00" \
    "\x3f\xf0\x28\x65\x13\x79\x32\xa9" \
    "\xbf\x84\x19\x35\x5d\xaa\x00\x00" \
    "\x3f\xf0\x18\x24\x27\xea\x73\x48" \
    "\xbf\x78\x12\x03\xc2\xec\x00\x00" \
    "\x3f\xf0\x08\x04\x06\x14\xb1\x95" \
    "\xbf\x60\x04\x09\x79\x24\x00\x00" \
    "\x3f\xef\xe0\x1f\xf7\x26\xfa\x1a" \
    "\x3f\x6f\xef\xf3\x84\x90\x00\x00" \
    "\x3f\xef\xa1\x1c\xc2\x61\xea\x74" \
    "\x3f\x87\xdc\x41\x35\x3d\x00\x00" \
    "\x3f\xef\x63\x10\xb0\x81\x99\x2e" \
    "\x3f\x93\xce\xa3\xc4\xc2\x80\x00" \
    "\x3f\xef\x25\xf6\x3c\xee\xad\xcd" \
    "\x3f\x9b\x9f\xc1\x14\x89\x00\x00" \
    "\x3f\xee\xe9\xc8\x03\x91\x13\xe7" \
    "\x3f\xa1\xb0\xd8\xce\x11\x00\x00" \
    "\x3f\xee\xae\x80\x78\xcb\xb1\xab" \
    "\x3f\xa5\x8a\x5b\xd0\x01\xc0\x00" \
    "\x3f\xee\x74\x1a\xa2\x9d\x0c\x9b" \
    "\x3f\xa9\x5c\x83\x40\xd8\x80\x00" \
    "\x3f\xee\x3a\x91\x83\x0a\x99\xb5" \
    "\x3f\xad\x27\x6a\xef\x57\x80\x00" \
    "\x3f\xee\x01\xe0\x09\x60\x9a\x56" \
    "\x3f\xb0\x75\x98\xe5\x98\xc0\x00" \
    "\x3f\xed\xca\x01\xe5\x77\xbb\x98" \
    "\x3f\xb2\x53\xf5\xe3\x0d\x20\x00" \
    "\x3f\xed\x92\xf2\x0b\x7c\x91\x03" \
    "\x3f\xb4\x2e\xdd\x8b\x38\x00\x00" \
    "\x3f\xed\x5c\xac\x66\xfb\x5c\xce" \
    "\x3f\xb6\x06\x59\x87\x57\xc0\x00" \
    "\x3f\xed\x27\x2c\xaa\x5e\xde\x9d" \
    "\x3f\xb7\xda\x76\x35\x6a\x00\x00" \
    "\x3f\xec\xf2\x6e\x3e\x6b\x2c\xcd" \
    "\x3f\xb9\xab\x43\x4e\x1c\x60\x00" \
    "\x3f\xec\xbe\x6d\xa2\xa7\x79\x02" \
    "\x3f\xbb\x78\xc7\xbb\x0d\x60\x00" \
    "\x3f\xec\x8b\x26\x6d\x37\x08\x6d" \
    "\x3f\xbd\x43\x13\x32\xe7\x20\x00" \
    "\x3f\xec\x58\x94\xbd\x5d\x58\x04" \
    "\x3f\xbf\x0a\x31\x71\xde\x60\x00" \
    "\x3f\xec\x26\xb5\x33\xbb\x9f\x8c" \
    "\x3f\xc0\x67\x15\x2b\x91\x40\x00" \
    "\x3f\xeb\xf5\x83\xee\xec\xe7\x3f" \
    "\x3f\xc1\x47\x85\x82\x92\xb0\x00" \
    "\x3f\xeb\xc4\xfd\x75\xdb\x96\xc1" \
    "\x3f\xc2\x26\x6e\xcd\xca\x30\x00" \
    "\x3f\xeb\x95\x1e\x0c\x86\x4a\x28" \
    "\x3f\xc3\x03\xd7\xa6\xc5\x50\x00" \
    "\x3f\xeb\x65\xe2\xc5\xef\x3e\x2c" \
    "\x3f\xc3\xdf\xc3\x3c\x33\x10\x00" \
    "\x3f\xeb\x37\x48\x67\xc9\x88\x8b" \
    "\x3f\xc4\xba\x36\x6b\x7a\x80\x00" \
    "\x3f\xeb\x09\x4b\x21\x1d\x30\x4a" \
    "\x3f\xc5\x93\x39\x28\xd1\xf0\x00" \
    "\x3f\xea\xdb\xe8\x85\xf2\xef\x7e" \
    "\x3f\xc6\x6a\xcd\x24\x18\xf0\x00" \
    "\x3f\xea\xaf\x1d\x31\x60\x3d\xa2" \
    "\x3f\xc7\x40\xf8\xec\x66\x90\x00" \
    "\x3f\xea\x82\xe6\x3f\xd3\x58\xa7" \
    "\x3f\xc8\x15\xc0\xf5\x1a\xf0\x00" \
    "\x3f\xea\x57\x40\xef\x09\x73\x8b" \
    "\x3f\xc8\xe9\x29\x54\xf6\x80\x00" \
    "\x3f\xea\x2c\x2a\x90\xab\x4b\x27" \
    "\x3f\xc9\xbb\x36\x02\xf8\x40\x00" \
    "\x3f\xea\x01\xa0\x13\x93\xf2\xd1" \
    "\x3f\xca\x8b\xed\x1c\x2c\x00\x00" \
    "\x3f\xe9\xd7\x9f\x24\xdb\x3c\x1b" \
    "\x3f\xcb\x5b\x51\x5c\x01\xd0\x00" \
    "\x3f\xe9\xae\x25\x05\xc7\xb1\x90" \
    "\x3f\xcc\x29\x67\xcc\xbc\xc0\x00" \
    "\x3f\xe9\x85\x2e\xf2\x97\xce\x2f" \
    "\x3f\xcc\xf6\x35\xd5\x48\x60\x00" \
    "\x3f\xe9\x5c\xba\xee\xa4\x4b\x75" \
    "\x3f\xcd\xc1\xbd\x34\x46\xc0\x00" \
    "\x3f\xe9\x34\xc6\x9d\xe7\x48\x38" \
    "\x3f\xce\x8c\x01\xb8\xcf\xe0\x00" \
    "\x3f\xe9\x0d\x4f\x2f\x67\x52\xe6" \
    "\x3f\xcf\x55\x09\xc0\x17\x90\x00" \
    "\x3f\xe8\xe6\x52\x8e\xff\xd7\x9d" \
    "\x3f\xd0\x0e\x6c\x12\x1f\xb8\x00" \
    "\x3f\xe8\xbf\xce\x9f\xcc\x00\x7c" \
    "\x3f\xd0\x71\xb8\x0e\x93\xd0\x00" \
    "\x3f\xe8\x99\xc0\xda\xbe\xc3\x0e" \
    "\x3f\xd0\xd4\x6b\x9e\x86\x70\x00" \
    "\x3f\xe8\x74\x27\xaa\x23\x17\xfb" \
    "\x3f\xd1\x36\x87\x33\x4b\xd0\x00" \
    "\x3f\xe8\x4f\x00\xac\xb3\x9a\x08" \
    "\x3f\xd1\x98\x0d\x67\x23\x48\x00" \
    "\x3f\xe8\x2a\x49\xe8\x65\x3e\x55" \
    "\x3f\xd1\xf8\xff\xe0\xcc\x80\x00" \
    "\x3f\xe8\x06\x01\x95\xf4\x02\x60" \
    "\x3f\xd2\x59\x5f\xd7\x63\x68\x00" \
    "\x3f\xe7\xe2\x25\x63\xe0\xa3\x29" \
    "\x3f\xd2\xb9\x30\x09\x14\xa8\x00" \
    "\x3f\xe7\xbe\xb3\x77\xdc\xb5\xad" \
    "\x3f\xd3\x18\x72\x10\x43\x60\x00" \
    "\x3f\xe7\x9b\xaa\x67\x97\x25\xc2" \
    "\x3f\xd3\x77\x26\x6d\xec\x18\x00" \
    "\x3f\xe7\x79\x07\xf2\x17\x06\x57" \
    "\x3f\xd3\xd5\x4f\xfb\xaf\x30\x00" \
    "\x3f\xe7\x56\xca\xdb\xd6\x13\x0c" \
    "\x3f\xd4\x32\xee\xe3\x2f\xe0\x00"
  end

  # log_data.c の tab2 (chi、clo)
  # C: none (D176)
  def __fpga_libm_log_tab2
    "\x3f\xe6\x10\x00\x01\x4f\xb6\x6b" \
    "\x3c\x7e\x02\x6c\x91\x42\x5b\x3c" \
    "\x3f\xe6\x30\x00\x03\x4d\xb4\x95" \
    "\x3c\x8d\xbf\xea\x48\x00\x5d\x41" \
    "\x3f\xe6\x50\x00\x0d\x94\xd4\x78" \
    "\x3c\x8e\x7f\xa7\x86\xd6\xa5\xb7" \
    "\x3f\xe6\x70\x00\x07\x4e\x6f\xad" \
    "\x3c\x61\xfc\xea\x6b\x54\x25\x4c" \
    "\x3f\xe6\x8f\xff\xfe\xdf\x0f\xae" \
    "\xbc\x7c\x7e\x27\x4c\x59\x0e\xfd" \
    "\x3f\xe6\xb0\x00\x07\x63\xc5\xbc" \
    "\xbc\x8a\xc1\x68\x48\xdc\xda\x01" \
    "\x3f\xe6\xd0\x00\x1e\x5c\xc1\xf6" \
    "\x3c\x83\x3f\x1c\x9d\x49\x93\x11" \
    "\x3f\xe6\xef\xff\xeb\x05\xf6\x3e" \
    "\xbc\x7e\x80\x04\x1a\xe2\x2d\x53" \
    "\x3f\xe7\x10\x00\x0e\x86\x97\x80" \
    "\x3c\x7b\xff\x66\x71\x09\x79\x52" \
    "\x3f\xe7\x2f\xff\xfc\x67\xe9\x12" \
    "\x3c\x8c\x00\xe2\x26\xbd\x87\x24" \
    "\x3f\xe7\x4f\xff\xdf\x81\x11\x6a" \
    "\xbc\x6e\x02\x91\x6e\xf1\x01\xd2" \
    "\x3f\xe7\x70\x00\x0f\x67\x9c\x90" \
    "\xbc\x67\xfc\x71\xcd\x54\x9c\x74" \
    "\x3f\xe7\x8f\xff\xfa\x7e\xc8\x35" \
    "\x3c\x81\xbe\xc1\x9e\xf5\x04\x83" \
    "\x3f\xe7\xaf\xff\xfe\x20\xc2\xe6" \
    "\xbc\x70\x7e\x17\x29\xcc\x64\x65" \
    "\x3f\xe7\xcf\xff\xed\x3f\xc9\x00" \
    "\xbc\x80\x80\x72\x08\x7b\x8b\x1c" \
    "\x3f\xe7\xef\xff\xe9\x26\x1a\x76" \
    "\x3c\x8d\xc0\x28\x6d\x9d\xf9\xae" \
    "\x3f\xe8\x10\x00\x04\x9c\xa3\xe8" \
    "\x3c\x89\x7f\xd2\x51\xe5\x4c\x33" \
    "\x3f\xe8\x30\x00\x17\x93\x2c\x8f" \
    "\xbc\x8a\xfe\xe9\xb6\x30\xf3\x81" \
    "\x3f\xe8\x50\x00\x06\x33\x73\x9c" \
    "\x3c\x89\xbf\xbf\x6b\x65\x35\xbc" \
    "\x3f\xe8\x70\x00\x20\x42\x89\xc6" \
    "\xbc\x8b\xbf\x65\xf3\x11\x7b\x75" \
    "\x3f\xe8\x8f\xff\xeb\xf5\x79\x04" \
    "\xbc\x89\x00\x6e\xa2\x3d\xcb\x57" \
    "\x3f\xe8\xb0\x00\x22\xbc\x04\xdf" \
    "\xbc\x7d\x00\xdf\x38\xe0\x4b\x0a" \
    "\x3f\xe8\xcf\xff\xe5\x0c\x1b\x8a" \
    "\xbc\x88\x00\x71\x46\xff\x9f\x05" \
    "\x3f\xe8\xef\xff\xfc\x91\x8e\x43" \
    "\x3c\x83\x81\x7b\xd0\x7a\x70\x38" \
    "\x3f\xe9\x10\x00\x1e\xfa\x5f\xc7" \
    "\x3c\x89\x3e\x91\x76\xdf\xb4\x03" \
    "\x3f\xe9\x30\x00\x13\x46\x7b\xb9" \
    "\x3c\x7f\x80\x4e\x4b\x98\x02\x76" \
    "\x3f\xe9\x4f\xff\xe6\xee\x07\x6f" \
    "\xbc\x8f\x7e\xf0\xd9\xff\x62\x2e" \
    "\x3f\xe9\x6f\xff\xde\x3c\x12\xd1" \
    "\xbc\x70\x82\xaa\x96\x26\x38\xba" \
    "\x3f\xe9\x8f\xff\xf4\x45\x8a\x0d" \
    "\xbc\x87\x80\x1b\x91\x64\xa8\xef" \
    "\x3f\xe9\xaf\xff\xdd\x98\x2e\x3e" \
    "\xbc\x87\x40\xe0\x8a\x5a\x93\x37" \
    "\x3f\xe9\xcf\xff\xed\x49\xfb\x66" \
    "\x3c\x3f\xce\x08\xc1\x9b\xe0\x00" \
    "\x3f\xe9\xf0\x00\x20\xf1\x9c\x51" \
    "\xbc\x8a\x3f\xaa\x27\x88\x5b\x0a" \
    "\x3f\xea\x10\x00\x11\x45\xb0\x06" \
    "\x3c\x74\xff\x48\x99\x58\xda\x56" \
    "\x3f\xea\x30\x00\x07\xbb\xf6\xfa" \
    "\x3c\x8c\xbe\xab\x8a\x2b\x6d\x18" \
    "\x3f\xea\x50\x00\x10\x97\x1d\x79" \
    "\x3c\x88\xfe\xca\xdd\x78\x79\x30" \
    "\x3f\xea\x70\x00\x1d\xf5\x2e\x48" \
    "\xbc\x8f\x41\x76\x3d\xd8\xab\xdb" \
    "\x3f\xea\x90\x00\x1c\x59\x33\x52" \
    "\xbc\x8e\xbf\x02\x84\xc2\x76\x12" \
    "\x3f\xea\xb0\x00\x2a\x4f\x3e\x4b" \
    "\xbc\x69\xfd\x04\x3c\xff\x3f\x5f" \
    "\x3f\xea\xcf\xff\xd7\xae\x1e\xd1" \
    "\xbc\x82\x3e\xe7\x12\x90\x70\xb4" \
    "\x3f\xea\xef\xff\xee\x51\x04\x78" \
    "\x3c\x6a\x06\x3e\xe0\x0e\xde\xa3" \
    "\x3f\xeb\x0f\xff\xdb\x65\x0d\x5b" \
    "\x3c\x5a\x06\xc8\x38\x1f\x0a\xb9" \
    "\x3f\xeb\x2f\xff\xfe\xaa\xca\x57" \
    "\xbc\x79\x01\x1e\x74\x23\x3c\x1d" \
    "\x3f\xeb\x4f\xff\xd9\x95\xba\xdc" \
    "\xbc\x79\xff\x10\x68\x86\x2a\x9f" \
    "\x3f\xeb\x70\x00\x24\x9e\x65\x9c" \
    "\x3c\x8a\xff\x45\xd0\x86\x4f\x3e" \
    "\x3f\xeb\x8f\xff\xf9\x87\x16\x40" \
    "\x3c\x7c\xfe\x77\x96\xc2\xc3\xf9" \
    "\x3f\xeb\xaf\xff\xd2\x04\xcb\x4f" \
    "\xbc\x63\xff\x27\xee\xf2\x2b\xc4" \
    "\x3f\xeb\xcf\xff\xd2\x41\x5c\x45" \
    "\xbc\x6c\xff\xb7\xee\x3b\xea\x21" \
    "\x3f\xeb\xef\xff\xf8\x63\x09\xdf" \
    "\xbc\x81\x41\x03\x97\x2e\x0b\x5c" \
    "\x3f\xec\x0f\xff\xe1\xb5\x76\x53" \
    "\x3c\x8b\xc1\x64\x94\xb7\x6a\x19" \
    "\x3f\xec\x2f\xff\xf1\xfa\x57\xe3" \
    "\xbc\x64\xfe\xef\x8d\x30\xc6\xed" \
    "\x3f\xec\x4f\xff\xdc\xbf\xe4\x24" \
    "\xbc\x84\x3f\x68\xbc\xec\x47\x75" \
    "\x3f\xec\x6f\xff\xed\x54\xb9\xf7" \
    "\x3c\x84\x7e\xa3\xf0\x53\xe0\xec" \
    "\x3f\xec\x8f\xff\xeb\x99\x8f\xd5" \
    "\x3c\x73\x83\x06\x8d\xf9\x92\xf1" \
    "\x3f\xec\xb0\x00\x21\x25\x21\x9a" \
    "\xbc\x68\xfd\x8e\x64\x18\x0e\x04" \
    "\x3f\xec\xcf\xff\xdd\x94\x46\x9c" \
    "\x3c\x8e\x7e\xbe\x1c\xc7\xea\x72" \
    "\x3f\xec\xef\xff\xea\xfd\xc4\x76" \
    "\x3c\x8e\xbe\x39\xad\x9f\x88\xfe" \
    "\x3f\xed\x10\x00\x16\x9a\xf8\x2b" \
    "\x3c\x75\x7d\x91\xa8\xb9\x5a\x71" \
    "\x3f\xed\x30\x00\x0d\x0f\xf7\x1d" \
    "\x3c\x89\xc1\x90\x69\x70\xc7\xda" \
    "\x3f\xed\x4f\xff\xea\x79\x0f\xc4" \
    "\xbc\x58\x0e\x37\xc5\x58\xfe\x0c" \
    "\x3f\xed\x70\x00\x2e\xdc\x87\xe5" \
    "\xbc\x7f\x80\xd6\x4d\xc1\x0f\x44" \
    "\x3f\xed\x90\x00\x21\xdc\x82\xaa" \
    "\xbc\x74\x7c\x8f\x94\xfd\x5c\x5c" \
    "\x3f\xed\xaf\xff\xd8\x6b\x02\x83" \
    "\x3c\x8c\x7f\x1d\xc5\x21\x61\x7e" \
    "\x3f\xed\xd0\x00\x29\x6c\x47\x39" \
    "\x3c\x88\x01\x9e\xb2\xff\xb1\x53" \
    "\x3f\xed\xef\xff\xe5\x44\x90\xf5" \
    "\x3c\x6e\x00\xd2\xc6\x52\xcc\x89" \
    "\x3f\xee\x0f\xff\xcd\xab\xf6\x94" \
    "\xbc\x7f\x83\x40\x20\x2d\x69\xd2" \
    "\x3f\xee\x2f\xff\xdb\x52\xc8\xdd" \
    "\x3c\x7b\x00\xc1\xca\x1b\x08\x64" \
    "\x3f\xee\x4f\xff\xf2\x42\x16\xef" \
    "\x3c\x72\xff\xa8\xb0\x94\xab\x51" \
    "\x3f\xee\x6f\xff\xe8\x8a\x5e\x11" \
    "\xbc\x57\xf6\x73\xb1\xef\xbe\x59" \
    "\x3f\xee\x90\x00\x11\x9e\xff\x0d" \
    "\xbc\x84\x80\x8d\x5e\x0b\xc8\x01" \
    "\x3f\xee\xaf\xff\xdf\xa5\x17\x44" \
    "\x3c\x78\x00\x06\xd5\x43\x20\xb5" \
    "\x3f\xee\xd0\x00\x1a\x12\x7f\xa1" \
    "\xbc\x50\x02\xf8\x60\x56\x5c\x92" \
    "\x3f\xee\xf0\x00\x07\xba\xbc\xc4" \
    "\xbc\x85\x40\x44\x5d\x35\xe6\x11" \
    "\x3f\xef\x0f\xff\xf5\x7a\x8d\x02" \
    "\xbc\x4f\xfb\x31\x39\xef\x91\x05" \
    "\x3f\xef\x30\x00\x1e\xe5\x8a\xc7" \
    "\x3c\x8a\x81\xac\xf2\x73\x11\x55" \
    "\x3f\xef\x4f\xff\xf5\x82\x34\x94" \
    "\x3c\x8a\x3f\x41\xd4\xd7\xc7\x43" \
    "\x3f\xef\x6f\xff\xfc\xa9\x4c\x6b" \
    "\xbc\x62\x02\xf4\x1c\x98\x78\x75" \
    "\x3f\xef\x8f\xff\xe1\xf9\xc4\x41" \
    "\x3c\x77\x7d\xd1\xf4\x77\xe7\x4b" \
    "\x3f\xef\xaf\xff\xd2\xe0\xe3\x7e" \
    "\xbc\x6f\x01\x19\x9a\x7c\xa3\x31" \
    "\x3f\xef\xd0\x00\x1c\x77\xe4\x9e" \
    "\x3c\x71\x81\xee\x4b\xce\xac\xb1" \
    "\x3f\xef\xef\xff\xf7\xe0\xc3\x31" \
    "\xbc\x6e\x05\x37\x01\x70\x87\x5a" \
    "\x3f\xf0\x0f\xff\xf4\x65\x60\x6e" \
    "\xbc\x8a\x7e\xad\x49\x1c\x0a\xda" \
    "\x3f\xf0\x2f\xff\xf3\x86\x7a\x58" \
    "\xbc\x97\x7f\x69\xc3\xfc\xb2\xe0" \
    "\x3f\xf0\x4f\xff\xfd\xfc\x0d\x17" \
    "\x3c\x97\xbf\xfe\x34\xcb\x94\x5b" \
    "\x3f\xf0\x70\x00\x03\xcd\x4d\x82" \
    "\x3c\x82\x00\x83\xc0\xe4\x56\xcb" \
    "\x3f\xf0\x8f\xff\xf9\xf2\xcb\xe8" \
    "\xbc\x6d\xff\xdf\xbe\x37\x75\x1a" \
    "\x3f\xf0\xb0\x00\x01\x0c\xda\x65" \
    "\xbc\x91\x3f\x7f\xae\xe6\x26\xeb" \
    "\x3f\xf0\xd0\x00\x01\xa4\xd3\x38" \
    "\x3c\x80\x7d\xfa\x79\x48\x9f\xf7" \
    "\x3f\xf0\xef\xff\xfa\xda\xfd\xfd" \
    "\xbc\x77\x04\x05\x70\xd6\x6b\xc0" \
    "\x3f\xf1\x10\x00\x0b\xba\xfd\x96" \
    "\x3c\x8e\x80\xd4\x84\x6d\x0b\x62" \
    "\x3f\xf1\x2f\xff\xfa\xe5\xf4\x5d" \
    "\x3c\x9d\xbf\xfa\x64\xfd\x36\xef" \
    "\x3f\xf1\x50\x00\x0d\xd5\x9a\xd9" \
    "\x3c\x9a\x00\x77\x70\x12\x50\xae" \
    "\x3f\xf1\x70\x00\x0f\x21\x55\x9a" \
    "\x3c\x8d\xfd\xf9\xe2\xe3\xde\xee" \
    "\x3f\xf1\x8f\xff\xfc\x27\x54\x26" \
    "\x3c\x91\x00\x30\xdc\x3b\x72\x73" \
    "\x3f\xf1\xb0\x00\x12\x3d\x3c\x59" \
    "\x3c\x99\x7f\x79\x80\x03\x01\x88" \
    "\x3f\xf1\xcf\xff\xf8\x29\x9e\xb7" \
    "\xbc\x65\xf9\x32\xab\x9f\x8c\x67" \
    "\x3f\xf1\xef\xff\xf4\x8a\xd4\x00" \
    "\x3c\x93\x7f\xbf\x9d\xa7\x5b\xeb" \
    "\x3f\xf2\x10\x00\x0c\x8b\x86\xa4" \
    "\x3c\x9f\x80\x6b\x91\xfd\x5b\x22" \
    "\x3f\xf2\x30\x00\x03\x85\x43\x03" \
    "\x3c\x93\xff\xc2\xeb\x9f\xbf\x33" \
    "\x3f\xf2\x4f\xff\xff\xbc\xf6\x84" \
    "\x3c\x76\x01\xe7\x7e\x2e\x2e\x72" \
    "\x3f\xf2\x6f\xff\xf5\x29\x21\xd9" \
    "\x3c\x7f\xfc\xbb\x76\x7f\x0c\x61" \
    "\x3f\xf2\x90\x00\x14\x93\x3a\x3c" \
    "\xbc\x72\x02\xca\x3c\x02\x41\x2b" \
    "\x3f\xf2\xb0\x00\x14\x55\x63\x13" \
    "\xbc\x92\x80\x82\x33\xf2\x1f\x02" \
    "\x3f\xf2\xcf\xff\xeb\xfe\x52\x3b" \
    "\xbc\x88\xff\x7e\x38\x4f\xdc\xf2" \
    "\x3f\xf2\xf0\x00\x0b\xb8\xad\x96" \
    "\xbc\x85\xff\x51\x50\x30\x41\xc5" \
    "\x3f\xf3\x0f\xff\xfb\x7a\xe2\xaf" \
    "\xbc\x81\x00\x71\x88\x5e\x28\x9d" \
    "\x3f\xf3\x2f\xff\xfe\xac\x5f\x7f" \
    "\xbc\x91\xff\x5d\x3f\xb7\xb7\x15" \
    "\x3f\xf3\x50\x00\x0c\xa6\x67\x56" \
    "\x3c\x95\x7f\x82\x22\x8b\x82\xbd" \
    "\x3f\xf3\x70\x00\x11\xfb\xf7\x21" \
    "\x3c\x80\x00\xba\xc4\x0d\xd5\xcc" \
    "\x3f\xf3\x8f\xff\xf9\x59\x2f\xb9" \
    "\xbc\x94\x3f\x9d\x2d\xb2\xa7\x51" \
    "\x3f\xf3\xb0\x00\x04\xdd\xd2\x42" \
    "\x3c\x85\x7f\x6b\x70\x76\x38\xe1" \
    "\x3f\xf3\xcf\xff\xf5\xb2\xc9\x57" \
    "\x3c\x7a\x02\x3a\x10\xbf\x12\x31" \
    "\x3f\xf3\xef\xff\xea\xb0\xb4\x18" \
    "\x3c\x98\x7f\x6d\x66\xb1\x52\xb0" \
    "\x3f\xf4\x10\x00\x15\x32\xaf\xf4" \
    "\x3c\x67\xf8\x37\x5f\x19\x85\x24" \
    "\x3f\xf4\x30\x00\x17\x47\x8b\x29" \
    "\x3c\x83\x01\xe6\x72\xdc\x51\x43" \
    "\x3f\xf4\x4f\xff\xe7\x95\xb4\x63" \
    "\x3c\x89\xff\x69\xb8\xb2\x89\x5a" \
    "\x3f\xf4\x6f\xff\xe8\x04\x75\xe0" \
    "\xbc\x95\xc0\xb1\x9b\xc2\xf2\x54" \
    "\x3f\xf4\x8f\xff\xef\x6f\xc1\xe7" \
    "\x3c\x9b\x40\x09\xf2\x3a\x2a\x72" \
    "\x3f\xf4\xaf\xff\xe5\xbe\xa7\x04" \
    "\xbc\x94\xff\xb7\xbf\x0d\x7d\x45" \
    "\x3f\xf4\xd0\x00\x17\x10\x27\xde" \
    "\xbc\x99\xc0\x64\x71\xdc\x6a\x3d" \
    "\x3f\xf4\xf0\x00\x0f\xf0\x3e\xe2" \
    "\x3c\x97\x7f\x89\x0b\x85\x53\x1c" \
    "\x3f\xf5\x10\x00\x12\xdc\x4b\xd1" \
    "\x3c\x60\x04\x65\x71\x66\xa4\x36" \
    "\x3f\xf5\x30\x00\x16\x05\x27\x7a" \
    "\xbc\x96\xbf\xce\xce\x23\x32\x09" \
    "\x3f\xf5\x4f\xff\xec\xdb\x70\x4c" \
    "\xbc\x89\x02\x72\x05\x05\xa1\xd7" \
    "\x3f\xf5\x6f\xff\xef\x5f\x54\xa9" \
    "\x3c\x9b\xbf\xe6\x0e\xc9\x64\x12" \
    "\x3f\xf5\x90\x00\x17\xe6\x10\x12" \
    "\x3c\x88\x7e\xc5\x81\xaf\xef\x90" \
    "\x3f\xf5\xb0\x00\x03\xc9\x3e\x92" \
    "\xbc\x9f\x41\x08\x0a\xbf\x0c\xc0" \
    "\x3f\xf5\xd0\x00\x1d\x49\x19\xbc" \
    "\xbc\x98\x81\x2a\xfb\x25\x47\x29" \
    "\x3f\xf5\xef\xff\xe7\xb8\x7a\x89" \
    "\xbc\x94\x7e\xb7\x80\xed\x69\x04"
  end

  # log2_data.c の tab (invc、logc)
  # C: none (D176)
  def __fpga_libm_log2_tab
    "\x3f\xf7\x24\x28\x6b\xb1\xac\xf8" \
    "\xbf\xe1\x09\x5f\xee\xcd\xb0\x00" \
    "\x3f\xf6\xe1\xf7\x66\xd2\xcc\xa1" \
    "\xbf\xe0\x84\x94\xbd\x76\xd0\x00" \
    "\x3f\xf6\xa1\x3d\x0e\x30\xd4\x8a" \
    "\xbf\xe0\x01\x43\xae\xe8\xf8\x00" \
    "\x3f\xf6\x61\xec\x32\xd0\x6c\x85" \
    "\xbf\xde\xfe\xc5\x36\x0b\x40\x00" \
    "\x3f\xf6\x23\xfa\x95\x11\x98\xf8" \
    "\xbf\xdd\xfd\xd9\x1a\xb7\xe0\x00" \
    "\x3f\xf5\xe7\x5b\xa4\xcf\x02\x6c" \
    "\xbf\xdc\xff\xae\x0c\xc7\x90\x00" \
    "\x3f\xf5\xac\x05\x5a\x21\x4f\xb8" \
    "\xbf\xdc\x04\x38\x11\xfd\xa0\x00" \
    "\x3f\xf5\x71\xed\x0f\x16\x6e\x1e" \
    "\xbf\xdb\x0b\x67\x32\x3a\xe0\x00" \
    "\x3f\xf5\x39\x09\x59\x0b\xf8\x35" \
    "\xbf\xda\x15\x2f\x5a\x2d\xb0\x00" \
    "\x3f\xf5\x01\x4f\xed\x61\xad\xdd" \
    "\xbf\xd9\x21\x7f\x5a\xf8\x60\x00" \
    "\x3f\xf4\xca\xb8\x8e\x48\x7b\xd0" \
    "\xbf\xd8\x30\x4d\xb0\x71\x90\x00" \
    "\x3f\xf4\x95\x39\xb4\x33\x4f\xee" \
    "\xbf\xd7\x41\x89\xf9\xa9\xe0\x00" \
    "\x3f\xf4\x60\xcb\xdf\xaf\xd5\x69" \
    "\xbf\xd6\x55\x2b\xb5\x19\x90\x00" \
    "\x3f\xf4\x2d\x66\x4e\xe4\xb9\x53" \
    "\xbf\xd5\x6b\x23\xa2\x9b\x10\x00" \
    "\x3f\xf3\xfb\x01\x11\x1d\xd8\xa6" \
    "\xbf\xd4\x83\x65\x0f\x5f\xa0\x00" \
    "\x3f\xf3\xc9\x95\xb7\x0c\x58\x36" \
    "\xbf\xd3\x9d\xe9\x37\xf6\xa0\x00" \
    "\x3f\xf3\x99\x1c\x4a\xb6\xfd\x4a" \
    "\xbf\xd2\xba\xa1\x53\x8d\x60\x00" \
    "\x3f\xf3\x69\x8e\x0c\xe0\x99\xb5" \
    "\xbf\xd1\xd9\x83\x40\xca\x40\x00" \
    "\x3f\xf3\x3a\xe4\x82\x13\xe7\xb2" \
    "\xbf\xd0\xfa\x85\x3a\x40\xe0\x00" \
    "\x3f\xf3\x0d\x19\x19\x85\xbd\xb1" \
    "\xbf\xd0\x1d\x9c\x32\xe7\x30\x00" \
    "\x3f\xf2\xe0\x25\xca\xb2\x71\xd7" \
    "\xbf\xce\x85\x7d\xa2\xfa\x60\x00" \
    "\x3f\xf2\xb4\x04\xcf\x13\xcd\x82" \
    "\xbf\xcc\xd3\xc8\x63\x3d\x80\x00" \
    "\x3f\xf2\x88\xb0\x2c\x7c\xcb\x50" \
    "\xbf\xcb\x26\x03\x4c\x14\xa0\x00" \
    "\x3f\xf2\x5e\x22\x63\x94\x4d\xe5" \
    "\xbf\xc9\x7c\x1c\x2f\x4f\xe0\x00" \
    "\x3f\xf2\x34\x56\x3d\x86\x15\xb1" \
    "\xbf\xc7\xd6\x02\x3f\x80\x00\x00" \
    "\x3f\xf2\x0b\x46\xe3\x3e\xaf\x38" \
    "\xbf\xc6\x33\xa7\x1a\x05\xe0\x00" \
    "\x3f\xf1\xe2\xee\xfd\xcd\xa3\xdd" \
    "\xbf\xc4\x94\xf5\xe9\x57\x00\x00" \
    "\x3f\xf1\xbb\x4a\x58\x0b\x39\x30" \
    "\xbf\xc2\xf9\xe4\x24\xe0\xa0\x00" \
    "\x3f\xf1\x94\x53\x84\x7f\x22\x00" \
    "\xbf\xc1\x62\x59\x5a\xfd\xc0\x00" \
    "\x3f\xf1\x6e\x06\xc0\xd5\xd7\x3c" \
    "\xbf\xbf\x9c\x9a\x75\xbd\x80\x00" \
    "\x3f\xf1\x48\x5f\x47\xb7\xe4\xc2" \
    "\xbf\xbc\x7b\x57\x5b\xf9\xc0\x00" \
    "\x3f\xf1\x23\x58\xad\x00\x85\xd1" \
    "\xbf\xb9\x60\xc6\x0f\xf4\x80\x00" \
    "\x3f\xf0\xfe\xf0\x0f\x53\x22\x27" \
    "\xbf\xb6\x4c\xe2\x47\xb6\x00\x00" \
    "\x3f\xf0\xdb\x20\x77\xd0\x3a\x8f" \
    "\xbf\xb3\x3f\x78\xb2\x01\x40\x00" \
    "\x3f\xf0\xb7\xe6\xd6\x59\x80\xd9" \
    "\xbf\xb0\x38\x7d\x1a\x42\xc0\x00" \
    "\x3f\xf0\x95\x3e\xfe\x7b\x40\x8d" \
    "\xbf\xaa\x6f\x92\x08\xb5\x00\x00" \
    "\x3f\xf0\x73\x25\xca\xc5\x3b\x83" \
    "\xbf\xa4\x7a\x95\x4f\x77\x00\x00" \
    "\x3f\xf0\x51\x97\xe4\x0d\x1b\x5c" \
    "\xbf\x9d\x23\xa8\xc5\x0c\x00\x00" \
    "\x3f\xf0\x30\x91\xc1\x20\x8e\xa2" \
    "\xbf\x91\x6a\x26\x29\x78\x00\x00" \
    "\x3f\xf0\x10\x10\x25\xb3\x7e\x21" \
    "\xbf\x77\x20\xf8\xd8\xe8\x00\x00" \
    "\x3f\xef\xc0\x7e\xf9\xca\xa7\x6b" \
    "\x3f\x86\xfe\x53\xb1\x50\x00\x00" \
    "\x3f\xef\x44\x65\xd3\xf6\xf1\x84" \
    "\x3f\xa1\x1c\xcc\xe1\x0f\x80\x00" \
    "\x3f\xee\xcc\x07\x9f\x84\x10\x7f" \
    "\x3f\xac\x4d\xfc\x8c\x8b\x80\x00" \
    "\x3f\xee\x57\x3a\x99\x97\x5a\xe8" \
    "\x3f\xb3\xaa\x32\x1e\x57\x40\x00" \
    "\x3f\xed\xe5\xd6\xf0\xbd\x3d\xe6" \
    "\x3f\xb9\x18\xa0\xd0\x8b\x80\x00" \
    "\x3f\xed\x77\xb6\x81\xff\x38\xb3" \
    "\x3f\xbe\x72\xe9\xda\x04\x40\x00" \
    "\x3f\xed\x0c\xb5\x72\x4d\xe9\x43" \
    "\x3f\xc1\xdc\xd2\x50\x7f\x60\x00" \
    "\x3f\xec\xa4\xb2\xdc\x0e\x75\x63" \
    "\x3f\xc4\x76\xab\x03\xde\xa0\x00" \
    "\x3f\xec\x3f\x8e\xe8\xd6\xcb\x51" \
    "\x3f\xc7\x07\x43\x77\xe2\x20\x00" \
    "\x3f\xeb\xdd\x2b\x4f\x02\x0c\x4c" \
    "\x3f\xc9\x8e\xde\x8b\xa9\x40\x00" \
    "\x3f\xeb\x7d\x6c\x00\x60\x15\xca" \
    "\x3f\xcc\x0d\xb8\x6a\xd2\xe0\x00" \
    "\x3f\xeb\x20\x36\x6e\x2e\x33\x8f" \
    "\x3f\xce\x84\x0a\xaf\xce\xe0\x00" \
    "\x3f\xea\xc5\x70\x26\x29\x50\x39" \
    "\x3f\xd0\x79\x0a\xb4\x67\x80\x00" \
    "\x3f\xea\x6d\x01\xbc\x27\x31\xdd" \
    "\x3f\xd1\xac\x05\x68\x01\xc0\x00" \
    "\x3f\xea\x16\xd3\xbc\x3f\xf1\x8b" \
    "\x3f\xd2\xdb\x11\xd4\xfe\xe0\x00" \
    "\x3f\xe9\xc2\xd1\x49\x67\xfe\xad" \
    "\x3f\xd4\x06\x46\x4e\xc5\x80\x00" \
    "\x3f\xe9\x70\xe4\xf4\x7c\x99\x02" \
    "\x3f\xd5\x2d\xbe\x09\x3a\xf0\x00" \
    "\x3f\xe9\x20\xfb\x39\x82\xbc\xf2" \
    "\x3f\xd6\x51\x90\x20\x50\xd0\x00" \
    "\x3f\xe8\xd3\x01\x87\xf7\x59\xf1" \
    "\x3f\xd7\x71\xd2\xcd\xea\xf0\x00" \
    "\x3f\xe8\x86\xe5\xeb\xb9\xf6\x6d" \
    "\x3f\xd8\x8e\x9c\x85\x7d\x90\x00" \
    "\x3f\xe8\x3c\x97\xb6\x58\xb9\x94" \
    "\x3f\xd9\xa8\x01\x55\xe1\x60\x00" \
    "\x3f\xe7\xf4\x05\xff\xc6\x10\x22" \
    "\x3f\xda\xbe\x18\x6e\xd3\xd0\x00" \
    "\x3f\xe7\xad\x22\x18\x14\x15\xca" \
    "\x3f\xdb\xd0\xf2\xae\xa0\xe0\x00" \
    "\x3f\xe7\x67\xdc\xf9\x9e\xff\x8c" \
    "\x3f\xdc\xe0\xa4\x3d\xbf\x40\x00"
  end

  # log2_data.c の tab2 (chi、clo)
  # C: none (D176)
  def __fpga_libm_log2_tab2
    "\x3f\xe6\x20\x00\x12\xb9\x0a\x8e" \
    "\x3c\x89\x04\xab\x06\x44\xb6\x05" \
    "\x3f\xe6\x60\x00\x04\x57\x34\xa6" \
    "\x3c\x61\xff\x9b\xea\x62\xf7\xa9" \
    "\x3f\xe6\x9f\xff\xc3\x25\xf2\xc5" \
    "\x3c\x82\x7e\xcf\xcb\x3c\x90\xba" \
    "\x3f\xe6\xe0\x00\x38\xb9\x5a\x04" \
    "\x3c\x88\xff\x88\x56\x73\x93\x26" \
    "\x3f\xe7\x1f\xff\xe0\x99\x94\xe3" \
    "\x3c\x8a\xfd\x40\x27\x5f\x82\xb1" \
    "\x3f\xe7\x60\x00\x15\x59\x0e\x10" \
    "\xbc\x72\xfd\x75\xb4\x23\x83\x41" \
    "\x3f\xe7\xa0\x00\x12\x65\x5b\xd5" \
    "\x3c\x78\x08\xe6\x7c\x24\x2b\x76" \
    "\x3f\xe7\xe0\x00\x32\x59\xe9\xa6" \
    "\xbc\x62\x08\xe4\x26\xf6\x22\xb7" \
    "\x3f\xe8\x1f\xff\xed\xb4\xb2\xd2" \
    "\xbc\x84\x02\x46\x1e\xa5\xc9\x2f" \
    "\x3f\xe8\x60\x00\x2d\xfa\xfc\xc3" \
    "\x3c\x6d\xf7\xf4\xa2\xf2\x9a\x1f" \
    "\x3f\xe8\x9f\xff\xf7\x8c\x6b\x50" \
    "\xbc\x8e\x04\x53\x09\x49\x95\xfd" \
    "\x3f\xe8\xe0\x00\x39\x67\x15\x66" \
    "\xbc\x8a\x04\xf3\xbe\xc7\x7b\x45" \
    "\x3f\xe9\x1f\xff\xe2\xbf\x17\x45" \
    "\xbc\x77\xfa\x34\x40\x0e\x20\x3c" \
    "\x3f\xe9\x5f\xff\xcc\x5c\x9f\xd1" \
    "\xbc\x76\xff\x80\x05\xa0\x69\x5d" \
    "\x3f\xe9\xa0\x00\x3b\xba\x47\x67" \
    "\x3c\x70\xf8\xc4\xc4\xec\x7e\x03" \
    "\x3f\xe9\xdf\xff\xe7\xb9\x2d\xa5" \
    "\x3c\x8e\x7f\xd9\x47\x8c\x46\x02" \
    "\x3f\xea\x1f\xff\xd7\x2e\xfd\xaf" \
    "\xbc\x6a\x0c\x55\x4d\xcd\xae\x7e" \
    "\x3f\xea\x5f\xff\xde\x04\xff\x95" \
    "\x3c\x86\x7d\xa9\x8c\xe9\xb2\x6b" \
    "\x3f\xea\x9f\xff\xca\x5e\x8d\x2b" \
    "\xbc\x82\x84\xc9\xb5\x4c\x13\xde" \
    "\x3f\xea\xdf\xff\xdd\xad\x03\xea" \
    "\x3c\x58\x12\xc8\xea\x60\x2e\x3c" \
    "\x3f\xeb\x1f\xff\xf1\x0d\x3d\x4d" \
    "\xbc\x8e\xfa\xdd\xad\x27\x78\x9c" \
    "\x3f\xeb\x5f\xff\xce\x21\x16\x5a" \
    "\x3c\x53\xcb\x17\x19\xc6\x12\x37" \
    "\x3f\xeb\x9f\xff\xd9\x50\xe6\x74" \
    "\x3c\x73\xf7\xd9\x41\x94\xce\x00" \
    "\x3f\xeb\xe0\x00\x13\x9c\xa8\xaf" \
    "\x3c\x75\x0a\xc4\x21\x5d\x9b\xc0" \
    "\x3f\xec\x20\x00\x5b\x46\xdf\x99" \
    "\x3c\x6b\xee\xa6\x53\xe9\xc1\xc9" \
    "\x3f\xec\x60\x00\x40\xb9\xf7\xae" \
    "\xbc\x7c\x07\x9f\x27\x4a\x70\xd6" \
    "\x3f\xec\xa0\x00\x62\x55\xfd\x8a" \
    "\xbc\x7a\x0b\x40\x76\xe8\x4c\x1f" \
    "\x3f\xec\xdf\xff\xd9\x4c\x09\x5d" \
    "\x3c\x88\xf9\x33\xf9\x9a\xb5\xd7" \
    "\x3f\xed\x1f\xff\xf9\x75\xd6\xcf" \
    "\xbc\x58\x2c\x08\x66\x5f\xe1\xbe" \
    "\x3f\xed\x5f\xff\xa2\x56\x1c\x93" \
    "\xbc\x7b\x04\x28\x9b\xd2\x95\xf3" \
    "\x3f\xed\x9f\xff\x9d\x22\x8b\x0c" \
    "\x3c\x87\x02\x51\x34\x0f\xa2\x36" \
    "\x3f\xed\xe0\x00\x65\xbc\x7e\x16" \
    "\xbc\x75\x01\x1e\x16\xa4\xd8\x0c" \
    "\x3f\xee\x20\x00\x02\xf6\x47\x91" \
    "\x3c\x89\x80\x2f\x09\xef\x62\xe0" \
    "\x3f\xee\x60\x00\x57\xd7\xa6\xd8" \
    "\xbc\x7e\x0b\x75\x58\x0c\xf7\xfa" \
    "\x3f\xee\xa0\x00\x27\xed\xc0\x0c" \
    "\xbc\x8c\x84\x83\x09\x45\x98\x11" \
    "\x3f\xee\xe0\x00\x6c\xf5\xcb\x7c" \
    "\xbc\x8f\x80\x27\x95\x15\x76\xf4" \
    "\x3f\xef\x20\x00\x78\x2b\x7d\xcc" \
    "\xbc\x8f\x81\xd9\x72\x74\x53\x8f" \
    "\x3f\xef\x60\x00\x26\x0c\x45\x0a" \
    "\xbc\x40\x71\x00\x27\x27\xff\xdc" \
    "\x3f\xef\x9f\xff\xe8\x8c\xd5\x33" \
    "\xbc\x58\x1b\xdc\xe1\xfd\xa8\xb0" \
    "\x3f\xef\xdf\xff\xd5\x0f\x86\x89" \
    "\x3c\x87\xf9\x1a\xcb\x91\x8e\x6e" \
    "\x3f\xf0\x20\x00\x04\x29\x23\x67" \
    "\x3c\x9b\x7f\xf3\x65\x32\x46\x81" \
    "\x3f\xf0\x5f\xff\xe3\xe3\xd6\x68" \
    "\x3c\x86\xfa\x08\xdd\xae\x95\x7b" \
    "\x3f\xf0\xa0\x00\x0a\x85\xa7\x57" \
    "\xbc\x57\xe2\xde\x80\xd3\xfb\x91" \
    "\x3f\xf0\xe0\x00\x1a\x5f\x3f\xcc" \
    "\xbc\x91\x82\x33\x05\xc5\xf0\x14" \
    "\x3f\xf1\x1f\xff\xf8\xaf\xba\xf5" \
    "\xbc\x8b\xfa\xbb\x66\x80\xba\xc2" \
    "\x3f\xf1\x5f\xff\xe5\x4d\x91\xad" \
    "\xbc\x9d\x7f\x12\x17\x37\xe7\xef" \
    "\x3f\xf1\xa0\x00\x11\xac\x36\xe1" \
    "\x3c\x9c\x00\x0a\x05\x16\xf5\xff" \
    "\x3f\xf1\xe0\x00\x19\xc8\x42\x48" \
    "\xbc\x90\x82\xfb\xe4\xda\x5d\xa0" \
    "\x3f\xf2\x20\x00\x0f\xfe\x5e\x6e" \
    "\xbc\x88\xfd\xd0\x4c\x9c\xfb\x43" \
    "\x3f\xf2\x60\x00\x26\x9f\xd8\x91" \
    "\x3c\x8c\xfe\x2a\x79\x94\xd1\x82" \
    "\x3f\xf2\xa0\x00\x29\xa6\xe6\xda" \
    "\xbc\x70\x02\x73\x71\x5e\x8b\xc5" \
    "\x3f\xf2\xdf\xff\xe0\x29\x3e\x39" \
    "\x3c\x9b\x7c\x39\xda\xb2\xa6\xf9" \
    "\x3f\xf3\x1f\xff\xf7\xdc\xf0\x82" \
    "\x3c\x7d\xf1\x33\x6e\xdc\x52\x54" \
    "\x3f\xf3\x5f\xff\xf0\x5a\x8b\x60" \
    "\xbc\x9e\x03\x56\x4c\xcd\x31\xeb" \
    "\x3f\xf3\xa0\x00\x2e\x0e\xae\xcc" \
    "\x3c\x75\xf0\xe7\x4b\xd3\xa4\x77" \
    "\x3f\xf3\xe0\x00\x04\x3b\xb2\x36" \
    "\x3c\x9c\x7d\xcb\x14\x9d\x88\x33" \
    "\x3f\xf4\x20\x00\x02\xd1\x87\xff" \
    "\x3c\x7e\x08\xaf\xcf\x2d\x3d\x28" \
    "\x3f\xf4\x60\x00\x0d\x38\x7c\xb1" \
    "\x3c\x82\x08\x37\x85\x65\x99\xa6" \
    "\x3f\xf4\xa0\x00\x04\x56\x9f\x89" \
    "\xbc\x89\xfa\x5c\x90\x4f\xbc\xd2" \
    "\x3f\xf4\xe0\x00\x04\x35\x43\xf3" \
    "\xbc\x78\x11\x25\xed\x17\x53\x29" \
    "\x3f\xf5\x1f\xff\xcc\x02\x7f\x0f" \
    "\x3c\x98\x83\xd8\x84\x77\x54\xdc" \
    "\x3f\xf5\x5f\xff\xfd\x87\xb3\x6f" \
    "\xbc\x87\x09\xe7\x31\xd0\x28\x07" \
    "\x3f\xf5\x9f\xff\xf2\x1d\xf7\xba" \
    "\x3c\x87\xf7\x9f\x68\x72\x7b\x02" \
    "\x3f\xf5\xdf\xff\xeb\xfc\x34\x81" \
    "\xbc\x91\x80\x90\x2e\x30\xe9\x3e"
  end

  # __rem_pio2_large.c の ipio2 (2/pi の 24 bit ずつ、double の分の 66 個)
  # C: none (D176)
  def __fpga_libm_ipio2
    "\x00\x00\x00\x00\x00\xa2\xf9\x83" \
    "\x00\x00\x00\x00\x00\x6e\x4e\x44" \
    "\x00\x00\x00\x00\x00\x15\x29\xfc" \
    "\x00\x00\x00\x00\x00\x27\x57\xd1" \
    "\x00\x00\x00\x00\x00\xf5\x34\xdd" \
    "\x00\x00\x00\x00\x00\xc0\xdb\x62" \
    "\x00\x00\x00\x00\x00\x95\x99\x3c" \
    "\x00\x00\x00\x00\x00\x43\x90\x41" \
    "\x00\x00\x00\x00\x00\xfe\x51\x63" \
    "\x00\x00\x00\x00\x00\xab\xde\xbb" \
    "\x00\x00\x00\x00\x00\xc5\x61\xb7" \
    "\x00\x00\x00\x00\x00\x24\x6e\x3a" \
    "\x00\x00\x00\x00\x00\x42\x4d\xd2" \
    "\x00\x00\x00\x00\x00\xe0\x06\x49" \
    "\x00\x00\x00\x00\x00\x2e\xea\x09" \
    "\x00\x00\x00\x00\x00\xd1\x92\x1c" \
    "\x00\x00\x00\x00\x00\xfe\x1d\xeb" \
    "\x00\x00\x00\x00\x00\x1c\xb1\x29" \
    "\x00\x00\x00\x00\x00\xa7\x3e\xe8" \
    "\x00\x00\x00\x00\x00\x82\x35\xf5" \
    "\x00\x00\x00\x00\x00\x2e\xbb\x44" \
    "\x00\x00\x00\x00\x00\x84\xe9\x9c" \
    "\x00\x00\x00\x00\x00\x70\x26\xb4" \
    "\x00\x00\x00\x00\x00\x5f\x7e\x41" \
    "\x00\x00\x00\x00\x00\x39\x91\xd6" \
    "\x00\x00\x00\x00\x00\x39\x83\x53" \
    "\x00\x00\x00\x00\x00\x39\xf4\x9c" \
    "\x00\x00\x00\x00\x00\x84\x5f\x8b" \
    "\x00\x00\x00\x00\x00\xbd\xf9\x28" \
    "\x00\x00\x00\x00\x00\x3b\x1f\xf8" \
    "\x00\x00\x00\x00\x00\x97\xff\xde" \
    "\x00\x00\x00\x00\x00\x05\x98\x0f" \
    "\x00\x00\x00\x00\x00\xef\x2f\x11" \
    "\x00\x00\x00\x00\x00\x8b\x5a\x0a" \
    "\x00\x00\x00\x00\x00\x6d\x1f\x6d" \
    "\x00\x00\x00\x00\x00\x36\x7e\xcf" \
    "\x00\x00\x00\x00\x00\x27\xcb\x09" \
    "\x00\x00\x00\x00\x00\xb7\x4f\x46" \
    "\x00\x00\x00\x00\x00\x3f\x66\x9e" \
    "\x00\x00\x00\x00\x00\x5f\xea\x2d" \
    "\x00\x00\x00\x00\x00\x75\x27\xba" \
    "\x00\x00\x00\x00\x00\xc7\xeb\xe5" \
    "\x00\x00\x00\x00\x00\xf1\x7b\x3d" \
    "\x00\x00\x00\x00\x00\x07\x39\xf7" \
    "\x00\x00\x00\x00\x00\x8a\x52\x92" \
    "\x00\x00\x00\x00\x00\xea\x6b\xfb" \
    "\x00\x00\x00\x00\x00\x5f\xb1\x1f" \
    "\x00\x00\x00\x00\x00\x8d\x5d\x08" \
    "\x00\x00\x00\x00\x00\x56\x03\x30" \
    "\x00\x00\x00\x00\x00\x46\xfc\x7b" \
    "\x00\x00\x00\x00\x00\x6b\xab\xf0" \
    "\x00\x00\x00\x00\x00\xcf\xbc\x20" \
    "\x00\x00\x00\x00\x00\x9a\xf4\x36" \
    "\x00\x00\x00\x00\x00\x1d\xa9\xe3" \
    "\x00\x00\x00\x00\x00\x91\x61\x5e" \
    "\x00\x00\x00\x00\x00\xe6\x1b\x08" \
    "\x00\x00\x00\x00\x00\x65\x99\x85" \
    "\x00\x00\x00\x00\x00\x5f\x14\xa0" \
    "\x00\x00\x00\x00\x00\x68\x40\x8d" \
    "\x00\x00\x00\x00\x00\xff\xd8\x80" \
    "\x00\x00\x00\x00\x00\x4d\x73\x27" \
    "\x00\x00\x00\x00\x00\x31\x06\x06" \
    "\x00\x00\x00\x00\x00\x15\x56\xca" \
    "\x00\x00\x00\x00\x00\x73\xa8\xc9" \
    "\x00\x00\x00\x00\x00\x60\xe2\x7b" \
    "\x00\x00\x00\x00\x00\xc0\x8c\x6b"
  end

  # pow_data.c の ln2hi、ln2lo、poly
  # C: none (D176)
  def __fpga_libm_pow_head
    "\x3f\xe6\x2e\x42\xfe\xfa\x38\x00" \
    "\x3d\x2e\xf3\x57\x93\xc7\x67\x30" \
    "\xbf\xe0\x00\x00\x00\x00\x00\x00" \
    "\xbf\xe5\x55\x55\x55\x55\x55\x60" \
    "\x3f\xe0\x00\x00\x00\x00\x00\x06" \
    "\x3f\xe9\x99\x99\x99\x59\x55\x4e" \
    "\xbf\xe5\x55\x55\x55\x29\xa4\x7a" \
    "\xbf\xf2\x49\x5b\x9b\x48\x45\xe9" \
    "\x3f\xf0\x00\x2b\x8b\x26\x3f\xc3"
  end

  # pow_data.c の tab (invc、pad = 行の番号、logc、logctail)
  # C: none (D176)
  def __fpga_libm_pow_tab
    "\x3f\xf6\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xbf\xd6\x2c\x82\xf2\xb9\xc8\x00\x3c\xfa\xb4\x24\x28\x37\x56\x80" \
    "\x3f\xf6\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\xbf\xd5\xd1\xbd\xbf\x58\x08\x00\xbd\x1c\xa5\x08\xd8\xe0\xf7\x20" \
    "\x3f\xf6\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\xbf\xd5\x76\x77\x17\x45\x58\x00\xbd\x23\x62\xa4\xd5\xb6\x50\x6d" \
    "\x3f\xf6\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03\xbf\xd5\x1a\xad\x87\x2d\xf8\x00\xbc\xe6\x84\xe4\x9e\xb0\x67\xd5" \
    "\x3f\xf6\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x04\xbf\xd4\xbe\x5f\x95\x77\x78\x00\xbd\x04\x1b\x69\x93\x29\x3e\xe0" \
    "\x3f\xf6\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x05\xbf\xd4\x61\x8b\xc2\x1c\x60\x00\x3d\x13\xd8\x2f\x48\x4c\x84\xcc" \
    "\x3f\xf5\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x06\xbf\xd4\x04\x30\x86\x86\xa8\x00\x3c\xdc\x42\xf3\xed\x82\x0b\x3a" \
    "\x3f\xf5\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x07\xbf\xd3\xa6\x4c\x55\x69\x48\x00\x3d\x20\xb1\xc6\x86\x51\x94\x60" \
    "\x3f\xf5\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x08\xbf\xd3\x47\xdd\x9a\x98\x80\x00\x3d\x25\x59\x4d\xd4\xc5\x80\x92" \
    "\x3f\xf5\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x09\xbf\xd2\xe8\xe2\xba\xe1\x20\x00\x3d\x26\x7b\x1e\x99\xb7\x2b\xd8" \
    "\x3f\xf5\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0a\xbf\xd2\x89\x5a\x13\xde\x88\x00\x3d\x15\xca\x14\xb6\xcf\xb0\x3f" \
    "\x3f\xf5\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0b\xbf\xd2\x89\x5a\x13\xde\x88\x00\x3d\x15\xca\x14\xb6\xcf\xb0\x3f" \
    "\x3f\xf5\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0c\xbf\xd2\x29\x41\xfb\xcf\x78\x00\xbd\x16\x5a\x24\x28\x53\xda\x76" \
    "\x3f\xf5\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0d\xbf\xd1\xc8\x98\xc1\x69\x98\x00\xbd\x1f\xaf\xbc\x68\xe7\x54\x04" \
    "\x3f\xf5\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0e\xbf\xd1\x67\x5c\xab\xab\xa8\x00\x3d\x1f\x1f\xc6\x33\x82\xa8\xf0" \
    "\x3f\xf4\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0f\xbf\xd1\x05\x8b\xf9\xae\x48\x00\xbd\x26\xa8\xc4\xfd\x05\x5a\x66" \
    "\x3f\xf4\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x10\xbf\xd0\xa3\x24\xe2\x73\x90\x00\xbd\x0c\x6b\xee\x7e\xf4\x03\x0e" \
    "\x3f\xf4\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x11\xbf\xd0\x40\x25\x94\xb4\xd0\x00\xbc\xf0\x36\xb8\x9e\xf4\x2d\x7f" \
    "\x3f\xf4\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x12\xbf\xd0\x40\x25\x94\xb4\xd0\x00\xbc\xf0\x36\xb8\x9e\xf4\x2d\x7f" \
    "\x3f\xf4\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x13\xbf\xcf\xb9\x18\x6d\x5e\x40\x00\x3d\x0d\x57\x2a\xab\x99\x3c\x87" \
    "\x3f\xf4\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x14\xbf\xce\xf0\xad\xcb\xdc\x60\x00\x3d\x2b\x26\xb7\x9c\x86\xaf\x24" \
    "\x3f\xf4\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x15\xbf\xce\x27\x07\x6e\x2a\xf0\x00\xbd\x17\x2f\x4f\x54\x3f\xff\x10" \
    "\x3f\xf4\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x16\xbf\xcd\x5c\x21\x6b\x4f\xc0\x00\x3d\x21\xba\x91\xbb\xca\x68\x1b" \
    "\x3f\xf4\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x17\xbf\xcc\x8f\xf7\xc7\x9a\xa0\x00\x3d\x27\x79\x4f\x68\x9f\x84\x34" \
    "\x3f\xf4\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x18\xbf\xcc\x8f\xf7\xc7\x9a\xa0\x00\x3d\x27\x79\x4f\x68\x9f\x84\x34" \
    "\x3f\xf3\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x19\xbf\xcb\xc2\x86\x74\x2d\x90\x00\x3d\x19\x4e\xb0\x31\x8b\xb7\x8f" \
    "\x3f\xf3\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x1a\xbf\xca\xf3\xc9\x4e\x80\xc0\x00\x3c\xba\x4e\x63\x3f\xcd\x90\x66" \
    "\x3f\xf3\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x1b\xbf\xca\x23\xbc\x1f\xe2\xb0\x00\xbd\x25\x8c\x64\xdc\x46\xc1\xea" \
    "\x3f\xf3\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x1c\xbf\xca\x23\xbc\x1f\xe2\xb0\x00\xbd\x25\x8c\x64\xdc\x46\xc1\xea" \
    "\x3f\xf3\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x1d\xbf\xc9\x52\x5a\x9c\xf4\x50\x00\xbd\x2a\xd1\xd9\x04\xc1\xd4\xe3" \
    "\x3f\xf3\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x1e\xbf\xc8\x7f\xa0\x65\x20\xd0\x00\x3d\x2b\xbd\xbf\x7f\xdb\xfa\x09" \
    "\x3f\xf3\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x1f\xbf\xc7\xab\x89\x02\x10\xe0\x00\x3d\x2b\xdb\x90\x72\x53\x4a\x58" \
    "\x3f\xf3\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x20\xbf\xc7\xab\x89\x02\x10\xe0\x00\x3d\x2b\xdb\x90\x72\x53\x4a\x58" \
    "\x3f\xf3\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x21\xbf\xc6\xd6\x0f\xe7\x19\xd0\x00\xbd\x10\xe4\x6a\xa3\xb2\xe2\x66" \
    "\x3f\xf3\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x22\xbf\xc5\xff\x30\x70\xa7\x90\x00\xbd\x1e\x9e\x43\x9f\x10\x50\x39" \
    "\x3f\xf3\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x23\xbf\xc5\xff\x30\x70\xa7\x90\x00\xbd\x1e\x9e\x43\x9f\x10\x50\x39" \
    "\x3f\xf2\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x24\xbf\xc5\x26\xe5\xe3\xa1\xb0\x00\xbd\x20\xde\x8b\x90\x07\x5b\x8f" \
    "\x3f\xf2\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x25\xbf\xc4\x4d\x2b\x6c\xcb\x80\x00\x3d\x17\x0c\xc1\x61\x35\x78\x3c" \
    "\x3f\xf2\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x26\xbf\xc4\x4d\x2b\x6c\xcb\x80\x00\x3d\x17\x0c\xc1\x61\x35\x78\x3c" \
    "\x3f\xf2\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x27\xbf\xc3\x71\xfc\x20\x1e\x90\x00\x3c\xf1\x78\x86\x4d\x27\x54\x3a" \
    "\x3f\xf2\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x28\xbf\xc2\x95\x52\xf8\x1f\xf0\x00\xbd\x24\x8d\x30\x17\x71\xc4\x08" \
    "\x3f\xf2\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x29\xbf\xc1\xb7\x2a\xd5\x2f\x60\x00\xbd\x2e\x80\xa4\x18\x11\xa3\x96" \
    "\x3f\xf2\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2a\xbf\xc1\xb7\x2a\xd5\x2f\x60\x00\xbd\x2e\x80\xa4\x18\x11\xa3\x96" \
    "\x3f\xf2\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2b\xbf\xc0\xd7\x7e\x7c\xd0\x90\x00\x3d\x0a\x69\x96\x88\xe8\x5b\xf4" \
    "\x3f\xf2\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2c\xbf\xc0\xd7\x7e\x7c\xd0\x90\x00\x3d\x0a\x69\x96\x88\xe8\x5b\xf4" \
    "\x3f\xf2\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2d\xbf\xbf\xec\x91\x31\xdb\xe0\x00\xbd\x25\x75\x54\x5c\xa3\x33\xf2" \
    "\x3f\xf2\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2e\xbf\xbe\x27\x07\x6e\x2b\x00\x00\x3d\x2a\x34\x2c\x2a\xf0\x00\x3c" \
    "\x3f\xf2\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x2f\xbf\xbe\x27\x07\x6e\x2b\x00\x00\x3d\x2a\x34\x2c\x2a\xf0\x00\x3c" \
    "\x3f\xf1\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x30\xbf\xbc\x5e\x54\x8f\x5b\xc0\x00\xbd\x1d\x0c\x57\x58\x5f\xbe\x06" \
    "\x3f\xf1\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x31\xbf\xba\x92\x6d\x3a\x4a\xe0\x00\x3d\x25\x39\x35\xe8\x5b\xaa\xc8" \
    "\x3f\xf1\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x32\xbf\xba\x92\x6d\x3a\x4a\xe0\x00\x3d\x25\x39\x35\xe8\x5b\xaa\xc8" \
    "\x3f\xf1\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x33\xbf\xb8\xc3\x45\xd6\x31\xa0\x00\x3d\x13\x7c\x29\x4d\x2f\x56\x68" \
    "\x3f\xf1\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x34\xbf\xb8\xc3\x45\xd6\x31\xa0\x00\x3d\x13\x7c\x29\x4d\x2f\x56\x68" \
    "\x3f\xf1\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x35\xbf\xb6\xf0\xd2\x8a\xe5\x60\x00\xbd\x26\x97\x37\xc9\x33\x73\xda" \
    "\x3f\xf1\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x36\xbf\xb5\x1b\x07\x3f\x06\x20\x00\x3d\x1f\x02\x5b\x61\xc6\x5e\x57" \
    "\x3f\xf1\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x37\xbf\xb5\x1b\x07\x3f\x06\x20\x00\x3d\x1f\x02\x5b\x61\xc6\x5e\x57" \
    "\x3f\xf1\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x38\xbf\xb3\x41\xd7\x96\x1b\xe0\x00\x3d\x2c\x5e\xda\xcc\xf9\x13\xdf" \
    "\x3f\xf1\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x39\xbf\xb3\x41\xd7\x96\x1b\xe0\x00\x3d\x2c\x5e\xda\xcc\xf9\x13\xdf" \
    "\x3f\xf1\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3a\xbf\xb1\x65\x36\xee\xa3\x80\x00\x3d\x14\x7c\x5e\x76\x8f\xa3\x09" \
    "\x3f\xf1\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3b\xbf\xaf\x0a\x30\xc0\x11\x80\x00\x3d\x2d\x59\x9e\x83\x36\x8e\x91" \
    "\x3f\xf1\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3c\xbf\xaf\x0a\x30\xc0\x11\x80\x00\x3d\x2d\x59\x9e\x83\x36\x8e\x91" \
    "\x3f\xf0\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3d\xbf\xab\x42\xdd\x71\x19\x80\x00\x3d\x1c\x82\x7a\xe5\xd6\x70\x4c" \
    "\x3f\xf0\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3e\xbf\xab\x42\xdd\x71\x19\x80\x00\x3d\x1c\x82\x7a\xe5\xd6\x70\x4c" \
    "\x3f\xf0\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3f\xbf\xa7\x74\x58\xf6\x32\xc0\x00\xbd\x2c\xfc\x46\x34\xf2\xa1\xee" \
    "\x3f\xf0\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x40\xbf\xa7\x74\x58\xf6\x32\xc0\x00\xbd\x2c\xfc\x46\x34\xf2\xa1\xee" \
    "\x3f\xf0\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x41\xbf\xa3\x9e\x87\xb9\xfe\xc0\x00\x3c\xf5\x02\xb7\xf5\x26\xfe\xaa" \
    "\x3f\xf0\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x42\xbf\xa3\x9e\x87\xb9\xfe\xc0\x00\x3c\xf5\x02\xb7\xf5\x26\xfe\xaa" \
    "\x3f\xf0\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x43\xbf\x9f\x82\x9b\x0e\x78\x00\x00\xbd\x29\x80\x26\x7c\x7e\x09\xe4" \
    "\x3f\xf0\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x44\xbf\x9f\x82\x9b\x0e\x78\x00\x00\xbd\x29\x80\x26\x7c\x7e\x09\xe4" \
    "\x3f\xf0\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x45\xbf\x97\xb9\x1b\x07\xd5\x80\x00\xbd\x28\x8d\x54\x93\xfa\xa6\x39" \
    "\x3f\xf0\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x46\xbf\x8f\xc0\xa8\xb0\xfc\x00\x00\xbc\xdf\x1e\x7c\xf6\xd3\xa6\x9c" \
    "\x3f\xf0\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x47\xbf\x8f\xc0\xa8\xb0\xfc\x00\x00\xbc\xdf\x1e\x7c\xf6\xd3\xa6\x9c" \
    "\x3f\xf0\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x48\xbf\x7f\xe0\x2a\x6b\x10\x00\x00\xbd\x19\xe2\x3f\x0d\xda\x40\xe4" \
    "\x3f\xf0\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x49\xbf\x7f\xe0\x2a\x6b\x10\x00\x00\xbd\x19\xe2\x3f\x0d\xda\x40\xe4" \
    "\x3f\xf0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x4a\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" \
    "\x3f\xf0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x4b\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" \
    "\x3f\xef\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x4c\x3f\x80\x10\x15\x75\x89\x00\x00\xbd\x10\xc7\x6b\x99\x9d\x2b\xe8" \
    "\x3f\xef\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x4d\x3f\x90\x20\x56\x58\x93\x80\x00\xbd\x23\xdc\x5b\x06\xe2\xf7\xd2" \
    "\x3f\xef\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x4e\x3f\x98\x49\x25\x28\xc9\x00\x00\xbd\x2a\xa0\xba\x32\x5a\x0c\x34" \
    "\x3f\xef\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x4f\x3f\xa0\x41\x5d\x89\xe7\x40\x00\x3d\x01\x11\xc0\x5c\xf1\xd7\x53" \
    "\x3f\xee\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x50\x3f\xa4\x66\xae\xd4\x2e\x00\x00\xbd\x2c\x16\x73\x75\xbd\xfd\x28" \
    "\x3f\xee\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x51\x3f\xa8\x94\xaa\x14\x9f\xc0\x00\xbd\x19\x79\x95\xd0\x5a\x26\x7d" \
    "\x3f\xee\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x52\x3f\xac\xcb\x73\xcd\xdd\xc0\x00\xbd\x1a\x68\xf2\x47\xd8\x28\x07" \
    "\x3f\xee\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x53\x3f\xae\xea\x31\xc0\x06\xc0\x00\xbd\x0e\x11\x3e\x4f\xc9\x3b\x7b" \
    "\x3f\xed\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x54\x3f\xb1\x97\x3b\xd1\x46\x60\x00\xbd\x25\x32\x5d\x56\x0d\x9e\x9b" \
    "\x3f\xed\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x55\x3f\xb3\xbd\xf5\xa7\xd1\xe0\x00\x3d\x2c\xc8\x5e\xa5\xdb\x4e\xd7" \
    "\x3f\xed\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x56\x3f\xb5\xe9\x5a\x4d\x97\xa0\x00\xbd\x2c\x69\x06\x3c\x5d\x1d\x1e" \
    "\x3f\xed\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x57\x3f\xb7\x00\xd3\x0a\xea\xc0\x00\x3c\xec\x1e\x8d\xa9\x9d\xed\x32" \
    "\x3f\xed\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x58\x3f\xb9\x33\x5e\x5d\x59\x40\x00\x3d\x23\x11\x5c\x3a\xbd\x47\xda" \
    "\x3f\xec\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x59\x3f\xbb\x6a\xc8\x8d\xad\x60\x00\xbd\x13\x90\x80\x2b\xf7\x68\xe5" \
    "\x3f\xec\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5a\x3f\xbc\x88\x58\x01\xbc\x40\x00\x3d\x26\x46\xd1\xc6\x5a\xac\xd3" \
    "\x3f\xec\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5b\x3f\xbe\xc7\x39\x83\x0a\x20\x00\xbd\x2d\xc0\x68\xaf\xe6\x45\xe0" \
    "\x3f\xec\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5c\x3f\xbf\xe8\x91\x39\xdb\xe0\x00\xbd\x25\x34\xd6\x4f\xa1\x0a\xfd" \
    "\x3f\xec\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5d\x3f\xc1\x17\x8e\x82\x27\xe0\x00\x3d\x21\xef\x78\xce\x2d\x07\xf2" \
    "\x3f\xeb\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5e\x3f\xc1\xaa\x2b\x7e\x23\xf0\x00\x3d\x2c\xa7\x8e\x44\x38\x99\x34" \
    "\x3f\xeb\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x5f\x3f\xc2\xd1\x61\x0c\x86\x80\x00\x3d\x03\x9d\x6c\xcb\x81\xb4\xa1" \
    "\x3f\xeb\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x60\x3f\xc3\x65\xfc\xb0\x15\x90\x00\x3c\xc6\x2f\xa8\x23\x4b\x72\x89" \
    "\x3f\xeb\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x61\x3f\xc4\x91\x3d\x83\x33\xb0\x00\x3d\x25\x83\x79\x54\xfd\xb6\x78" \
    "\x3f\xeb\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x62\x3f\xc5\x27\xe5\xe4\xa1\xb0\x00\x3d\x26\x33\xe8\xe5\x69\x7d\xc7" \
    "\x3f\xea\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x63\x3f\xc6\x57\x4e\xbe\x8c\x10\x00\x3d\x19\xcf\x8b\x2c\x3c\x2e\x78" \
    "\x3f\xea\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x64\x3f\xc6\xf0\x12\x8b\x75\x70\x00\xbd\x25\x11\x8d\xe5\x9c\x21\xe1" \
    "\x3f\xea\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x65\x3f\xc7\x89\x8d\x85\x44\x50\x00\xbd\x1c\x66\x10\x70\x91\x43\x05" \
    "\x3f\xea\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x66\x3f\xc8\xbe\xaf\xeb\x39\x00\x00\xbd\x07\x3d\x54\xaa\xe9\x2c\xd1" \
    "\x3f\xea\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x67\x3f\xc9\x5a\x5a\xdc\xf7\x00\x00\x3d\x07\xf2\x28\x58\xa0\xff\x6f" \
    "\x3f\xea\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x68\x3f\xca\x93\xed\x3c\x8a\xe0\x00\xbd\x28\x72\x43\x50\x56\x21\x69" \
    "\x3f\xe9\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x69\x3f\xcb\x31\xd8\x57\x5b\xd0\x00\xbd\x0c\x35\x8d\x4e\xac\xe1\xaa" \
    "\x3f\xe9\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x6a\x3f\xcb\xd0\x87\x38\x3b\xe0\x00\xbd\x2d\x4b\xc4\x59\x54\x12\xb6" \
    "\x3f\xe9\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x6b\x3f\xcc\x6f\xfb\xc6\xf0\x10\x00\xbc\xf1\xec\x72\xc5\x96\x2b\xd2" \
    "\x3f\xe9\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x6c\x3f\xcd\xb1\x3d\xb0\xd4\x90\x00\xbd\x2a\xff\x2a\xf7\x15\xb0\x35" \
    "\x3f\xe9\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x6d\x3f\xce\x53\x0e\xff\xe7\x10\x00\x3c\xc2\x12\x27\x60\x41\xf4\x30" \
    "\x3f\xe9\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x6e\x3f\xce\xf5\xad\xe4\xdd\x00\x00\xbc\xca\x21\x15\x65\xbb\x8e\x11" \
    "\x3f\xe9\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x6f\x3f\xcf\x99\x1c\x6c\xb3\xb0\x00\x3d\x1b\xcb\xec\xca\x0c\xdf\x30" \
    "\x3f\xe8\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x70\x3f\xd0\x71\x38\x60\x4d\x58\x00\x3c\xf8\x9c\xdb\x16\xed\x4e\x91" \
    "\x3f\xe8\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x71\x3f\xd0\xc4\x2d\x67\x61\x60\x00\x3d\x27\x18\x8b\x16\x3c\xea\xe9" \
    "\x3f\xe8\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x72\x3f\xd1\x17\x8e\x82\x27\xe8\x00\xbd\x2c\x21\x0e\x63\xa5\xf0\x1c" \
    "\x3f\xe8\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x73\x3f\xd1\x6b\x5c\xcb\xac\xf8\x00\x3d\x2b\x9a\xcd\xf7\xa5\x16\x81" \
    "\x3f\xe8\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x74\x3f\xd1\xbf\x99\x63\x5a\x68\x00\x3d\x2c\xa6\xed\x51\x47\xbd\xb7" \
    "\x3f\xe8\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x75\x3f\xd2\x14\x45\x6d\x0e\xb8\x00\x3d\x0a\x87\xde\xba\x46\xba\xea" \
    "\x3f\xe7\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x76\x3f\xd2\xbe\xf0\x7c\xdc\x90\x00\x3d\x2a\x9c\xfa\x4a\x50\x04\xf4" \
    "\x3f\xe7\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x77\x3f\xd3\x14\xf1\xe1\xd3\x60\x00\xbd\x28\xe2\x7a\xd3\x21\x3c\xb8" \
    "\x3f\xe7\xa0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x78\x3f\xd3\x6b\x67\x76\xbe\x10\x00\x3d\x11\x6e\xcd\xb0\xf1\x77\xc8" \
    "\x3f\xe7\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x79\x3f\xd3\xc2\x52\x77\x33\x30\x00\x3d\x18\x3b\x54\xb6\x06\xbd\x5c" \
    "\x3f\xe7\x60\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7a\x3f\xd4\x19\xb4\x23\xd5\xe8\x00\x3d\x08\xe4\x36\xec\x90\xe0\x9d" \
    "\x3f\xe7\x40\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7b\x3f\xd4\x71\x8d\xc2\x71\xc8\x00\xbd\x2f\x27\xce\x09\x67\xd6\x75" \
    "\x3f\xe7\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7c\x3f\xd4\xc9\xe0\x9e\x17\x30\x00\xbd\x2e\x20\x89\x1b\x0a\xd8\xa4" \
    "\x3f\xe7\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7d\x3f\xd5\x22\xae\x07\x38\xa0\x00\x3d\x2e\xbe\x70\x81\x64\xc7\x59" \
    "\x3f\xe6\xe0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7e\x3f\xd5\x7b\xf7\x53\xc8\xd0\x00\x3d\x1f\xad\xed\xee\x5d\x40\xef" \
    "\x3f\xe6\xc0\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x7f\x3f\xd5\xd5\xbd\xdf\x59\x60\x00\xbd\x0a\x0b\x2a\x08\xa4\x65\xdc"
  end
end

module Math
  # C: mrbgems/mruby-math/src/math.c math_sin
  def self.sin(x)
    __fpga_float_value(__fpga_libm_sin(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_sin
  def sin(x)
    __fpga_float_value(__fpga_libm_sin(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_cos
  def self.cos(x)
    __fpga_float_value(__fpga_libm_cos(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_cos
  def cos(x)
    __fpga_float_value(__fpga_libm_cos(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_tan
  def self.tan(x)
    __fpga_float_value(__fpga_libm_tan(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_tan
  def tan(x)
    __fpga_float_value(__fpga_libm_tan(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_asin
  def self.asin(x)
    __fpga_math_asin(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_asin
  def asin(x)
    __fpga_math_asin(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_acos
  def self.acos(x)
    __fpga_math_acos(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_acos
  def acos(x)
    __fpga_math_acos(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_atan
  def self.atan(x)
    __fpga_float_value(__fpga_libm_atan(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_atan
  def atan(x)
    __fpga_float_value(__fpga_libm_atan(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_atan2
  def self.atan2(x, y)
    __fpga_float_value(__fpga_libm_atan2(__fpga_as_float(x), __fpga_as_float(y))) # mrb_get_args の ff
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_atan2
  def atan2(x, y)
    __fpga_float_value(__fpga_libm_atan2(__fpga_as_float(x), __fpga_as_float(y))) # mrb_get_args の ff
  end

  # C: mrbgems/mruby-math/src/math.c math_sinh
  def self.sinh(x)
    __fpga_float_value(__fpga_libm_sinh(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_sinh
  def sinh(x)
    __fpga_float_value(__fpga_libm_sinh(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_cosh
  def self.cosh(x)
    __fpga_float_value(__fpga_libm_cosh(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_cosh
  def cosh(x)
    __fpga_float_value(__fpga_libm_cosh(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_tanh
  def self.tanh(x)
    __fpga_float_value(__fpga_libm_tanh(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_tanh
  def tanh(x)
    __fpga_float_value(__fpga_libm_tanh(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_asinh
  def self.asinh(x)
    __fpga_float_value(__fpga_libm_asinh(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_asinh
  def asinh(x)
    __fpga_float_value(__fpga_libm_asinh(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_acosh
  def self.acosh(x)
    __fpga_math_acosh(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_acosh
  def acosh(x)
    __fpga_math_acosh(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_atanh
  def self.atanh(x)
    __fpga_math_atanh(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_atanh
  def atanh(x)
    __fpga_math_atanh(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_exp
  def self.exp(x)
    __fpga_float_value(__fpga_libm_exp(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_exp
  def exp(x)
    __fpga_float_value(__fpga_libm_exp(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_expm1
  def self.expm1(x)
    __fpga_float_value(__fpga_libm_expm1(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_expm1
  def expm1(x)
    __fpga_float_value(__fpga_libm_expm1(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_log1p
  def self.log1p(x)
    __fpga_math_log1p(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_log1p
  def log1p(x)
    __fpga_math_log1p(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_log
  def self.log(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_REQ(1)|MRB_ARGS_OPT(1)
    __fpga_math_log(args)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_log
  def log(*args)
    __fpga_check_argc(args, 1, 2) # MRB_ARGS_REQ(1)|MRB_ARGS_OPT(1)
    __fpga_math_log(args)
  end

  # C: mrbgems/mruby-math/src/math.c math_log2
  def self.log2(x)
    __fpga_math_log2(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_log2
  def log2(x)
    __fpga_math_log2(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_log10
  def self.log10(x)
    __fpga_math_log10(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_log10
  def log10(x)
    __fpga_math_log10(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_sqrt
  def self.sqrt(x)
    __fpga_math_sqrt(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_sqrt
  def sqrt(x)
    __fpga_math_sqrt(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_cbrt
  def self.cbrt(x)
    __fpga_float_value(__fpga_libm_cbrt(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_cbrt
  def cbrt(x)
    __fpga_float_value(__fpga_libm_cbrt(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_frexp
  def self.frexp(x)
    __fpga_math_frexp(x)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_frexp
  def frexp(x)
    __fpga_math_frexp(x)
  end

  # C: mrbgems/mruby-math/src/math.c math_ldexp
  def self.ldexp(x, i)
    __fpga_math_ldexp(x, i)
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_ldexp
  def ldexp(x, i)
    __fpga_math_ldexp(x, i)
  end

  # C: mrbgems/mruby-math/src/math.c math_hypot
  def self.hypot(x, y)
    __fpga_float_value(__fpga_libm_hypot(__fpga_as_float(x), __fpga_as_float(y))) # mrb_get_args の ff
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_hypot
  def hypot(x, y)
    __fpga_float_value(__fpga_libm_hypot(__fpga_as_float(x), __fpga_as_float(y))) # mrb_get_args の ff
  end

  # C: mrbgems/mruby-math/src/math.c math_erf
  def self.erf(x)
    __fpga_float_value(__fpga_libm_erf(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_erf
  def erf(x)
    __fpga_float_value(__fpga_libm_erf(__fpga_as_float(x)))
  end

  # C: mrbgems/mruby-math/src/math.c math_erfc
  def self.erfc(x)
    __fpga_float_value(__fpga_libm_erfc(__fpga_as_float(x)))
  end

  # mrb_define_module_function_id のインスタンスの側 (private)
  # C: mrbgems/mruby-math/src/math.c math_erfc
  def erfc(x)
    __fpga_float_value(__fpga_libm_erfc(__fpga_as_float(x)))
  end
end
