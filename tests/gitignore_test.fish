#!/usr/bin/env fish
# Credentials and runtime state never ride into a commit, and hand-written
# configuration is never silently ignored. Run: fish tests/gitignore_test.fish
#
# Checks .gitignore together with git/ignore, the global excludes file this
# repository installs, regardless of what the running machine has configured.

set -g repo_root (path resolve (dirname (status filename))/..)
source $repo_root/tests/lib/harness.fish

set -l expected_ignored \
    fish/local/secrets.fish \
    fish/fish_variables \
    fish/conf.d/plugin-installed-by-fisher.fish \
    claude/.credentials.json \
    claude/history.jsonl \
    claude/projects/project/session.jsonl \
    claude/a-file-a-future-version-invents.json \
    opencode/opencode.json \
    opencode/skills/ardia \
    opencode/plugins/rtk.ts \
    ponytail/state.json \
    github-copilot/apps.json \
    monid/state.json \
    herdr/session.json \
    herdr/herdr.sock.agent \
    herdr/session-snapshots/session-1-1-0.json \
    karabiner/automatic_backups/karabiner_20261026.json \
    legcord/Cookies \
    legcord/storage/settings.json \
    omniwm/shell/shell.toml \
    omniwm/shell/default/widgets/workspaces/init.luau \
    ardia/plugins/cli/plugin.json \
    ardia/plugins/cli/bin/ardia-core \
    .asc/config.json \
    .asc/keys/AuthKey_ABC123DEFG.p8 \
    AuthKey_ABC123DEFG.p8 \
    nested/AuthKey_ABC123DEFG.p8 \
    .local/docs/research.md

set -l expected_tracked \
    claude/CLAUDE.md \
    claude/settings.json \
    opencode/AGENTS.md \
    opencode/opencode.jsonc \
    ponytail/config.json \
    fish/conf.d/10-env.fish \
    fish/conf.d/50-mise.fish \
    fish/functions/reload.fish \
    fish/functions/q.fish \
    fish/q-prompt.md \
    herdr/config.toml \
    karabiner/karabiner.json \
    lazygit/config.yml \
    mise/mise.toml \
    omniwm/settings.toml \
    .asc/workflow.json \
    agents/skill-lock.json

# Query every path in one git invocation instead of spawning git per assertion.
set -l matched (printf '%s\0' $expected_ignored $expected_tracked \
    | git -C $repo_root -c core.excludesFile=$repo_root/git/ignore check-ignore --no-index -z --stdin \
    | string split0)

for path in $expected_ignored
    set -l state tracked
    contains -- $path $matched; and set state ignored
    assert_equal ignored $state "$path stays out of commits"
end

for path in $expected_tracked
    set -l state tracked
    contains -- $path $matched; and set state ignored
    assert_equal tracked $state "$path can be committed"
end

harness_exit
