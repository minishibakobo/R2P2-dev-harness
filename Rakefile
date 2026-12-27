require "digest"
require "fileutils"
require "shellwords"
require_relative "tools/common/picoruby_lock"

# 文字の符号は UTF-8 (tools と test の file は日本語を含む)。cloud の container は LANG が無く、Ruby が US-ASCII で読んで
# test が落ちる。UTF-8 の locale が無い時だけ、この rake と子 (ruby、test) を UTF-8 にする
unless [ENV["LC_ALL"], ENV["LC_CTYPE"], ENV["LANG"]].compact.find { |v| !v.empty? }.to_s.match?(/utf-?8/i)
  ENV["LC_ALL"] = "C.UTF-8"
  Encoding.default_external = Encoding::UTF_8
end

HARNESS_ROOT = __dir__
VENDOR_DIR   = File.join(HARNESS_ROOT, "vendor")
PICORUBY_SRC = File.join(VENDOR_DIR, "picoruby")
BUILD_DIR    = File.join(HARNESS_ROOT, "build")

# ハーネスが持つ gem。build_config が gemdir: で指し、test:host がこの順で回す。
HARNESS_GEMS = Dir[File.join(HARNESS_ROOT, "gems", "*", "mrbgem.rake")].map { |path| File.basename(File.dirname(path)) }.sort.freeze

# vendor/picoruby の中で rake を回す。
#
# `rake` が PATH に無い環境 (rbenv の shim が効いていない CI など) でも通るように、使う ruby の隣の rake を path で叩く。
# upstream の r2p2 task は自分の中で裸の `rake` を呼ぶので、子の PATH の先頭にも rake の exe の dir を足す。
def vendor_rake(env, *args)
  rake = File.join(RbConfig::CONFIG["bindir"], "rake")
  path = [File.dirname(rake), ENV["PATH"]].compact.join(File::PATH_SEPARATOR)
  sh env.merge("PATH" => path), rake, *args, chdir: PICORUBY_SRC
end

# build/.gitignore は PicoRuby が追跡している file なので残す (glob は dotfile を拾わない)
def remove_picoruby_build(picoruby) = FileUtils.rm_rf(Dir[File.join(picoruby, "build", "*")])

desc "Everything that can be checked without a board"
task test: ["test:host", "test:examples"]

task default: [:test]
