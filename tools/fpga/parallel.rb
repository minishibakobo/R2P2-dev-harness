# rake fpga:* の中で、互いに独立な仕事 (1 本ごとの compile・変換・参照・シミュレーション) を CPU の数だけ並べて回す。
# 返す順は items の順 (出力を1本ずつ回した時と同じ並びにする)。仕事の例外は親で同じ message の例外にする (黙って落とさない)。
# 本数は FPGA_JOBS、無ければ CPU の数。1 なら fork も thread も使わず、その場で順に回す (調べる時に使う)
# timing: に名前を渡すと、前の回の 1 本ごとの所要時間 (build/fpga/timings.json) の長い順に始める (知らない物は最初)。
# 一番長い 1 本が最後に始まって尾を引くのを防ぐ。返す順は items の順のまま
require "etc"
require "json"
require "fileutils"

module FpgaParallel
  class Error < StandardError; end

  module_function

  # 参照インタプリタ (CRuby) を速くする YJIT。Ruby が YJIT 付きで build されていれば有効にする (fork した子にも効く)。
  # 子の ruby (test:fpga の 1 file ずつ) には yjit_opts を付ける。無い Ruby (この cloud の 3.3.6 など) では何もしない
  def enable_yjit
    RubyVM::YJIT.enable if defined?(RubyVM::YJIT) && RubyVM::YJIT.respond_to?(:enable) && !RubyVM::YJIT.enabled?
  end

  def yjit_opts = defined?(RubyVM::YJIT) ? ["--yjit"] : []

  # 並べる本数。FPGA_JOBS が無ければ、その機械で使える CPU の数と記憶から決める (機械ごとに変わる):
  # - CPU: Etc.nprocessors (Linux は affinity)。Linux の container は cgroup の CPU の割り当て (cpu.max / cfs_quota) でも抑える
  # - 記憶: 使える記憶 / JOB_MB。参照インタプリタ 1 本 (fork した子と host の picoruby) は accept の basicobject で 61 MB (実測)。
  #   大きい file (hash、string) と余裕を見て 300 MB とする
  JOB_MB = 300
  
  def jobs(env: ENV)
    n = env["FPGA_JOBS"].to_s
    return Integer(n).clamp(1, 256) unless n.empty?
    [cpus, (mem_mb || Float::INFINITY) / JOB_MB].min.floor.clamp(1, 256)
  end
  
  def cpus(root: "/sys/fs/cgroup")
    n = Etc.nprocessors
    quota = cgroup_cpus(root)
    quota ? [n, quota].min : n
  end
  
  # cgroup v2 の cpu.max ("200000 100000" なら 2、"max ..." は制限無し) か v1 の cfs_quota_us / cfs_period_us。無ければ nil
  def cgroup_cpus(root)
    if File.file?(v2 = File.join(root, "cpu.max"))
      q, p = File.read(v2).split
      return q == "max" ? nil : (q.to_f / p.to_f).ceil
    end
    q = File.join(root, "cpu", "cpu.cfs_quota_us")
    p = File.join(root, "cpu", "cpu.cfs_period_us")
    return nil unless File.file?(q) && File.file?(p)
    qv = File.read(q).to_i
    qv.positive? ? (qv.to_f / File.read(p).to_i).ceil : nil
  rescue SystemCallError, ArgumentError
    nil
  end
  
  # 使える記憶 (MB)。Linux は /proc/meminfo の MemAvailable と cgroup の memory.max の小さい方、macOS は hw.memsize の半分。分からなければ nil
  def mem_mb(meminfo: "/proc/meminfo", root: "/sys/fs/cgroup")
    if File.file?(meminfo)
      avail = File.read(meminfo)[/^MemAvailable:\s+(\d+) kB/, 1]&.to_i&./(1024)
      limit = File.file?(m = File.join(root, "memory.max")) ? File.read(m).strip : "max"
      lim = limit == "max" ? nil : limit.to_i / (1024 * 1024)
      return [avail, lim].compact.min
    end
    bytes = `sysctl -n hw.memsize 2>/dev/null`.to_i
    bytes.positive? ? bytes / (1024 * 1024) / 2 : nil
  rescue SystemCallError
    nil
  end

  # CPU を使う仕事 (CRuby の参照インタプリタなど。GVL があるので thread では並ばない)。fork した子で回し、結果は Marshal で返す
  def map(items, jobs: self.jobs, timing: nil, timings: TIMINGS, &work)
    items = items.to_a
    return items.map(&work) if jobs <= 1 || items.size <= 1
    results = Array.new(items.size)
    secs = {}
    queue = order(items, timing, file: timings)
    started = {}
    running = {} # pid => [index, reader]
    until queue.empty? && running.empty?
      while running.size < jobs && !queue.empty?
        i = queue.shift
        r, w = IO.pipe
        pid = fork do
          r.close
          out = begin
            [:ok, work.call(items[i])]
          rescue Exception => e # rubocop:disable Lint/RescueException -- 子の中の何が起きても親に届ける
            [:error, "#{e.class}: #{e.message}"]
          end
          w.binmode.write(Marshal.dump(out))
          w.close
          exit!(0)
        end
        w.close
        running[pid] = [i, r]
        started[i] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
      # 終わった子から読む。読まないと pipe が詰まって子が終われないので、読んでから wait する
      ready, = IO.select(running.values.map(&:last))
      ready.each do |r|
        pid, (i, _) = running.find { |_, (_, rr)| rr == r }
        data = r.binmode.read
        r.close
        Process.wait(pid)
        running.delete(pid)
        secs[i] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started[i]
        raise Error, "item #{i}: worker exited with #{$?.exitstatus} and no result" if data.empty?
        kind, value = Marshal.load(data)
        raise Error, "item #{i}: #{value}" if kind == :error
        results[i] = value
      end
    end
    record(timing, items, secs, file: timings)
    results
  ensure
    running&.each_key { |pid| Process.kill(:TERM, pid) rescue nil } # 例外で抜けたら残った子を止める
    running&.each_key { |pid| Process.wait(pid) rescue nil }
  end

  # 外の process (mrbc、picoruby の変換器、シミュレーター) を待つだけの仕事。thread で回す
  def threads(items, jobs: self.jobs, timing: nil, timings: TIMINGS, &work)
    items = items.to_a
    return items.map(&work) if jobs <= 1 || items.size <= 1
    results = Array.new(items.size)
    errors = []
    secs = {}
    lock = Mutex.new
    queue = Queue.new
    order(items, timing, file: timings).each { |i| queue << i }
    queue.close
    Array.new([jobs, items.size].min) do
      Thread.new do
        while (i = queue.pop)
          begin
            t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            results[i] = work.call(items[i])
            lock.synchronize { secs[i] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t }
          rescue StandardError => e
            errors << [i, e]
          end
        end
      end
    end.each(&:join)
    unless errors.empty?
      i, e = errors.min_by(&:first)
      raise Error, "item #{i}: #{e.class}: #{e.message}"
    end
    record(timing, items, secs, file: timings)
    results
  end

  TIMINGS = File.expand_path("../../build/fpga/timings.json", __dir__)

  def key(item) = item.is_a?(String) ? item.sub("#{File.expand_path('../..', __dir__)}/", "") : item.inspect

  # 投入の順: 前の回の所要時間の長い順。記録の無い物は先頭 (長いかもしれないので)、同じなら items の順
  def order(items, timing, file: TIMINGS)
    return items.each_index.to_a unless timing
    known = read_timings(file).fetch(timing, {})
    items.each_index.sort_by { |i| [-(known[key(items[i])] || Float::INFINITY), i] }
  end

  def record(timing, items, secs, file: TIMINGS)
    return unless timing && !secs.empty?
    all = read_timings(file)
    (all[timing] ||= {}).merge!(secs.to_h { |i, s| [key(items[i]), s.round(2)] })
    FileUtils.mkdir_p File.dirname(file)
    File.write(file, JSON.pretty_generate(all))
  rescue SystemCallError
    nil # 記録できなくても仕事の結果は返す
  end

  def read_timings(file)
    File.file?(file) ? JSON.parse(File.read(file)) : {}
  rescue JSON::ParserError
    {}
  end
end
