#!/usr/bin/env fish
# Tests for the q function in fish/functions/q.fish.
# Run: fish tests/fish/functions/q_test.fish
#
# Each case runs the real function in a child fish with --no-config, with
# XDG_CONFIG_HOME at the repository so $__fish_config_dir finds the tracked
# prompt file. `claude` and `codex` are stubs first on PATH that log their
# arguments, so no harness runs and no inference is spent.

set -g repo_root (path resolve (status dirname)/../../..)
source $repo_root/tests/lib/harness.fish

set -g fish_bin (status fish-path)
set -g sys (string collect <$repo_root/fish/q-prompt.md)

# Share one executable stub dispatcher symlinked as claude and codex so macOS
# only pays its first-exec check once instead of twice per test case.
set -g stub_bin (harness_tmpdir)
printf '%s\n' \
    '#!/bin/sh' \
    'tool="${0##*/}"' \
    'printf "%s\n" "$@" >>"$STUB_LOG_DIR/$tool.log"' \
    'printf "%s\n" "${STUB_ANSWER:-$tool answer}"' \
    'exit "${STUB_STATUS:-0}"' >$stub_bin/_dispatch
chmod +x $stub_bin/_dispatch
ln -s $stub_bin/_dispatch $stub_bin/claude
ln -s $stub_bin/_dispatch $stub_bin/codex

function fresh_sandbox
    set -l root (harness_tmpdir)
    mkdir -p $root/home
    echo $root
end

set -g q_pids

# Runs q asynchronously with the given words; stdin comes from $q_stdin, closed
# when unset. Exit code lands in $root/status so all sandboxes run in parallel.
function q_launch --argument-names root
    set -l input /dev/null
    set -q q_stdin; and set input $q_stdin
    set -l st_status "$stub_status"
    set -l st_answer "$stub_answer"
    /bin/sh -c '
        home="$1"; cfg="$2"; path="$3"; logdir="$4"; st="$5"; ans="$6"; fish_bin="$7"; q_file="$8"
        shift 8
        env HOME="$home" XDG_CONFIG_HOME="$cfg" PATH="$path" STUB_LOG_DIR="$logdir" STUB_STATUS="$st" STUB_ANSWER="$ans" \
            "$fish_bin" --no-config -c "source $q_file; q \$argv" -- "$@"
        printf "%s\n" "$?" >"$logdir/status"
    ' _ "$root/home" "$repo_root" "$stub_bin:/usr/bin:/bin" "$root" "$st_status" "$st_answer" \
        "$fish_bin" "$repo_root/fish/functions/q.fish" $argv[2..-1] \
        <$input >$root/stdout 2>$root/stderr &
    set -ga q_pids $last_pid
end

function last_arg --argument-names log
    test -f $log; and tail -n 1 $log
end

function logged --argument-names log
    test -f $log; and echo yes; or echo no
end

# Launch all independent sandboxes in parallel, then verify in order.

set s_claude (fresh_sandbox)
q_launch $s_claude how do I list ports

set s_claude_fail (fresh_sandbox)
set -g stub_status 1
q_launch $s_claude_fail anything
set -e stub_status

set s_codex (fresh_sandbox)
q_launch $s_codex -x what does ls -la do

set s_codex_fail (fresh_sandbox)
set -g stub_status 1
q_launch $s_codex_fail -x anything
set -e stub_status

set s_noexec (fresh_sandbox)
set -g stub_answer "touch $s_noexec/ran; cd /"
q_launch $s_noexec anything
set -e stub_answer

set s_empty (fresh_sandbox)
q_launch $s_empty

set s_stdin (fresh_sandbox)
printf '%s\n' "what's using *.log | port 80" >$s_stdin/input
set -g q_stdin $s_stdin/input
q_launch $s_stdin
set -e q_stdin

wait $q_pids

# --- claude by default ----------------------------------------------------

assert_equal 0 (cat $s_claude/status) 'q exits 0 when claude answers'
assert_equal 'how do I list ports' "$(last_arg $s_claude/claude.log)" 'q passes the question to claude as one argument'
string match -q -- "*$sys*" "$(cat $s_claude/claude.log)"
assert_equal 0 $status 'claude receives the prompt file as its system prompt'
assert_equal no (logged $s_claude/codex.log) 'q without -x leaves codex alone'
assert_equal 'claude answer' "$(cat $s_claude/stdout)" 'q prints the answer claude gives'

assert_equal 1 (cat $s_claude_fail/status) 'q exits non-zero when claude fails'

# --- codex with -x --------------------------------------------------------

assert_equal 'what does ls -la do' "$(last_arg $s_codex/codex.log)" 'q -x passes the question, dashes included, to codex'
string match -q -- "*developer_instructions=$sys*" "$(cat $s_codex/codex.log)"
assert_equal 0 $status 'codex receives the prompt file as developer instructions'
assert_equal no (logged $s_codex/claude.log) 'q -x leaves claude alone'
assert_equal 'codex answer' "$(cat $s_codex/stdout)" 'q -x prints the answer codex gives'

assert_equal 1 (cat $s_codex_fail/status) 'q -x exits non-zero when codex fails'
string match -q '*codex failed*' "$(cat $s_codex_fail/stderr)"
assert_equal 0 $status 'q -x says on stderr that codex failed'

# --- the answer is shown, never run --------------------------------------

test -e $s_noexec/ran
assert_equal 1 $status 'q never runs the commands in an answer'
assert_equal "touch $s_noexec/ran; cd /" "$(cat $s_noexec/stdout)" 'q prints a command answer as text'

# --- no words: ask for the question ---------------------------------------

assert_equal 1 (cat $s_empty/status) 'q with no words and no input exits non-zero'
assert_equal no (logged $s_empty/claude.log) 'q with no words and no input runs nothing'

assert_equal "what's using *.log | port 80" "$(last_arg $s_stdin/claude.log)" 'a typed question keeps quotes, globs and pipes as text'

harness_exit
