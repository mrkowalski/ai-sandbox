# Proposal

## Why

Continuing a Claude Code session on another machine today means copying `projects/<dir>/<id>.jsonl` between `sbx-claude-config-*` volumes by hand, as root under `/var/lib/docker/volumes`. Moving a session back and forth several times also risks ending up with forked or partial transcripts instead of one continuous jsonl.

## What Changes

- New `claude-session` tool bundle (one script, like `claude-opus-5-medium`), enabled next to `claude` or `claude-byo` (`tools = claude-byo claude-session`), giving `export` and `import`, run from the host as `sbx claude-session ...`; no root, no volume paths, no copy per Claude bundle.
- `export <id>` packs one session (its jsonl plus its sidecar directory, if any) into a single archive file in the workspace (or a given path); the user carries the file to the other machine. It never picks a session itself: without an id it only lists the workspace's sessions with modification time and title.
- `import` installs that session into the local volume under this workspace's project directory, so `claude --resume <id>` continues it and keeps appending to the same jsonl. If the id already exists locally, or the session ran in a different project folder than the current one, it warns and asks for confirmation. It also refuses to drop local history: the incoming transcript must extend the local one unless `--force`, which keeps a backup.
- The bundle's `verify.sh` fails unless a Claude Code bundle is enabled, and round-trips a synthetic session through export and import.

## Capabilities

### New Capabilities

- `claude-session-migration`: moving a Claude Code session between sandboxes on different machines while keeping one continuous transcript.

### Modified Capabilities

## Impact

New `.devcontainer/tools/claude-session/` (`tool.conf`, `install.sh`, `bin/claude-session`, `verify.sh`, no hosts); README and `.devcontainer/CLAUDE.md`. The `claude` and `claude-byo` bundles are untouched. No launcher, firewall, or mount change: the command only reads and writes the bundle's own volume and the already-writable workspace.
