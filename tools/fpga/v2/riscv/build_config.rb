# 比べる相手: 上流の PicoRuby を riscv64 の C のまま (rake で setup.sh が使う)。same は v2 と同じ値の形 (MRB_NO_BOXING)、fast は 1 語に詰めた形 (MRB_WORD_BOXING)
MRuby::Build.new do |conf|
  conf.toolchain :gcc
  conf.cc.defines << "PICORB_PLATFORM_POSIX" << "MRB_TICK_UNIT=4" << "MRB_TIMESLICE_TICK_COUNT=3" << "MRB_INT64" << "MRB_NO_BOXING" << "MRB_UTF8_STRING"
  conf.picoruby
  conf.gembox "minimum"
  conf.gembox "core"
end
%w[same fast].each do |k|
  MRuby::CrossBuild.new("rv-#{k}") do |conf|
    conf.toolchain :gcc
    conf.ports :posix
    conf.cc.command = "riscv64-linux-gnu-gcc"
    conf.linker.command = "riscv64-linux-gnu-gcc"
    conf.archiver.command = "riscv64-linux-gnu-ar"
    conf.linker.flags << "-static"
    conf.cc.flags << "-O2" << "-fno-strict-aliasing"
    conf.cc.defines << "PICORB_PLATFORM_POSIX" << "MRB_TICK_UNIT=4" << "MRB_TIMESLICE_TICK_COUNT=3" << "MRB_INT64" << "MRB_UTF8_STRING" << "HEAP_SIZE=8000000"
    conf.cc.defines << (k == "same" ? "MRB_NO_BOXING" : "MRB_WORD_BOXING")
    conf.picoruby
    conf.gembox "minimum"
    conf.gembox "core"
    %w[mruby-string-ext mruby-array-ext mruby-enum-ext mruby-numeric-ext mruby-range-ext mruby-kernel-ext mruby-math].each { |g| conf.gem core: "picoruby-mruby/lib/mruby/mrbgems/#{g}" if Dir.exist?("#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/#{g}") }
    conf.gem core: "picoruby-bin-picoruby"
  end
end
