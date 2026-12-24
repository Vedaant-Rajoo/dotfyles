#!/usr/bin/env fish

set -g repo_root (path resolve (dirname (status filename))/../..)
source $repo_root/tests/lib/harness.fish

set -g u_test_mock_calls

function assert_no_mock_calls
    if test (count $u_test_mock_calls) -eq 0
        harness_pass 'source runs no top-level commands in test mode'
    else
        harness_fail 'source runs top-level commands in test mode' \
            (string join ', ' $u_test_mock_calls)
    end
end

function gum
    set -ga u_test_mock_calls gum
    return 0
end

function nvim
    set -ga u_test_mock_calls nvim
    return 0
end

function brew
    set -ga u_test_mock_calls brew
    return 0
end

function bat
    set -ga u_test_mock_calls bat
    return 0
end

set -lx U_TEST_MODE 1
source "$repo_root/bin/u"

assert_no_mock_calls

set -l literal_log (mktemp)
u_log "$literal_log" 'literal\ntext'
assert_equal 'literal\ntext' "$(string collect <"$literal_log")" \
    'log messages preserve literal backslash escapes'
rm -f "$literal_log"

# u_outdated_names

assert_equal '' "$(u_outdated_names formulae '{"formulae":[],"casks":[]}')" \
    'outdated names emits nothing for an empty section'

assert_equal jq "$(u_outdated_names formulae '{"formulae":[{"name":"jq"}],"casks":[{"name":"cursor"}]}')" \
    'outdated names emits the outdated formula name'

assert_equal cursor "$(u_outdated_names casks '{"formulae":[{"name":"jq"}],"casks":[{"name":"cursor"}]}')" \
    'outdated names emits the outdated cask name'

assert_equal 'jq
fish' "$(u_outdated_names formulae '{"formulae":[{"name":"jq"},{"name":"fish"}],"casks":[]}')" \
    'outdated names emits one name per line'

u_outdated_names formulae 'not json' >/dev/null 2>&1
assert_equal failure (test $status -ne 0; and echo failure; or echo success) 'outdated names rejects invalid JSON'

u_outdated_names formulae '{"formulae":[{"installed_versions":["1.0"]}],"casks":[]}' >/dev/null 2>&1
assert_equal 1 $status 'outdated names rejects a record without a name'

u_outdated_names formulae '{"formulae":{},"casks":[]}' >/dev/null 2>&1
assert_equal 1 $status 'outdated names rejects a non-array section'

# A missing section is tolerated as empty; brew always emits both keys, and an
# absent key carries no records to lose.
assert_equal '' "$(u_outdated_names casks '{"formulae":[]}')" \
    'outdated names treats a missing section as empty'

# Real callers pass unquoted command substitutions, which fish splits into one
# argument per line. The functions must consume every line, not just the first.
set -l pretty_outdated (printf '%s\n' '{"formulae":[{"name":"jq"}],"casks":[{"name":"cursor"}]}' | jq .)
assert_equal 12 (count $pretty_outdated) 'pretty outdated fixture splits into several arguments'
assert_equal jq "$(u_outdated_names formulae $pretty_outdated)" \
    'outdated names accepts multiline pretty-printed JSON'

# u_cask_app_paths — token-scoped slices of one batched brew info document

set -l batched_json '{"casks":[{"token":"cursor","artifacts":[{"app":["Cursor.app"],"target":"/Applications/Cursor.app"},{"binary":["cursor"],"target":"/opt/homebrew/bin/cursor"}]},{"token":"font-hack","artifacts":[{"font":["Hack-Regular.ttf"]}]}]}'
assert_equal /Applications/Cursor.app "$(u_cask_app_paths cursor $batched_json)" \
    'cask app paths emits only the app artifact target'

u_cask_app_paths font-hack $batched_json >/dev/null
assert_equal 0 $status 'cask app paths accepts a cask without app artifacts'
assert_equal '' "$(u_cask_app_paths font-hack $batched_json)" \
    'cask app paths emits nothing for a cask without app artifacts'

assert_equal '' "$(u_cask_app_paths ghost $batched_json)" \
    'cask app paths emits nothing for a token the document does not describe'

set -l cask_two_apps_json '{"casks":[{"token":"multi","artifacts":[{"app":["One.app"],"target":"/Applications/One.app"},{"app":["Two.app"],"target":"/Applications/Two.app"}]}]}'
assert_equal '/Applications/One.app
/Applications/Two.app' "$(u_cask_app_paths multi $cask_two_apps_json)" \
    'cask app paths emits every app artifact target'

set -l cask_missing_target_json '{"casks":[{"token":"bad","artifacts":[{"app":["Bad.app"]}]}]}'
u_cask_app_paths bad $cask_missing_target_json >/dev/null 2>&1
assert_equal 1 $status 'cask app paths rejects a missing app target'

set -l cask_relative_target_json '{"casks":[{"token":"bad","artifacts":[{"app":["Bad.app"],"target":"Bad.app"}]}]}'
u_cask_app_paths bad $cask_relative_target_json >/dev/null 2>&1
assert_equal 1 $status 'cask app paths rejects a non-absolute app target'

u_cask_app_paths bad 'not json' >/dev/null 2>&1
assert_equal failure (test $status -ne 0; and echo failure; or echo success) 'cask app paths rejects invalid JSON'

set -l cask_spaced_json '{"casks":[{"token":"google-chrome","artifacts":[{"app":["Google Chrome.app"],"target":"/Applications/Google Chrome.app"}]}]}'
assert_equal '/Applications/Google Chrome.app' "$(u_cask_app_paths google-chrome $cask_spaced_json)" \
    'cask app paths preserves an app target containing spaces'

set -l cask_spaced_pretty (printf '%s\n' $cask_spaced_json | jq .)
assert_equal '/Applications/Google Chrome.app' "$(u_cask_app_paths google-chrome $cask_spaced_pretty)" \
    'cask app paths handles spaces in multiline JSON'

# Callers consume the output through a command substitution and check the exit
# status, so a late malformed artifact only has to fail the call.
set -l cask_late_bad_json '{"casks":[{"token":"mixed","artifacts":[{"app":["Good.app"],"target":"/Applications/Good.app"},{"app":["Bad.app"]}]}]}'
u_cask_app_paths mixed $cask_late_bad_json >/dev/null 2>&1
assert_equal 1 $status 'cask app paths rejects a late malformed artifact'

# ---------------------------------------------------------------------------
# In-memory lifecycle state helpers
# ---------------------------------------------------------------------------

set -g U_SKIPS
u_record_skip cursor 'first reason'
u_record_skip cursor 'second reason'
assert_equal 1 (count $U_SKIPS) 'record skip keeps one row per token'
assert_equal 'cursor|first reason' "$(string replace -a \t '|' -- $U_SKIPS[1])" \
    'record skip keeps the first recorded reason'
u_token_skipped cursor
assert_equal 0 $status 'token skipped finds a recorded token'
u_token_skipped calm
assert_equal 1 $status 'token skipped misses an unrecorded token'

set -g U_FAILURES
u_record_failure cask-upgrade cursor 'brew upgrade --cask failed with status 9'
assert_equal 'cask-upgrade|cursor|brew upgrade --cask failed with status 9' \
    "$(string replace -a \t '|' -- $U_FAILURES[1])" \
    'record failure keeps category, subject, and detail'
u_token_has_failure cursor
assert_equal 0 $status 'token has failure finds a recorded subject'
u_token_has_failure calm
assert_equal 1 $status 'token has failure misses an unrecorded subject'

set -g U_CLOSED
u_record_closed cursor /Applications/Cursor.app
u_record_closed cursor /Applications/Cursor.app
assert_equal 1 (count $U_CLOSED) 'record closed keeps one row per app'

# u_reopen_closed — the same pass serves per-cask restore, the final sweep, and
# the signal/exit handlers, so it is tested directly instead of via signals.

set -g u_test_open_calls
set -g u_test_open_fail
function open
    set -ga u_test_open_calls $argv[1]
    if contains -- $argv[1] $u_test_open_fail
        return 1
    end
    return 0
end

set -g U_CLOSED "cursor"\t"/Applications/Cursor.app" "calm"\t"/Applications/Calm.app"
set -g U_FAILURES
u_reopen_closed cursor
assert_equal 0 $status 'reopen closed succeeds for one token'
assert_equal /Applications/Cursor.app "$u_test_open_calls[1]" \
    'reopen closed opens the requested token app'
assert_equal 1 (count $u_test_open_calls) 'reopen closed leaves other tokens closed'
assert_equal 1 (count $U_CLOSED) 'reopen closed consumes only the requested token rows'

u_reopen_closed
assert_equal 0 $status 'reopen closed sweeps every remaining row'
assert_equal /Applications/Calm.app "$u_test_open_calls[2]" \
    'reopen closed opens the remaining app in the sweep'
assert_equal 0 (count $U_CLOSED) 'reopen closed empties the closed list'

set -g U_CLOSED "cursor"\t"/Applications/Cursor.app"
set -g U_FAILURES
set -g u_test_open_calls
set -g u_test_open_fail /Applications/Cursor.app
u_reopen_closed
assert_equal 1 $status 'reopen closed reports a failed open'
assert_equal 1 (count $U_CLOSED) 'a failed open keeps its row for a later retry'
assert_equal 'app-reopen|cursor|unable to reopen /Applications/Cursor.app' \
    "$(string replace -a \t '|' -- $U_FAILURES[1])" \
    'a failed open records an app-reopen failure'

set -g u_test_open_fail
u_reopen_closed
assert_equal 0 $status 'a later pass retries a previously failed open'
assert_equal 0 (count $U_CLOSED) 'the retry consumes the recovered row'

# u_confirm_running_apps

set -g u_test_gum_calls 0
set -g u_test_gum_status 0
function gum
    set -g u_test_gum_calls (math $u_test_gum_calls + 1)
    return $u_test_gum_status
end

set -g U_APPS "cursor"\t"/Applications/Cursor.app"\t"com.cursor"\t"111" \
    "calm"\t"/Applications/Calm.app"\t"com.calm.Calm"\t""
set -g U_SKIPS
set -g u_test_confirm_output (u_confirm_running_apps)
assert_equal 0 $status 'confirm approves closing running applications'
assert_equal 1 $u_test_gum_calls 'confirm asks exactly once'
assert_equal 0 (count $U_SKIPS) 'an approved confirmation records no skips'
assert_equal 1 (count (string match -a -- '*Cursor (cursor)*' $u_test_confirm_output)) \
    'confirm lists the running application with its token'
assert_equal 0 (count (string match -a -- '*Calm*' $u_test_confirm_output)) \
    'confirm never lists an application that is not running'

set -g u_test_gum_status 1
set -g U_SKIPS
u_confirm_running_apps >/dev/null
assert_equal 2 $status 'confirm reports a deliberate decline'
assert_equal 'cursor|declined closing running applications' \
    "$(string replace -a \t '|' -- $U_SKIPS[1])" \
    'a decline skips the running token'
assert_equal 1 (count $U_SKIPS) 'a decline never skips a token that is not running'

set -g U_APPS "calm"\t"/Applications/Calm.app"\t"com.calm.Calm"\t""
set -g U_SKIPS
set -g u_test_gum_calls 0
u_confirm_running_apps >/dev/null
assert_equal 0 $status 'confirm passes when nothing is running'
assert_equal 0 $u_test_gum_calls 'confirm never prompts when nothing is running'

# u_stop_app — the lifecycle helper is scripted per running reconciliation; the
# final scripted entry persists, so a stubborn app stays alive for every poll.

set -g u_test_lifecycle_calls
set -g u_test_lifecycle_script
set -g u_test_lifecycle_op_status 0
set -g u_test_lifecycle_running_status 0
function u_lifecycle_operation --argument-names command bundle_id
    set -ga u_test_lifecycle_calls "$command $bundle_id $argv[3..-1]"
    if test "$command" != running
        return $u_test_lifecycle_op_status
    end
    if test $u_test_lifecycle_running_status -ne 0
        return $u_test_lifecycle_running_status
    end
    set -l head $u_test_lifecycle_script[1]
    if test (count $u_test_lifecycle_script) -gt 1
        set -e u_test_lifecycle_script[1]
    end
    if test "$head" != -; and test -n "$head"
        echo $head
    end
end
function sleep
end

set -g U_CLOSED
set -g U_FAILURES
set -g U_SKIPS
set -g u_test_lifecycle_script -
u_stop_app terminate cursor /Applications/Cursor.app com.cursor 111 >/dev/null
assert_equal 0 $status 'stop app succeeds when the app closes'
assert_equal 'terminate com.cursor 111' "$u_test_lifecycle_calls[1]" \
    'stop app terminates the exact original PIDs'
assert_equal 'running com.cursor 111' "$u_test_lifecycle_calls[2]" \
    'stop app reconciles against the exact original PIDs'
assert_equal 'cursor|/Applications/Cursor.app' "$(string replace -a \t '|' -- $U_CLOSED[1])" \
    'stop app records the closed application'

set -g u_test_lifecycle_calls
set -g U_CLOSED
set -g u_test_lifecycle_script 111
u_stop_app terminate cursor /Applications/Cursor.app com.cursor 111 >/dev/null
assert_equal 2 $status 'stop app reports an app that survives every poll'
assert_equal 11 (count $u_test_lifecycle_calls) 'stop app polls ten times before giving up'
assert_equal 0 (count $U_CLOSED) 'a surviving app is never recorded as closed'

set -g U_FAILURES
set -g U_SKIPS
set -g u_test_lifecycle_running_status 1
u_stop_app terminate cursor /Applications/Cursor.app com.cursor 111 >/dev/null
assert_equal 1 $status 'stop app fails when reconciliation cannot be trusted'
assert_equal 1 (count (string match -a -- 'app-running*' $U_FAILURES)) \
    'an unreliable reconciliation records a failure'
assert_equal 1 (count $U_SKIPS) 'an unreliable reconciliation skips the cask'
set -g u_test_lifecycle_running_status 0

set -g U_CLOSED
set -g U_FAILURES
set -g U_SKIPS
set -g u_test_lifecycle_op_status 70
set -g u_test_lifecycle_script -
u_stop_app terminate cursor /Applications/Cursor.app com.cursor 111 >/dev/null
assert_equal 0 $status 'stop app still reconciles after a helper failure'
assert_equal 1 (count (string match -a -- 'app-terminate*' $U_FAILURES)) \
    'a helper failure is recorded even when the app closed'
set -g u_test_lifecycle_op_status 0

# u_recheck_cask_apps

set -g U_APPS "cursor"\t"/Applications/Cursor.app"\t"com.cursor"\t"111"

function u_inspect_app
    printf '%s\t%s\t%s\n' /Applications/Cursor.app com.cursor 222
end
set -g U_SKIPS
u_recheck_cask_apps cursor
assert_equal 2 $status 'recheck skips when an application instance appeared'
assert_equal 'cursor|an application instance appeared before upgrade: /Applications/Cursor.app' \
    "$(string replace -a \t '|' -- $U_SKIPS[1])" \
    'recheck names the app that reappeared'

function u_inspect_app
    printf '%s\t%s\t%s\n' /Applications/Cursor.app com.cursor ''
end
set -g U_SKIPS
u_recheck_cask_apps cursor
assert_equal 0 $status 'recheck passes when no instance remains'

function u_inspect_app
    return 1
end
set -g U_SKIPS
set -g U_FAILURES
u_recheck_cask_apps cursor
assert_equal 1 $status 'recheck fails when it cannot be trusted'
assert_equal 1 (count (string match -a -- 'app-inspect*' $U_FAILURES)) \
    'an untrustworthy recheck records a failure'

# ---------------------------------------------------------------------------
# End-to-end cases through PATH mocks
#
# These cases replace brew, osascript, gum, and friends with real executables
# placed first in PATH, so the production functions have to invoke them exactly
# the way a real run would. The fish-function shadows above are erased and the
# production functions restored first.
# ---------------------------------------------------------------------------

functions -e brew gum nvim bat open sleep u_lifecycle_operation u_inspect_app
set -g U_APPS
set -g U_CLOSED
set -g U_SKIPS
set -g U_FAILURES
source "$repo_root/bin/u"

set -g u_mock_root (harness_tmpdir)
set -g u_base_fixtures "$u_mock_root/base-fixtures"
set -gx U_MOCK_DIR "$u_mock_root/fixtures"
set -gx U_MOCK_LOG "$u_mock_root/calls.log"
set -gx U_MOCK_HANDLERS "$u_mock_root/handlers"
set -g u_mock_bin "$u_mock_root/bin"
set -gx XDG_CONFIG_HOME "$u_mock_root/config"
set -gx XDG_STATE_HOME "$u_mock_root/state"
mkdir -p "$u_base_fixtures" "$U_MOCK_DIR" "$U_MOCK_HANDLERS" "$u_mock_bin" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"
touch "$U_MOCK_LOG"

# One shared /bin/sh dispatcher symlinked by each mock name avoids macOS's
# ~110ms first-exec verification tax on 17 separate freshly-created scripts
# while keeping real executables on PATH and never loading Fish vendor_conf.d.
printf '%s\n' \
    '#!/bin/sh' \
    'name="${0##*/}"' \
    'echo "$name $*" >>"$U_MOCK_LOG"' \
    '. "$U_MOCK_HANDLERS/$name.sh"' >"$u_mock_bin/_dispatch"
chmod +x "$u_mock_bin/_dispatch"

function u_test_mock --argument-names name body
    printf '%s\n' $body >"$U_MOCK_HANDLERS/$name.sh"
    ln -sf "$u_mock_bin/_dispatch" "$u_mock_bin/$name"
end

# The mocks pin the whole invocation shape, so a production change that drops
# --json=v2 or -l JavaScript fails here instead of only in a real run.
u_test_mock brew 'if [ "$1" = info ] && [ "$2" = --cask ] && [ "$3" = --json=v2 ] && [ $# -ge 4 ]; then
    if [ -e "$U_MOCK_DIR/exit-brew-info" ]; then
        read -r code <"$U_MOCK_DIR/exit-brew-info" || true
        exit "$code"
    fi
    cat "$U_MOCK_DIR/cask-info.json"
    exit 0
fi
if [ "$1" = outdated ] && [ "$2" = --json=v2 ]; then
    cat "$U_MOCK_DIR/outdated.json"
    if [ -e "$U_MOCK_DIR/exit-brew-outdated" ]; then
        read -r code <"$U_MOCK_DIR/exit-brew-outdated" || true
        exit "$code"
    fi
    exit 0
fi
if [ "$1" = upgrade ] && { [ "$2" = --formula ] || [ "$2" = --cask ]; }; then
    kind=formula
    [ "$2" = --cask ] && kind=cask
    shift
    printf "upgrading %s\n" "$*"
    shift
    joined=""
    for arg in "$@"; do
        joined="${joined:+$joined+}$arg"
    done
    # A signal fixture interrupts u itself mid-upgrade, as Ctrl-C or a
    # closing terminal would.
    signal_fixture="$U_MOCK_DIR/signal-brew-upgrade-$kind-$joined"
    if [ -e "$signal_fixture" ]; then
        read -r sig <"$signal_fixture" || true
        kill -s "$sig" "$PPID"
    fi
    exit_fixture="$U_MOCK_DIR/exit-brew-upgrade-$kind-$joined"
    if [ -e "$exit_fixture" ]; then
        read -r code <"$exit_fixture" || true
        exit "$code"
    fi
    exit 0
fi
case "$1" in
update|cleanup|doctor)
    if [ -e "$U_MOCK_DIR/exit-brew-$1" ]; then
        read -r code <"$U_MOCK_DIR/exit-brew-$1" || true
        exit "$code"
    fi
    exit 0
    ;;
esac
echo "brew mock: unexpected invocation: $*" >>"$U_MOCK_LOG"
exit 64'

# The running queue for a bundle models liveness over time: inspect peeks at
# the head, each running reconciliation consumes one entry, and the last entry
# persists. A dash or empty entry means no instance is running. A bundle
# without a queue serves its inspect fixture verbatim.
u_test_mock osascript 'case "$3" in
*/u-cask-lifecycle.js) ;;
*) echo "osascript mock: unexpected invocation: $*" >>"$U_MOCK_LOG"; exit 64 ;;
esac
if [ "$1" != -l ] || [ "$2" != JavaScript ]; then
    echo "osascript mock: unexpected invocation: $*" >>"$U_MOCK_LOG"
    exit 64
fi
command="$4"
if [ "$command" = inspect ]; then
    key=$(printf "%s" "$5" | tr / _)
    fixture="$U_MOCK_DIR/inspect${key}.json"
    if [ ! -e "$fixture" ]; then
        echo "osascript mock: no fixture for $5" >>"$U_MOCK_LOG"
        exit 66
    fi
    bid=$(sed -n '\''s/.*"bundleId"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'\'' "$fixture" | head -n 1)
    bkey=$(printf "%s" "$bid" | tr / _)
    queue="$U_MOCK_DIR/running-$bkey"
    if [ ! -e "$queue" ]; then
        cat "$fixture"
        exit 0
    fi
    IFS= read -r first <"$queue" || first=""
    pids=""
    if [ -n "$first" ] && [ "$first" != - ]; then
        pids="$first"
    fi
    printf '\''{"path":"%s","bundleId":"%s","pids":[%s]}\n'\'' "$5" "$bid" "$pids"
    exit 0
fi
case "$command" in
running|terminate|force-terminate)
    bkey=$(printf "%s" "$5" | tr / _)
    pids=""
    if [ "$command" = running ]; then
        queue="$U_MOCK_DIR/running-$bkey"
        if [ -e "$queue" ]; then
            IFS= read -r first <"$queue" || first=""
            if [ -n "$first" ] && [ "$first" != - ]; then
                pids="$first"
            fi
            rest=$(tail -n +2 "$queue")
            if [ -n "$rest" ]; then
                printf "%s\n" "$rest" >"$queue.tmp" && mv "$queue.tmp" "$queue"
            fi
        fi
    fi
    printf '\''{"bundleId":"%s","pids":[%s]}\n'\'' "$5" "$pids"
    exit 0
    ;;
esac
echo "osascript mock: unexpected invocation: $*" >>"$U_MOCK_LOG"
exit 64'

u_test_mock gum 'if [ "$1" = confirm ]; then
    shift
    case "$*" in
    *"Force quit"*) [ -e "$U_MOCK_DIR/gum-force-decline" ] && exit 1 ;;
    *"Close these applications"*) [ -e "$U_MOCK_DIR/gum-running-decline" ] && exit 1 ;;
    esac
    [ -e "$U_MOCK_DIR/gum-confirm-decline" ] && exit 1
    exit 0
fi
if [ "$1" = spin ]; then
    shift
    while [ $# -gt 0 ]; do
        if [ "$1" = -- ]; then
            shift
            exec "$@"
        fi
        shift
    done
fi
exit 0'

u_test_mock nvim 'echo "cwd nvim $PWD" >>"$U_MOCK_LOG"'
u_test_mock bat 'exit 0'
u_test_mock sleep 'exit 0'
u_test_mock mas 'exit 0'
u_test_mock sudo 'exec "$@"'
u_test_mock mise 'echo "cwd mise $PWD" >>"$U_MOCK_LOG"
[ -e "$U_MOCK_DIR/exit-mise-$1" ] && exit 1
exit 0'
u_test_mock rustup 'exit 0'
u_test_mock agent-skills 'exit 0'
u_test_mock caveman 'exit 0'
u_test_mock fisher '[ -e "$U_MOCK_DIR/exit-fisher" ] && exit 1; exit 0'
u_test_mock migrate '[ -e "$U_MOCK_DIR/exit-migrate" ] && exit 1; exit 0'
u_test_mock npm 'echo "cwd npm $PWD" >>"$U_MOCK_LOG"
if [ "$1" = outdated ]; then
    if [ -e "$U_MOCK_DIR/npm-outdated.json" ]; then
        cat "$U_MOCK_DIR/npm-outdated.json"
        exit 1
    fi
    echo "{}"
fi
exit 0'

u_test_mock tee '/usr/bin/tee "$@"
tee_status=$?
if [ -e "$U_MOCK_DIR/exit-tee" ]; then
    read -r code <"$U_MOCK_DIR/exit-tee" || true
    exit "$code"
fi
exit "$tee_status"'

u_test_mock open '[ -e "$U_MOCK_DIR/open-always-fail" ] && exit 1
exit 0'

set -gx PATH "$u_mock_bin" $PATH

set -g u_cask_cursor_json '{"token":"cursor","artifacts":[{"app":["Cursor.app"],"target":"/Applications/Cursor.app"},{"binary":["cursor"],"target":"/opt/homebrew/bin/cursor"}]}'
set -g u_cask_calm_json '{"token":"calm","artifacts":[{"app":["Calm.app"],"target":"/Applications/Calm.app"}]}'
set -g u_cask_font_json '{"token":"font-hack","artifacts":[{"font":["Hack-Regular.ttf"]}]}'
set -g u_cask_bad_json '{"token":"bad-target","artifacts":[{"app":["Bad.app"]}]}'

# Multi-line JSON without invoking jq per case, so parsers keep proving they
# read every argument line.
function u_test_write_cask_info
    set -l joined (string join ,\n\ \ \ \  -- $argv)
    printf '{\n  "casks": [\n    %s\n  ]\n}\n' "$joined" >"$U_MOCK_DIR/cask-info.json"
end

function u_test_write_inspect --argument-names bundle_path json
    set -l name "inspect"(string replace -a / _ -- $bundle_path)".json"
    printf '%s\n' $json >"$u_base_fixtures/$name"
    cp "$u_base_fixtures/$name" "$U_MOCK_DIR/$name"
end

function u_test_running --argument-names bundle_id
    printf '%s\n' $argv[2..-1] >"$U_MOCK_DIR/running-"(string replace -a / _ -- $bundle_id)
end

set -g u_test_log_lines
set -g u_test_pids

function u_test_calls --argument-names pattern
    count (string match -r -- $pattern $u_test_log_lines)
end

function u_test_call_line --argument-names pattern
    set -l idx 0
    for line in $u_test_log_lines
        set idx (math $idx + 1)
        if string match -qr -- $pattern $line
            echo $idx
            return
        end
    end
end

function assert_call_before --argument-names earlier_pattern later_pattern description
    set -l earlier_line (u_test_call_line "$earlier_pattern")
    set -l later_line (u_test_call_line "$later_pattern")

    if test -n "$earlier_line"; and test -n "$later_line"; and test "$earlier_line" -lt "$later_line"
        harness_pass "$description"
    else
        harness_fail "$description" \
            'earlier line: '(string escape -- "$earlier_line") \
            'later line:   '(string escape -- "$later_line")
    end
end

function u_test_output_contains --argument-names needle
    if string match -q -- "*$needle*" "$u_test_main_output"
        echo 1
    else
        echo 0
    end
end

# Prepare an isolated per-case fixture/state/log directory so independent
# end-to-end cases can execute concurrently.
function u_test_case --argument-names case_name
    set -l dir "$u_mock_root/cases/$case_name"
    mkdir -p "$dir/fixtures" "$dir/state"
    cp $u_base_fixtures/*.json "$dir/fixtures/"
    set -gx U_MOCK_DIR "$dir/fixtures"
    set -gx U_MOCK_LOG "$dir/calls.log"
    set -g u_case_state "$dir/state"
    printf '' >"$U_MOCK_LOG"
end

function u_test_launch --argument-names case_name start_dir
    set -l dir "$u_mock_root/cases/$case_name"
    test -n "$start_dir"; or set start_dir $repo_root
    /bin/sh -c '
        cd "$1" || exit 1
        out="$2"; status_file="$3"; u_script="$4"
        shift 4
        fish --no-config -c '\''source "$argv[1]"; u_main $argv[2..-1]'\'' "$u_script" "$@" >"$out" 2>&1
        printf "%s\n" "$?" >"$status_file"
    ' _ "$start_dir" "$dir/out" "$dir/status" "$repo_root/bin/u" $argv[3..-1] </dev/null &
    set -ga u_test_pids $last_pid
end

function u_test_load --argument-names case_name
    set -l dir "$u_mock_root/cases/$case_name"
    set -gx U_MOCK_DIR "$dir/fixtures"
    set -gx U_MOCK_LOG "$dir/calls.log"
    set -gx XDG_STATE_HOME "$dir/state"
    set -g u_test_main_status (cat "$dir/status")
    set -g u_test_main_output (string collect <"$dir/out")
    set -g u_test_log_lines (cat "$U_MOCK_LOG")
end

u_test_write_inspect /Applications/Cursor.app '{"path":"/Applications/Cursor.app","bundleId":"com.todesktop.230313mzl4w4u92","pids":[111]}'
u_test_write_inspect /Applications/Calm.app '{"path":"/Applications/Calm.app","bundleId":"com.calm.Calm","pids":[]}'

# u_inspect_app

assert_equal '/Applications/Cursor.app|com.todesktop.230313mzl4w4u92|111' \
    "$(u_inspect_app /Applications/Cursor.app | string replace -a \t '|')" \
    'inspect app emits path, bundle identifier, and PIDs'

assert_equal '/Applications/Calm.app|com.calm.Calm|' \
    "$(u_inspect_app /Applications/Calm.app | string replace -a \t '|')" \
    'inspect app emits an empty PID column for a stopped app'

u_inspect_app /Applications/Missing.app >/dev/null 2>&1
assert_equal 1 $status 'inspect app propagates a helper failure'

u_inspect_app >/dev/null 2>&1
assert_equal 1 $status 'inspect app rejects an empty bundle path'

# ---------------------------------------------------------------------------
# Main flow — launch all independent end-to-end cases concurrently, then verify
# every case in deterministic order.
# ---------------------------------------------------------------------------

set -lx U_TEST_MODE 1
set -lx U_AGENT_SKILLS "$u_mock_bin/agent-skills"
set -lx U_MIGRATE "$u_mock_bin/migrate"

u_test_case no-outdated
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch no-outdated; end

set -l pinned_project (harness_tmpdir)
echo 18.20.8 >$pinned_project/.node-version
u_test_case pinned-project
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch pinned-project $pinned_project; end

u_test_case npm-outdated
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
printf '%s\n' '{"postplan":{},"localtunnel":{}}' >"$U_MOCK_DIR/npm-outdated.json"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch npm-outdated; end

set -l caveman_home (harness_tmpdir)
mkdir -p "$caveman_home/.caveman"
u_test_case caveman-sync
printf '%s\n' '{"@caveman-ai/cli":{}}' >"$U_MOCK_DIR/npm-outdated.json"
begin; set -lx HOME "$caveman_home"; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch caveman-sync $repo_root npm; end

u_test_case caveman-skip
printf '%s\n' '{"localtunnel":{}}' >"$U_MOCK_DIR/npm-outdated.json"
begin; set -lx HOME "$caveman_home"; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch caveman-skip $repo_root npm; end

u_test_case fisher-failure
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
touch "$U_MOCK_DIR/exit-fisher"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch fisher-failure; end

u_test_case mise-failure
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
touch "$U_MOCK_DIR/exit-mise-upgrade"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch mise-failure; end

u_test_case migrate-failure
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
touch "$U_MOCK_DIR/exit-migrate"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch migrate-failure; end

u_test_case confirm-decline
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
touch "$U_MOCK_DIR/gum-confirm-decline"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch confirm-decline; end

u_test_case outdated-failure
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
printf '6\n' >"$U_MOCK_DIR/exit-brew-outdated"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch outdated-failure; end

u_test_case doctor-failure
printf '%s\n' '{"formulae":[],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
printf '4\n' >"$U_MOCK_DIR/exit-brew-doctor"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch doctor-failure; end

u_test_case formula-only
printf '%s\n' '{"formulae":[{"name":"jq"},{"name":"fish"}],"casks":[]}' >"$U_MOCK_DIR/outdated.json"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch formula-only; end

u_test_case formula-failure
printf '%s\n' '{"formulae":[{"name":"jq"}],"casks":[{"name":"font-hack"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_font_json
printf '7\n' >"$U_MOCK_DIR/exit-brew-upgrade-formula-jq"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch formula-failure; end

u_test_case non-app-cask
printf '%s\n' '{"formulae":[],"casks":[{"name":"font-hack"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_font_json
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch non-app-cask; end

u_test_case cleanup-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"font-hack"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_font_json
printf '8\n' >"$U_MOCK_DIR/exit-brew-cleanup"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch cleanup-failure; end

u_test_case info-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"},{"name":"calm"}]}' >"$U_MOCK_DIR/outdated.json"
printf '3\n' >"$U_MOCK_DIR/exit-brew-info"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch info-failure; end

u_test_case preparation-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"bad-target"},{"name":"calm"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_bad_json $u_cask_calm_json
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch preparation-failure; end

u_test_case eligible-casks
printf '%s\n' '{"formulae":[{"name":"jq"}],"casks":[{"name":"cursor"},{"name":"calm"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json $u_cask_calm_json
u_test_running com.todesktop.230313mzl4w4u92 111 -
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch eligible-casks; end

u_test_case cask-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"},{"name":"calm"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json $u_cask_calm_json
printf '9\n' >"$U_MOCK_DIR/exit-brew-upgrade-cask-cursor"
u_test_running com.todesktop.230313mzl4w4u92 111 -
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch cask-failure; end

u_test_case deliberate-skip
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"},{"name":"font-hack"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json $u_cask_font_json
touch "$U_MOCK_DIR/gum-running-decline"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch deliberate-skip; end

u_test_case force-decline
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json
u_test_running com.todesktop.230313mzl4w4u92 111
touch "$U_MOCK_DIR/gum-force-decline"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch force-decline; end

u_test_case force-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json
u_test_running com.todesktop.230313mzl4w4u92 111
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch force-failure; end

u_test_case recheck-appears
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json
u_test_running com.todesktop.230313mzl4w4u92 111 - 222
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch recheck-appears; end

u_test_case reopen-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_cursor_json
u_test_running com.todesktop.230313mzl4w4u92 111 -
touch "$U_MOCK_DIR/open-always-fail"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch reopen-failure; end

u_test_case tee-failure
printf '%s\n' '{"formulae":[],"casks":[{"name":"calm"}]}' >"$U_MOCK_DIR/outdated.json"
u_test_write_cask_info $u_cask_calm_json
printf '1\n' >"$U_MOCK_DIR/exit-tee"
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch tee-failure; end

for case in INT:130 TERM:143
    set -l signal (string split : -- $case)[1]
    u_test_case interrupted-$signal
    printf '%s\n' '{"formulae":[],"casks":[{"name":"cursor"},{"name":"calm"}]}' >"$U_MOCK_DIR/outdated.json"
    u_test_write_cask_info $u_cask_cursor_json $u_cask_calm_json
    u_test_running com.todesktop.230313mzl4w4u92 111 -
    echo $signal >"$U_MOCK_DIR/signal-brew-upgrade-cask-cursor"
    begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch interrupted-$signal; end
end

u_test_case sections-selected
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch sections-selected $repo_root mas fisher; end

u_test_case sections-unknown
begin; set -lx XDG_STATE_HOME "$u_case_state"; u_test_launch sections-unknown $repo_root brw; end

wait $u_test_pids

# Verify all cases in deterministic order

u_test_load no-outdated
assert_equal 0 $u_test_main_status 'main succeeds when no packages are outdated'
assert_equal 1 (u_test_calls '^nvim ') \
    'main performs all Neovim maintenance in one invocation'
assert_equal 1 (u_test_calls '^nvim --headless \+lua vim\.pack\.update\(nil, \{ force = true \}\) \+qa$') \
    'the Neovim invocation carries every maintenance command'
assert_equal 1 (u_test_calls '^brew update$') \
    'main end-to-end cases use the Homebrew update mock'
assert_equal 1 (u_test_calls '^brew outdated --json=v2$') \
    'main discovers outdated packages with one JSON call'
assert_equal 0 (u_test_calls '^brew upgrade ') \
    'main runs no upgrade when the outdated document is empty'
assert_equal 0 (u_test_calls '^brew cleanup ') \
    'main preserves the no-outdated path without cleanup'
assert_equal 1 (u_test_calls '^brew doctor$') \
    'main still doctors Homebrew when nothing is outdated'
assert_equal 1 (u_test_calls '^sudo mas upgrade$') 'main upgrades App Store apps as root'
assert_equal 1 (u_test_calls '^rustup update$') 'main updates the Rust toolchain'
assert_call_before '^mise install$' '^mise upgrade$' \
    'main installs newly declared runtimes before upgrading the rest'
assert_call_before '^mise upgrade$' '^npm ' \
    'main upgrades runtimes before npm globals, so they upgrade under the patched Node'
assert_call_before '^mise install$' '^migrate' \
    'main runs pending migrations only after installing the runtimes they may depend on'
assert_equal 1 (u_test_calls '^agent-skills update$') 'main updates the agent skills'
assert_equal 1 (u_test_calls '^fisher update$') 'main updates Fisher plugins'
assert_equal 0 (u_test_calls '^npm install ') 'main installs nothing when no npm global is outdated'
assert_equal 1 (count $XDG_STATE_HOME/u/u-*.txt) 'main logs under XDG_STATE_HOME'

u_test_load pinned-project
assert_equal 0 (u_test_calls "^cwd .* "(string escape --style=regex -- $pinned_project)"\$") \
    'main started in a pinned project runs no runtime from that project'
assert_equal 'mise npm nvim' "$(string match -rg "^cwd (\S+) "(string escape --style=regex -- $HOME)"\$" -- $u_test_log_lines | sort -u | string join ' ')" \
    'main runs mise, npm, and Neovim maintenance from the home directory'

u_test_load npm-outdated
assert_equal 0 $u_test_main_status 'main succeeds when npm globals are outdated'
assert_equal 1 (u_test_calls '^npm install -g localtunnel@latest$') \
    'main upgrades outdated npm globals except the pinned postplan'

u_test_load caveman-sync
assert_equal 0 $u_test_main_status 'main succeeds when syncing Caveman runtime after CLI upgrade'
assert_equal 1 (u_test_calls '^npm install -g @caveman-ai/cli@latest$') \
    'main upgrades outdated @caveman-ai/cli'
assert_equal 1 (u_test_calls '^caveman setup --install$') \
    'main refreshes Caveman companion binaries when @caveman-ai/cli upgrades'

u_test_load caveman-skip
assert_equal 0 (u_test_calls '^caveman ') \
    'main skips Caveman runtime refresh when other npm globals upgrade'

u_test_load fisher-failure
assert_equal 1 $u_test_main_status 'a failed updater produces an aggregate failure'
assert_equal 1 (u_test_output_contains 'fisher update failed') \
    'main reports the failed updater in the final details'

u_test_load mise-failure
assert_equal 1 $u_test_main_status 'a failed runtime upgrade produces an aggregate failure'
assert_equal 1 (u_test_output_contains 'mise upgrade failed') \
    'main reports the failed runtime upgrade in the final details'
assert_equal 1 (u_test_calls '^fisher update$') \
    'a failed runtime upgrade does not stop later maintenance'

u_test_load migrate-failure
assert_equal 1 $u_test_main_status 'an unfinished migration produces an aggregate failure'
assert_equal 1 (u_test_calls '^fisher update$') \
    'an unfinished migration does not stop later maintenance'

u_test_load confirm-decline
assert_equal 1 $u_test_main_status 'declining the initial confirmation aborts the run'
assert_equal 0 (u_test_calls '^nvim ') \
    'declining the initial confirmation stops before maintenance'

u_test_load outdated-failure
assert_equal 6 $u_test_main_status 'outdated discovery preserves the Homebrew failure status'
assert_equal 0 (u_test_calls '^brew upgrade ') \
    'failed outdated discovery stops before package upgrades'
assert_equal 0 (u_test_calls '^brew doctor$') \
    'failed outdated discovery stops before Homebrew doctor'

u_test_load doctor-failure
assert_equal 1 $u_test_main_status 'Homebrew doctor failure produces an aggregate failure'
assert_equal 1 (u_test_output_contains 'all [brew-doctor]: brew doctor failed') \
    'main surfaces a Homebrew doctor failure in final details'

u_test_load formula-only
assert_equal 0 $u_test_main_status 'main succeeds after a formula-only upgrade'
assert_equal 1 (u_test_calls '^brew upgrade --formula jq fish$') \
    'main upgrades named formulae in one formula-only command'
assert_equal 0 (u_test_calls '^brew upgrade --cask ') \
    'formula-only updates never invoke a cask upgrade'

u_test_load formula-failure
assert_equal 7 $u_test_main_status 'formula upgrade failure is fail-fast'
assert_equal 0 (u_test_calls '^brew info --cask ') \
    'formula failure stops before cask preparation'
assert_equal 0 (u_test_calls '^brew doctor$') \
    'formula failure stops before Homebrew doctor'

u_test_load non-app-cask
assert_equal 0 $u_test_main_status 'main upgrades a non-app cask'
assert_equal 1 (u_test_calls '^brew upgrade --cask font-hack$') \
    'a non-app cask upgrades in its own cask-only command'
assert_equal 0 (u_test_calls '^osascript ') \
    'a non-app cask uses no application lifecycle operations'

u_test_load cleanup-failure
assert_equal 1 $u_test_main_status 'Homebrew cleanup failure produces an aggregate failure'
assert_equal 1 (u_test_calls '^brew doctor$') \
    'main still doctors Homebrew after cleanup fails'
assert_equal 1 (u_test_output_contains 'all [brew-cleanup]: brew cleanup --prune=all failed') \
    'main surfaces a Homebrew cleanup failure in final details'

u_test_load info-failure
assert_equal 1 $u_test_main_status 'a failed batched metadata call fails the run'
assert_equal 0 (u_test_calls '^brew upgrade --cask ') \
    'no cask upgrades without trustworthy metadata'
assert_equal 1 (u_test_output_contains 'Failed casks (2): cursor, calm') \
    'a failed metadata call fails every outdated cask'

u_test_load preparation-failure
assert_equal 1 $u_test_main_status 'cask preparation failure produces a final failure'
assert_equal 0 (u_test_calls '^brew upgrade --cask bad-target$') \
    'main never upgrades a cask with unreliable app metadata'
assert_equal 1 (u_test_calls '^brew upgrade --cask calm$') \
    'main continues to a later cask after preparation fails'
assert_equal 1 (u_test_output_contains 'Failed casks (1): bad-target') \
    'main names a preparation failure in the failed-cask group'

u_test_load eligible-casks
assert_equal 0 $u_test_main_status 'main upgrades eligible casks independently'
assert_call_before '^brew upgrade --formula jq$' '^brew info --cask --json=v2 cursor calm$' \
    'main completes the formula phase before preparing casks'
assert_equal 1 (u_test_calls '^brew info --cask --json=v2 cursor calm$') \
    'main fetches metadata for every outdated cask in one batched call'
assert_call_before '^brew info --cask --json=v2 cursor calm$' '^gum confirm Close these applications' \
    'main prepares every cask before consolidated approval'
assert_equal 1 (u_test_calls '^gum confirm Close these applications') \
    'main obtains one consolidated lifecycle approval'
assert_call_before ' terminate com\.todesktop' '^brew upgrade --cask cursor$' \
    'main stops a running app before its cask upgrade'
assert_equal 1 (u_test_calls '^brew upgrade --cask cursor$') \
    'main upgrades the first eligible cask individually'
assert_equal 1 (u_test_calls '^brew upgrade --cask calm$') \
    'main upgrades the later eligible cask individually'
assert_equal 1 (u_test_calls '^open /Applications/Cursor\.app$') \
    'main reopens an initially running app after its cask upgrade'
assert_call_before '^brew upgrade --cask cursor$' '^open /Applications/Cursor\.app$' \
    'main reopens an app only after its cask attempt'
assert_call_before '^open /Applications/Cursor\.app$' '^brew upgrade --cask calm$' \
    'main reopens one cask before attempting the next'
assert_equal 1 (u_test_output_contains 'Cask summary: 2 upgraded, 0 skipped, 0 failed') \
    'main prints successful cask aggregate counts'
assert_equal 1 (u_test_output_contains 'Upgraded casks (2): cursor, calm') \
    'main names upgraded casks separately'
assert_equal 1 (u_test_output_contains 'Skipped casks (0): none') \
    'main reports an empty skipped-cask group separately'
assert_equal 1 (u_test_output_contains 'Failed casks (0): none') \
    'main reports an empty failed-cask group separately'

u_test_load cask-failure
assert_equal 1 $u_test_main_status 'one cask failure produces final nonzero status'
assert_equal 1 (u_test_calls '^brew upgrade --cask cursor$') \
    'main attempts the failing cask once'
assert_equal 1 (u_test_calls '^brew upgrade --cask calm$') \
    'main continues to a later cask after one cask fails'
assert_equal 1 (u_test_calls '^open /Applications/Cursor\.app$') \
    'main reopens the failed cask application'
assert_equal 1 (u_test_calls '^brew cleanup --prune=all$') \
    'main cleans up Homebrew after a cask-level failure'
assert_equal 1 (u_test_calls '^brew doctor$') \
    'main doctors Homebrew after a cask-level failure'
assert_equal 1 (u_test_output_contains 'Cask summary: 1 upgraded, 0 skipped, 1 failed') \
    'main prints failed casks in aggregate counts'
assert_equal 1 (u_test_output_contains 'Failed casks (1): cursor') \
    'main names failed casks separately'
assert_equal 1 (u_test_output_contains 'brew upgrade phase completed with failures') \
    'main never prints an unconditional success message after a cask failure'

u_test_load deliberate-skip
assert_equal 0 $u_test_main_status 'a deliberate lifecycle decline is not a command failure'
assert_equal 0 (u_test_calls '^brew upgrade --cask cursor$') \
    'main does not upgrade a deliberately skipped running-app cask'
assert_equal 1 (u_test_calls '^brew upgrade --cask font-hack$') \
    'main still upgrades a non-running cask after a deliberate skip'
assert_equal 1 (u_test_output_contains 'Skipped casks (1): cursor') \
    'main reports deliberately skipped casks separately'
assert_equal 1 (u_test_output_contains 'Cask summary: 1 upgraded, 1 skipped, 0 failed') \
    'main keeps skip and failure counts separate'
assert_equal 1 (u_test_output_contains 'brew upgrade phase completed with skipped casks') \
    'main identifies a phase that completed with deliberate skips'

u_test_load force-decline
assert_equal 0 $u_test_main_status 'declining force termination remains a deliberate skip'
assert_equal 0 (u_test_calls '^brew upgrade --cask cursor$') \
    'main never upgrades a cask whose force termination was declined'
assert_equal 0 (u_test_calls '^open ') \
    'an app that never closed is never reopened'
assert_equal 1 (u_test_output_contains 'Skipped casks (1): cursor') \
    'main classifies a declined force termination as skipped'
assert_equal 1 (u_test_output_contains 'Failed casks (0): none') \
    'main does not misclassify a declined force termination as failed'

u_test_load force-failure
assert_equal 1 $u_test_main_status 'an unsuccessful approved force termination fails the run'
assert_equal 0 (u_test_calls '^brew upgrade --cask cursor$') \
    'main never upgrades a cask whose application could not be stopped'
assert_equal 1 (u_test_output_contains 'Failed casks (1): cursor') \
    'main classifies an unsuccessful force termination as failed'

u_test_load recheck-appears
assert_equal 0 $u_test_main_status 'an instance appearing before upgrade is a deliberate skip'
assert_equal 0 (u_test_calls '^brew upgrade --cask cursor$') \
    'main never upgrades under an application instance that appeared'
assert_equal 1 (u_test_calls '^open /Applications/Cursor\.app$') \
    'main reopens the app it closed when the recheck skips'
assert_equal 1 (u_test_output_contains 'an application instance appeared before upgrade') \
    'main names the recheck skip reason'
assert_equal 1 (u_test_output_contains 'Skipped casks (1): cursor') \
    'main classifies a recheck skip as skipped'

u_test_load reopen-failure
assert_equal 1 $u_test_main_status 'a failed reopen produces final nonzero status'
assert_equal 1 (u_test_calls '^brew upgrade --cask cursor$') \
    'the upgrade itself still ran before the failed reopen'
assert_equal 3 (u_test_calls '^open /Applications/Cursor\.app$') \
    'the per-cask reopen, final sweep, and exit handler each retry the open'
assert_equal 1 (u_test_output_contains 'unable to reopen /Applications/Cursor.app') \
    'main surfaces the reopen failure in final details'

u_test_load tee-failure
assert_equal 0 $u_test_main_status 'a tee failure does not replace successful brew pipeline status'
assert_equal 1 (u_test_output_contains 'Cask summary: 1 upgraded, 0 skipped, 0 failed') \
    'main counts the cask upgrade from brew status rather than tee status'

for case in INT:130 TERM:143
    set -l signal (string split : -- $case)[1]
    set -l expected_status (string split : -- $case)[2]
    u_test_load interrupted-$signal
    assert_equal $expected_status $u_test_main_status \
        "SIG$signal during a cask upgrade is reported as an interruption, not success"
    assert_equal 1 (u_test_calls '^open /Applications/Cursor\.app$') \
        "SIG$signal during a cask upgrade reopens the application it closed"
    assert_equal 0 (u_test_calls '^brew upgrade --cask calm$') \
        "SIG$signal stops the run before the next cask"
end

u_test_load sections-selected
assert_equal 0 $u_test_main_status 'a run limited to named sections succeeds'
assert_equal 1 (u_test_calls '^sudo mas upgrade$') 'a named section runs'
assert_equal 1 (u_test_calls '^fisher update$') 'every named section runs'
assert_equal 0 (u_test_calls '^brew ') 'an unnamed section is skipped'
assert_equal 0 (u_test_calls '^nvim ') 'an unnamed section before the named ones is skipped'
assert_equal 0 (u_test_calls '^npm ') 'an unnamed step section is skipped'

u_test_load sections-unknown
assert_equal 2 $u_test_main_status 'an unknown section name is rejected'
assert_equal 0 (u_test_calls '^nvim ') 'an unknown section name stops before any work'

harness_exit
