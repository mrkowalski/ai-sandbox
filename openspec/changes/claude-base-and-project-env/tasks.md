# Tasks

## 1. Remove model and effort assertions

- [x] 1.1 Delete the `ANTHROPIC_MODEL` and `CLAUDE_CODE_EFFORT_LEVEL` entries from the env loops in `tools/claude-byo/verify.sh` and `tools/claude-byo-spike/verify.sh`; verify `grep -rn 'EFFORT_LEVEL\|ANTHROPIC_MODEL' .devcontainer/tools/*/verify.sh` prints nothing and `bash -n` passes on both.

## 2. Project `env` key

- [x] 2.1 In `sbx-env.sh`, accept `env` in config files: key and value validation, the blocked-key list from design.md (one anchored ERE per group, matched with `[[ =~ ]]`), duplicate-in-file and tool-key conflicts abort naming file and line, project replaces defaults. Before coding, check Claude Code's env reference for variables that relocate managed settings, disable hooks or set a permission mode, and add them. Verify with a scratch config that loops over every listed name and one sample per pattern, plus near-misses that must pass (`GITHUB_ACTIONS_X` is blocked only if a pattern says so, `MY_GIT_X` and `NODE_ENV` pass) (each aborts naming the group), plus `NODE_ENV`, `ANTHROPIC_MODEL` and an override (each resolves).
- [x] 2.2 Put the resolved env into the generated `devcontainer.json` `containerEnv`; change the `sbx.config` label input so a changed env recreates the container. Verify the generated file and label differ when one `env` line changes.
- [x] 2.3 List env in the approval prompt and its diff against defaults. Verify a changed `env` line re-prompts and a non-tty launch refuses.
- [x] 2.4 Document `env` in `sbx-defaults.conf` header, README config table, and `.devcontainer/CLAUDE.md` (base-vs-config table row, section 8 validation and the blocked-key table; reword "only reach-widening" to include `env`).

## 3. One Claude Code bundle

- [x] 3.1 Move the survey-variable check from `claude-byo/verify.sh` into `claude/verify.sh`; keep `claude`'s `tool.conf` env (`CLAUDE_CONFIG_DIR`, `DISABLE_UPDATES`, `DISABLE_AUTOUPDATER=1`); `CLAUDE_CODE_DISABLE_AGENT_VIEW` and `CLAUDE_CODE_DISABLE_AUTO_MEMORY` move to project env. Verify `bash -n` and that no model or effort name appears.
- [x] 3.2 Create `tools/android` (`type = tool`) from `claude-byo-spike`: `install-root.sh`, `bin/gradle`, `allowed-domains.txt`, Android env and volumes, the Android half of `verify.sh` (no Claude Code lines). Update its path constants and `SP_DIR` to `android`. Verify the old and new trees differ only by the removed Claude Code files and renames (`diff -r`).
- [x] 3.3 Before deleting anything, list the sessions in each `claude-byo` project and export the ones to keep with `sbx claude-session export <id>`; confirm the archives exist. Then delete `tools/claude-byo` and `tools/claude-byo-spike`. Verify nothing under `.devcontainer`, `bin`, `sbx-env.sh`, README or `openspec/specs` references them (`grep -rn 'claude-byo'`), apart from archived changes.
- [x] 3.4 Make `claude-session`'s `verify.sh` and `tool.conf` comment name only `claude`.
- [ ] 3.5 (host only: `.sbx` is read-only inside the sandbox; the user applies it) Update this repo's `.sbx/config` so it names `claude` with `tools = claude openspec claude-session`, `version = claude 2.1.345` and the env lines it needs; keep any other lines the file has at that point (the committed one has `allow = github.com`). Verify `grep -n byo .sbx/config` prints nothing.
- [x] 3.6 Update README (bundle list, volume-change note, `claude-session` example) and `.devcontainer/CLAUDE.md` section 6 (guard copies) and section 7 (shared-helper paragraph). Verify the README bundle list matches `ls .devcontainer/tools`.

- [x] 3.7 Update `config-templates/`: the two existing templates (`claude-with-local-obsidian`, `opencode-with-anthropic`) use only `claude` and `opencode`, so they stay valid. Add `claude-byo/.sbx/config` (the replacement for the removed bundle) with `tools = claude`, `version = claude 2.1.345`, `env = CLAUDE_CODE_DISABLE_AGENT_VIEW=1`, `env = CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `env = ANTHROPIC_MODEL=claude-sonnet-5-5` and `env = CLAUDE_CODE_EFFORT_LEVEL=medium`; `DISABLE_AUTOUPDATER=1` stays in the `claude` bundle's `tool.conf`. Add `claude-with-android/.sbx/config` (`tools = claude android`). Verify `grep -rn 'byo' config-templates` matches only the template's own directory name, and every template's config resolves through `sbx-env.sh` without error (add that resolution to `host-checklist.txt` if it cannot run in the sandbox).

## 4. Integration (host only)

- [ ] 4.1 (checklist items written; the runs are host-only) Add the env checks to `host-checklist.txt` (rejected names, override, changed line re-prompts and recreates, delivery to `sbx` and ACP, and that `sbx claude --resume` still lists the earlier session after an `env` line changes), then run them. Not testable in the sandbox. On the host: `sbx --rebuild` for projects using `claude`, `claude claude-session`, and `claude android`; confirm `VERIFIED`, and that env lines reach `sbx claude`, `sbx env` and `sbx-acp.sh claude`.

## Workflow follow-up

- Archive after host verification.
