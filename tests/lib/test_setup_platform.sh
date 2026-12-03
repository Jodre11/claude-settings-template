#!/usr/bin/env bash
# Tests for scripts/setup-platform.sh and scripts/apply-settings.sh on a clone whose settings.json is
# untracked and gitignored. Each case runs the real scripts under a scratch $HOME whose
# .claude is a fresh git repo, so neither the live settings.json nor the live git config is touched.

# _sp_fixture <home>: build <home>/.claude as a git repo holding copies of the two scripts and hydrate.sh, a fixture
# config.env and a minimal settings.json.tmpl.
_sp_fixture() {
    local c="$1/.claude"
    mkdir -p "$c/scripts"
    git -C "$c" init -q -b main
    cp "$REPO_ROOT/scripts/setup-platform.sh" "$REPO_ROOT/scripts/apply-settings.sh" "$c/scripts/"
    cp "$REPO_ROOT/hydrate.sh" "$c/hydrate.sh"
    printf '%s\n' 'AWS_PROFILE=' 'SEARXNG_URL=' >"$c/config.env"
    printf '%s\n' '{"permissions":{"allow":["A"]}}' >"$c/settings.json.tmpl"
}

# _sp_run <home> <script>: run <home>/.claude/scripts/<script> with HOME=<home>; sets SP_OUT and SP_RC.
_sp_run() {
    SP_RC=0
    SP_OUT=$(HOME="$1" bash "$1/.claude/scripts/$2" 2>&1) || SP_RC=$?
}

test_setup_platform_requires_settings_json() {
    local home
    home=$(mktemp -d)
    _sp_fixture "$home"
    _sp_run "$home" setup-platform.sh
    assert_equals 1 "$SP_RC" "setup-platform exits 1 when settings.json is missing"
    assert_matches "settings.json not found. Run $home/.claude/hydrate.sh first." "$SP_OUT" \
        "the error names hydrate.sh as the missing step"
    assert_equals ".githooks" "$(git -C "$home/.claude" config --local --get core.hooksPath || true)" \
        "core.hooksPath is set before the settings.json check"
    rm -rf "$home"
}

test_setup_platform_untracked_settings_json() {
    local home
    home=$(mktemp -d)
    _sp_fixture "$home"
    printf '%s\n' '{"permissions":{"allow":["A"]}}' >"$home/.claude/settings.json"
    cp "$home/.claude/settings.json" "$home/settings.before"
    _sp_run "$home" setup-platform.sh
    assert_equals 0 "$SP_RC" "setup-platform succeeds on an untracked settings.json"
    if cmp -s "$home/settings.before" "$home/.claude/settings.json"; then
        pass "setup-platform leaves settings.json as it was: it writes no awsAuthRefresh"
    else
        fail "setup-platform leaves settings.json as it was: it writes no awsAuthRefresh" "settings.json changed"
    fi
    assert_not_matches 'awsAuthRefresh' "$SP_OUT" "setup-platform no longer mentions awsAuthRefresh"
    assert_equals ".githooks" "$(git -C "$home/.claude" config --local --get core.hooksPath || true)" \
        "core.hooksPath is set"
    assert_equals "" "$(git -C "$home/.claude" ls-files settings.json)" "settings.json is still untracked"
    rm -rf "$home"
}

test_apply_settings_untracked_settings_json() {
    local home
    home=$(mktemp -d)
    _sp_fixture "$home"
    _sp_run "$home" apply-settings.sh
    assert_equals 0 "$SP_RC" "apply-settings succeeds on a clone with no settings.json"
    assert_equals '["A"]' "$(jq -c '.permissions.allow' "$home/.claude/settings.json" 2>/dev/null || true)" \
        "apply-settings hydrates settings.json from the tmpl"
    assert_equals ".githooks" "$(git -C "$home/.claude" config --local --get core.hooksPath || true)" \
        "apply-settings then runs setup-platform"
    rm -rf "$home"
}

test_setup_platform_leaves_enclosing_repo_hooks_alone() {
    local home
    home=$(mktemp -d)
    _sp_fixture "$home"
    rm -rf "$home/.claude/.git"
    git -C "$home" init -q
    printf '%s\n' '{"permissions":{"allow":["A"]}}' >"$home/.claude/settings.json"
    _sp_run "$home" setup-platform.sh
    assert_equals 0 "$SP_RC" "setup-platform succeeds when ~/.claude is not its own repository"
    assert_equals "" "$(git -C "$home" config --local --get core.hooksPath || true)" \
        "setup-platform leaves the enclosing repository's hooks path alone"
    assert_matches 'not activating git hooks' "$SP_OUT" "setup-platform says why it skipped activation"
    rm -rf "$home"
}

test_setup_platform_follows_a_symlinked_claude_dir() {
    local home
    home=$(mktemp -d)
    _sp_fixture "$home/real"
    ln -s "$home/real/.claude" "$home/.claude"
    printf '%s\n' '{"permissions":{"allow":["A"]}}' >"$home/.claude/settings.json"
    _sp_run "$home" setup-platform.sh
    assert_equals ".githooks" "$(git -C "$home/real/.claude" config --local --get core.hooksPath || true)" \
        "setup-platform activates the hooks through a symlinked ~/.claude"
    rm -rf "$home"
}

# _sp_personal <home>: a fixture with a hydrated settings.json, three of the six shared sources and an empty personal
# directory at <home>/.claude-personal (the scratch HOME's default).
_sp_personal() {
    _sp_fixture "$1"
    printf '%s\n' '{"permissions":{"allow":["A"]}}' >"$1/.claude/settings.json"
    printf '%s\n' 'shared' >"$1/.claude/CLAUDE.md"
    mkdir -p "$1/.claude/agents" "$1/.claude/skills" "$1/.claude-personal"
}

test_setup_platform_skips_links_without_personal_directory() {
    local home
    home=$(mktemp -d)
    _sp_fixture "$home"
    printf '%s\n' '{"permissions":{"allow":["A"]}}' >"$home/.claude/settings.json"
    _sp_run "$home" setup-platform.sh
    assert_equals 0 "$SP_RC" "setup-platform succeeds with no personal directory"
    assert_matches 'No personal directory' "$SP_OUT" "the skipped link step is reported"
    if [[ -e "$home/.claude-personal" ]]; then
        fail "setup-platform does not create the personal directory" "$home/.claude-personal exists"
    else
        pass "setup-platform does not create the personal directory"
    fi
    rm -rf "$home"
}

test_setup_platform_links_personal_directory() {
    local home before
    home=$(mktemp -d)
    _sp_personal "$home"
    _sp_run "$home" setup-platform.sh
    assert_equals 0 "$SP_RC" "setup-platform links into an empty personal directory"
    assert_equals "$home/.claude/CLAUDE.md" "$(readlink "$home/.claude-personal/CLAUDE.md" || true)" \
        "CLAUDE.md links to the shared file"
    assert_equals "$home/.claude/agents" "$(readlink "$home/.claude-personal/agents" || true)" \
        "agents links to the shared directory"
    assert_equals "$home/.claude/skills" "$(readlink "$home/.claude-personal/skills" || true)" \
        "skills links to the shared directory"
    assert_matches "Not linking plugins: $home/.claude/plugins does not exist yet" "$SP_OUT" \
        "a source that does not exist yet is reported, not linked"
    if [[ -L "$home/.claude-personal/plugins" || -e "$home/.claude-personal/hooks" ]]; then
        fail "no dangling link and no hooks link is made" "plugins or hooks exists in the personal directory"
    else
        pass "no dangling link and no hooks link is made"
    fi
    before=$(ls -la "$home/.claude-personal")
    _sp_run "$home" setup-platform.sh
    assert_equals 0 "$SP_RC" "a second run succeeds"
    assert_equals "$before" "$(ls -la "$home/.claude-personal")" "a second run changes nothing"
    assert_not_matches 'Linked ' "$SP_OUT" "a second run links nothing"
    rm -rf "$home"
}

test_setup_platform_refuses_a_blocked_personal_link() {
    local home
    home=$(mktemp -d)
    _sp_personal "$home"
    printf '%s\n' 'mine' >"$home/.claude-personal/CLAUDE.md"
    ln -s "$home/elsewhere" "$home/.claude-personal/skills"
    _sp_run "$home" setup-platform.sh
    assert_equals 1 "$SP_RC" "setup-platform exits 1 when a link's path is taken"
    assert_matches "$home/.claude-personal/CLAUDE.md exists and is not a link" "$SP_OUT" "a real file is named"
    assert_matches "$home/.claude-personal/skills exists and is not a link" "$SP_OUT" "a link elsewhere is named"
    assert_equals 'mine' "$(cat "$home/.claude-personal/CLAUDE.md")" "the real file is left as it was"
    if [[ -e "$home/.claude-personal/agents" || -L "$home/.claude-personal/agents" ]]; then
        fail "no link is made when any path is taken" "agents was linked"
    else
        pass "no link is made when any path is taken"
    fi
    assert_equals ".githooks" "$(git -C "$home/.claude" config --local --get core.hooksPath || true)" \
        "the earlier steps still ran"
    rm -rf "$home"
}
