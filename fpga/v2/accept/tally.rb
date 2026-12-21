# accept (計画 S1) の tally: mruby の test/assert.rb の後、test/t の file の前に読む。assert.rb は変えない。
# 一番外の assert ごとに、assert.rb の数 ($ok_test ほか) の増え方から結果を決めて覚える。入れ子の assert はそのまま通す
# C: none (D31)
$t_results = []

# 参照 v2 の命令の数の上限 (accept.rb の max_steps) に収まらない assert (乖離表 D116)。host も参照も本文を走らせず、"Budget" とだけ記す。
# 名前は scope.tsv の D116 の行と同じ (accept_test が確かめる)
$t_budget = [
  "String#length over every lead byte",
  "character indexing of a string already read as UTF-8",
  "a long chain of Strings through instance variables survives GC",
  "Hash#replace keeps the entries of an old receiver alive",
  "GC.malloc_threshold - does not mark through stale realloc buffers",
  "String character patterns handle long offsets and receiver aliases",
  "Array set operations keep keys reachable from #hash alive",
  "Array set operations keep their results out of reach of ObjectSpace",
  "unpack(\"U\") over every lead byte"
]

# 本文を host でも参照でも走らせない assert (結果は "NoRun")。名前は scope.tsv の D142 と D143 の行と同じ (accept_test が確かめる)。
# D142: mruby-task の test の C の helper (TaskTest、host の build にも無い) か Fiber (firmware に無い、D132) を使う。途中で落ちた
# assert が queue に残した task で、後の Task.run が戻らなくなる。D143: 時間切れ (timeslice) でしか譲らない task を待つ (D100)
$t_norun = [
  "join inside a block called from C fails instead of running on",
  "join of a finished task inside a block called from C returns its value",
  "join inside a synchronously executed proc fails instead of stalling",
  "exception raised from C after blocking past the timeslice is rescuable",
  "a fiber body that outlives the timeslice runs to its end",
  "a fiber resumed with a switch pending runs to its end",
  "a fiber resumed under a C frame with a switch pending runs to its end",
  "Fiber.yield and a second resume across pending switches",
  "a switch pending inside a fiber is honored once the fiber returns",
  "sleep inside a fiber parks the task and lets the others run",
  "Task.current inside a fiber resumed outside any task is the main task",
  "Task.current and Task.pass inside a fiber",
  "a task that resumed a fiber runs a new body after reset_context",
  "exception raised from C after blocking is not leaked into Task#value",
  "scheduler hook fires at every scheduler entry",
  "scheduler hook wakes a queue-blocked task in the same iteration",
  "setting a new scheduler hook replaces the previous one",
  "scheduler hook cleared with NULL stops firing",
  "trace hook records the switches of two tasks joined by join",
  "trace hook records a queue wakeup made by another task",
  "trace hook reports suspend, resume and terminate as state changes",
  "trace hook cleared with NULL stops recording",
  "closure escaping a task whose context is reinitialized survives GC",
  "closure escaping a synchronously executed proc survives GC",
  "an exception in a synchronously executed proc comes back as its value",
  "sleep inside a synchronously executed proc fails instead of stalling",
  "a pending task switch does not stall a synchronous execution",
  "a block run by instance_eval on an immediate does not end the task",
  "Fiber.current in a task",
  "a Fiber from Fiber.current outlives its closed task",
  "a Fiber from Fiber.current outlives a synchronous execution",
  "a fiber transfers back to Fiber.current of its own task",
  "a task cannot switch to Fiber.current of another task",
  "a task cannot resume Fiber.current of the root context",
  "a task frees its special variables",
  "a task that asked for Fiber.current is still preempted",
  "Task.current and Task.pass after Fiber.current in a task",
  "Task.current after Fiber.current on the root context",
  "Task#join and Queue#pop inside a fiber",
  "a task parked in nested fibers comes back through them",
  "an exception raised after a fiber was parked reaches its resumer",
  "what a parked fiber holds survives a GC",
  "a fiber left parked by a closed task is over",
  "a task that terminates itself inside a fiber stops",
  "a fiber under a C frame or entered by transfer stays unswitchable",
  "a slice of reductions ends at the same place every time",
  "a task spinning inside a fiber gives way when its slice ends",
  "a task that asked for Fiber.current gives way when its slice ends",
  "a task that only calls methods gives way when its slice ends",
  "Task#raise reaches a task where it waits",
  "Task#raise reaches a task that only computes"
]

alias __t_assert assert

def assert(str = "assert", iso = "", &block)
  return __t_assert(str, iso, &block) if $mrbtest_assert_idx && !$mrbtest_assert_idx.empty?

  if $t_budget.include?(str)
    $t_results << ["Budget", str]
    return nil
  end
  if $t_norun.include?(str)
    $t_results << ["NoRun", str]
    return nil
  end

  ok = $ok_test
  ko = $ko_test
  kill = $kill_test
  warn = $warning_test
  skip = $skip_test
  __t_assert(str, iso, &block)
  r = if $kill_test > kill
        "Crash"
      elsif $ko_test > ko
        "KO"
      elsif $skip_test > skip
        "Skip"
      elsif $warning_test > warn
        "Warn"
      elsif $ok_test > ok
        "OK"
      else
        "None"
      end
  $t_results << [r, str]
  nil
end
