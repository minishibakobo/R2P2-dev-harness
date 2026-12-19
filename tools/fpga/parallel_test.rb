require "minitest/autorun"
require "json"
require "tmpdir"
require "fileutils"
require_relative "parallel"

class FpgaParallelTest < Minitest::Test
  %i[map threads].each do |how|
    # 終わる順がばらばらでも items の順で返す
    define_method("test_#{how}_keeps_order") do
      items = (0...12).to_a
      out = FpgaParallel.public_send(how, items, jobs: 4) do |i|
        sleep(0.002 * ((12 - i) % 5))
        i * i
      end
      assert_equal items.map { |i| i * i }, out
    end

    # 仕事の例外は親で FpgaParallel::Error になり、何番の何かが message に出る
    define_method("test_#{how}_raises_in_parent") do
      e = assert_raises(FpgaParallel::Error) do
        FpgaParallel.public_send(how, [1, 2, 3], jobs: 3) { |i| i == 2 ? raise(ArgumentError, "bad 2") : i }
      end
      assert_match(/item 1: ArgumentError: bad 2/, e.message)
    end

    define_method("test_#{how}_empty") do
      assert_equal [], FpgaParallel.public_send(how, [], jobs: 4) { |i| i }
    end

    # jobs 1 はその場で順に回す (同じ process、同じ thread)
    define_method("test_#{how}_one_job_runs_inline") do
      seen = []
      out = FpgaParallel.public_send(how, [1, 2, 3], jobs: 1) do |i|
        seen << [Process.pid, Thread.current]
        i + 1
      end
      assert_equal [2, 3, 4], out
      assert_equal [[Process.pid, Thread.current]], seen.uniq
    end
  end

  # map は別の process で回す (CRuby の CPU を使う仕事が並ぶ)。結果は Marshal で戻る
  def test_map_runs_in_children
    pids = FpgaParallel.map([1, 2, 3, 4], jobs: 2) { |_| Process.pid }
    refute_includes pids, Process.pid
    assert_equal [[1, "a"], { k: 2.5 }], FpgaParallel.map([1, 2], jobs: 2) { |i| i == 1 ? [1, "a"] : { k: 2.5 } }
  end

  def test_jobs_from_env
    old = ENV["FPGA_JOBS"]
    ENV["FPGA_JOBS"] = "3"
    assert_equal 3, FpgaParallel.jobs
    ENV["FPGA_JOBS"] = ""
    assert_operator FpgaParallel.jobs, :>=, 1
  ensure
    ENV["FPGA_JOBS"] = old
  end  

  # timing: 前の回の所要時間の長い順に始め (記録の無い物は先頭)、返す順は items の順のまま。所要時間を記録する
  def test_longest_first_and_recorded
    Dir.mktmpdir do |d|
      file = File.join(d, "timings.json")
      File.write(file, JSON.generate("t" => { "a" => 1.0, "b" => 9.0, "c" => 5.0 }))
      assert_equal [3, 1, 2, 0], FpgaParallel.order(%w[a b c d], "t", file: file) # d は記録が無いので先頭
      starts = FpgaParallel.threads(%w[a b c d], jobs: 1, timing: "t", timings: file) { |x| x } # jobs 1 はその場で順に
      assert_equal %w[a b c d], starts
      out = FpgaParallel.map(%w[a b c d], jobs: 2, timing: "t", timings: file) { |x| sleep 0.05 if x == "d"; x.upcase }
      assert_equal %w[A B C D], out
      rec = JSON.parse(File.read(file))["t"]
      assert_operator rec["d"], :>=, 0.05
      assert_equal %w[a b c d], rec.keys.sort
    end
  end  

  # CPU の数は container の cgroup の割り当てでも抑える (v2 の cpu.max、v1 の cfs_quota)
  def test_cgroup_cpus
    Dir.mktmpdir do |d|
      assert_nil FpgaParallel.cgroup_cpus(d)
      File.write(File.join(d, "cpu.max"), "max 100000\n")
      assert_nil FpgaParallel.cgroup_cpus(d)
      File.write(File.join(d, "cpu.max"), "250000 100000\n")
      assert_equal 3, FpgaParallel.cgroup_cpus(d)
    end
    Dir.mktmpdir do |d|
      FileUtils.mkdir_p File.join(d, "cpu")
      File.write(File.join(d, "cpu", "cpu.cfs_quota_us"), "200000\n")
      File.write(File.join(d, "cpu", "cpu.cfs_period_us"), "100000\n")
      assert_equal 2, FpgaParallel.cgroup_cpus(d)
      File.write(File.join(d, "cpu", "cpu.cfs_quota_us"), "-1\n")
      assert_nil FpgaParallel.cgroup_cpus(d)
    end
  end

  # 記憶は MemAvailable と memory.max の小さい方
  def test_mem_mb_linux
    Dir.mktmpdir do |d|
      mi = File.join(d, "meminfo")
      File.write(mi, "MemTotal:       16000000 kB\nMemAvailable:    8388608 kB\n")
      assert_equal 8192, FpgaParallel.mem_mb(meminfo: mi, root: d)
      File.write(File.join(d, "memory.max"), (2 * 1024 * 1024 * 1024).to_s)
      assert_equal 2048, FpgaParallel.mem_mb(meminfo: mi, root: d)
    end
  end
end
