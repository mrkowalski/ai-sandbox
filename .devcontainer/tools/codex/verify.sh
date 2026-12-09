#!/bin/bash
#
# verify.sh (codex) - bundle check run by the base verify.sh (check 15), as
# node, in a child process. Asserts that Codex's managed requirements carry
# the sandbox policy, pin the `hooks` feature on and register the host-only
# guard as a PreToolUse hook; that Codex actually puts the policy in the
# model's prompt; that its system config turns approvals, its own sandbox and
# update checks off; that the ACP adapter runs the baked codex; that ~/.codex
# is writable; and that the installed release is the one a `version` pin asked
# for. Then drives the guard with a blocked and an allowed command.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

CX_DIR=/etc/codex
CX_REQ="$CX_DIR/requirements.toml"
CX_CONF="$CX_DIR/config.toml"
CX_GUARD="$CX_DIR/hooks/host-only-guard.sh"
CX_BIN=/usr/local/share/npm-global/bin/codex
CX_STATE=/home/node/.codex

# toml_check <file> <python expression over `t`> - exit 0 when it holds.
toml_check() {
  python3 -c 'import sys, tomllib; t = tomllib.load(open(sys.argv[1], "rb")); sys.exit(0 if eval(sys.argv[2]) else 1)' \
    "$1" "$2" 2>/dev/null
}

if toml_check "$CX_REQ" "t.get('additional_developer_instructions') == open('$HOST_ONLY_POLICY', encoding='utf-8').read()"; then
  ok "codex: $CX_REQ carries the sandbox policy as managed developer instructions"
else
  bad "codex: $CX_REQ is missing, unparseable, or its additional_developer_instructions differ from $HOST_ONLY_POLICY"
fi

if toml_check "$CX_REQ" "t.get('features', {}).get('hooks') is True and any(
      g.get('matcher') == 'Bash' and any(h.get('type') == 'command' and h.get('command') == '$CX_GUARD' for h in g.get('hooks', []))
      for g in t.get('hooks', {}).get('PreToolUse', []))"; then
  ok "codex: $CX_REQ pins hooks on and registers $CX_GUARD as a managed PreToolUse hook for Bash"
else
  bad "codex: $CX_REQ does not pin features.hooks = true and register $CX_GUARD for Bash - the guard would not run"
fi

# Codex does not block a call when the hook itself cannot run.
if [ -x "$CX_GUARD" ] && [ ! -w "$CX_GUARD" ]; then
  ok "codex: $CX_GUARD is executable and read-only"
else
  bad "codex: $CX_GUARD is missing, not executable, or writable"
fi

if toml_check "$CX_CONF" "t.get('approval_policy') == 'never' and t.get('sandbox_mode') == 'danger-full-access' and t.get('check_for_update_on_startup') is False"; then
  ok "codex: $CX_CONF sets approval_policy never, sandbox_mode danger-full-access, no update check"
else
  bad "codex: $CX_CONF does not set approval_policy never, sandbox_mode danger-full-access and check_for_update_on_startup false"
fi

# What Codex itself loads: render the model's prompt, offline, with a
# throwaway CODEX_HOME so the volume's user config cannot interfere.
cx_home=$(mktemp -d)
first_line=$(head -n 1 "$HOST_ONLY_POLICY")
if CODEX_HOME="$cx_home" timeout 20 codex debug prompt-input x 2>/dev/null |
     jq -e --arg l "$first_line" '[.. | strings | select(startswith("<managed_developer_instructions>\n" + $l))] | length > 0' >/dev/null 2>&1; then
  ok "codex: the sandbox policy is in the model's prompt as managed developer instructions"
else
  bad "codex: 'codex debug prompt-input' shows no managed developer instructions starting '$first_line'"
fi
rm -rf "$cx_home"

for cmd in 'git commit -m x' 'git status'; do
  want=$([ "$cmd" = 'git status' ] && echo 0 || echo 2)
  out=$(jq -n --arg c "$cmd" '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c}}' | "$CX_GUARD" 2>&1)
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    ok "codex: hook adapter exits $rc for '$cmd'"
  else
    bad "codex: hook adapter exited $rc for '$cmd', expected $want"
    [ -n "$out" ] && info "$(head -n 1 <<<"$out")"
  fi
done

if [ "${CODEX_PATH:-}" = "$CX_BIN" ] && [ "$(command -v codex)" = "$CX_BIN" ]; then
  ok "codex: CODEX_PATH is $CX_BIN, the codex on PATH - the ACP adapter runs the baked release"
else
  bad "codex: CODEX_PATH is '${CODEX_PATH:-unset}' and codex resolves to '$(command -v codex)', expected both $CX_BIN"
fi

probe="$CX_STATE/.verify-codex-probe.$$"
if ( : > "$probe" ) 2>/dev/null; then
  rm -f "$probe"
  ok "codex: $CX_STATE is writable"
else
  bad "codex: $CX_STATE is not writable - codex cannot keep sign-in, config or sessions"
fi

# `codex --version` prints "codex-cli <release>".
installed=$(codex --version 2>/dev/null | head -n 1)
installed="${installed##* }"
if ! want=$(bundle_version codex); then
  bad "codex: no version entry in $TOOL_VERSIONS_LIST - cannot tell what was requested"
elif [ -z "$installed" ]; then
  bad "codex: 'codex --version' printed nothing"
elif [ "$want" = latest ]; then
  ok "codex: installed release $installed (unpinned; latest when the image was built)"
elif [ "$installed" = "$want" ]; then
  ok "codex: installed release $installed matches the pin"
else
  bad "codex: installed release $installed, but the config pins $want"
fi

verify_finish
