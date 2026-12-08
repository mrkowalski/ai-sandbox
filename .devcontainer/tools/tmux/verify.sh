#!/bin/bash
#
# verify.sh (tmux) - bundle check run by the base verify.sh (check 15), as
# node, in a child process. Asserts that tmux is the UTF-8 wrapper over the
# Debian binary, that /etc/tmux.conf and the transcript hook are baked
# read-only and load without errors, and, on a private tmux server, that a
# pane whose command exits is saved as a plain-text transcript and removed.
# The transcript goes to a scratch directory, never the workspace.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

TMUX_WRAPPER=/usr/local/share/sbx/bin/tmux
TMUX_CONF=/etc/tmux.conf
TMUX_HOOK=/etc/sbx/tmux/transcript.sh

if [ "$(command -v tmux)" = "$TMUX_WRAPPER" ] && grep -qF '/usr/bin/tmux -u' "$TMUX_WRAPPER"; then
  ok "tmux: tmux is $TMUX_WRAPPER, which runs /usr/bin/tmux with UTF-8 forced"
else
  bad "tmux: tmux resolves to '$(command -v tmux)', not $TMUX_WRAPPER running '/usr/bin/tmux -u'"
fi

if v=$(/usr/bin/tmux -V 2>&1); then
  ok "tmux: $v"
else
  bad "tmux: '/usr/bin/tmux -V' failed"
  info "$(head -n 1 <<<"$v")"
fi

for f in "$TMUX_CONF" "$TMUX_HOOK"; do
  if [ -r "$f" ] && [ ! -w "$f" ] && [ ! -w "${f%/*}" ]; then
    ok "tmux: $f is baked read-only"
  else
    bad "tmux: $f is missing or writable"
  fi
done
if [ -x "$TMUX_HOOK" ] && grep -qF "$TMUX_HOOK" "$TMUX_CONF" 2>/dev/null; then
  ok "tmux: $TMUX_CONF runs $TMUX_HOOK when a pane dies"
else
  bad "tmux: $TMUX_CONF does not run an executable $TMUX_HOOK - no transcripts would be saved"
fi

scratch=$(mktemp -d)
unset TMUX TMUX_PANE
export TMUX_TRANSCRIPT_DIR="$scratch/transcripts"

# The config on a server started without it, so a bad line is reported here
# rather than as a message nobody sees at `sbx tmux`. Killing the server kills
# panes without the pane-died hook, so this saves nothing.
sock="$scratch/conf.sock"
if out=$(timeout 10 tmux -S "$sock" -f /dev/null new-session -d 'sleep 30' \; source-file "$TMUX_CONF" 2>&1); then
  ok "tmux: $TMUX_CONF loads without errors"
else
  bad "tmux: $TMUX_CONF does not load cleanly"
  [ -n "$out" ] && info "$(head -n 1 <<<"$out")"
fi
timeout 5 tmux -S "$sock" kill-server >/dev/null 2>&1

# A pane that prints a marker (with a non-ASCII character) and exits.
sock="$scratch/run.sock"
timeout 10 tmux -S "$sock" new-session -d -x 80 -y 24 -s sbx-verify \
  "printf 'sbx-tmux-probe \342\206\222\n'" >/dev/null 2>&1
file=
for _ in $(seq 1 50); do
  file=$(find "$TMUX_TRANSCRIPT_DIR" -name '*-sbx-verify-*.txt' 2>/dev/null | head -n 1)
  [ -n "$file" ] && [ -s "$file" ] && grep -q 'sbx-tmux-probe' "$file" && break
  sleep 0.2
done
if [ -n "$file" ] && grep -qF $'sbx-tmux-probe \342\206\222' "$file"; then
  ok "tmux: an exited pane's scrollback is saved as a transcript"
else
  bad "tmux: no transcript with the probe output after the pane exited - the pane-died hook did not save one"
fi
if [ -r "$TMUX_TRANSCRIPT_DIR/.gitignore" ] && grep -qx '\*' "$TMUX_TRANSCRIPT_DIR/.gitignore"; then
  ok "tmux: the transcript directory ignores itself in git"
else
  bad "tmux: the transcript directory has no '.gitignore' of '*'"
fi
if timeout 5 tmux -S "$sock" has-session -t sbx-verify 2>/dev/null; then
  bad "tmux: the exited pane was not removed after its transcript was saved"
else
  ok "tmux: the exited pane is removed after its transcript is saved"
fi
timeout 5 tmux -S "$sock" kill-server >/dev/null 2>&1

rm -rf "$scratch"
verify_finish
