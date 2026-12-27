# build の入力 (source、patch、compiler とその設定) の中身の指紋。前の build と同じなら build を省き、違えば必ず作り直す。
# mtime は使わない。取り直した木や別の branch の file は、中身が違っても前の .o より古いことがあるため。
# できた物の digest も控えるので、ほかの道具が差し替えた物を使い回すことも無い。
require "digest"
require "fileutils"
require "json"
require "open3"
require "shellwords"

class BuildInputs
  VARIABLES = %w[
    CC CXX LD AR CFLAGS CXXFLAGS LDFLAGS CPATH C_INCLUDE_PATH LIBRARY_PATH PKG_CONFIG_PATH SDKROOT MACOSX_DEPLOYMENT_TARGET
    HEAP_SIZE IDF_PATH PICORB_AOT PICORB_TASK_STACK_SIZE PICORUBY_PSG_MCP4922_DMA PICORUBY_PSG_PWM_DMA SDKCONFIG_DEFAULTS SPINEL USE_WIFI
  ].freeze
  # host の OS の更新で変わる物。cross の compiler では、持っている物だけが数に入る
  HEADERS = %w[stdio.h stdlib.h math.h pthread.h openssl/ssl.h].freeze

  # trees: git の木。commit、手の変更、追跡していない file を見る (木の中の build/ は build の出力なので見ない)
  # files: 木の外の入力の path
  # compilers: PATH で引く command。1 つでも無ければ、無いことが指紋に入る
  # settings: ほかに結果を変える物 (task が渡す option など)
  def self.collect(trees:, files:, compilers:, settings: {}, env: ENV)
    raise ArgumentError, "no input files" if files.empty?

    new("trees" => trees.to_h { |dir| [dir, tree(dir)] },
        "files" => files.to_h { |path| [path, Digest::SHA256.file(path).hexdigest] },
        "compilers" => compilers.to_h { |name| [name, compiler(name)] },
        "variables" => VARIABLES.filter_map { |name| [name, env[name]] if env[name] }.to_h,
        "settings" => settings.to_h { |key, value| [key.to_s, value.to_s] },
        # rake の Rakefile は picorake (PicoRuby) でも動くが、build を走らせるのはこの ruby
        "ruby" => run(RbConfig.ruby, "--version"))
  end

  def self.tree(dir)
    raise ArgumentError, "#{dir} is not a git checkout" unless File.exist?(File.join(dir, ".git"))

    untracked = git(dir, "ls-files", "-z", "--others", "--exclude-standard", "--", ".", ":!build").split("\0")
    [git(dir, "rev-parse", "HEAD").strip, digest(git(dir, "diff", "HEAD", "--submodule=diff", "--", ".", ":!build")),
     *untracked.sort.map { |name| (path = File.join(dir, name)) && File.file?(path) ? "#{name} #{Digest::SHA256.file(path).hexdigest}" : name }]
  end

  def self.git(dir, *args)
    out, status = Open3.capture2("git", "-C", dir, *args)
    raise "git #{args.first} failed in #{dir}" unless status.success?

    out.b
  end

  def self.compiler(name)
    includes = HEADERS.map { |header| "#if __has_include(<#{header}>)\n#include <#{header}>\n#endif\n" }.join
    digest(run(name, "--version") + run(name, "-dumpmachine") + run(name, "-E", "-x", "c", "-", input: includes))
  end

  # command が無い時は空。Open3 の stdin_data は picorake に無い
  def self.run(*command, input: "")
    IO.popen(command, "r+", err: %i[child out]) do |io|
      begin
        io.write(input)
        io.close_write
      rescue Errno::EPIPE
        nil # 入力を読まずに終わる command もある
      end
      io.read
    end.to_s.b
  rescue SystemCallError
    ""
  end

  def self.digest(text) = Digest::SHA256.hexdigest(text)

  attr_reader :values

  def initialize(values)
    @values = values
  end

  # outputs: 使う成果物の path。全部が、控えた時と同じ中身で残っているか
  def built?(record, outputs)
    recorded = read(record)
    !outputs.empty? && recorded["inputs"] == values && recorded["outputs"] == digests(outputs)
  end

  # 前の build との違いが、同じ顔ぶれの files の中身だけなら、その path。続きから build してよい。
  # ほかの違いや、成果物が控えと違う時 (mtime が新しく、作り直されない) は空
  def changed_files(record, outputs)
    before = read(record)["inputs"]
    return [] unless before && read(record)["outputs"] == digests(outputs) && before.except("files") == values.except("files") && before["files"].keys == values["files"].keys

    values["files"].reject { |path, digest| before["files"][path] == digest }.keys
  end

  # 入力が違えば block で build する。clean は、続きから build できない時に前の出力を捨てる
  # 途中で失敗した build を次に使い回さないよう、控えは終わってから書く
  def build(record, outputs, clean:)
    return false if built?(record, outputs.call)

    changed = changed_files(record, outputs.call)
    FileUtils.rm_f(record)
    changed.empty? ? clean.call : FileUtils.touch(changed)
    yield
    raise "the build left no output" if (made = outputs.call).empty? || !made.all? { |path| File.file?(path) }

    FileUtils.mkdir_p(File.dirname(record))
    File.write(record, JSON.generate("inputs" => values, "outputs" => digests(made)))
    true
  end

  private

  def digests(outputs) = outputs.to_h { |path| [path, File.file?(path) ? Digest::SHA256.file(path).hexdigest : nil] }

  def read(record)
    JSON.parse(File.read(record))
  rescue Errno::ENOENT, JSON::ParserError
    {}
  end
end
