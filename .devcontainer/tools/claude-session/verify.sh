#!/bin/bash
#
# verify.sh (claude-session) - bundle check run by the base verify.sh (check
# 15), as node, in a child process. Asserts that a Claude Code bundle is
# installed alongside, that claude-session is the baked read-only script, and,
# on a synthetic session in scratch config directories, that export and import
# round-trip it byte-identically and that every refusal the command promises
# happens: export without an id, and import over a differing copy, of a
# diverged copy, or of a session from another folder with no terminal.
#
# Every call sets CLAUDE_CONFIG_DIR and SBX_WORKSPACE to scratch values, so the
# real ~/.claude and the workspace are never read or written.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

CS_BIN=/usr/local/share/sbx/bin/claude-session

# By capability: `claude` on PATH and CLAUDE_CONFIG_DIR set, which the `claude` bundle provides.
if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && command -v claude >/dev/null 2>&1; then
  ok "claude-session: Claude Code is installed and keeps its state in $CLAUDE_CONFIG_DIR"
else
  bad "claude-session: no 'claude' on PATH or CLAUDE_CONFIG_DIR is not set - enable the claude bundle too (tools = claude claude-session)"
fi

if [ "$(command -v claude-session)" = "$CS_BIN" ] && [ ! -w "$CS_BIN" ] && [ ! -w "${CS_BIN%/*}" ]; then
  ok "claude-session: claude-session is the baked read-only $CS_BIN"
else
  bad "claude-session: claude-session resolves to '$(command -v claude-session)', not a read-only $CS_BIN"
fi

scratch=$(mktemp -d)
WS=/sbx-verify/proj
ENC=-sbx-verify-proj
ID=00000000-0000-4000-8000-000000000001
ARCHIVE="$scratch/out/$ID.claude-session.tar.gz"
A="$scratch/a/projects/$ENC"
B="$scratch/b/projects/$ENC"

cs() { # cs <config dir> <workspace> <args...>, stdin never a terminal
  local cfg="$1" ws="$2"
  shift 2
  CLAUDE_CONFIG_DIR="$cfg" SBX_WORKSPACE="$ws" claude-session "$@" </dev/null 2>&1
}

mkdir -p "$A/$ID/subagents" "$scratch/out"
printf '{"type":"user","cwd":"%s","sessionId":"%s"}\n' "$WS" "$ID" > "$A/$ID.jsonl"
printf '{"type":"ai-title","aiTitle":"sbx verify","sessionId":"%s"}\n' "$ID" >> "$A/$ID.jsonl"
printf '{"type":"user","cwd":"%s/sub","isSidechain":true}\n' "$WS" > "$A/$ID/subagents/agent-1.jsonl"

out=$(cd "$scratch/out" && cs "$scratch/a" "$WS" export); rc=$?
if [ "$rc" -ne 0 ] && grep -qF "$ID" <<<"$out" && [ -z "$(ls -A "$scratch/out")" ]; then
  ok "claude-session: export without an id lists the session and writes nothing"
else
  bad "claude-session: export without an id exited $rc, did not list $ID, or wrote a file"
fi

out=$(cd "$scratch/out" && cs "$scratch/a" "$WS" export "$ID"); rc=$?
if [ "$rc" -eq 0 ] && [ -f "$ARCHIVE" ]; then
  ok "claude-session: export writes one archive"
else
  bad "claude-session: export exited $rc or wrote no $ARCHIVE"
  info "$(tail -n 1 <<<"$out")"
fi

out=$(cs "$scratch/b" "$WS" import "$ARCHIVE"); rc=$?
if [ "$rc" -eq 0 ] && cmp -s "$A/$ID.jsonl" "$B/$ID.jsonl" && diff -r "$A/$ID" "$B/$ID" >/dev/null 2>&1; then
  ok "claude-session: import of a new session needs no prompt and arrives byte-identical, sidecar included"
else
  bad "claude-session: round trip failed (import exited $rc, or the copies differ)"
  info "$(tail -n 1 <<<"$out")"
fi

# A continued after the export to B: re-exporting gives B a longer copy.
printf '{"type":"user","cwd":"%s","m":"a"}\n' "$WS" >> "$A/$ID.jsonl"
(cd "$scratch/out" && cs "$scratch/a" "$WS" export "$ID" >/dev/null)
before=$(cksum < "$B/$ID.jsonl")
out=$(cs "$scratch/b" "$WS" import "$ARCHIVE"); rc=$?
if [ "$rc" -ne 0 ] && [ "$(cksum < "$B/$ID.jsonl")" = "$before" ] && grep -q 'terminal' <<<"$out"; then
  ok "claude-session: import over a differing local copy is refused without a terminal"
else
  bad "claude-session: import over a differing local copy with no terminal exited $rc or changed it"
fi

# B continued on its own as well: the copies have diverged.
printf '{"type":"user","cwd":"%s","m":"b"}\n' "$WS" >> "$B/$ID.jsonl"
before=$(cksum < "$B/$ID.jsonl")
out=$(cs "$scratch/b" "$WS" import "$ARCHIVE"); rc=$?
if [ "$rc" -ne 0 ] && [ "$(cksum < "$B/$ID.jsonl")" = "$before" ] && grep -q 'lacks' <<<"$out"; then
  ok "claude-session: import of a diverged copy is refused as losing local history"
else
  bad "claude-session: import of a diverged copy exited $rc or changed the local copy"
fi

other=/sbx-verify/other
out=$(cs "$scratch/c" "$other" import "$ARCHIVE"); rc=$?
if [ "$rc" -ne 0 ] && [ ! -e "$scratch/c/projects" ] && grep -qF "$WS" <<<"$out" && grep -qF "$other" <<<"$out"; then
  ok "claude-session: a session from another folder is refused without a terminal, naming both folders"
else
  bad "claude-session: import from another folder with no terminal exited $rc, installed it, or did not name both folders"
fi

rm -rf "$scratch"
verify_finish
