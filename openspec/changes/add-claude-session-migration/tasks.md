# Tasks

## 1. Bundle and helper

- [x] 1.0 Create `.devcontainer/tools/claude-session/` with `tool.conf` (`type = tool`, `bin = claude-session`, header saying it needs `claude` or `claude-byo`), a no-op `install.sh` like `claude-opus-5-medium`'s, and an empty `allowed-domains.txt` if the bundle layout requires one; verify `sbx-env.sh` accepts `tools = claude-byo claude-session`
- [x] 1.1 Write `.devcontainer/tools/claude-session/bin/claude-session` (header comment, `set -euo pipefail`): resolve the project dir from `$SBX_WORKSPACE` with Claude's encoding; a session listing (id, mtime, title from the transcript's title entries or none, newest first) used by `export` without an id; confirm the title entry types against a real renamed session; verify against a scratch `CLAUDE_CONFIG_DIR` with three fake sessions, one titled
- [x] 1.2 Add `export <id> [<file>]`: without an id print the listing (or "no sessions") and exit non-zero writing nothing; default file `<id>.claude-session.tar.gz` in cwd, include `<id>/` when present, unknown id fails with no file written, warn when a `claude` process is running, print path and gitignore reminder; verify with the scratch dir and `tar -tzf`
- [x] 1.3 Add `import [--force] <file>`: validate archive entries (one UUID-named jsonl, only `<id>/` besides, no absolute/`..`/links) before touching the volume; extract to a temp dir; prefix check per file; when the id exists and differs, print local vs incoming mtime and line counts and require a `y` at the terminal (refuse with no terminal), with or without `--force`; on `--force` move the local session to `.bak-<timestamp>` first; before any prompt about an existing id, compare the transcript's distinct `cwd` values with `$SBX_WORKSPACE` (equal or below it counts as same) and on a mismatch print a prominent warning naming both and recommending the same path on every machine, then require confirmation even for a new id; report unchanged/updated/new; verify the spec scenarios (path mismatch warns and prompts, same path no warning, mismatch with no terminal refused, new without prompt, extend after confirm, declined, no terminal, diverged refused, identical without prompt) by hand against scratch dirs

## 2. Bundle checks

- [x] 2.1 Write `tools/claude-session/verify.sh`: FAIL unless `claude` or `claude-byo` is in `tools.list`; `claude-session` on `PATH` from a read-only dir; round trip of a synthetic session between two `mktemp -d` config dirs is byte-identical; a diverged import is refused; an import over an existing session with stdin not a terminal is refused; a synthetic session recorded in another folder is refused with no terminal and the output names both folders; `export` with no id writes nothing and exits non-zero; never touches `/home/node/.claude`; verify by running the bundle script with `bash` from the working tree inside the sandbox (installed copy is stale until a host rebuild)
- [x] 2.2 Add the bundle to `.devcontainer/CLAUDE.md` section 7 and to the shipped-bundles list in `README.md`, and verify the text matches the files

## 3. Docs

- [x] 3.1 Add a "Moving a Claude session to another machine" section to `README.md`: exit session, `sbx claude-session export` to see ids, `sbx claude-session export <id>`, move the file, `sbx claude-session import <file>` (confirm when the session already exists), `sbx claude --resume <id>`, repeat; enabling with `tools = claude-byo claude-session`; `--force` and the `.gitignore` hint; a prominent note to keep the project at the same absolute path (same username and folder) on every machine, and that uncommitted, ignored and `/tmp` files do not travel with the session; verify the commands match the helper's usage text

## 4. Host-side integration (user)

- [ ] 4.1 On the host, with `tools = claude-byo claude-session`: `sbx --rebuild claude`, confirm `verify.sh` prints `VERIFIED`, then do a real A -> B -> A hop (same and different workspace paths) and confirm `--resume <id>` works and A ends with one jsonl holding all turns
