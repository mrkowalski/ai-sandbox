#!/bin/bash
#
# verify.sh (claude) - bundle check run by the base verify.sh (check 15), as
# node, in a child process. Asserts that Claude Code's managed settings run
# the host-only guard hook, bypass permissions without a prompt, disable
# claude.ai skill and plugin sync and claude.ai connectors, and that the
# sandbox policy is the managed CLAUDE.md, and that the installed release is
# the one a `version` pin asked for;
# then drives the hook with a blocked and an allowed command.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

CC_SETTINGS=/etc/claude-code/managed-settings.json
CC_GUARD=/etc/claude-code/host-only-guard.sh

if [ -r "$CC_SETTINGS" ] && grep -qF "$CC_GUARD" "$CC_SETTINGS"; then
  ok "claude: managed settings register $CC_GUARD as a PreToolUse hook"
else
  bad "claude: $CC_SETTINGS does not reference $CC_GUARD - the guard would never run"
fi

if [ "$(jq -r '.permissions.defaultMode // ""' "$CC_SETTINGS" 2>/dev/null)" = bypassPermissions ] &&
   [ "$(jq -r '.skipDangerousModePermissionPrompt // false' "$CC_SETTINGS" 2>/dev/null)" = true ]; then
  ok "claude: managed settings bypass permissions with no confirmation prompt"
else
  bad "claude: managed settings do not set defaultMode bypassPermissions and skipDangerousModePermissionPrompt"
fi

if jq -e '.syncClaudeAiSkills == false and .syncClaudeAiPlugins == false' "$CC_SETTINGS" >/dev/null 2>&1; then
  ok "claude: managed settings disable claude.ai skill and plugin sync"
else
  bad "claude: managed settings do not set syncClaudeAiSkills and syncClaudeAiPlugins false"
fi

# Connectors are proxied through api.anthropic.com, so the firewall cannot
# stop them reaching services outside the whitelist.
if jq -e '.disableClaudeAiConnectors == true' "$CC_SETTINGS" >/dev/null 2>&1; then
  ok "claude: managed settings disable claude.ai connectors"
else
  bad "claude: managed settings do not set disableClaudeAiConnectors true"
fi

if cmp -s /etc/claude-code/CLAUDE.md "$HOST_ONLY_POLICY"; then
  ok "claude: /etc/claude-code/CLAUDE.md is the sandbox policy"
else
  bad "claude: /etc/claude-code/CLAUDE.md is missing or differs from $HOST_ONLY_POLICY"
fi

for cmd in 'git commit -m x' 'git status'; do
  want=$([ "$cmd" = 'git status' ] && echo 0 || echo 2)
  out=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | "$CC_GUARD" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    ok "claude: hook adapter exits $rc for '$cmd'"
  else
    bad "claude: hook adapter exited $rc for '$cmd', expected $want"
    [ -n "$out" ] && info "$(head -n 1 <<<"$out")"
  fi
done

# `claude --version` prints "<release> (Claude Code)".
installed=$(claude --version 2>/dev/null | head -n 1)
installed="${installed%% *}"
if ! want=$(bundle_version claude); then
  bad "claude: no version entry in $TOOL_VERSIONS_LIST - cannot tell what was requested"
elif [ -z "$installed" ]; then
  bad "claude: 'claude --version' printed nothing"
elif [ "$want" = latest ]; then
  ok "claude: installed release $installed (unpinned; latest when the image was built)"
elif [ "$installed" = "$want" ]; then
  ok "claude: installed release $installed matches the pin"
else
  bad "claude: installed release $installed, but the config pins $want"
fi

verify_finish
