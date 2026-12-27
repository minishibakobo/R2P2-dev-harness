# マイクロ命令の手順の流れと、値の生き死に (Ruby コード)
# 状態は [行, 戻り先 1, 戻り先 2]。戻り先は 2 段しか無いので、呼ばれた所ごとに分けても数は少なく、「戻り」の行き先がいつも 1 つに決まる
require_relative "../fpga/v2/core_sim"

module VmGen
  class Flow
    U = FpgaV2::Ucode
    NAMES = { a: U::REGS + U::SRCS, b: U::REGS + U::SRCS, dst: U::REGS, op: U::OPS, mem: U::MEMS, val: U::VALS, vsel: U::VSELS, unit: U::UNITS, seq: U::SEQS, cond: U::CONDS }.freeze
    # C の側の値の名前と型
    VARS = (U::REGS - [:z]).to_h { |r| [:"r_#{r}", "uint64_t"] }.merge(
      %i[m xp yp int_q].to_h { |v| [v, "uint64_t"] }, %i[xt yt opa opb opc opnum pc0 pcn fpc count int_err mc_row mc_cls mc_sym pt_num pt_hit fw].to_h { |v| [v, "uint32_t"] }
    ).freeze
    MC = %i[mc_row mc_cls mc_sym].freeze
    SRC = { mem: %i[m], meml: %i[m], memh: %i[m], a16: %i[opa], b16: %i[opb], b4: %i[opb], cn: %i[opc], sb: %i[opb], sa: %i[opa], sbc: %i[opb opc], mc_val: %i[mc_row], mc_proc: %i[mc_row], mc_found: %i[mc_row],
            k: [], imm: [], img: [], z: [] }.freeze
    COND = { mcmiss: MC, mcodd: MC, fw: %i[fw], nfw: %i[fw], badint: %i[xt yt fw], xbadint: %i[xt fw], badadd: %i[xt yt fw], xbadadd: %i[xt fw], int_err: %i[int_err], cbig: %i[opc], prim: %i[pt_hit], look: %i[fw r_ctx], more: %i[count],
             xfalsy: %i[xt], xtruthy: %i[xt], xnil: %i[xt], xnnil: %i[xt], xobj: %i[xt], xnobj: %i[xt] }.freeze
    VSEL = { a: %i[r_base opa], a1: %i[r_base opa], a2: %i[r_base opa], b: %i[r_base opb], b1: %i[r_base opb], n1: %i[r_base opa opc], self: %i[r_base], alu: [] }.freeze
    VAL = { rdx: [[], %i[xt xp]], rdy: [[], %i[yt yp]], wrx: [%i[xt xp], []], wry: [%i[yt yp], []], wrg: [%i[xp], []], wrt: [[], []], wrb: [[], []] }.freeze
    UNIT = { setpc: [[], %i[fpc]], mc_look: [%i[r_sym], MC], mc_fill: [MC, []], mc_clear_id: [[], []], int: [%i[xp yp], %i[int_err int_q]], setfw: [%i[r_heap], %i[fw]], err: [%i[opnum pc0], []], setx: [[], %i[xt xp]],
             pt_look: [[], %i[pt_num pt_hit]], count: [[], %i[count]], take: [%i[fpc], %i[pc0 pcn opnum opa opb opc fpc]] }.freeze
    AT_NEXT = %i[fpc fw r_ci].freeze     # 次の命令へ進む所が読む
    LIVE_AT_ENTRY = %i[pc0 pcn opnum opa opb opc fpc].freeze # 命令の配りが書く

    attr_reader :m, :rows
    # C にした firmware のメソッド (nruby.rb) を試す所: メソッドが見つかって、枠を積む前。cache に当たった速い道と、外れて引き直した道と、罠
    NATIVE_USES = { call_fast: %i[mc_row opa opc r_base fw r_ctx r_ai], call_proc: %i[r_w r_n r_fcall r_dst r_resumed r_ret_pc r_link fw r_ctx r_ai],
                    trap_go: %i[r_w r_n r_t0 r_t4 r_fcall r_ret_pc r_base r_ci fw r_ctx r_ai] }.freeze
    # 戻る枠の env を閉じてから戻る所 (c.rb の close_env)
    CLOSE_USES = %i[pcn xt xp r_ci r_irep r_proc r_ctx r_base].freeze
    def close_at = @close_at ||= m.labels.fetch(:return_trap)
    def native_at = @native_at ||= NATIVE_USES.keys.to_h { |l| [m.labels.fetch(l), l] }
    def initialize(ucode = FpgaV2::CoreSim.ucode, prims = FpgaV2::Image::PRIMS)
      @m = ucode
      @prims = ucode.prims(prims)
      @rows = ucode.code.map do |i|
        f = i.fields.transform_values { |v| v.is_a?(Symbol) ? ucode.labels.fetch(v) : v }.to_h { |k, v| [k, NAMES.key?(k) ? NAMES[k][v] : v] }
        { a: :z, b: :z, dst: :z, op: :mov, mem: :none, val: :none, vsel: :a, unit: :none, seq: :next, cond: :always, vtag: 0, imm: 0 }.merge(f)
      end
    end

    def entries = @entries ||= m.dispatch.uniq
    def prims = @prims
    def tag_cond?(f) = f[:cond].to_s.start_with?("x") && !%i[xbadint xbadadd].include?(f[:cond])

    # 次の状態。[:next か nil (次の mruby の命令へ), [状態...]]
    def after((i, r1, r2))
      f = @rows[i]
      fall = [i + 1, r1, r2]
      return [:next, [[m.labels.fetch(:jumped), r1, r2], *step(i, r1, r2)[1]]] if native_at.key?(i)
      return [nil, [[m.labels.fetch(:ret_pop), r1, r2], *step(i, r1, r2)[1]]] if i == close_at

      step(i, r1, r2)
    end

    def step(i, r1, r2)
      f = @rows[i]
      fall = [i + 1, r1, r2]
      always = %i[always nocard].include?(f[:cond])
      return [nil, []] if %i[halt err back fill].include?(f[:unit])

      case f[:seq]
      when :next then [nil, [fall]]
      when :done then [:next, []]
      when :jmpd then [:next, [[f[:target], r1, r2]]]
      when :jmp, :jmpq then [nil, [[f[:target], r1, r2], *([fall] unless always)]]
      when :call then [nil, [[f[:target], i + 1, r1], *([fall] unless always)]]
      when :ret then [nil, [*([[r1, r2, r2]] if r1), *([fall] unless always)]]
      when :table then [nil, [*@prims.uniq.map { |e| [e, r1, r2] }, *([fall] unless always)]]
      end
    end

    # [読む, 必ず書く]
    def use_def(i)
      (@ud ||= {})[i] ||= begin
        f = @rows[i]
        use = [f[:a], f[:b]].flat_map { |s| SRC[s] || (U::REGS.include?(s) ? [:"r_#{s}"] : [s]) }
        kill = []
        use += COND.fetch(f[:cond], []) if f[:seq] != :next || f[:val] == :wrb || f[:cond] == :more
        use += NATIVE_USES.fetch(native_at[i]) if native_at.key?(i)
        use += CLOSE_USES if i == close_at
        use << :r_ci if %i[ldc ldc8 ldc32 stc stc32].include?(f[:mem])
        kill << :m if f[:mem].to_s.start_with?("ld") && !(f[:seq] == :jmp && tag_cond?(f))
        if f[:val] != :none
          use += VSEL.fetch(f[:vsel]) + VAL.fetch(f[:val])[0]
          kill += VAL.fetch(f[:val])[1]
        end
        u, d = UNIT.fetch(f[:unit], [[], []])
        use += u
        kill += d unless f[:unit] == :setpc && f[:seq] == :jmpq
        kill << :"r_#{f[:dst]}" unless f[:dst] == :z
        [use.uniq & VARS.keys, kill.uniq]
      end
    end

    # 状態ごとの、その行の手前で生きている値
    def live
      @live ||= begin
        roots = [0, m.labels.fetch(:irq), *entries].uniq.map { |e| [e, nil, nil] }
        seen = {}
        work = roots.dup
        work.each { |s| seen[s] = after(s) }
        until work.empty?
          after(work.pop)[1].each { |t| (seen[t] = true; work << t) unless seen.key?(t) }
        end
        before = Hash.new { |h, k| h[k] = [] }
        seen.each_key { |s| after(s)[1].each { |t| before[t] << s } }
        bit = VARS.keys.each_with_index.to_h { |v, i| [v, 1 << i] }
        mask = ->(vs) { vs.sum { |v| bit.fetch(v) } }
        ud = Hash.new { |h, i| h[i] = use_def(i).map { |vs| mask[vs & VARS.keys] } }
        live = Hash.new(0)
        at_entry = 0
        loop do
          work = seen.keys
          until work.empty?
            s = work.pop
            nxt, to = after(s)
            out = to.reduce(0) { |x, t| x | live[t] } | (nxt ? at_entry | mask[AT_NEXT] : 0)
            use, kill = ud[s[0]]
            now = use | (out & ~kill)
            next if now == live[s]
            live[s] = now
            work.concat(before[s])
          end
          e = roots[1..].reduce(0) { |x, s| x | live[s] } & ~mask[LIVE_AT_ENTRY]
          break if e == at_entry
          at_entry = e
        end
        @kept = VARS.keys.select { |v| (at_entry | mask[AT_NEXT]) & bit[v] != 0 }
        seen.keys.to_h { |s| [s, VARS.keys.select { |v| live[s] & bit[v] != 0 }] }
      end
    end

    # 命令の境目をまたいで生きている値
    def kept = (live; @kept)
  end
end
if $PROGRAM_NAME == __FILE__
  f = VmGen::Flow.new
  puts "rows #{f.rows.size} states #{f.live.size}", "kept #{f.kept.join(' ')}"
end
