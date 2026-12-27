desc "Put vendor/picoruby at the commit of picoruby.lock, with firmware-patches/ applied"
task :setup do
  puts "vendor/picoruby is now at #{PicorubyLock::SHA}" if PicorubyLock.checkout(PICORUBY_SRC)
end

desc "Remove every build output (vendor/ stays)"
task :clean do
  FileUtils.rm_rf BUILD_DIR
  remove_picoruby_build(PICORUBY_SRC)
end
