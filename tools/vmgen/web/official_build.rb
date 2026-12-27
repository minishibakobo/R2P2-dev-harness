# 公式の VM (手を入れていない PicoRuby) を wasm の library にする build の設定。整数 64 bit、箱に入れない値 (host の build と同じ)。使い方は versus.rb の頭
MRuby::CrossBuild.new("vmwasm") do |conf|
  conf.toolchain :clang
  conf.ports :posix
  conf.cc.defines << "PICORB_PLATFORM_POSIX" << "PICORB_PLATFORM_WASM" << "MRB_TICK_UNIT=4" << "MRB_TIMESLICE_TICK_COUNT=3" << "MRB_INT64" << "MRB_NO_BOXING" << "MRB_UTF8_STRING" << "MRB_STR_LENGTH_MAX=0" << "MRB_METHOD_CACHE_SIZE=1024" << "MRB_SYMBOL_MAX=0" << "MRB_ARY_LENGTH_MAX=0"
  conf.cc.command = 'emcc'
  conf.linker.command = 'emcc'
  conf.archiver.command = 'emar'
  conf.cc.flags << "-O3" << "-fwasm-exceptions" << "-sSUPPORT_LONGJMP=wasm"
  conf.picoruby(alloc_estalloc: false)
  conf.gem core: 'mruby-compiler'
  conf.gem core: 'picoruby-mruby'
  %w[mruby-string-ext mruby-array-ext mruby-enum-ext mruby-numeric-ext mruby-range-ext mruby-kernel-ext mruby-math mruby-fiber].each { |g| conf.gem core: "picoruby-mruby/lib/mruby/mrbgems/#{g}" if Dir.exist?("#{MRUBY_ROOT}/mrbgems/picoruby-mruby/lib/mruby/mrbgems/#{g}") }
  conf.gem File.expand_path("official", __dir__)
end
