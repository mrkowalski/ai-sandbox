# Tasks

## 1. Host launcher

- [x] 1.1 `sbx-env.sh`: accept `versioned = on` in `tool.conf` (`_sbx_load_tool`, `SBX_TOOL_VERSIONED`); reject other values and duplicates. Verify: sourcing and `_sbx_load_tool claude` after 2.1 sets it; a `versioned = yes` line errors with file:line.
- [x] 1.2 `sbx-env.sh`: add `version` to the config keys; parse `<tool> <version>`, validate the version pattern, reject a tool given twice in one file, let the project line replace the defaults line per tool; after tools load, reject a pin for a tool not enabled or not `versioned` (listing the versioned bundles); fill `SBX_TOOL_VERSIONS` (`tool=version`, every enabled versioned tool, `latest` default, sorted). Update header comment. Verify with a scratch workspace and `sbx_resolve` + `sbx_dump`: each scenario in `specs/sandbox-config/spec.md` "Tool versions are selected per tool" gives the stated result.
- [x] 1.3 `sbx_dump` prints `version: <tool>|<version>`; `sbx_approve` lists versions that differ from the defaults' resolution. Verify: an unapproved scratch config with `version = claude 2.1.0` prints `claude 2.1.0 (defaults: latest)` before the prompt (run with stdin not a terminal, which prints the diff then refuses).
- [x] 1.4 `bin/sbx`: add `versions=<SBX_TOOL_VERSIONS>` to the image hash input and pass `--build-arg TOOL_VERSIONS=...`; mention versions in the "building" line. Verify: `bash -n bin/sbx`; reading the diff shows the hash changes with the pin.

## 2. Image build

- [x] 2.1 `.devcontainer/tools/claude/tool.conf`: `versioned = on`. `install.sh`: use `${SBX_TOOL_VERSION:?}` in the npm spec; when not `latest`, fail unless `package.json` version equals it; update header. Verify: `bash -n`.
- [x] 2.2 `.devcontainer/Dockerfile`: `ARG TOOL_VERSIONS=` next to `ARG TOOLS=`, passed to both install-phase `install-tools.sh` runs. `install-tools.sh`: parse `TOOL_VERSIONS` from env, validate names are in the tool args and values match the pattern, export `SBX_TOOL_VERSION` per tool for its install scripts only, write `/usr/local/share/sbx/versions.list` in install-user. Update header guarantees. Verify: `bash -n`; run its parsing on sample strings in a scratch copy with `SBX` pointed at the scratchpad.

## 3. Verification

- [x] 3.1 Base `verify.sh`: for each installed bundle whose `tool.conf` has `versioned = on`, FAIL if it has no `versions.list` entry; add to the header's check list. Verify: `bash -n`; `verify.sh` in this container still runs (the current image has no `versions.list` and no versioned bundle baked, so the check reports nothing).
- [x] 3.2 `tools/claude/verify.sh`: read the claude entry; `claude --version` must start with the pinned version (FAIL otherwise); `info` the installed version when `latest`. Verify: `bash -n`.

## 4. Docs

- [x] 4.1 `sbx-defaults.conf` key list, README (config keys, `tool.conf` keys table, "adding a versioned bundle", `latest`-is-frozen-until-`--rebuild` note), `.devcontainer/CLAUDE.md` sections 7 and 8, root `CLAUDE.md` if it lists keys. Verify: `grep -rn 'versioned\|version =' README.md .devcontainer/CLAUDE.md .devcontainer/sbx-defaults.conf` shows each.

## 5. Host verification (user)

- [x] 5.1 (host) No `version` line: `sbx --up` builds, `VERIFIED`, `sbx claude --version` is current latest, image tag unchanged from a second launch.
- [x] 5.2 (host) `version = claude <older release>`: approval prompt shows it, a new image builds, `sbx claude --version` reports it, `VERIFIED`.
- [x] 5.3 (host) `version = claude 0.0.0-nonexistent`: build fails naming claude, nothing starts.

## Workflow follow-up

- Next change: antigravity bundle with `versioned = on`, reading `SBX_TOOL_VERSION`.
