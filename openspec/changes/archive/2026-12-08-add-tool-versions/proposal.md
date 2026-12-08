## Why

Every bundle installs `@latest` at image build, so a project cannot hold Claude Code at a known-good release or reproduce an older one. The mechanism has to be generic: the next bundle to need it is antigravity.

## What Changes

- New config key `version = <tool> <version>` (repeatable, one line per tool) in `.sbx/config` or `sbx-defaults.conf`. Absent means `latest`.
- New `tool.conf` key `versioned = on`: a bundle opts in, and its install scripts receive the requested version as `SBX_TOOL_VERSION`. A `version` line for a bundle that does not opt in, or is not enabled, aborts the launch.
- Versions are part of the image's content hash and are shown in the approval prompt.
- The `claude` bundle opts in: installs `@anthropic-ai/claude-code@<version>` and fails the build if a pinned version is not what got installed. Its ACP adapter stays at `latest`.
- `verify.sh` reports each versioned tool's installed version and fails if it differs from the pin.

## Capabilities

### New Capabilities

### Modified Capabilities
- `sandbox-config`: `version` joins the configurable keys (it selects a build of an enabled tool, not reach), and appears in the approval prompt.
- `sandbox-tools`: bundles can be versioned; image identity includes versions; verification checks pins.

## Impact

`sbx-env.sh` (parse, validate, dump, approval), `bin/sbx` (image hash, build arg), `.devcontainer/Dockerfile` (`TOOL_VERSIONS` arg), `install-tools.sh`, `verify.sh`, `tools/claude/{tool.conf,install.sh}`, `sbx-defaults.conf` comment, `README.md`, `.devcontainer/CLAUDE.md`.
