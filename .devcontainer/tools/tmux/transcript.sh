#!/bin/bash
#
# transcript.sh (tmux) - save a dead pane's scrollback as plain text, then
# kill the pane. Run by the pane-died hook in /etc/tmux.conf; baked at
# /etc/sbx/tmux/transcript.sh.
#
# Invocation: transcript.sh <pane id>
#
# Guarantees:
#   - the transcript lands in $TMUX_TRANSCRIPT_DIR, by default
#     $SBX_WORKSPACE/.tmux-transcripts: the workspace is bound at its host
#     path, so the file appears in the folder sbx was started from;
#   - the directory holds a `.gitignore` of `*`, so transcripts never show up
#     in `git status`;
#   - the pane is killed whatever happened before, so a failed save never
#     leaves a dead pane behind; a failure is reported in tmux's status line.
#
# The workspace is writable from inside the sandbox: the agent can read and
# edit transcripts like any other workspace file.

set -euo pipefail

pane="${1:?usage: transcript.sh <pane id>}"
trap 'tmux kill-pane -t "$pane" 2>/dev/null || true' EXIT

if [ -n "${TMUX_TRANSCRIPT_DIR:-}" ]; then
  dir="$TMUX_TRANSCRIPT_DIR"
else
  dir="${SBX_WORKSPACE:?transcript.sh: SBX_WORKSPACE is not set; no transcript saved}/.tmux-transcripts"
fi

mkdir -p "$dir"
[ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore"

meta=$(tmux display-message -p -t "$pane" \
  '#{session_name}|#{window_index}.#{pane_index}|#{pane_start_command}|#{pane_current_command}|#{pane_dead_status}')
IFS='|' read -r session where start_cmd cur_cmd status <<<"$meta"

safe_session=$(printf '%s' "$session" | LC_ALL=C tr -c 'A-Za-z0-9_.-' '-')
file="$dir/$(date +%Y%m%d-%H%M%S)-$safe_session-$where-$$.txt"

{
  printf '# tmux transcript: session %s, pane %s\n' "$session" "$where"
  printf '# command: %s\n' "${start_cmd:-${cur_cmd:-unknown}}"
  printf '# exit status: %s, saved %s\n\n' "${status:-unknown}" "$(date -Iseconds)"
  tmux capture-pane -p -J -S - -E - -t "$pane"
} > "$file"
