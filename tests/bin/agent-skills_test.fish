#!/usr/bin/env fish

set -g repo_root (path resolve (dirname (status filename))/../..)
source $repo_root/tests/lib/harness.fish

set -g root (harness_tmpdir)
set -gx HOME $root/home
set -gx XDG_STATE_HOME $root/state
set -gx MOCK_LOG $root/calls.log
set -gx MOCK_DIR $root/fixtures
mkdir -p $HOME $MOCK_DIR $root/bin

# Installers are replaced by executables first in PATH; gh serves one tree
# fixture per repository and fails for any repository without one.
printf '#!/bin/sh\necho "npx $*" >>"$MOCK_LOG"\ncase " $* " in *" -s code-review "*) mkdir -p .agents/skills/code-review; printf -- "---\\nname: code-review\\ndescription: upstream\\n---\\nbody\\n" >.agents/skills/code-review/SKILL.md;; esac\n' >$root/bin/npx
printf '#!/bin/sh\necho "gh $*" >>"$MOCK_LOG"\nf="$MOCK_DIR/tree-$(echo "$2" | cut -d/ -f2-3 | tr / _).json"\ntest -e "$f" || exit 1\ncat "$f"\n' >$root/bin/gh
printf '#!/bin/sh\necho "ardia $*" >>"$MOCK_LOG"\ntest ! -e "$MOCK_DIR/ardia-fail" || exit 1\nfor name in ardia cua-driver; do\n  mkdir -p "$HOME/.agents/skills/$name"\n  cp -R "$MOCK_DIR/ardia-pack/$name/." "$HOME/.agents/skills/$name/" || exit 1\ndone\n' >$root/bin/ardia
chmod +x $root/bin/npx $root/bin/gh $root/bin/ardia
set -gx PATH $root/bin $PATH

set -g AGENT_SKILLS_TEST_MODE 1
source $repo_root/bin/agent-skills
set -g agent_skills_lock $root/skill-lock.json

function write_lock
    printf '%s\n' '{"version":3,"skills":{
        "tdd":{"source":"acme/skills","sourceType":"github","sourceUrl":"https://github.com/acme/skills.git","skillPath":"skills/tdd/SKILL.md","skillFolderHash":"t1"},
        "grill":{"source":"acme/skills","sourceType":"github","sourceUrl":"https://github.com/acme/skills.git","skillPath":"skills/grill/SKILL.md","skillFolderHash":"g1"},
        "solo":{"source":"bob/solo","sourceType":"github","sourceUrl":"https://github.com/bob/solo.git","skillPath":"SKILL.md","skillFolderHash":"root1"},
        "local":{"source":"https://example.com/x.git","sourceType":"git","sourceUrl":"https://example.com/x.git","skillPath":"SKILL.md"}
    }}' >$agent_skills_lock
end

function add_skill --argument-names name
    mkdir -p $HOME/.agents/skills/$name
    for file in SKILL.md $argv[2..-1]
        touch $HOME/.agents/skills/$name/$file
    end
end

function calls --argument-names pattern
    grep -c -e $pattern $MOCK_LOG
end

write_lock

# link: both lock paths lead to the tracked lock; a real file is kept aside.

mkdir -p $HOME/.agents
echo untracked >$HOME/.agents/.skill-lock.json
agent_skills_link_lock 2>/dev/null
assert_equal 0 $status 'link succeeds'
assert_equal $agent_skills_lock (readlink $HOME/.agents/.skill-lock.json) 'the home lock links to the tracked lock'
assert_equal $agent_skills_lock (readlink $XDG_STATE_HOME/skills/.skill-lock.json) 'the XDG lock links to the tracked lock'
assert_equal untracked (cat $HOME/.agents/.skill-lock.json.*.bak) 'an untracked lock is moved aside, not deleted'
agent_skills_link_lock
assert_equal 1 (count $HOME/.agents/.skill-lock.json.*.bak) 'a correct link is left alone'

# Ardia installs one canonical bundle; each harness reads that same content.

for name in ardia cua-driver
    mkdir -p $MOCK_DIR/ardia-pack/$name/references
    printf '%s\n' $name >$MOCK_DIR/ardia-pack/$name/SKILL.md
    printf '{"vendor":"ardia","skill":"%s"}\n' $name >$MOCK_DIR/ardia-pack/$name/.ardia-skill
    echo reference >$MOCK_DIR/ardia-pack/$name/references/use.md
end
printf '' >$MOCK_LOG
agent_skills_ardia
assert_equal 0 $status 'a missing Ardia bundle installs successfully'
assert_equal 1 (calls '^ardia skills install --target codex$') 'Ardia installs only into the canonical skills directory'
assert_equal 1 (calls '^ardia ') 'Ardia does not install separate harness copies'
for directory in $HOME/.claude/skills $HOME/.config/opencode/skills
    for name in ardia cua-driver
        assert_equal $HOME/.agents/skills/$name (readlink $directory/$name) "$directory/$name links to its canonical skill"
        rm $directory/$name
        cp -R $HOME/.agents/skills/$name $directory/$name
    end
end
agent_skills_link_ardia
assert_equal 0 $status 'identical vendor copies migrate to links'
for directory in $HOME/.claude/skills $HOME/.config/opencode/skills
    for name in ardia cua-driver
        assert_equal $HOME/.agents/skills/$name (readlink $directory/$name) "$directory/$name no longer duplicates its skill"
        assert_equal reference (cat $directory/$name/references/use.md) 'sibling resources remain accessible'
    end
end
agent_skills_link_ardia
assert_equal 0 $status 'linking an already shared Ardia bundle succeeds'

mv $HOME/.claude/skills $root/claude-skills
ln -s $HOME/.agents/skills $HOME/.claude/skills
agent_skills_link_ardia
assert_equal 0 $status 'an existing link of the whole skills directory is preserved'
for name in ardia cua-driver
    assert_equal $name (cat $HOME/.agents/skills/$name/SKILL.md) 'a parent-directory alias never deletes canonical content'
end
rm $HOME/.claude/skills
mv $root/claude-skills $HOME/.claude/skills

# Conflicts stop before the vendor installer can overwrite the canonical copy.

rm $HOME/.agents/skills/cua-driver/.ardia-skill
printf '' >$MOCK_LOG
agent_skills_ardia 2>/dev/null
assert_equal 1 $status 'an unmanaged canonical Cua pack is not treated as the bundled version'
assert_equal cua-driver (cat $HOME/.agents/skills/cua-driver/SKILL.md) 'an unmanaged canonical pack stays intact'
assert_equal 0 (calls '^ardia ') 'canonical ownership conflicts stop before installing'
cp $MOCK_DIR/ardia-pack/cua-driver/.ardia-skill $HOME/.agents/skills/cua-driver/.ardia-skill

set -l duplicate $HOME/.config/opencode/skills/ardia
rm $duplicate
cp -R $HOME/.agents/skills/ardia $duplicate
echo custom >$duplicate/SKILL.md
printf '' >$MOCK_LOG
agent_skills_ardia 2>/dev/null
assert_equal 1 $status 'a modified harness copy blocks bundle updates'
assert_equal custom (cat $duplicate/SKILL.md) 'a modified harness copy is preserved'
assert_equal 0 (calls '^ardia ') 'the installer does not run after a copy conflict'
rm -r $duplicate
cp -R $HOME/.agents/skills/ardia $duplicate
rm $duplicate/.ardia-skill
agent_skills_link_ardia 2>/dev/null
assert_equal 1 $status 'an unmarked directory is not adopted'
test -d $duplicate; and not test -L $duplicate
assert_equal 0 $status 'an unmarked directory remains intact'
rm -r $duplicate
ln -s $root/unrelated $duplicate
agent_skills_link_ardia 2>/dev/null
assert_equal 1 $status 'a conflicting symlink is refused'
assert_equal $root/unrelated (readlink $duplicate) 'a conflicting symlink is preserved'
rm $duplicate
agent_skills_link_ardia

# Antigravity: canonical skills sync as real files (no symlinks into ~/.agents),
# legacy symlink directories migrate, stale skills/files go, and unmanaged
# directories or conflicting symlinks stay intact.

add_skill tdd DEEPENING.md
mkdir -p $HOME/.agents/skills/tdd/agents
printf 'tdd v1\n' >$HOME/.agents/skills/tdd/SKILL.md
printf 'deep v1\n' >$HOME/.agents/skills/tdd/DEEPENING.md
printf 'helper v1\n' >$HOME/.agents/skills/tdd/agents/helper.md
add_skill ephemeral

mkdir -p $HOME/.gemini/config/skills/gone $HOME/.gemini/config/skills/tdd $HOME/.gemini/config/skills/mine
ln -s $root/missing $HOME/.gemini/config/skills/gone/SKILL.md
ln -s $HOME/.agents/skills/tdd/SKILL.md $HOME/.gemini/config/skills/tdd/SKILL.md
ln -s $HOME/.agents/skills/tdd/DEEPENING.md $HOME/.gemini/config/skills/tdd/DEEPENING.md
ln -s $root/missing $HOME/.gemini/config/skills/tdd/OLD.md
printf 'unmanaged\n' >$HOME/.gemini/config/skills/mine/SKILL.md

agent_skills_link_antigravity
assert_equal 0 $status 'Antigravity skill sync succeeds'
test -f $HOME/.gemini/config/skills/tdd/SKILL.md; and not test -L $HOME/.gemini/config/skills/tdd/SKILL.md
assert_equal 0 $status 'SKILL.md is synced as a real file for Antigravity'
assert_equal 'tdd v1' (cat $HOME/.gemini/config/skills/tdd/SKILL.md) 'SKILL.md content matches canonical skill'
test -f $HOME/.gemini/config/skills/tdd/DEEPENING.md; and not test -L $HOME/.gemini/config/skills/tdd/DEEPENING.md
assert_equal 0 $status 'sibling files are synced as real files for Antigravity'
test -f $HOME/.gemini/config/skills/tdd/agents/helper.md; and not test -L $HOME/.gemini/config/skills/tdd/agents/helper.md
assert_equal 0 $status 'nested skill subdirectories are synced as real files'
assert_equal 'helper v1' (cat $HOME/.gemini/config/skills/tdd/agents/helper.md) 'nested file content matches canonical skill'
test -e $HOME/.gemini/config/skills/tdd/OLD.md; or test -L $HOME/.gemini/config/skills/tdd/OLD.md
assert_equal 1 $status 'legacy dangling links are dropped during migration'
test -d $HOME/.gemini/config/skills/gone
assert_equal 1 $status 'a legacy removed skill leaves no Antigravity directory'
assert_equal 'unmanaged' (cat $HOME/.gemini/config/skills/mine/SKILL.md) 'real files in the Antigravity folder are kept'
test -e $HOME/.gemini/config/skills/mine/.agent-skills-managed
assert_equal 1 $status 'unmanaged skills receive no managed marker'

# Re-sync updates edited/added/deleted files and removes deleted managed skills.
printf 'tdd v2\n' >$HOME/.agents/skills/tdd/SKILL.md
printf 'extra v2\n' >$HOME/.agents/skills/tdd/EXTRA.md
rm $HOME/.agents/skills/tdd/DEEPENING.md
rm -r $HOME/.agents/skills/ephemeral
agent_skills_link_antigravity
assert_equal 0 $status 're-syncing updated skills succeeds'
assert_equal 'tdd v2' (cat $HOME/.gemini/config/skills/tdd/SKILL.md) 'edited skill content updates in Antigravity'
test -f $HOME/.gemini/config/skills/tdd/EXTRA.md; and not test -L $HOME/.gemini/config/skills/tdd/EXTRA.md
assert_equal 0 $status 'newly added sibling files sync to Antigravity'
test -e $HOME/.gemini/config/skills/tdd/DEEPENING.md
assert_equal 1 $status 'deleted sibling files are removed from Antigravity'
test -d $HOME/.gemini/config/skills/ephemeral
assert_equal 1 $status 'a removed managed skill is cleaned up from Antigravity'
assert_equal 'unmanaged' (cat $HOME/.gemini/config/skills/mine/SKILL.md) 'unmanaged skills survive managed cleanup'

# Re-syncing an unchanged managed skill skips rewriting it, while a same-length
# edit still triggers a refresh.
set -l marker_inode (stat -f '%i' $HOME/.gemini/config/skills/tdd/.agent-skills-managed)
agent_skills_link_antigravity
assert_equal 0 $status 'no-op Antigravity re-sync succeeds'
assert_equal $marker_inode (stat -f '%i' $HOME/.gemini/config/skills/tdd/.agent-skills-managed) \
    'unchanged managed skills are skipped without rewriting'
printf 'tdd v3\n' >$HOME/.agents/skills/tdd/SKILL.md
agent_skills_link_antigravity
assert_equal 0 $status 'same-length edit re-sync succeeds'
assert_equal 'tdd v3' (cat $HOME/.gemini/config/skills/tdd/SKILL.md) \
    'same-length rapid edit still updates Antigravity copy'

# Unmanaged files and conflicting symlinks are never overwritten.
add_skill clash
mkdir -p $HOME/.gemini/config/skills/clash
printf 'local clash\n' >$HOME/.gemini/config/skills/clash/SKILL.md

add_skill clash-link
mkdir -p $root/unrelated
printf 'unrelated\n' >$root/unrelated/SKILL.md
ln -s $root/unrelated $HOME/.gemini/config/skills/clash-link

add_skill clash-inner
mkdir -p $HOME/.gemini/config/skills/clash-inner
ln -s $root/unrelated/SKILL.md $HOME/.gemini/config/skills/clash-inner/SKILL.md

agent_skills_link_antigravity 2>$root/agy.err
assert_equal 1 $status 'unmanaged collisions and conflicting symlinks fail the Antigravity sync'
assert_equal 'local clash' (cat $HOME/.gemini/config/skills/clash/SKILL.md) 'an unmanaged real-file collision is preserved'
assert_equal $root/unrelated (readlink $HOME/.gemini/config/skills/clash-link) 'a conflicting top-level skill symlink is preserved'
assert_equal $root/unrelated/SKILL.md (readlink $HOME/.gemini/config/skills/clash-inner/SKILL.md) 'a conflicting inner skill symlink is preserved'
assert_equal 3 (grep -c 'refusing to replace unmanaged Antigravity skill' $root/agy.err) 'each Antigravity collision is reported'

rm -r $HOME/.agents/skills/clash $HOME/.agents/skills/clash-link $HOME/.agents/skills/clash-inner \
    $HOME/.gemini/config/skills/clash $HOME/.gemini/config/skills/clash-inner $root/unrelated
rm $HOME/.gemini/config/skills/clash-link $root/agy.err

# restore: only missing skills are installed, one CLI call per source.

printf '' >$MOCK_LOG
agent_skills_restore
assert_equal 0 $status 'restore succeeds'
assert_equal 1 (calls '^npx -y skills@1.7.4 add https://github.com/acme/skills.git -g -a claude-code codex -s grill -y$') \
    'restore installs only the missing skill of a partly installed source'
assert_equal 1 (calls '^npx -y skills@1.7.4 add https://github.com/bob/solo.git -g -a claude-code codex -s solo -y$') \
    'restore installs a missing single-skill source'
assert_equal 3 (calls '^npx ') 'restore makes one install call per source with missing skills'
assert_equal 1 (calls '^ardia skills install --target codex$') 'restore includes the Ardia bundle'
touch $MOCK_DIR/ardia-fail
agent_skills_restore >/dev/null 2>&1
assert_equal 1 $status 'restore reports a failed Ardia install'
rm $MOCK_DIR/ardia-fail

# update: only skills whose folder hash moved are re-installed.

printf '%s\n' '{"sha":"rootX","tree":[{"path":"skills/tdd","type":"tree","sha":"t2"},{"path":"skills/grill","type":"tree","sha":"g1"}]}' >$MOCK_DIR/tree-acme_skills.json
printf '%s\n' '{"sha":"root1","tree":[]}' >$MOCK_DIR/tree-bob_solo.json
printf '' >$MOCK_LOG
agent_skills_update 2>$root/update.err
assert_equal 0 $status 'update succeeds'
assert_equal 1 (calls '^gh api repos/acme/skills/git/trees/HEAD?recursive=1$') 'update reads each GitHub tree once'
assert_equal 1 (calls '^npx -y skills@1.7.4 add https://github.com/acme/skills.git -g -a claude-code codex -s tdd -y$') \
    'update re-installs only the skill whose folder changed'
assert_equal 0 (calls '^npx .*bob/solo') 'a root SKILL.md compares against the whole tree'
assert_equal 1 (grep -c 'local is not a default-branch GitHub source' $root/update.err) \
    'update names skills it cannot check'
assert_equal 1 (calls '^ardia skills install --target codex$') 'update refreshes the Ardia bundle through its owner'
touch $MOCK_DIR/ardia-fail
agent_skills_update >/dev/null 2>&1
assert_equal 1 $status 'update reports a failed Ardia install'
rm $MOCK_DIR/ardia-fail

rm $MOCK_DIR/tree-bob_solo.json
printf '%s\n' '{"sha":"rootX","tree":[]}' >$MOCK_DIR/tree-acme_skills.json
printf '' >$MOCK_LOG
agent_skills_update 2>/dev/null
assert_equal 1 $status 'an unreadable tree fails the update'
assert_equal 1 (calls '^npx -y skills@1.7.4 add https://github.com/acme/skills.git -g -a claude-code codex -s tdd grill -y$') \
    'a skill folder missing upstream is handed to the CLI'

# renamed skills: a lock entry's skillName installs under the local name and
# updates refresh its lock hash without touching the upstream-named skill.

add_skill code-review
printf 'keep code-review\n' >$HOME/.agents/skills/code-review/SKILL.md
printf '%s\n' '{"version":3,"skills":{
    "vercel-review":{"source":"acme/skills","sourceType":"github","sourceUrl":"https://github.com/acme/skills.git","skillPath":"skills/code-review/SKILL.md","skillFolderHash":"cr1","skillName":"code-review","installedAt":"old","updatedAt":"old"}
}}' >$agent_skills_lock
rm -rf $HOME/.agents/skills/vercel-review $HOME/.claude/skills/vercel-review $HOME/.gemini/config/skills/vercel-review
printf '' >$MOCK_LOG
agent_skills_restore
assert_equal 0 $status 'restore installs a renamed skill'
assert_equal 1 (calls '^npx -y skills@1.7.4 add https://github.com/acme/skills.git -a codex -s code-review --copy -y$') \
    'the renamed skill installs its upstream name in a temporary project'
assert_equal 'keep code-review' (cat $HOME/.agents/skills/code-review/SKILL.md) \
    'the upstream-named skill stays intact'
assert_equal 'vercel-review' (sed -n 's/^name: //p' $HOME/.agents/skills/vercel-review/SKILL.md | head -1) \
    'the installed skill frontmatter carries the local name'
assert_equal 'upstream' (sed -n 's/^description: //p' $HOME/.agents/skills/vercel-review/SKILL.md) \
    'the rest of the upstream skill is preserved'
assert_equal $HOME/.agents/skills/vercel-review (readlink $HOME/.claude/skills/vercel-review) \
    'the renamed skill links Claude Code to its canonical copy'
test -f $HOME/.gemini/config/skills/vercel-review/SKILL.md
assert_equal 0 $status 'the renamed skill syncs to Antigravity'
assert_equal 'vercel-review' (sed -n 's/^name: //p' $HOME/.gemini/config/skills/vercel-review/SKILL.md | head -1) \
    'the Antigravity copy keeps the local name'

printf '%s\n' '{"sha":"rootX","tree":[{"path":"skills/code-review","type":"tree","sha":"cr2"}]}' >$MOCK_DIR/tree-acme_skills.json
printf '' >$MOCK_LOG
agent_skills_update 2>/dev/null
assert_equal 0 $status 'update installs a changed renamed skill'
assert_equal 'cr2' (jq -r '.skills["vercel-review"].skillFolderHash' $agent_skills_lock) \
    'update records the new tree hash for the renamed skill'
assert_equal 'old' (jq -r '.skills["vercel-review"].installedAt' $agent_skills_lock) \
    'update preserves the renamed skill install time'
test (jq -r '.skills["vercel-review"].updatedAt' $agent_skills_lock) != old
assert_equal 0 $status 'update refreshes the renamed skill timestamp'
assert_equal 'keep code-review' (cat $HOME/.agents/skills/code-review/SKILL.md) \
    'updating the renamed skill keeps the upstream-named skill intact'

rm $HOME/.agents/skills/vercel-review/SKILL.md
rm $HOME/.claude/skills/vercel-review
mkdir -p $HOME/.claude/skills/vercel-review
printf 'custom\n' >$HOME/.claude/skills/vercel-review/SKILL.md
printf '' >$MOCK_LOG
agent_skills_restore >/dev/null 2>&1
assert_equal 1 $status 'a conflicting Claude skill blocks the renamed install'
assert_equal 'custom' (cat $HOME/.claude/skills/vercel-review/SKILL.md) \
    'a conflicting Claude skill is preserved'
rm -r $HOME/.claude/skills/vercel-review
agent_skills_link_antigravity

harness_exit
