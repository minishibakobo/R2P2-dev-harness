# 測る相手の C の VM (上流の PicoRuby)。vendor/picoruby の写しで lib/picoruby/build.rb の -Os を -O3 に変え、MRUBY_CONFIG に渡す
MRuby::Build.new do |conf|
  conf.toolchain :gcc
  conf.cc.defines << "PICORB_PLATFORM_POSIX" << "MRB_TICK_UNIT=4" << "MRB_TIMESLICE_TICK_COUNT=3" << "MRB_INT64" << "MRB_NO_BOXING" << "MRB_UTF8_STRING" << "HEAP_SIZE=8000000"
  conf.picoruby
  conf.gembox "minimum"
  conf.gembox "core"
  %w[mruby-string-ext mruby-array-ext mruby-enum-ext mruby-numeric-ext mruby-range-ext mruby-kernel-ext mruby-math].each { |g| conf.gem core: "picoruby-mruby/lib/mruby/mrbgems/#{g}" if Dir.exist?("#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/#{g}") }
  conf.gem core: "picoruby-bin-picoruby"
end
