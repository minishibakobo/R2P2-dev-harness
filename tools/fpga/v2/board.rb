# v2 の板のモデル (Ruby コード、計画 S7-1: docs/superpowers/plans/2026-09-28-fpga-v2-s7-gems.md)。
# ref の mmio (layout.rb の MMIO_*) を受ける GPIO とタイマーと tick の割り込み、画面の文字の表と音源への書き込み。host の fpga の VM は同じモデルを
# firmware-patches/posix-board-{clock,gpio,psg}.patch と fpga/gems/picoruby-lcd で持つ (両方を変える時は一緒に)。
#
# - 時刻は tick (TASK_TICK_UNIT ms) の数。WFI の書き込み (全 task が待つ時) と、走った mruby の命令 INSNS_PER_TICK 個ごとに 1 tick 進む (D100)
# - ピンの値が変わった時と、画面と音源に書いた時に、列 (log) に [種類 (LOG_*), 時刻 ms, 3 つの数] を足す
# - ボタン (外からの駆動) は stim ([時刻 ms, pin, 値] の時刻の順の並び) で渡すか、press で今変える
# - 上限 (until_ms) を超える tick へ進む所で Ref::Halt を上げて止める
require_relative "layout"

module FpgaV2
  class Board
    include Layout
    class Error < StandardError; end

    # LED のピン (V4 で PERIDOT-Air の USER_LED[0] (PIN_105) に当てる。それまでは I/O 0〜27 の次)
    LED_PIN = 28
    MASK = (1 << GPIO_PINS) - 1
    # 走る bytecode の時間: 16 命令で 1µs (posix-board-clock.patch の BOARD_INSNS_PER_US と同じ)
    INSNS_PER_US = 16
    INSNS_PER_TICK = INSNS_PER_US * 1000 * TASK_TICK_UNIT

    # 列の種類と、比べ方の行 (docs/spec.md の番地の表の下) の形
    LOG_PIN = 0
    LOG_LCD = 1
    LOG_PSG_INIT = 2
    LOG_PSG_REG = 3
    LOG_PSG_MUTE = 4

    attr_reader :log, :ticks

    def initialize(until_ms: nil, stim: [])
      @until_ms = until_ms
      @out = 0
      @dir = 0
      @pull_up = 0
      @pull_down = 0
      @ticks = 0
      @irq = 0
      @drive = 0
      @level = 0
      @log = []
      @rng = 2_463_534_242
      @stim = [[0, 0, 0]] # 要素の形を決める 1 行 (使わない)。@stim_next は 1 から
      stim.each { |e| @stim << [e[0].to_i, e[1].to_i, e[2].to_i] }
      @stim_next = 1
      apply_stim(0)
    end

    def ms = @ticks * TASK_TICK_UNIT

    # ピンの値: 出力は latch、入力は外から駆動されていればその値、でなければ pull down の時 0、ほかは 1 (D101)
    def levels = ((@dir & @out) | (~@dir & ((@drive & @level) | (~@drive & ~@pull_down)))) & MASK

    # 列の 1 つを比べ方の行に (docs/spec.md の「Chromatic の装置の番地」)
    def self.line(e)
      at = e[1]
      a = e[2]
      b = e[3]
      case e[0]
      when LOG_PIN then "pin #{at} #{a} #{b}"
      when LOG_LCD then "lcd #{at} #{a} #{b} #{e[4]}"
      when LOG_PSG_INIT then "psg #{at} init #{a} #{b}"
      when LOG_PSG_REG then "psg #{at} reg #{a} #{b}"
      else "psg #{at} mute #{a} #{b}"
      end
    end

    # ピンの変化だけの列 [時刻 ms, pin, 値]
    def events = @log.select { |e| e[0] == LOG_PIN }.map { |e| [e[1], e[2], e[3]] }

    # ピン pin を外から v に駆動する (at は列に書く時刻)
    def press(pin, v, at)
      before = levels
      bit = 1 << pin
      @drive |= bit
      @level = v.zero? ? @level & ~bit : @level | bit
      log_pins(before, at)
      nil
    end

    # 時刻 ms までの stim を効かせる
    def apply_stim(ms)
      while @stim_next < @stim.length && @stim[@stim_next][0] <= ms
        e = @stim[@stim_next]
        press(e[1], e[2], e[0])
        @stim_next += 1
      end
      nil
    end

    def ld32(a)
      case a
      when MMIO_GPIO_OUT then @out
      when MMIO_GPIO_DIR then @dir
      when MMIO_GPIO_IN then levels
      when MMIO_GPIO_PULL_UP then @pull_up
      when MMIO_GPIO_PULL_DOWN then @pull_down
      when MMIO_TIMER_TICKS then @ticks & 0xFFFF_FFFF
      when MMIO_IRQ then @irq
      when MMIO_RNG then rng
      else raise Error, format("mmio read of 0x%08x", a)
      end
    end

    def st32(a, v)
      v &= 0xFFFF_FFFF
      case a
      when MMIO_GPIO_OUT then pins { @out = v & MASK }
      when MMIO_GPIO_DIR then pins { @dir = v & MASK }
      when MMIO_GPIO_PULL_UP then pins { @pull_up = v & MASK }
      when MMIO_GPIO_PULL_DOWN then pins { @pull_down = v & MASK }
      when MMIO_WFI then tick
      when MMIO_IRQ then @irq &= ~v
      when MMIO_LCD_PUT then @log << [LOG_LCD, ms, v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF]
      when MMIO_PSG_SELECT then @log << [LOG_PSG_INIT, ms, v & 0xFF, (v >> 8) & 0xFF, 0]
      when MMIO_PSG_REG then @log << [LOG_PSG_REG, ms, v & 0xFF, (v >> 8) & 0xFF, 0]
      when MMIO_PSG_MUTE then @log << [LOG_PSG_MUTE, ms, v & 0xFF, (v >> 8) & 0xFF, 0]
      else raise Error, format("mmio write of 0x%08x", a)
      end
    end

    # 次の tick まで時刻を進め、tick の割り込みを立てる: 割り込みを待つ時 (WFI) と、命令が INSNS_PER_TICK 個走った時 (Ref#clock)
    def tick
      limit = @until_ms
      if limit && (@ticks + 1) * TASK_TICK_UNIT > limit
        apply_stim(limit)
        raise Ref::Halt
      end

      @ticks += 1
      apply_stim(ms)
      @irq |= MMIO_IRQ_TICK
    end

    private

    # 乱数の装置 (D161): 読むたびに xorshift32 (Marsaglia の 13、17、5) の次の値。種は決まっているので ref は毎回同じ列
    def rng
      x = @rng
      x ^= (x << 13) & 0xFFFF_FFFF
      x ^= x >> 17
      x ^= (x << 5) & 0xFFFF_FFFF
      @rng = x
    end

    def pins
      before = levels
      yield
      log_pins(before, ms)
    end

    def log_pins(before, at)
      after = levels
      GPIO_PINS.times { |pin| @log << [LOG_PIN, at, pin, (after >> pin) & 1, 0] if ((before ^ after) >> pin).allbits?(1) }
      nil
    end
  end
end
