# 遊べるエミュレーターの本体 (Ruby コード、Spinel → C → wasm。tools/fpga/v2/emu_build.rb が作る)。機械は参照 (ref.rb) そのもの。
# 起動を済ませた状態を /s から読み、/s/prog (.mrb) があれば置き、emu.c から 1 frame ずつ呼ばれる。
# 起きたことは 1 行ずつ stdout に: pin / lcd / psg (docs/spec.md の比べ方の行)、out (出力のバイトを , で並べた物)、end、error
require_relative "ref"
require_relative "ref_state"

module FpgaV2
  class Ref
    # 板の時刻が ms になるまで走る。budget は命令の数の上限。例外を受ける所 (Emulator#frame) と分ける: setjmp のある C の関数の中の loop は、
    # wasm では呼び出しごとに JS を通って遅い
    def advance(ms, budget)
      limit = @steps + budget
      step while board.ms < ms && @steps < limit
      nil
    end
  end

  class Emulator
    BUTTONS = 9 # pin 0〜8 (A B SEL START UP DOWN LEFT RIGHT MENU)

    def initialize(dir)
      @ref = Ref.new(File.binread(File.join(dir, "mem")))
      @ref.load_state(dir)
      @ref.max = 1 << 62
      prog = File.join(dir, "prog")
      @ref.programs = [File.binread(prog)] if File.file?(prog)
      @buttons = -1
      @printed = @ref.console.bytesize
      @over = false
    end

    def ms = @ref.board.ms
    def over? = @over

    # ボタン (bit n が pin n、-1 なら駆動しない) を当て、板の時刻 ms まで、多くて budget 命令走る。走った命令の数を返す
    def frame(ms, buttons, budget)
      return 0 if @over

      before = @ref.steps
      begin
        press(buttons)
        @ref.advance(ms, budget)
      rescue Ref::Halt
        finish("end")
      rescue StandardError => e
        finish("error #{e.class}: #{e.message}")
      end
      report
      @ref.steps - before
    end

    def press(buttons)
      return if buttons == @buttons || buttons.negative?

      board = @ref.board
      BUTTONS.times { |pin| board.press(pin, (buttons >> pin) & 1, board.ms) if @buttons.negative? || (((buttons ^ @buttons) >> pin) & 1) == 1 }
      @buttons = buttons
      nil
    end

    def finish(line)
      @over = true
      report
      puts line
    end

    def report
      @ref.board.log.each { |e| puts Board.line(e) }
      @ref.board.log.clear
      console = @ref.console
      return if console.bytesize == @printed

      puts "out #{console.byteslice(@printed, console.bytesize - @printed).to_s.bytes.join(',')}"
      @printed = console.bytesize
      nil
    end
  end
end

EMU = FpgaV2::Emulator.new("/s")
def emu_frame(ms, buttons, budget) = EMU.frame(ms, buttons, budget)
def emu_ms = EMU.ms
def emu_over = EMU.over? ? 1 : 0
puts "ready #{emu_frame(0, -1, 0)} #{emu_ms} #{emu_over}"
