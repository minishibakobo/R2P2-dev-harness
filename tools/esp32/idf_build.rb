# ESP32-S3 の firmware を build する手順。板 (rakelib/esp32.rake) と QEMU (qemu_build.rb) が使う。rake の sh を使う。
require_relative "pins"
require_relative "sdkconfig"

# QEMU の firmware (rakelib/esp32_qemu.rake) と同じ版の組を dir に置く
def esp32_checkout(dir)
  slot = File.join(dir, Esp32Pins::PICORUBY_SLOT)
  PinnedCheckout.ensure!(**Esp32Pins::R2P2.to_h, dir: dir)
  PinnedCheckout.ensure!(**Esp32Pins::LITTLEFS.to_h, dir: File.join(dir, Esp32Pins::LITTLEFS_SLOT))
  # container の中では、ESP32_PICORUBY の tree が slot に重なっていることがある (rakelib/container.rake)
  if PinnedCheckout.foreign?(slot)
    puts "[esp32] PicoRuby under test: #{PinnedCheckout.head(slot)} (not picoruby.lock)"
  else
    PicorubyLock.checkout(slot)
  end
  Esp32Pins.check_idf!(File.read(File.join(dir, "docker", "Dockerfile")))
end

# firmware の build が main_task.rb を compile する <picoruby>/bin/mrbc。先に作らないと build が途中で止まる。
# libmruby.a は compiler や source が変わっても作り直されないので、前の物を捨てる
def esp32_prepare_picoruby(picoruby, env)
  FileUtils.rm_rf(%w[esp32-picoruby host mrbc prism].map { |name| File.join(picoruby, "build", name) })
  sh env.merge("MRUBY_CONFIG" => "mrbc", "LC_ALL" => "C.UTF-8"), RbConfig.ruby, "-S", "rake", "-C", picoruby
end

# build_dir ごとに sdkconfig を分けて build する。set-target は build_dir を初めから作り直す
def esp32_idf_build(env, dir, build_dir, defaults, sdkconfig: "#{build_dir}/sdkconfig")
  base = ["idf.py", "-B", build_dir]
  sh env, *base, "-D", "SDKCONFIG_DEFAULTS=#{defaults}", "-D", "SDKCONFIG=#{sdkconfig}", "-D", "PICORB_VM=mruby", "set-target", Esp32Sdkconfig::TARGET, chdir: dir
  sh env, *base, "build", chdir: dir
end

# flash 全体の image を to に作る。storage.bin には、板が初めての起動で書く /bin などを先に入れておく (rake storage_image)
def esp32_merge_flash(env, dir, build_dir, to)
  sh env, "python", "-m", "esptool", "--chip", "esp32s3", "merge_bin", "-o", to, "--fill-flash-size", "4MB", "@flash_args", chdir: File.join(dir, build_dir)
end
