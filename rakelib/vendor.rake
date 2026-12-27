desc "Put vendor/picoruby at the commit of picoruby.lock, with firmware-patches/ applied"
task :setup do
  next unless PicorubyLock.checkout(PICORUBY_SRC)

  puts "vendor/picoruby is now at #{PicorubyLock::SHA}"
  # mruby の compile rule は .c の mtime しか見ないので、取り直した木では前の .o を使い回させない
  Rake::Task[:clean].invoke
end

desc "Remove every build output (vendor/ stays)"
task :clean do
  FileUtils.rm_rf BUILD_DIR
  remove_picoruby_build(PICORUBY_SRC)
end
