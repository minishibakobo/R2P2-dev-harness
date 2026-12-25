# 上流の PicoRuby の 2 つの版を比べ、firmware と参照の写し (`# C: <file> <名前>` の注釈) のうち、写し元の C が変わった物を挙げる。
# vendor/ には触らない (build/picoruby-upstream/ に bare の clone を持つ)。推論は使わない: 決まった入力から決まった答えを出す
require "fileutils"
require "json"
require "open3"
require "tmpdir"

module PicorubyUpstream
  ROOT = File.expand_path("../..", __dir__)
  LOCK = File.join(ROOT, "picoruby.lock")
  DIFFS = File.join(ROOT, "tmp/work/picoruby/diffs")
  CACHE = File.join(ROOT, "build/picoruby-upstream")
  URL = ENV["PICORUBY_REPO"] || "https://github.com/picoruby/picoruby.git"
  MRUBY = "mrbgems/picoruby-mruby/lib/mruby"
  # 写し元か、比べる相手の build に入る submodule
  SUBMODULES = [MRUBY, "mrbgems/mruby-compiler", "mrbgems/mruby-bin-mrbc", "mrbgems/picoruby-machine/lib/estalloc"].freeze
  ANNOTATED = %w[fpga/firmware/*.rb tools/fpga/v2/*.rb].freeze
  class Error < StandardError; end

  module_function

  def locked = File.read(LOCK)[/^picoruby (\h{40})/, 1] || raise(Error, "no picoruby line in #{LOCK}")

  def git(*args, dir: nil, ok: false)
    out, err, st = Open3.capture3("git", *(dir ? ["-C", dir] : []), *args)
    raise Error, "git #{args.join(' ')}: #{err}" unless st.success? || ok
    st.success? ? out.force_encoding("UTF-8").scrub : nil
  end

  # url の bare の clone に ref を取る (中身の file は要る時に取る)。sha を返す
  def fetch(name, url, ref)
    dir = File.join(CACHE, "#{name.tr('/', '_')}.git")
    unless File.directory?(dir)
      FileUtils.mkdir_p dir
      git("init", "-q", "--bare", dir)
      git("remote", "add", "origin", url, dir: dir)
      git("config", "remote.origin.promisor", "true", dir: dir)
      git("config", "remote.origin.partialclonefilter", "blob:none", dir: dir)
    end
    known = ref.match?(/\A\h{40}\z/) && git("cat-file", "-e", "#{ref}^{commit}", dir: dir, ok: true)
    git("fetch", "-q", "--filter=blob:none", "origin", ref, dir: dir) unless known
    [dir, git("rev-parse", known ? ref : "FETCH_HEAD", dir: dir).strip]
  end

  # 比べる 2 つの版: 置き場 (vendor/picoruby からの path) ごとの {dir, old, new}
  def versions(old_ref, new_ref)
    dir, old = fetch("picoruby", URL, old_ref)
    _, new = fetch("picoruby", URL, new_ref)
    urls = [old, new].map { |s| git("show", "#{s}:.gitmodules", dir: dir).scan(/path = (\S+)\s+url = (\S+)/).to_h }.reduce(:merge)
    out = { "" => { dir: dir, old: old, new: new } }
    SUBMODULES.each do |path|
      a, b = [old, new].map { |s| git("ls-tree", s, path, dir: dir)[/commit (\h{40})/, 1] }
      next unless a && b
      sub, = fetch(path, urls.fetch(path), a)
      fetch(path, urls.fetch(path), b)
      out[path] = { dir: sub, old: a, new: b }
    end
    out
  end

  def lock_text(vers)
    top = vers.fetch("")
    date = git("log", "-1", "--format=%cs", top[:new], dir: top[:dir]).strip
    File.readlines(LOCK).first + "picoruby #{top[:new]} #{date}\n" + vers.reject { |k, _| k.empty? }.map { |k, v| "#{k} #{v[:new]}\n" }.join
  end

  # 変わった file: vendor/picoruby からの path → [状態 (A M D), 版の組, その repo の中の path]
  def changed_files(vers)
    vers.each_with_object({}) do |(prefix, v), out|
      next if v[:old] == v[:new]
      git("diff", "--no-renames", "--name-status", v[:old], v[:new], dir: v[:dir]).each_line do |l|
        st, path = l.chomp.split("\t", 2)
        out[[prefix, path].reject(&:empty?).join("/")] = [st, v, path] unless vers.key?(path) # submodule の指す先の行は除く
      end
    end
  end

  def commits(vers)
    vers.reject { |_, v| v[:old] == v[:new] }.to_h do |k, v|
      # 浅い所しか無いか、履歴が分かれていれば、log は空か途中まで
      [k.empty? ? "picoruby" : k, git("log", "--no-merges", "--format=%h %cs %s", "#{v[:old]}..#{v[:new]}", dir: v[:dir]).lines.map(&:chomp)]
    end
  end

  Annotation = Struct.new(:file, :line, :path, :name, :dev, :owner, keyword_init: true)
  # `# C: <file> <名前> [(Dnn)]`。owner はすぐ下の def か定数
  def annotations(files = ANNOTATED.flat_map { |g| Dir[File.join(ROOT, g)].sort })
    files.flat_map do |f|
      lines = File.readlines(f, encoding: "UTF-8")
      lines.each_with_index.filter_map do |l, i|
        m = l.match(/#\s*C:\s*([\w.\/+-]+\/[\w.\/+-]+)\s+(\w+)(?:\s+\((D\d+)\))?\s*$/) or next
        below = lines[i + 1, 6].to_a.find { |x| x =~ /^\s*def |^\s*[A-Z][A-Z0-9_]*\s*=/ }.to_s
        Annotation.new(file: f.delete_prefix("#{ROOT}/"), line: i + 1, path: m[1], name: m[2], dev: m[3], owner: below[/def ([^\s(]+)|([A-Z][A-Z0-9_]*)\s*=/, 0].to_s.sub(/\A([A-Z]\w*)\s*=\z/, '\1'))
      end
    end
  end

  # 注釈の path は mruby の置き場か、picoruby の mrbgems/ から
  def full_path(path) = path.match?(/\A(picoruby|mruby)-/) ? "mrbgems/#{path}" : "#{MRUBY}/#{path}"

  def strip_comments(src)
    src.gsub(%r{"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|/\*.*?\*/|//[^\n]*}m) { |s| s.start_with?("/") ? " " : s }
  end

  # at の開く括弧に合う閉じる括弧の次の位置 (文字列と文字の中は見ない)
  def closing(src, at)
    open = src[at]
    close = { "(" => ")", "{" => "}" }.fetch(open)
    depth = 0
    pos = at
    while (m = src.match(/"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|[#{Regexp.escape(open + close)}]/, pos))
      depth += 1 if m[0] == open
      depth -= 1 if m[0] == close
      return m.end(0) if depth.zero?
      pos = m.end(0)
    end
    nil
  end

  # 名前の定義の本文 (注釈の comment は除く)。関数、マクロ、命令の CASE、label、struct、mrblib の def の順に探し、
  # 見つからなければ名前の出る行だけ。名前が無ければ nil
  def definition(src, name, ruby: false)
    if ruby
      found = src.to_enum(:scan, /^([ \t]*)def (?:self\.)?#{name}\b.*?^\1end\b/m).map { $~[0] }
    else
      src = strip_comments(src)
      found = src.to_enum(:scan, /^[ \t]*#[ \t]*define[ \t]+#{name}\b(?:.*\\\n)*.*$/).map { $~[0] }
      src.to_enum(:scan, /\b#{name}\s*\(/).map { $~ }.each do |m|
        stop = closing(src, m.end(0) - 1) or next
        body = src.match(/\G\s*\{/, stop) or next
        from = src.rindex(/[;}]|^[ \t]*#.*$/, m.begin(0)) ? $~.end(0) : 0
        found << src[from...(closing(src, body.end(0) - 1) || src.size)]
      end
      edge = /^\s*(?:CASE\s*\(|case\s+OP_|L_\w+:)/
      src.to_enum(:scan, /^\s*(?:(?:CASE\s*\(|case\s+)#{name}\b|#{name}:)/).map { $~ }.each { |m| found << src[m.begin(0)...(src.index(edge, m.end(0)) || src.size)] }
      src.to_enum(:scan, /\b(?:struct|enum|union)\s+#{name}\s*(\{)/).map { $~ }.each { |m| found << src[m.begin(0)...(closing(src, m.begin(1)) || src.size)] }
      src.to_enum(:scan, /\}\s*#{name}\s*;/).map { $~ }.each { |m| found << src[(src.rindex(/^typedef\b/, m.begin(0)) || m.begin(0))...m.end(0)] }
    end
    found = src.lines.grep(/\b#{name}\b/) if found.empty?
    found.empty? ? nil : found
  end

  # 写し元が変わった注釈: [注釈, :changed か :gone か :file_gone]
  def affected(files, anns = annotations)
    text = Hash.new { |h, (v, side, path)| h[[v, side, path]] = git("show", "#{v[side]}:#{path}", dir: v[:dir]) }
    anns.filter_map do |a|
      st, v, path = files[full_path(a.path)]
      next unless st
      next [a, :file_gone] if st == "D"
      next if st == "A" # 前の版に無いのに注釈がある: 今の版に合わせて直した後
      old, new = %i[old new].map { |side| definition(text[[v, side, path]], a.name, ruby: path.end_with?(".rb")) }
      next if [old, new].map { |x| x&.map { |s| s.gsub(/\s+/, " ").strip } }.uniq.size == 1
      save_diff(a, old, new)
      [a, new ? :changed : :gone]
    end
  end

  # 1 つの名前の前と後の差を DIFFS に (推論する側が、file 全部を読まずに見られるように)
  # 版 ref の C の関数 (かマクロ、struct) の本文: 名前 => 文 (無ければ nil)。path は注釈と同じ書き方。vendor/ の file は読まないので、上げる前の版も後の版も見られる
  def bodies(path, names, ref)
    full = full_path(path)
    v = versions(ref, ref)
    pre = v.keys.reject(&:empty?).find { |k| full.start_with?("#{k}/") } || ""
    src = git("show", "#{v[pre][:new]}:#{pre.empty? ? full : full.delete_prefix("#{pre}/")}", dir: v[pre][:dir])
    names.to_h { |n| [n, definition(src, n)&.join("\n--\n")&.gsub(/^[ \t]*\n/, "")] }
  end

  def diff_file(a) = File.join(DIFFS, "#{a.path.tr('/', '_')}__#{a.name}.diff")
  def save_diff(a, old, new)
    FileUtils.mkdir_p DIFFS
    Dir.mktmpdir do |d|
      { "old.c" => old, "new.c" => new }.each { |n, t| File.write(File.join(d, n), t.to_a.join("\n\n").gsub(/^[ \t]*\n+/, "") + "\n") }
      out, = Open3.capture2("git", "diff", "--no-index", "-w", "-U8", "old.c", "new.c", chdir: d)
      File.write(diff_file(a), "#{a.path} #{a.name}\n#{out.lines.drop(4).join}")
    end
  end

  # submodule の中の file は picoruby の tree に無いので、patch が触る物だけ index に置く
  def graft(paths, vers, env)
    top = vers.fetch("")[:dir]
    paths.each do |path|
      prefix = vers.keys.find { |k| !k.empty? && path.start_with?("#{k}/") } or next
      v = vers[prefix]
      text, _, st = Open3.capture3("git", "-C", v[:dir], "show", "#{v[:new]}:#{path.delete_prefix("#{prefix}/")}", binmode: true)
      next unless st.success?
      blob, = Open3.capture2("git", "-C", top, "hash-object", "-w", "--stdin", stdin_data: text, binmode: true)
      info = "0 #{'0' * 40}\t#{prefix}\n100644 #{blob.strip}\t#{path}\n" # submodule を指す行を除いて、file を置く
      out, st = Open3.capture2e(env, "git", "-C", top, "update-index", "--index-info", stdin_data: info)
      raise Error, "update-index #{path}: #{out}" unless st.success?
    end
  end

  # firmware-patches が新しい版に当たるか
  def patches(vers)
    top = vers.fetch("")
    index = File.join(CACHE, "patch.index")
    Dir[File.join(ROOT, "firmware-patches/*.patch")].sort.to_h do |f|
      env = { "GIT_INDEX_FILE" => index }
      system(env, "git", "-C", top[:dir], "read-tree", top[:new]) or raise Error, "read-tree failed"
      graft(File.read(f).scan(%r{^--- a/(\S+)}).flatten, vers, env)
      out, st = Open3.capture2e(env, "git", "-C", top[:dir], "apply", "--cached", "--check", f)
      [File.basename(f), st.success? ? "ok" : out.strip]
    end
  ensure
    FileUtils.rm_f index if index
  end

  # 比べた結果 (JSON にできる形)
  def compare(old_ref, new_ref)
    FileUtils.rm_rf DIFFS
    vers = versions(old_ref, new_ref)
    files = changed_files(vers)
    hits = affected(files)
    { old: vers[""][:old], new: vers[""][:new],
      versions: vers.to_h { |k, v| [k.empty? ? "picoruby" : k, [v[:old], v[:new]]] },
      commits: commits(vers), files: files.transform_values(&:first), patches: patches(vers),
      affected: hits.map { |a, why| a.to_h.merge(why: why) }, lock: lock_text(vers) }
  end

  def markdown(c)
    o = +"## 上流の差: `#{c[:old][0, 7]}` → `#{c[:new][0, 7]}`\n\n"
    return o + "変わっていない。\n" if c[:old] == c[:new]
    c[:versions].each { |k, (a, b)| o << "- #{k}: #{a == b ? "`#{a[0, 7]}` (同じ)" : "`#{a[0, 7]}` → `#{b[0, 7]}`、commit #{c[:commits][k].to_a.size}"}\n" }
    o << "- 変わった file: #{c[:files].size}\n\n### 写し元の C が変わった所 (注釈 #{c[:affected].size})\n\n"
    if c[:affected].empty? then o << "無し。\n"
    else
      o << "| 写し元 | 名前 | 何が | 写し |\n|---|---|---|---|\n"
      why = { changed: "中身が変わった", gone: "名前が無い", file_gone: "file が無い" }
      c[:affected].group_by { |a| [a[:path], a[:name], a[:why]] }.sort.each do |(path, name, w), as|
        o << "| `#{path}` | `#{name}` | #{why[w.to_sym]} | #{as.map { |a| "`#{a[:file]}:#{a[:line]}` #{a[:owner]}" }.join("<br>")} |\n"
      end
    end
    o << "\n### firmware-patches\n\n" << c[:patches].map { |f, r| "- `#{f}`: #{r == 'ok' ? '当たる' : "**当たらない** (#{r.lines.first.to_s.strip})"}\n" }.join
    tests = c[:files].select { |f, _| f.match?(%r{/test/.*\.rb\z}) }
    o << "\n### 変わったテスト (#{tests.size})\n\n" << (tests.empty? ? "無し。\n" : tests.map { |f, s| "- #{s} `#{f}`\n" }.join)
    o << "\n### commit\n\n"
    c[:commits].each { |k, ls| o << "<details><summary>#{k} (#{ls.size})</summary>\n\n" << ls.map { |l| "- #{l}\n" }.join << "\n</details>\n\n" }
    o
  end
end
