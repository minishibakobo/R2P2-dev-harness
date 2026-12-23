# ref の検査 (Ruby コード): task と fiber の context で、フレームを積んで余りを確かめるたびに stack と ci の並びを必ず新しい所へ移し、
# 古い所を壊す (D140)。firmware が、Ruby を呼んだ後も古い ci や stack の番地を使っていれば、壊れた値を読んで host と違う結果になる。
# 使い方は ref.extend(FpgaV2::StackMove) (走らせる前)。動かす道は、足りない時と同じ罠 __fpga_op_stack_extend と primitive __fpga_ctx_move。
# ref.rb と同じく Spinel でも compile する (ref_native.rb)
require_relative "ref_consts"

module FpgaV2
  module StackMove
    include Layout

    def moves = @moves.to_i # 移した数 (足りずに伸ばした分は数えない)

    def extend_ctx(room, resume, above:)
      return true if super
      return false if @ctx == r32(At::ROOT_C)
      return false unless resume.kind == :enter # ほかは同じ命令をやり直すので、いつも移すと終わらない

      @moves = moves + 1
      @move_only = true
      @pc_next = 0
      values = (@stend - @stbase) / VALUE + 1
      frames = (@ciend - r32(@ctx + CTX_CIBASE)) / CI_SIZE + 1
      trap_call("__fpga_op_stack_extend", [int(@ctx), int(values), int(frames)], resume: resume, at: above)
      true
    end

    def ctx_move(stbase, stend, cibase, ciend)
      old_st = @stbase
      st_size = @stend - @stbase
      old_ci = r32(@ctx + CTX_CIBASE)
      ci_size = @ciend - old_ci
      if @move_only # 大きさの欄は元のまま (確保した所は大きい)。伸ばし続けて記憶を使い切らない
        stend = stbase + st_size
        ciend = cibase + ci_size
        @move_only = false
      end
      super(stbase, stend, cibase, ciend)
      break_old(old_st, st_size) if old_st != stbase
      break_old(old_ci, ci_size) if old_ci != cibase
      nil
    end

    def break_old(at, size) = @m.clear(0xA5, at, size)

    # native の process との受け渡し (ref_state.rb)
    def dump_check(out)
      out << "stack_move #{moves} #{@move_only ? 1 : 0}"
      nil
    end

    def load_check(name, v)
      return super unless name == "stack_move"

      @moves = v[0].to_i
      @move_only = v[1] == 1
      nil
    end
  end
end
