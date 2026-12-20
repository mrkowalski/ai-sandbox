# Tasks

## 1. Remove model and effort assertions

- [ ] 1.1 Delete the `ANTHROPIC_MODEL` and `CLAUDE_CODE_EFFORT_LEVEL` entries from the env loops in `tools/claude-byo/verify.sh` and `tools/claude-byo-spike/verify.sh`; verify `grep -rn 'EFFORT_LEVEL\|ANTHROPIC_MODEL' .devcontainer/tools/*/verify.sh` prints nothing and `bash -n` passes on both.

## 2. Project `env` key

- [ ] 2.1 In `sbx-env.sh`, accept `env` in config files: key and value validation per the spec, duplicate-in-file and tool-key conflicts abort naming file and line, project replaces defaults. Verify with a scratch config per scenario (credential name, `$(id)`, tool-owned key, override) that each aborts or resolves as specified.
- [ ] 2.2 Put the resolved env into the generated `devcontainer.json` `containerEnv`; change the `sbx.config` label input so a changed env recreates the container. Verify the generated file and label differ when one `env` line changes.
- [ ] 2.3 List env in the approval prompt and its diff against defaults. Verify a changed `env` line re-prompts and a non-tty launch refuses.
- [ ] 2.4 Document `env` in `sbx-defaults.conf` header, README config table, and `.devcontainer/CLAUDE.md` (base-vs-config table row, section 8 validation; reword "only reach-widening" to include `env`).

## 3. One Claude Code bundle

- [ ] 3.1 Move the survey-variable check from `claude-byo/verify.sh` into `claude/verify.sh`; keep `claude`'s `tool.conf` env (`CLAUDE_CONFIG_DIR`, `DISABLE_UPDATES`, `DISABLE_AUTOUPDATER`). Verify `bash -n` and that no model or effort name appears.
- [ ] 3.2 Create `tools/android` (`type = tool`) from `claude-byo-spike`: `install-root.sh`, `bin/gradle`, `allowed-domains.txt`, Android env and volumes, the Android half of `verify.sh` (no Claude Code lines). Update its path constants and `SP_DIR` to `android`. Verify the old and new trees differ only by the removed Claude Code files and renames (`diff -r`).
- [ ] 3.3 Delete `tools/claude-byo` and `tools/claude-byo-spike`. Verify nothing under `.devcontainer`, `bin`, `sbx-env.sh`, README or `openspec/specs` references them (`grep -rn 'claude-byo'`), apart from archived changes.
- [ ] 3.4 Make `claude-session`'s `verify.sh` and `tool.conf` comment name only `claude`.
- [ ] 3.5 Update this repo's `.sbx/config` so it names `claude` with `tools = claude openspec claude-session`, `version = claude 2.1.345` and the env lines it needs; keep any other lines the file has at that point (the committed one has `allow = github.com`). Verify `grep -n byo .sbx/config` prints nothing.
- [ ] 3.6 Update README (bundle list, volume-change note, `claude-session` example) and `.devcontainer/CLAUDE.md` section 6 (guard copies) and section 7 (shared-helper paragraph). Verify the README bundle list matches `ls .devcontainer/tools`.

## 4. Integration (host only)

- [ ] 4.1 Add the env checks to `host-checklist.txt` (rejected names, override, changed line re-prompts and recreates, delivery to `sbx` and ACP), then run them. Not testable in the sandbox. On the host: `sbx --rebuild` for projects using `claude`, `claude claude-session`, and `claude android`; confirm `VERIFIED`, and that env lines reach `sbx claude`, `sbx env` and `sbx-acp.sh claude`.

## Workflow follow-up

- Archive after host verification.
