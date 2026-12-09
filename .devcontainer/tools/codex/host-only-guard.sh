#!/bin/bash
#
# host-only-guard.sh - Codex adapter over the base host-only-check matcher.
#
# Guarantees:
#   - a Bash tool call whose command host-only-check declares host-only never
#     executes; the agent gets host-only-check's explanation instead;
#   - a payload that cannot be parsed is refused, unless
#     the raw payload carries the bypass token;
#   - every other call passes through untouched and silently.
#
# The list and the matching live in /usr/local/bin/host-only-check, shared with
# every other agent's adapter. This file only unwraps Codex's payload.
# Like the matcher, it only serves ergonomics.
#
# Invocation: registered as a managed PreToolUse hook for the Bash tool in
# /etc/codex/requirements.toml. Codex writes a Claude Code-shaped payload to
# stdin (`tool_name` "Bash", `tool_input.command`), for direct shell calls and
# for those nested in code-mode `exec` alike. Exit 0 allows the call; exit 2
# blocks it and feeds stderr back to the model. A hook that cannot run at all
# does not block in Codex: verify.sh checks that this file is executable.
#
# Also runnable standalone, which is how verify.sh probes it:
#   echo '{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}' | host-only-guard.sh

set -euo pipefail
export LC_ALL=C

CHECK=/usr/local/bin/host-only-check
BYPASS_VAR="HOST_ONLY_GUARD_BYPASS"

PAYLOAD="$(cat)"

# Nothing to inspect: allow. An empty payload is not a policy failure.
[ -n "${PAYLOAD//[[:space:]]/}" ] || exit 0

TOOL=""
COMMAND=""
# Two separate extractions, because @tsv escapes newlines, which would hide the structure of a multi-line command (heredocs above all) from
# the matcher.
if TOOL="$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // ""' 2>/dev/null)"; then
  COMMAND="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // ""' 2>/dev/null || true)"
else
  # Failing open would silently disable the policy, so refuse - but keep the
  # escape hatch alive by looking for the bypass token in the raw text,
  # otherwise a payload-format change would brick the session.
  if printf '%s' "$PAYLOAD" | grep -q "$BYPASS_VAR="; then
    printf 'host-only-guard: payload unparseable; %s found, allowing.\n' "$BYPASS_VAR" >&2
    exit 0
  fi
  printf 'host-only-guard: could not parse the hook payload, so the host-only\n' >&2
  printf 'policy cannot be applied. Refusing the command rather than ignoring\n' >&2
  printf 'the policy. Prefix the command with %s=1 to run it anyway,\n' "$BYPASS_VAR" >&2
  printf 'and report this - the guard needs updating on the host.\n' >&2
  exit 2
fi

[ "$TOOL" = "Bash" ] || exit 0
[ -n "${COMMAND//[[:space:]]/}" ] || exit 0

# Anything other than a clean 0 blocks: a matcher that cannot run must not
# degrade into "nothing is host-only".
rc=0
"$CHECK" "$COMMAND" || rc=$?
[ "$rc" -eq 0 ] || exit 2
exit 0
