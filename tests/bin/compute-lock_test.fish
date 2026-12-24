#!/usr/bin/env fish
# Contracts for bin/compute-lock: exclusive serialization per slot, concurrent
# independent slots, non-blocking probes, SIGKILL release, and input validation.
# Run: fish tests/bin/compute-lock_test.fish

set -g repo_root (path resolve (dirname (status filename))/../..)
source $repo_root/tests/lib/harness.fish

set -g lock_bin $repo_root/bin/compute-lock
set -g workdir (harness_tmpdir)
set -gx COMPUTE_LOCK_DIR $workdir/locks

# Basic execution preserves output and exit status.
set -l out ($lock_bin build -- printf 'hello\n')
assert_equal 0 $status 'locked command exits 0 on success'
assert_equal hello "$out" 'locked command preserves stdout'

$lock_bin build -- /bin/sh -c 'exit 42'
assert_equal 42 $status 'locked command preserves non-zero exit status'

# Same slot serializes overlapping commands and --check / --wait 0 report busy (75).
set -l log $workdir/serial.log
set -l ready $workdir/holder.ready
$lock_bin sim -- /bin/sh -c "echo start-1 >>\"$log\"; : >\"$ready\"; sleep 0.4; echo end-1 >>\"$log\"" &
set -l holder $last_pid

for ignored in (seq 40)
    test -e $ready; and break
    sleep 0.02
end
test -e $ready
assert_equal 0 $status 'first holder acquires the slot'

$lock_bin --check sim
assert_equal 75 $status '--check reports busy (75) while slot is held'

$lock_bin --wait 0 sim -- true 2>/dev/null
assert_equal 75 $status '--wait 0 fails with 75 while slot is held'

# Independent slots do not block each other.
$lock_bin --wait 0 browser -- true
assert_equal 0 $status 'a different slot runs without blocking on sim'

$lock_bin --wait 5 sim -- /bin/sh -c "echo start-2 >>\"$log\"; echo end-2 >>\"$log\""
assert_equal 0 $status 'waiter runs once holder finishes'
wait $holder

assert_equal 'start-1 end-1 start-2 end-2' (string join ' ' (cat $log)) \
    'overlapping commands on one slot run strictly sequentially'

$lock_bin --check sim
assert_equal 0 $status '--check reports free (0) after holder exits'

# Kernel releases lock even when the holder is SIGKILLed.
set -l kill_ready $workdir/kill.ready
$lock_bin browser -- /bin/sh -c ": >\"$kill_ready\"; sleep 30" &
set -l victim $last_pid
for ignored in (seq 40)
    test -e $kill_ready; and break
    sleep 0.02
end
$lock_bin --check browser
assert_equal 75 $status 'holder owns browser slot before SIGKILL'
kill -KILL $victim 2>/dev/null
wait $victim 2>/dev/null

set -l recovered 1
for ignored in (seq 30)
    if $lock_bin --check browser
        set recovered 0
        break
    end
    sleep 0.02
end
assert_equal 0 $recovered 'kernel releases lock after holder SIGKILL'

# Input validation rejects unsafe slot names and bad flags.
$lock_bin ../escape -- true 2>/dev/null
assert_equal 64 $status 'path traversal slot name is rejected'

$lock_bin .. -- true 2>/dev/null
assert_equal 64 $status 'dot-dot slot name is rejected'

$lock_bin --wait abc sim -- true 2>/dev/null
assert_equal 64 $status 'non-integer --wait value is rejected'

$lock_bin sim 2>/dev/null
assert_equal 64 $status 'missing command is rejected'

$lock_bin --check sim extra 2>/dev/null
assert_equal 64 $status '--check rejects trailing command arguments'

harness_exit
