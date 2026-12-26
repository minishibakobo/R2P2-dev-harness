# マイクロ命令の片付け (Ruby コード): 語を空ける。ucode.rb の build が、全部の手順を並べた後に 1 度だけ呼ぶ。記憶と mruby から見える結果は変えない。
#   飛び越し  何もせずに飛ぶだけの行を、来る側が飛び越す (1 cycle 減る)
#   縮め      番地を作る足し算と、その番地への読み書き。値を作る行と、それが 0 か負かを見て飛ぶ行。どちらも 1 行でできる (1 cycle 減る)
#   まとめ    する事も行き先も同じ行を 1 つにする。次の行へ進むだけの行は飛び先の欄が空いているので、そこへ書けば cycle は増えない
#   捨てる    どこからも来ない行を消す
# 条件つきの飛びと call の次の行は、隣にある必要がある (その行は、消さない)
module FpgaV2
  class Ushare
    FREE = %i[target seq cond].freeze

    def initialize(ucode)
      @u = ucode
      @code = ucode.code
      @seq = Ucode::SEQS.each_with_index.to_h
      @idle = Ucode.new.tap { |m| m.u(jmp: :x) }.code[0].fields.except(*FREE)
      @to = (0...@code.size).to_a # 代わりの行
      @gone = Array.new(@code.size, false)
      @code.each { |i| i.fields[:target] = @u.labels.fetch(i.fields[:target]) { |n| raise Ucode::Error, "no label #{n} (#{i.where})" } if i.fields[:target].is_a?(Symbol) }
    end

    def run(roots)
      skip_idle
      fold(roots)
      nil while merge
      drop_unreached(roots)
      pack
    end

    private

    def f(i) = @code[i].fields
    def at(i)
      i = @to[i] while @to[i] != i
      i
    end

    def always?(i) = f(i)[:cond].to_i.zero?
    def goes?(i) = f(i)[:seq] == @seq[:jmp] && always?(i)
    def next?(i) = f(i)[:seq] == @seq[:next]
    # 次の行へは進まない
    def ends?(i) = f(i)[:seq] == @seq[:done] || (always?(i) && f(i)[:seq] == @seq[:table]) || (always?(i) && f(i)[:seq] == @seq[:ret]) || goes?(i)
    def idle?(i) = goes?(i) && f(i).except(*FREE) == @idle && f(i)[:target] != i
    def go(i, to) = f(i).merge!(seq: @seq[:jmp], cond: 0, target: to)

    # 消してよい: 前の行が落ちて来ないか、代わりの行へ飛ぶように書き換えられる
    def loose?(i) = i.positive? && (@gone[i - 1] || ends?(i - 1) || next?(i - 1))
    def replace(i, by)
      go(i - 1, by) if !@gone[i - 1] && next?(i - 1)
      @to[i] = by
      @gone[i] = true
    end

    # 前の行が落ちて来るので消せない行も、飛んで来る側は飛び越せる
    def skip_idle
      @code.each_index { |i| f(i)[:target] = f(f(i)[:target])[:target] while f(i)[:target] && idle?(f(i)[:target]) }
      @code.each_index { |i| replace(i, at(f(i)[:target])) if idle?(i) && at(f(i)[:target]) != i && loose?(i) }
    end

    # --- 縮め。前の行からしか来ない行だけを見る
    TEMPS = (Ucode::REGS.index(:t0)..Ucode::REGS.index(:t7))
    IMM = Ucode::REGS.size + Ucode::SRCS.index(:imm)
    USES_IMM = Ucode::FIXED.map { |n| Ucode::REGS.size + Ucode::SRCS.index(n) }.freeze
    ADD = Ucode::OPS.index(:add)
    MOV = Ucode::OPS.index(:mov)
    LOADS = %i[ld8 ld16 ld32 ld64].map { |n| Ucode::MEMS.index(n) }.freeze
    STORES = %i[st8 st32 st64].map { |n| Ucode::MEMS.index(n) }.freeze
    SIGNS = %i[z nz neg nneg].map { |n| Ucode::CONDS.index(n) }.freeze
    ON_RESULT = Ucode::ON_RESULT.map { |n| Ucode::CONDS.index(n) }.freeze

    def fold(roots)
      joined = @code.each_index.filter_map { |i| f(i)[:target] unless @gone[i] || next?(i) }.to_h { |t| [at(t), true] }
      roots.each { |n| joined[at(@u.labels.fetch(n))] = true }
      after = live
      (0...@code.size - 1).reverse_each do |i|
        n = i + 1
        next if @gone[i] || @gone[n] || !next?(i) || joined[n]
        fold_address(i, n, after) || fold_test(i, n)
      end
    end

    # 計算だけの行 (記憶も値の口も使わない)
    def plain?(i) = f(i).values_at(:mem, :val, :unit).all? { |v| v.to_i.zero? }

    # d = a + b の後に、[d + imm] を読み書きするだけで、d はもう要らない
    def fold_address(i, n, after)
      g, h = f(i), f(n)
      d = g[:dst]
      load = LOADS.include?(h[:mem])
      return unless plain?(i) && g[:op] == ADD && TEMPS.cover?(d) && h[:a] == d && h[:b] != d && !after[n][d - TEMPS.first] && (load || STORES.include?(h[:mem]))
      return unless h[:dst].zero? && h[:val].to_i.zero? && h[:unit].to_i.zero? && !(h[:seq] != @seq[:next] && ON_RESULT.include?(h[:cond])) && !USES_IMM.include?(g[:a])
      if g[:b] == IMM && (load ? h[:b] == IMM : !USES_IMM.include?(h[:b]))
        sum = signed(g[:imm]) + signed(h[:imm])
        return unless sum.between?(-2048, 2047)
        h.merge!(a: g[:a], imm: sum & 0xFFF)
      elsif load && h[:b] == IMM && h[:imm].zero?
        h.merge!(a: g[:a], b: g[:b], imm: g[:imm])
      else return
      end
      drop_before(i, n)
    end

    # d = ... の後に、d が 0 か負かを見て飛ぶだけ
    def fold_test(i, n)
      g, h = f(i), f(n)
      return unless g[:dst].positive? && h[:a] == g[:dst] && h[:op] == MOV && h[:dst].zero? && plain?(n) && h[:seq] == @seq[:jmp] && SIGNS.include?(h[:cond]) && g[:unit].to_i.zero? && g[:val].to_i.zero?
      @code[n].fields = g.merge(h.slice(:target, :cond, :seq))
      drop_before(i, n)
    end

    # i の仕事を n に移した
    def drop_before(i, n)
      @to[i] = n
      @gone[i] = true
    end

    def signed(v) = v >= 2048 ? v - 4096 : v

    # 行ごとの、その後で読まれるかもしれない t0〜t7。手順から戻る所と表で飛ぶ所は、全部読まれると見る。次の命令へは渡らない
    def live
      use = @code.map { |c| TEMPS.map { |t| c.fields[:a] == t || c.fields[:b] == t } }
      all = [true] * TEMPS.size
      into = Array.new(@code.size + 1) { [false] * TEMPS.size }
      out = nil
      loop do
        was = into.dup
        out = @code.each_index.map do |i|
          s = f(i)[:seq]
          ways = []
          ways << all if [@seq[:ret], @seq[:table]].include?(s)
          ways << into[f(i)[:target]] if f(i)[:target] && !next?(i)
          ways << into[i + 1] unless ends?(i)
          ways << all if s == @seq[:call]
          ways.empty? ? [false] * TEMPS.size : ways.transpose.map(&:any?)
        end
        into = out.each_with_index.map { |o, i| o.each_with_index.map { |v, t| use[i][t] || (v && f(i)[:dst] != TEMPS.first + t) } } << all
        break if into == was
      end
      out
    end

    def same(i)
      work = f(i).except(*FREE)
      return [work, at(goes?(i) ? f(i)[:target] : i + 1)] if goes?(i) || (next?(i) && i + 1 < @code.size)
      [work, f(i)[:seq], f(i)[:cond], f(i)[:target] && at(f(i)[:target]), ends?(i) ? nil : at(i + 1)]
    end

    def merge
      seen = {}
      @code.each_index.reject { |i| @gone[i] }.count do |i|
        first = seen[key = same(i)]
        next (seen[key] = i) && false unless first
        away, stay = loose?(i) ? [i, first] : [first, i]
        next false unless loose?(away)
        replace(away, stay)
        seen[key] = stay
      end.positive?
    end

    def drop_unreached(roots)
      reached = {}
      todo = roots.map { |n| at(@u.labels.fetch(n)) } << 0
      until todo.empty?
        i = todo.pop
        next if reached[i]
        reached[i] = true
        todo << at(f(i)[:target]) if f(i)[:target] && !next?(i)
        todo << at(i + 1) unless ends?(i)
      end
      @code.each_index { |i| @gone[i] = true unless reached[i] }
    end

    def pack
      place = {}
      @code.each_index { |i| place[i] = place.size unless @gone[i] }
      @code.each_index { |i| f(i)[:target] = place.fetch(at(f(i)[:target])) if f(i)[:target] && !@gone[i] }
      @u.labels.transform_values! { |i| place[at(i)] }.compact!
      @code.replace(@code.each_index.reject { |i| @gone[i] }.map { |i| @code[i] })
    end
  end
end
