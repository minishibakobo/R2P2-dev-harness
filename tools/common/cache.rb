# worktree や session をまたいで使い回す物の置き場所。どれも消してよい (次に取り直すか、作り直す)。
require "digest"
require "fileutils"

module Cache
  ROOT = File.join(Dir.home, ".cache", "r2p2-dev-harness")
  COMPILERS = %w[cc c++ gcc g++ arm-none-eabi-gcc arm-none-eabi-g++ xtensa-esp32s3-elf-gcc xtensa-esp32s3-elf-g++].freeze

  module_function

  def on_path(name, path = ENV["PATH"])
    path.to_s.split(File::PATH_SEPARATOR).map { |dir| File.join(dir, name) }.find { |file| File.file?(file) && File.executable?(file) }
  end

  # compiler の名前で ccache を呼ぶ PATH と設定。ccache が無ければ (Mac の host) 何も変えない。
  # ccache は中身と option で引くので、入力が変わった file だけが本物の compiler に届く
  def compiler_env(path: ENV["PATH"], root: ROOT, base: Dir.pwd)
    ccache = on_path("ccache", path) or return { "PATH" => path }
    bin = File.join(root, "ccache-bin")
    FileUtils.mkdir_p(bin)
    COMPILERS.each { |name| FileUtils.ln_sf(ccache, File.join(bin, name)) if on_path(name, path) }
    # worktree の場所が違っても当たるように、path を base からの相対で比べる
    { "PATH" => "#{bin}#{File::PATH_SEPARATOR}#{path}", "CCACHE_BASEDIR" => base, "CCACHE_NOHASHDIR" => "1" }
  end

  # sha256 の分かっている file。取る所は block (url を渡された path へ書く)
  def download(url, sha256, root: ROOT)
    path = File.join(root, "downloads", sha256)
    return path if File.file?(path) && Digest::SHA256.file(path).hexdigest == sha256

    FileUtils.mkdir_p(File.dirname(path))
    part = "#{path}.#{Process.pid}"
    yield url, part
    actual = Digest::SHA256.file(part).hexdigest
    raise "#{url}: sha256 is #{actual}, expected #{sha256}" unless actual == sha256

    File.rename(part, path)
    path
  ensure
    FileUtils.rm_f(part) if part
  end
end
