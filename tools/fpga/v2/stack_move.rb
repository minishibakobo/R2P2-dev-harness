# ref の検査 (Ruby コード): task と fiber の context で、フレームを積んで余りを確かめるたびに stack と ci の並びを必ず新しい所へ移し、
# 古い所を壊す (D140)。firmware が、Ruby を呼んだ後も古い ci や stack の番地を使っていれば、壊れた値を読んで host と違う結果になる。
# 使い方は ref.extend(FpgaV2::StackMove) (走らせる前)。動かす道は、足りない時と同じ罠 __fpga_op_stack_extend と primitive __fpga_ctx_move
module FpgaV2
  module StackMove
    include Layout
    attr_reader :moves # 移した数 (足りずに伸ばした分は数えない)

    def extend_ctx(room, resume, above:)
      return true if super
      return false if @ctx == r32(Ref::ROOT_C_AT)
      return false unless resume[0] == :enter # ほかは同じ命令をやり直すので、いつも移すと終わらない

      @moves = (@moves || 0) + 1
      @move_only = true
      @pc_next = 0
      values = (@stend - @stbase) / VALUE + 1
      frames = (@ciend - r32(@ctx + CTX_CIBASE)) / CI_SIZE + 1
      trap_call("__fpga_op_stack_extend", [int(@ctx), int(values), int(frames)], resume: resume, at: above)
      true
    end

    def ctx_move(stbase, stend, cibase, ciend)
      old = [[@stbase, @stend - @stbase, stbase], [r32(@ctx + CTX_CIBASE), @ciend - r32(@ctx + CTX_CIBASE), cibase]]
      if @move_only # 大きさの欄は元のまま (確保した所は大きい)。伸ばし続けて記憶を使い切らない
        stend = stbase + old[0][1]
        ciend = cibase + old[1][1]
        @move_only = false
      end
      r = super(stbase, stend, cibase, ciend)
      old.each { |at, size, to| put_bytes(at, "\xA5".b * size) if at != to }
      r
    end
  end
end
