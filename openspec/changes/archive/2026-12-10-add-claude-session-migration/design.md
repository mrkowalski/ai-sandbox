# Design

## Context

Claude Code keeps sessions in `$CLAUDE_CONFIG_DIR/projects/<encoded-cwd>/<id>.jsonl`, with optional sidecar data in `<encoded-cwd>/<id>/` (subagent transcripts, tool results). The encoding replaces every non-alphanumeric character of the cwd with `-`. In the sandbox that directory is the bundle's named volume, reachable from the host only as root. The workspace is bind-mounted at its host path and is writable, so it is the one place both host and container can exchange a file. `--resume <id>` appends to the existing transcript.

## Goals / Non-Goals

**Goals:** one command per direction, no root, one continuous transcript after any number of hops, no session ever chosen implicitly.

**Non-Goals:** automatic sync between machines; merging diverged transcripts; migrating `history.jsonl` (prompt recall), settings, or login; other agents.

## Decisions

- **In-container helper, not a launcher option.** `claude-session` is a `bin/` script run through the existing `sbx <cmd>`. It runs as `node` with the bundle's own volume and the workspace, so it needs no launcher code, no `docker cp`, no root, and grants nothing new. Alternative: `sbx --export-session` using `docker exec`/`docker cp` - more launcher surface, and binary data through `devcontainer exec` stdout risks PTY mangling.
- **Transfer via a file in the workspace** (or any path the user names, e.g. a configured `mount ... :rw` folder). The user moves it with whatever they use (scp, USB, cloud drive). Alternative: a synced host folder mounted over `projects/` - couples volumes across machines and writes session state the agent can read from every project.
- **Archive = `tar.gz` of `<id>.jsonl` + `<id>/`**, entries relative, validated on import (exactly one top-level jsonl named by a UUID-shaped id; nothing else but `<id>/`; no absolute paths, `..`, or links). A bare jsonl would lose subagent transcripts.
- **Placement by local workspace**, from `$SBX_WORKSPACE` using Claude's encoding. `cwd` fields and every other path inside the transcript are left untouched, so the file stays byte-identical across hops and the prefix check stays exact. The workspace is bind-mounted at its host path, so in-sandbox paths equal host paths: a project at another path (or another username) on the second box breaks every absolute path the history relies on. Import therefore reads the distinct `cwd` values, warns naming them and the current workspace, and asks for confirmation; the README tells the user to keep the project at the same path on all machines. Rewriting paths was rejected: it breaks byte-identity (and with it the prefix check) and cannot tell project paths from look-alikes.
- **Explicit id, listing instead of guessing.** Picking the newest transcript by mtime is wrong with two open sessions, a resumed but idle session, or writes to other transcripts. Without an id, `export` lists and exits non-zero. The title comes from the transcript's own title entries (written by `/rename` or Claude Code's summaries; exact entry types to confirm against a real transcript); no title is invented from prompts.
- **Confirmation before overwriting**, read from `/dev/tty`-backed stdin; no `--yes` flag, so a script cannot overwrite silently. It is skipped when there is nothing to overwrite: new id, or identical content.
- **Prefix check for safety.** Transcripts are append-only, so "incoming starts with local" means import loses nothing. Sidecar files follow the same rule per file; new files are added. `--force` moves the old session to `<id>.jsonl.bak-<timestamp>` (and sidecar dir) first.
- **Its own `type = tool` bundle**, following `claude-opus-5-medium`: one copy serves `claude`, `claude-byo` and any later Claude bundle, which all use `CLAUDE_CONFIG_DIR=/home/node/.claude`; the script reads `$CLAUDE_CONFIG_DIR` rather than hard-coding it. Alternatives: identical copies in each Claude bundle (duplication, as `host-only-guard.sh` has today); the base image (would ship a Claude-only command into every image). The cost is one more `tools` entry, and the dependency is checked in the bundle's `verify.sh` rather than by the launcher, as for `claude-opus-5-medium`.

## Risks / Trade-offs

- [Claude Code could filter `--resume` by the `cwd` recorded in the transcript when paths differ] -> verify on a real install during implementation; the path warning already tells the user to avoid differing paths, and `claude --resume <id>` by explicit id is the documented route.
- [Files outside git (uncommitted changes, ignored files, build output) or in `/tmp` do not travel with the session] -> out of scope; the README says so next to the same-path advice.
- [Exporting while the session is still running captures a partial transcript] -> `export` warns when a `claude` process is running in the container; the README says to exit the session first. The prefix check still protects the next import.
- [Archive left in the workspace may get committed] -> `export` prints a reminder to move it; `*.claude-session.tar.gz` suggested for `.gitignore` in the README. Git commits happen on the host anyway.
- [Transcript storage layout changes in a future Claude Code release] -> the bundle check round-trips through the helper only, so a layout change shows up when the real path breaks, not in the check; noted in the helper header.
