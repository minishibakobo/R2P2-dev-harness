# 独立した command を並べて走らせ、log を 1 つずつ file に残し、終わった順に結果と秒数を印字する。
require "etc"
require "fileutils"

module Parallel
  module_function

  # jobs: { 名前 => argv }。落ちた物の名前を返す。log は落ちた物だけ画面にも出す
  def run(jobs, log_dir:, limit: Etc.nprocessors, out: $stdout)
    raise ArgumentError, "nothing to run" if jobs.empty?

    FileUtils.mkdir_p(log_dir)
    queue = Queue.new(jobs.to_a).close
    failed = Queue.new
    Array.new([limit, jobs.size].min) do
      Thread.new do
        while (name, argv = queue.pop)
          log = File.join(log_dir, "#{name}.log")
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          ok = system(*argv, %i[out err] => [log, "w"])
          seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
          text = ok ? "" : "#{File.read(log, encoding: 'UTF-8').scrub}\n"
          out.write(format("%s%s %6.1fs  %s  (%s)\n", text, ok ? "ok  " : "FAIL", seconds, name, log))
          failed << name unless ok
        end
      end
    end.each(&:join)
    Array.new(failed.size) { failed.pop }
  end
end
