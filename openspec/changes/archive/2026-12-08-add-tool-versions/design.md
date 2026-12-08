## Context

The image is built by `bin/sbx` with `--build-arg TOOLS=...` and tagged by a hash of `.devcontainer/` plus the tool list. Install scripts run in a phase that sees only `install.sh`/`install-root.sh`, not `tool.conf`, so anything they need must arrive as a build arg. Every bundle hardcodes `@latest`.

## Goals / Non-Goals

- Goal: one generic mechanism; a new bundle (antigravity next) opts in with one `tool.conf` line and one variable in its install script.
- Non-goal: version ranges or dist-tag semantics on the host. The value is passed through; the bundle's installer decides what it means and fails if it cannot honour it.
- Non-goal: pinning secondary packages (claude's ACP adapter, gopls). They stay `latest`.
- Non-goal: changing `go`, whose `GO_VERSION` is a checksum-verified pin in the repo, or the other npm bundles. They can opt in later the same way.

## Decisions

**Config syntax `version = <tool> <version>`, repeatable.** Fits the existing flat `key = value` parser with no new syntax. Rejected: `version-claude = 2.1.0` (key set would depend on bundle names, breaking the fixed allowed-key list) and `tools = claude@2.1.0` (overloads `tools`, whose last-file-wins replacement would make defaults' pins vanish whenever a project sets `tools`). Per tool, the project line replaces the defaults line.

**Opt-in via `tool.conf` `versioned = on`.** The host knows which bundles accept a version and rejects the rest at resolve time, rather than silently installing `latest` for a bundle that ignores the variable.

**Errors.** A project `version` for a tool not in the resolved `tools` is an error (fail loudly). A defaults `version` for such a tool is ignored, provided it names a versioned bundle: the shipped defaults enable no tools, and `sbx_approve` resolves the defaults on their own, so a strict rule would make any defaults pin break every project config. A line naming a bundle that is not versioned (or does not exist) is an error from either file.

**Transport: build arg `TOOL_VERSIONS="claude=2.1.0 ..."`.** Host lists every enabled versioned tool, `latest` included, sorted. `install-tools.sh` (install-user and install-root) exports `SBX_TOOL_VERSION` for that tool's scripts only, after checking each name is in `TOOLS` and each value matches the same pattern the host enforces (defence in depth: the arg is interpolated into an npm spec). It writes `/usr/local/share/sbx/versions.list` (`<tool> <requested>`) for verification. The `ARG` sits beside `ARG TOOLS`, so a pin change invalidates exactly the install layers and after.

**Image hash includes the versions string.** Different pins never share an image; a changed pin rebuilds without `--rebuild`. The container is then recreated by the existing image-id check.

**Verification split.** Base `verify.sh`: every installed bundle with `versioned = on` has a `versions.list` entry (FAIL otherwise). Bundle `verify.sh`: compares its binary's reported version to the entry, FAIL on a pin mismatch, `info` on `latest`. Only the bundle knows how to read its own version.

**Claude `install.sh`.** `ver="${SBX_TOOL_VERSION:?}"`, installs `@anthropic-ai/claude-code@$ver`, keeps the native-binary check, and when `ver != latest` also requires `package.json` version == `ver`.

## Risks / Trade-offs

- [`latest` is frozen at build time; cached images do not track it] → unchanged from today; `sbx --rebuild` refreshes. Documented.
- [A cloned project pins an old release with a known bug] → the pin shows in the approval prompt; enforcement is tool-neutral, so an old agent gets no extra reach.
- [Old Claude Code ignores newer managed-settings keys (e.g. `disableClaudeAiConnectors`)] → the bundle `verify.sh` checks the file, not the behaviour; noted in README that pinning very old releases may weaken agent-level settings, never the firewall.
- [Pinned claude with `latest` ACP adapter may be incompatible] → accepted; adapter pinning is a later opt-in if it bites.
