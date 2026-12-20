require "open3"
require "tmpdir"

# Chromatic の testbench を Verilator で build する時の警告の flag。
# testbench は宣言の初期値と手続きの代入を併せて使うので、PROCASSINIT (Verilator 5.028 ごろから) を黙らせる。
# それより古い Verilator (cloud の apt の 5.020) は知らない警告の名前を error にするので、知っている時だけ渡す
module ChromaticVerilator
  module_function

  def flags
    @flags ||= Dir.mktmpdir do |d|
      src = File.join(d, "t.sv")
      File.write(src, "module t; endmodule\n")
      _out, st = Open3.capture2e("verilator", "--lint-only", "-Wno-PROCASSINIT", src)
      st.success? ? ["-Wno-PROCASSINIT"] : []
    end
  end
end
