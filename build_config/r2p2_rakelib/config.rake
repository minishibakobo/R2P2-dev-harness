# vendor/picoruby の rake に --rakelibdir で読ませる。upstream の r2p2 task は build_config の path を
# この method で決めるので、ハーネスの build_config を返す。
def r2p2_mruby_config(vm, board)
  raise "ハーネスの build_config は picoruby の pico2_w だけです (#{vm} #{board})" unless [vm, board] == %w[picoruby pico2_w]

  File.expand_path("../rp2040-pico2_w.rb", __dir__)
end
