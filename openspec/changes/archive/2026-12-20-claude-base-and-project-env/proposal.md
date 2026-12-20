# Proposal

## Why

`claude`, `claude-byo` and `claude-byo-spike` carry copies of the same install, managed settings, guard hook and `verify.sh`; a fix in one that misses another leaves an enforcement file diverged, and `claude-byo`'s hard-coded model and effort assertions duplicate its own `tool.conf`. The only real difference between the Claude Code variants is environment, which a project cannot set today.

## What Changes

- Add a project-level `env = KEY=VALUE` key to `.sbx/config` and `sbx-defaults.conf`: validated like a `tool.conf` env line, shown at approval, applied to every process in the container, set from the host config (the agent cannot edit it).
- Remove the model and effort value assertions from every Claude Code bundle's `verify.sh`.
- One Claude Code bundle, `claude`, owns install, managed settings, guard hook and every Claude Code check. Variants are the `claude` bundle plus project `env` plus composable `type = tool` bundles.
- **BREAKING**: `claude-byo` is removed (its env moves to project `env`); `claude-byo-spike` becomes an `android` tool bundle enabled next to `claude`. Their config volumes (`sbx-claude-byo-config-...`) are replaced by `claude`'s; sessions move with `claude-session`.
- Per-bundle env assertions are dropped; env delivery is a launcher behavior, checked on the host through `host-checklist.txt`.

## Capabilities

### New Capabilities

### Modified Capabilities

- `sandbox-config`: new `env` key, approval lists it, validation rules.
- `sandbox-tools`: single Claude Code bundle, variants by composition.
- `claude-session-migration`: bundle names it accepts.

## Impact

`.devcontainer/tools/{claude,claude-byo,claude-byo-spike}`, new `tools/android`, `sbx-env.sh`, `bin/sbx`, `host-checklist.txt`, `.devcontainer/CLAUDE.md`, README, `.sbx/config` of this repo, `config-templates/`.
