#!/usr/bin/env bash
# setup-platform.sh — Configure platform-specific Claude Code settings.
#
# Activates the repo's git hooks. Then, when a personal account's config directory exists (~/.claude-personal, or
# $CLAUDE_PERSONAL_DIR), links the shared content into it. settings.json is generated per machine by hydrate.sh from
# the tracked settings.json.tmpl and is gitignored, so run hydrate.sh first.
#
# WHY settings.json and not settings.local.json?
# Claude Code only reads settings.local.json at the PROJECT level
# (<project>/.claude/settings.local.json), NOT the user level
# (~/.claude/settings.local.json). User-level settings.local.json is silently
# ignored. So per-machine values go in the generated settings.json.
#
# Idempotent: safe to re-run.
#
# Usage:
#   bash ~/.claude/hydrate.sh --force
#   bash ~/.claude/scripts/setup-platform.sh
#
# Prerequisites: git, jq
set -euo pipefail

CLAUDE_DIR="$HOME/.claude"
SETTINGS="$CLAUDE_DIR/settings.json"

# Activate the in-repo git hooks first, so a fresh clone is guarded even if the steps below fail. Only when
# $CLAUDE_DIR is its own repository's top level: otherwise git -C would retarget an enclosing repository's hooks.
# --show-prefix is empty exactly there, and it compares no paths, so Git Bash's C:/ and /c/ spellings cannot differ.
if git_prefix=$(git -C "$CLAUDE_DIR" rev-parse --show-prefix 2>/dev/null) && [[ -z "$git_prefix" ]]; then
    echo "Activating git hooks (core.hooksPath .githooks)..."
    git -C "$CLAUDE_DIR" config core.hooksPath .githooks
else
    echo "Warning: $CLAUDE_DIR is not the top level of its own git repository; not activating git hooks." >&2
fi

if [[ ! -f "$SETTINGS" ]]; then
    echo "Error: $SETTINGS not found. Run $CLAUDE_DIR/hydrate.sh first." >&2
    exit 1
fi

# Link the shared content into the personal account's config directory, when there is one (hydrate.sh writes its
# settings.json). An existing correct link is left alone; anything else at a link's path stops the step before any
# link is made. A source that does not exist yet is skipped: re-run once it does.
PERSONAL_DIR="${CLAUDE_PERSONAL_DIR:-$HOME/.claude-personal}"
PERSONAL_LINKS=(CLAUDE.md agents commands skills rules plugins)
link_personal_dir() {
    local name link target blocked=0
    if [[ ! -d "$PERSONAL_DIR" ]]; then
        echo "No personal directory ($PERSONAL_DIR); not linking shared content."
        return 0
    fi
    for name in "${PERSONAL_LINKS[@]}"; do
        link="$PERSONAL_DIR/$name"
        target="$CLAUDE_DIR/$name"
        if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
            continue
        fi
        if [[ -e "$link" || -L "$link" ]]; then
            echo "Error: $link exists and is not a link to $target; move it aside and re-run." >&2
            blocked=1
        fi
    done
    if [[ "$blocked" -eq 1 ]]; then
        return 1
    fi
    for name in "${PERSONAL_LINKS[@]}"; do
        link="$PERSONAL_DIR/$name"
        target="$CLAUDE_DIR/$name"
        if [[ -L "$link" ]]; then
            continue
        fi
        if [[ ! -e "$target" ]]; then
            echo "Not linking $name: $target does not exist yet."
            continue
        fi
        ln -s "$target" "$link"
        echo "Linked $link -> $target"
    done
}
link_personal_dir

echo ""
echo "Platform setup complete."
echo "  settings.json:  $SETTINGS"
echo "  git hooks:      $CLAUDE_DIR/.githooks"
