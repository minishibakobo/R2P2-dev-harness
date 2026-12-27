# 群れを走らせる見本 (Ruby コード、CRuby)。決まりは flock.rb の頭。ここでは普通の物から列に写すが、VM の中では、初めから列で持つ
require "fiddle"
require "tmpdir"
require_relative "flock"

class Herd
  INT = Rb2Msl::MIN..Rb2Msl::MAX
  attr_reader :made, :run, :redone # redone: 元のブロックでやり直した数

  def initialize(source, klass, at: 0)
    @made = Flock.compile(source, klass, at: at)
    dir = Dir.mktmpdir("herd")
    File.write("#{dir}/h.c", @made.c)
    system("cc", "-O3", "-march=native", "-ffp-contract=off", "-w", "-shared", "-fPIC", "-o", "#{dir}/h.so", "#{dir}/h.c") || raise("cc failed")
    @lib = Fiddle.dlopen("#{dir}/h.so")
    ptrs = [Fiddle::TYPE_VOIDP] * (@made.fields.size + @made.written.size + 2)
    @run = Fiddle::Function.new(@lib["#{@made.name}_run"], ptrs + [Fiddle::TYPE_INT, Fiddle::TYPE_INT], Fiddle::TYPE_VOID)
  end

  # 列だけの計算 (cols: 欄ごとの 64 bit の並び)。[新しい列, 印]
  def columns(cols, n, outer = [])
    news = @made.written.map { "\0".b * (n * 8) }
    trap = "\0".b * n
    @run.call(*cols, *news, trap, outer.pack("q*") + "\0" * 8, 0, n)
    [news, trap]
  end

  # objs.each(&block) と同じ事を、群れとして。block は元のブロック、outer は外の変数の値 (made.outer の順)
  def each(objs, outer = [], &block)
    klass = objs[0].class
    ok = objs.all? { |o| o.instance_of?(klass) && !o.frozen? } && objs.uniq(&:object_id).size == objs.size && outer.all? { |x| x.is_a?(Integer) && INT.cover?(x) }
    return objs.each(&block) unless ok # 群れとして扱えない: 1 個ずつ

    vars = @made.fields.map { |f| :"@#{f}" }
    odd = {}
    cols = vars.map { |v| objs.each_with_index.map { |o, i| (x = o.instance_variable_get(v)).is_a?(Integer) && INT.cover?(x) ? x : (odd[i] = true) && 0 }.pack("q*") }
    news, trap = columns(cols, objs.size, outer)
    news = news.map { |c| c.unpack("q*") }
    out = @made.written.map { |f| :"@#{f}" }
    @redone = 0
    objs.each_with_index do |o, i|
      if odd[i] || trap.getbyte(i) != 0
        @redone += 1
        block.call(o) # 例外なら、ここで抜ける: 後ろはまだ確定していない
      else out.each_with_index { |v, k| o.instance_variable_set(v, news[k][i]) }
      end
    end
  end
end
