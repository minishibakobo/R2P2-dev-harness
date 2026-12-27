# 上流の repo を、決めた commit と patch の形で vendor/ に置く。
# 取った commit は ~/.cache に mirror を残し、ほかの worktree や次の版ではそこから取る。
# 置いた形を .git の中に控え、同じ形なら何もしない。控えに無い手の変更があれば、上書きせずに止まる。
require "digest"
require "fileutils"
require "json"
require "open3"
require_relative "cache"

module PinnedCheckout
  class Error < StandardError; end

  RECORD = "harness-checkout.json".freeze

  module_function

  # submodules: 取る path の配列か、{ path => その中で取る path の配列 }
  # 取り直した時に true
  def ensure!(url:, sha:, dir:, submodules: [], patches: [])
    want = { "sha" => sha, "submodules" => submodules.to_s, "patches" => patches.map { |path| Digest::SHA256.file(path).hexdigest } }
    record = read_record(dir)
    return false if record["want"] == want && head(dir) == sha

    raise Error, "#{dir} は、この道具が置いた物ではありません。要らなければ消してやり直してください" if foreign?(dir)

    refuse_hand_edits!(dir, record)
    FileUtils.mkdir_p(dir)
    git!(dir, "init", "-q") unless repo?(dir)
    write_record(dir, "moving" => true)
    # submodule の相対 URL は origin から決まる
    git!(dir, "config", "remote.origin.url", url)
    git!(dir, "fetch", "-q", "--depth", "1", "file://#{mirror(url, sha)}", sha) unless commit?(dir, sha)
    git!(dir, "checkout", "-q", "--force", "--detach", sha)
    update_submodules(dir, submodules)
    patches.each { |path| git!(dir, "apply", path) }
    write_record(dir, "want" => want, "diff" => diff(dir))
    true
  end

  def update_submodules(dir, submodules)
    missing = submodules.filter_map do |path, _|
      sha = git!(dir, "ls-tree", "HEAD", "--", path)[/^160000 commit (\h{40})\t/, 1] or raise Error, "#{dir} に submodule #{path} がありません"
      next if head(File.join(dir, path)) == sha

      git!(dir, "submodule", "--quiet", "init", "--", path)
      [path, submodule_url(dir, path), sha]
    end
    # 取るのは並べ、置くのは 1 つずつ (git の index の lock を取り合う)
    missing.map { |path, url, sha| [path, url, Thread.new { mirror(url, sha) }] }.each do |path, url, mirror|
      git!(dir, "-c", "protocol.file.allow=always", "-c", "url.file://#{mirror.value}.insteadOf=#{url}",
           "submodule", "--quiet", "update", "--init", "--depth", "1", "--", path)
    end
    submodules.each { |path, nested| update_submodules(File.join(dir, path), nested) if nested }
  end

  # 名前は path と違うことがある。相対 URL は、init が絶対にして config に書く
  def submodule_url(dir, path)
    name = git!(dir, "config", "-f", ".gitmodules", "--get-regexp", "^submodule\\..*\\.path$")[/^submodule\.(.*)\.path #{Regexp.escape(path)}$/, 1]
    git!(dir, "config", "submodule.#{name}.url").strip
  end

  # sha の commit を持つ bare の repo
  def mirror(url, sha, root: File.join(Cache::ROOT, "git"))
    dir = File.join(root, "#{File.basename(url, '.git')}-#{Digest::SHA256.hexdigest(url)[0, 8]}.git")
    FileUtils.mkdir_p(dir)
    File.open("#{dir}.lock", "w") do |lock|
      lock.flock(File::LOCK_EX) # 同じ repo を、並んで走る build が同時に取らない
      git!(dir, "init", "-q", "--bare") unless File.exist?(File.join(dir, "HEAD"))
      git!(dir, "config", "uploadpack.allowAnySHA1InWant", "true")
      # ref を付けないと、git の掃除で消える
      git!(dir, "fetch", "-q", "--depth", "1", url, "#{sha}:refs/pinned/#{sha}") unless commit?(dir, sha)
    end
    dir
  end

  def refuse_hand_edits!(dir, record)
    return if !repo?(dir) || record["moving"] || diff(dir) == record["diff"]

    raise Error, "#{dir} に、道具が当てた patch のほかの変更があります。要るなら写してから、#{dir} を消してやり直してください"
  end

  # 人やほかの道具が作った checkout。動かすと、作業中の branch を失わせうる
  def foreign?(dir) = repo?(dir) && read_record(dir).empty?

  # .git が無い dir では、git は外側の repo を見る
  def repo?(dir) = File.exist?(File.join(dir, ".git"))

  def head(dir)
    git!(dir, "rev-parse", "HEAD").strip if repo?(dir)
  rescue Error
    nil # commit がまだ無い
  end

  def commit?(dir, sha) = Open3.capture2e("git", "-C", dir, "cat-file", "-e", "#{sha}^{commit}").last.success?

  # submodule は commit で固定しているので、ここでは見ない
  def diff(dir)
    return diff_of("") unless head(dir)

    diff_of(git!(dir, "diff", "HEAD", "--ignore-submodules=all"))
  end

  def diff_of(text) = Digest::SHA256.hexdigest(text)

  def read_record(dir)
    JSON.parse(File.read(File.join(dir, ".git", RECORD)))
  rescue Errno::ENOENT, Errno::ENOTDIR, JSON::ParserError
    {}
  end

  def write_record(dir, record) = File.write(File.join(dir, ".git", RECORD), JSON.generate(record))

  def git!(dir, *args)
    out, status = Open3.capture2e("git", "-C", dir, *args)
    raise Error, "git #{args.join(' ')} (#{dir}):\n#{out}" unless status.success?

    out
  end
end
