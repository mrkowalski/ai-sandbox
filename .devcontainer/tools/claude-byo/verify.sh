#!/bin/bash
#
# verify.sh (claude-byo) - bundle check run by the base verify.sh (check 15),
# as node, in a child process. The `claude` bundle's checks (keep the two in
# step), plus that the container env carries this bundle's model, effort level
# and feature switches. Asserts that Claude Code's managed settings run
# the host-only guard hook, bypass permissions without a prompt, disable
# claude.ai skill and plugin sync and claude.ai connectors, and that the
# sandbox policy is the managed CLAUDE.md, and that the installed release is
# the one a `version` pin asked for, and that none of the variables that
# suppress the feedback survey is set (container env or any settings `env`);
# then drives the hook with a blocked and an allowed command.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

CC_SETTINGS=/etc/claude-code/managed-settings.json
CC_GUARD=/etc/claude-code/host-only-guard.sh

if [ -r "$CC_SETTINGS" ] && grep -qF "$CC_GUARD" "$CC_SETTINGS"; then
  ok "claude-byo: managed settings register $CC_GUARD as a PreToolUse hook"
else
  bad "claude-byo: $CC_SETTINGS does not reference $CC_GUARD - the guard would never run"
fi

if [ "$(jq -r '.permissions.defaultMode // ""' "$CC_SETTINGS" 2>/dev/null)" = bypassPermissions ] &&
   [ "$(jq -r '.skipDangerousModePermissionPrompt // false' "$CC_SETTINGS" 2>/dev/null)" = true ]; then
  ok "claude-byo: managed settings bypass permissions with no confirmation prompt"
else
  bad "claude-byo: managed settings do not set defaultMode bypassPermissions and skipDangerousModePermissionPrompt"
fi

if jq -e '.syncClaudeAiSkills == false and .syncClaudeAiPlugins == false' "$CC_SETTINGS" >/dev/null 2>&1; then
  ok "claude-byo: managed settings disable claude.ai skill and plugin sync"
else
  bad "claude-byo: managed settings do not set syncClaudeAiSkills and syncClaudeAiPlugins false"
fi

# Connectors are proxied through api.anthropic.com, so the firewall cannot
# stop them reaching services outside the whitelist.
if jq -e '.disableClaudeAiConnectors == true' "$CC_SETTINGS" >/dev/null 2>&1; then
  ok "claude-byo: managed settings disable claude.ai connectors"
else
  bad "claude-byo: managed settings do not set disableClaudeAiConnectors true"
fi

if cmp -s /etc/claude-code/CLAUDE.md "$HOST_ONLY_POLICY"; then
  ok "claude-byo: /etc/claude-code/CLAUDE.md is the sandbox policy"
else
  bad "claude-byo: /etc/claude-code/CLAUDE.md is missing or differs from $HOST_ONLY_POLICY"
fi

for cmd in 'git commit -m x' 'git status'; do
  want=$([ "$cmd" = 'git status' ] && echo 0 || echo 2)
  out=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | "$CC_GUARD" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    ok "claude-byo: hook adapter exits $rc for '$cmd'"
  else
    bad "claude-byo: hook adapter exited $rc for '$cmd', expected $want"
    [ -n "$out" ] && info "$(head -n 1 <<<"$out")"
  fi
done

# The env comes from this bundle's tool.conf through the generated config's
# containerEnv; a missing value means claude would run with its own defaults.
for kv in CLAUDE_CODE_DISABLE_AGENT_VIEW=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 \
          DISABLE_AUTOUPDATER=1 ANTHROPIC_MODEL=claude-opus-5-5 CLAUDE_CODE_EFFORT_LEVEL=medium; do
  k="${kv%%=*}" want="${kv#*=}"
  if [ "${!k:-}" = "$want" ]; then
    ok "claude-byo: $k=$want in the container env"
  else
    bad "claude-byo: $k is '${!k:-<unset>}', expected '$want'"
  fi
done

# Any of these, set to any value, suppresses Claude Code's feedback survey.
# Claude Code also applies a settings file's `env`, so the managed, user
# (config volume) and project settings are checked as well as the process env.
SURVEY_OFF_VARS=(CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY DISABLE_TELEMETRY DO_NOT_TRACK
                 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC)
survey_files=("$CC_SETTINGS" "${CLAUDE_CONFIG_DIR:-/home/node/.claude}/settings.json")
if [ -n "${SBX_WORKSPACE:-}" ]; then
  survey_files+=("$SBX_WORKSPACE/.claude/settings.json" "$SBX_WORKSPACE/.claude/settings.local.json")
fi
for k in "${SURVEY_OFF_VARS[@]}"; do
  where=()
  [ -n "${!k+x}" ] && where+=("container env")
  for f in "${survey_files[@]}"; do
    [ -r "$f" ] || continue
    if ! jq -e . "$f" >/dev/null 2>&1; then
      where+=("$f (not valid JSON, cannot tell)")
    elif jq -e --arg k "$k" '.env // {} | has($k)' "$f" >/dev/null 2>&1; then
      where+=("$f")
    fi
  done
  if [ "${#where[@]}" -eq 0 ]; then
    ok "claude-byo: $k is not set"
  else
    bad "claude-byo: $k is set (in: $(IFS=,; echo "${where[*]}")) - the feedback survey would not appear"
  fi
done

# `claude --version` prints "<release> (Claude Code)".
installed=$(claude --version 2>/dev/null | head -n 1)
installed="${installed%% *}"
if ! want=$(bundle_version claude-byo); then
  bad "claude-byo: no version entry in $TOOL_VERSIONS_LIST - cannot tell what was requested"
elif [ -z "$installed" ]; then
  bad "claude-byo: 'claude --version' printed nothing"
elif [ "$want" = latest ]; then
  ok "claude-byo: installed release $installed (unpinned; latest when the image was built)"
elif [ "$installed" = "$want" ]; then
  ok "claude-byo: installed release $installed matches the pin"
else
  bad "claude-byo: installed release $installed, but the config pins $want"
fi

verify_finish
