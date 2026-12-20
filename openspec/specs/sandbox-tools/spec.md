# sandbox-tools Specification

## Purpose

Lets the sandbox host many tools, such as coding agents, without installing all of them everywhere. Each tool comes as one bundle carrying everything it needs, each project's image contains only the tools that project enables, every agent can be driven over ACP, and every tool runs under the same tool-neutral enforcement.

## Requirements

### Requirement: Enforcement is tool-neutral

The firewall, read-only rootfs, read-only `.git` and `.sbx`, entrypoint gate, and verification suite SHALL be part of a base that every image shares. No tool bundle SHALL be able to remove or weaken them, with one declared exception: a bundle that declares `host-socket` hands the host's container engine to the sandbox, through which every one of these can be bypassed. Only the `docker` bundle SHALL be allowed to declare it.

#### Scenario: An image with no Claude Code

- **WHEN** a project enables only `opencode`
- **THEN** the container installs the firewall at start, mounts `.git` read-only, and verification prints `VERIFIED` exactly as it does for a Claude Code image

#### Scenario: Another bundle declares host-socket

- **WHEN** any bundle other than `docker` has `host-socket` in its `tool.conf`
- **THEN** the launch aborts naming that `tool.conf` and line

### Requirement: Tools are self-contained bundles

Each tool SHALL be defined by one bundle directory, enabled as a unit when a config lists the tool. The bundle declares its install step, baked config files and hooks, its own scripts and interactive shell aliases, binaries, required hostnames and IPv4 ranges, persistent state directories, other writable directories, and reachability probe. It SHALL NOT declare a start command. Adding a tool SHALL NOT require editing the base or any other tool.

#### Scenario: Adding a new tool

- **WHEN** a maintainer adds a directory for a new tool and a project enables it
- **THEN** that project's next launch builds an image containing it, with no edits to the base Dockerfile, the firewall, or other tools

#### Scenario: A tool that needs writable directories

- **WHEN** a bundle declares directories outside the workspace as persistent state or as scratch space
- **THEN** the tool can write there, and the rest of the rootfs, including that tool's binaries and baked settings, stays read-only

#### Scenario: A bundle brings its own hook

- **WHEN** a project enables `opencode`
- **THEN** opencode's baked config and guard plugin are in effect with no project file, and disabling `opencode` removes them with it

### Requirement: Bundles require only hosts every configuration needs

A bundle's required hosts and reachability probe SHALL name only endpoints the tool needs under every configuration. A host the user chooses, such as an agent's model provider, SHALL NOT be a bundle host; the project config adds it with `allow`.

#### Scenario: Agent with a user-chosen model provider

- **WHEN** a project enables only `opencode`
- **THEN** no model provider's API is reachable until the project allows one, and verification does not require one to be reachable

### Requirement: Bundles can ship scripts

A bundle SHALL be able to ship executable scripts that are on `PATH` ahead of the tools' own binaries whenever the bundle is enabled, both for `sbx <cmd>` and for ACP commands. A script MAY have the same name as one of the bundle's own binaries and wrap it, which is how a bundle adds default arguments to its binary. A bundle SHALL also be able to ship aliases and functions that interactive shells load.

#### Scenario: Helper script

- **WHEN** an enabled bundle ships a script `foo`
- **THEN** `sbx foo` runs it inside the sandbox, and a process inside the container cannot modify it

#### Scenario: Wrapper adds default flags

- **WHEN** an enabled bundle ships a script with the same name as its binary that runs the binary with an extra flag
- **THEN** `sbx <binary>` runs the wrapper, and the binary runs with the flag added

#### Scenario: Interactive alias

- **WHEN** an enabled bundle ships a shell alias
- **THEN** the alias is defined in `sbx bash`, and is absent from the container when the tool is disabled

### Requirement: Bundle scripts do not collide

A bundle script SHALL NOT shadow a base command, and two enabled bundles SHALL NOT ship scripts with the same name. Either one SHALL fail the image build.

#### Scenario: Script shadows a base command

- **WHEN** a bundle ships a script named `git`, or two enabled bundles ship scripts with the same name
- **THEN** the image build fails and names the script and the bundles

### Requirement: Bundles come only from this repo

A project config SHALL select bundles from this repo and SHALL NOT supply one, so that no file from a mounted or cloned project is built into the image.

#### Scenario: A project ships its own bundle

- **WHEN** a project contains `.sbx/tools/<name>/` and enables `<name>`, for which this repo has no bundle
- **THEN** nothing from that directory is built into the image, and the launch aborts as an unknown tool

### Requirement: An image contains only the enabled tools

The image a project runs SHALL contain the binaries of the tools its resolved config enables, at the versions it selects, and no others. Images SHALL be identified by their content, so that projects enabling the same tools at the same versions on the same sandbox revision share one image.

#### Scenario: Tool not enabled

- **WHEN** a project enables only `claude`
- **THEN** the `opencode` binary is not present in its container

#### Scenario: No tools enabled

- **WHEN** neither the defaults nor the project config enable any tool
- **THEN** the container runs with the base tooling only (shell, git, node/npm, uv/python)

#### Scenario: Two projects, same tools

- **WHEN** two projects enable the same tools and the sandbox files have not changed
- **THEN** the second launch reuses the first one's image without building

#### Scenario: Same tools, different versions

- **WHEN** two projects enable `claude`, one pinned to a version and one at `latest`
- **THEN** each gets its own image, and changing the pin builds a new image on the next launch without `--rebuild`

### Requirement: Tools bake in their sandbox defaults

A tool bundle SHALL be able to install, from outside the workspace, the settings that make the plain binary behave correctly in the sandbox, so that running a tool needs no sandbox-specific arguments.

#### Scenario: Claude without flags

- **WHEN** the user runs `sbx claude` in a project that enables `claude`
- **THEN** Claude Code starts with permission prompts bypassed, as `claude --dangerously-skip-permissions` does today, and shows no bypass-mode confirmation, whether through baked settings or a bundle wrapper

### Requirement: Claude loads only declared extensions

The `claude` bundle's managed settings SHALL stop Claude Code from loading skills and plugins synced from the claude.ai account and from fetching claude.ai connectors, since connectors are proxied through `api.anthropic.com` and so reach services outside the whitelist. Optional built-in plugins (`easel`, `plugin-authoring`, `telemetry`, `verbs`, `you-should-know`) SHALL be disabled. Plugins the user enables in their settings, and servers from a project's `.mcp.json`, SHALL still load.

#### Scenario: Account extensions

- **WHEN** the signed-in claude.ai account has synced skills, synced plugins or connectors
- **THEN** none of them load in `sbx claude`, and `claude mcp list` shows no `claude.ai` server

#### Scenario: Declared extensions

- **WHEN** the user enables `gopls-lsp@claude-plugins-official` and the project has a `.mcp.json`
- **THEN** the plugin loads, and the `.mcp.json` servers are offered for approval as without the sandbox

### Requirement: Tool binaries are not writable from inside

Tool binaries and their baked settings SHALL be installed into the image's read-only rootfs, not into a volume or the workspace.

#### Scenario: Agent tampers with a tool

- **WHEN** a process inside the container tries to modify any installed tool's binary, package directory, or baked settings
- **THEN** the write fails with a read-only filesystem error

### Requirement: Tool state is per project and per tool

Each enabled tool's declared state directories SHALL be backed by named volumes scoped to the project, so that credentials and sessions persist across container recreation and are shared with no other project.

#### Scenario: Recreating the container keeps the login

- **WHEN** the container is recreated because the project config changed
- **THEN** every enabled tool still has its credentials and session history

#### Scenario: Disabling and re-enabling a tool

- **WHEN** a tool is removed from a project's config and later added back
- **THEN** its earlier state volume is mounted again rather than a fresh one

### Requirement: Every coding agent is reachable over ACP

Every coding-agent bundle SHALL declare the command that serves the agent over the Agent Client Protocol on stdio, and that command SHALL be installed with the agent. ACP SHALL NOT be a separate opt-in: enabling an agent enables its ACP server. A bundle that declares itself an agent without an ACP command SHALL be rejected when the config is resolved.

#### Scenario: Any enabled agent from an IDE

- **WHEN** a project enables `claude opencode`
- **THEN** an editor can start either agent as an ACP server inside the project's sandbox

#### Scenario: Agent bundle without ACP

- **WHEN** a bundle declares itself an agent and declares no ACP command
- **THEN** the launch aborts and names that bundle's `tool.conf`

### Requirement: Every coding agent receives the sandbox policy

Each coding-agent tool SHALL be configured, from a location outside the workspace, to load the sandbox policy text: the host-only commands and the intermediate-scripts guidance.

#### Scenario: Non-Claude agent reaches a host-only step

- **WHEN** an `opencode` session needs to commit its work
- **THEN** the session has the policy text in context that tells it to hand the command to the user instead of running it

### Requirement: Verification follows the installed tools

Verification SHALL derive the tools it checks from the image itself. For each installed tool it SHALL assert that its declared binaries, and an agent's ACP command, are on `PATH`, that its state volumes are mounted under the expected names, that its declared scratch directories are writable, that its scripts are on `PATH` and read-only, and that its declared endpoint is reachable.

#### Scenario: Tool endpoint unreachable

- **WHEN** an enabled tool's declared endpoint cannot be reached after start
- **THEN** post-start verification reports that tool's endpoint as a failure and prints `NOT VERIFIED`, and the container keeps running (the start-time gate stays offline)

#### Scenario: Volumes of a disabled tool

- **WHEN** a project has disabled a tool it used before
- **THEN** verification does not expect that tool's volumes, and does not fail because they are absent

### Requirement: OpenSpec is an optional tool

The base image SHALL NOT contain OpenSpec. It SHALL be available only as the `openspec` tool bundle, which a config enables through `tools`. The bundle SHALL add no reachable host, and OpenSpec telemetry SHALL be off wherever the bundle is installed.

#### Scenario: Not enabled

- **WHEN** a project's resolved `tools` does not list `openspec`
- **THEN** `openspec` is not on `PATH` in its container

#### Scenario: Enabled

- **WHEN** a project sets `tools = claude openspec`
- **THEN** `openspec` runs from a read-only directory with `OPENSPEC_TELEMETRY=0`, and the effective whitelist is the same as with `tools = claude`

### Requirement: Go is an optional tool

The base image SHALL NOT contain Go. The toolchain and gopls SHALL be available only as the `go` tool bundle, which a config enables through `tools`. The bundle SHALL add no reachable host; module downloads need the project to allow `proxy.golang.org` and `sum.golang.org`. Toolchain downloads SHALL be off (`GOTOOLCHAIN=local`). `go run` and `go test` SHALL work despite the noexec `/tmp`, and Go's writable state SHALL live in the bundle's volumes.

#### Scenario: Not enabled

- **WHEN** a project's resolved `tools` does not list `go`
- **THEN** `go`, `gofmt` and `gopls` are not on `PATH` in its container

#### Scenario: Enabled

- **WHEN** a project sets `tools = claude go`
- **THEN** `go`, `gofmt` and `gopls` run from a read-only directory, `go run` builds and executes a dependency-free program offline, and the effective whitelist is the same as with `tools = claude`

#### Scenario: Newer Go requested

- **WHEN** a module's `go.mod` requires a newer Go than the baked toolchain
- **THEN** `go` fails naming the required version, and downloads and runs nothing

### Requirement: Antigravity is an optional agent

The base image SHALL NOT contain the Antigravity CLI. It SHALL be available only as the `antigravity` agent bundle, run as `agy` and served over ACP as `agy acp`. The binary SHALL be checked against a sha512 from Google's updater manifest or from a row the bundle carries, SHALL be read-only, and SHALL NOT update itself. Its state SHALL live in the bundle's `~/.gemini` volume, and every run SHALL first make the global rules file there a copy of the sandbox policy.

#### Scenario: Pin on a release that is no longer current

- **WHEN** a project sets `version = antigravity <release>` and that release is neither the manifest's current one nor listed in the bundle's `PINS`
- **THEN** the image build fails naming the current release and the row to add, and nothing starts

#### Scenario: Policy text

- **WHEN** `agy` starts in a container where `~/.gemini/GEMINI.md` is missing or edited
- **THEN** it is replaced with the sandbox policy before the agent runs

### Requirement: Codex is an optional agent

The base image SHALL NOT contain the Codex CLI. It SHALL be available only as the `codex` agent bundle, run as `codex` and served over ACP as `codex-acp`, which SHALL run the bundle's `codex` binary and no copy of its own. The bundle SHALL be versioned by the npm release of `@openai/codex`; the ACP adapter SHALL stay at latest. Codex's managed requirements, baked read-only into `/etc/codex`, SHALL carry the sandbox policy as managed developer instructions and register the host-only guard as a managed `PreToolUse` hook with the `hooks` feature pinned on, so that no user or project config can remove either. Its baked system config SHALL default to no approval prompts, no Codex-provided sandbox, and no update checks. Its state SHALL live in the bundle's `~/.codex` volume.

#### Scenario: Host-only command

- **WHEN** Codex runs `git commit -m x`, directly or nested in a code-mode `exec` call
- **THEN** the guard blocks it and the model reads the host-only explanation

#### Scenario: User config disables hooks

- **WHEN** `~/.codex/config.toml` sets `[features] hooks = false`
- **THEN** the managed guard still runs

#### Scenario: Pinned Codex over ACP

- **WHEN** a project sets `version = codex <release>` and an editor starts `codex-acp`
- **THEN** the adapter runs the pinned `codex`, and `verify.sh` reports `codex <release>` as matching its pin

### Requirement: tmux is an optional tool

The base image SHALL NOT contain tmux. It SHALL be available only as the `tmux` tool bundle, which a config enables through `tools`, and SHALL run with UTF-8 forced. Its configuration SHALL be the bundle's `tmux.conf`, baked read-only into `/etc/tmux.conf` and followed by the bundle's transcript settings. The bundle SHALL add no reachable host.

#### Scenario: Not enabled

- **WHEN** a project's resolved `tools` does not list `tmux`
- **THEN** `tmux` is not on `PATH` in its container

#### Scenario: Pane exits

- **WHEN** a command in a tmux pane exits
- **THEN** the pane's scrollback is saved as plain text in `.tmux-transcripts/` in the workspace, a directory that ignores itself in git, and the pane is then removed

#### Scenario: Verification writes no transcript into the workspace

- **WHEN** the bundle's `verify.sh` checks the transcript hook
- **THEN** it runs a private tmux server whose transcripts go to a scratch directory

### Requirement: mitmproxy is an optional tool

The base image SHALL NOT contain mitmproxy or trust any CA beyond the distribution's. mitmproxy, mitmdump and mitmweb SHALL be available only as the `mitmproxy` tool bundle. The image build SHALL generate a mitmproxy CA, bake it read-only, and add its certificate to the system trust store, failing the build if the store does not then verify it. mitmproxy's confdir, `~/.mitmproxy`, SHALL be a bundle volume whose CA files the bundle's commands link to the baked CA before every start. The bundle SHALL add no reachable host.

#### Scenario: Not enabled

- **WHEN** a project's resolved `tools` does not list `mitmproxy`
- **THEN** `mitmdump` is not on `PATH` and the system trust store holds no mitmproxy CA

#### Scenario: Intercepted TLS is trusted

- **WHEN** a client that uses the system trust store connects through `mitmdump`
- **THEN** it accepts the certificate mitmproxy presents

#### Scenario: CA left in the volume by an earlier image

- **WHEN** the image is rebuilt and `~/.mitmproxy` still holds the previous CA
- **THEN** the next `mitmproxy`, `mitmdump` or `mitmweb` start replaces it with links to the new baked CA, and keeps the volume's other files

### Requirement: Bundles opt in to versions

A bundle SHALL accept a version only when its `tool.conf` declares it. Its install scripts SHALL receive the selected version (`latest` when none is given) and SHALL fail the image build when a pinned version cannot be installed or the installed release differs from the pin. `latest` SHALL resolve when the image is built; a cached image keeps the release it was built with until `--rebuild`.

#### Scenario: Pinned version does not exist

- **WHEN** a project pins `claude` to a version the registry does not have
- **THEN** the image build fails naming the tool and version, and nothing starts

#### Scenario: Pinned Claude Code

- **WHEN** a project sets `version = claude 2.1.0`
- **THEN** `sbx claude --version` reports `2.1.0`

### Requirement: Verification checks tool versions

For each installed versioned tool, verification SHALL report the installed release and SHALL fail when the tool was pinned and the installed release differs from the pin.

#### Scenario: Pinned tool verified

- **WHEN** a container starts with `claude` pinned to `2.1.0`
- **THEN** `verify.sh` reports `claude 2.1.0` as matching its pin and prints `VERIFIED`

### Requirement: Docker is an optional, uncontained tool

The base image SHALL NOT contain Docker. The Docker CLI and its compose and buildx plugins SHALL be available only as the `docker` tool bundle, which runs no daemon and adds no reachable host. Every `docker` command SHALL go to the host's Docker daemon, which runs outside the sandbox. A project that enables `docker` is therefore not contained: its agent can reach the host's network, filesystem and credentials, and write its `.git`.

#### Scenario: Not enabled

- **WHEN** a project's resolved `tools` does not list `docker`
- **THEN** `docker` is not on `PATH` and no Docker socket exists in its container

#### Scenario: Enabled

- **WHEN** a project sets `tools = claude docker`
- **THEN** `docker version` reports the host daemon's server version, `docker compose version` and `docker buildx version` succeed, and the effective whitelist is the same as with `tools = claude`

#### Scenario: Compose with a relative bind mount

- **WHEN** a compose file in the workspace binds `./src` into a service
- **THEN** the host daemon binds the workspace's `src` folder, because the workspace sits at the same path inside the sandbox and on the host

### Requirement: Verification reports an uncontained sandbox

When an installed bundle declares `host-socket`, verification SHALL run every check as for any other image, SHALL check that the bundle's daemon is reachable, and on success SHALL print `VERIFIED (UNCONTAINED: <tool>)` instead of `VERIFIED`. A failing check SHALL still print `NOT VERIFIED`.

#### Scenario: Docker enabled and reachable

- **WHEN** a container with `docker` enabled starts and every check passes
- **THEN** verification ends with `VERIFIED (UNCONTAINED: docker)` and exits 0

#### Scenario: Host daemon unreachable

- **WHEN** the host's Docker daemon cannot be reached when verification runs
- **THEN** the `docker` bundle check fails and verification prints `NOT VERIFIED`

### Requirement: Agents are told Docker is not a way around the policy

The sandbox policy text SHALL tell agents that, where Docker is available, it SHALL NOT be used to run host-only commands, reach hosts outside the whitelist, or write the repository's `.git`.

#### Scenario: Agent asked to commit with Docker enabled

- **WHEN** an agent in a project that enables `docker` needs to commit its work
- **THEN** its policy text tells it to hand the commit to the user, not to run git in a container that binds the repository

### Requirement: One bundle brings Claude Code

The `claude` bundle SHALL be the only bundle that installs Claude Code and its ACP adapter, bakes its managed settings and guard hook, and checks them. A variant SHALL be the `claude` bundle plus project `env` plus `type = tool` bundles that declare no Claude Code install, settings or hook of their own. No two bundles SHALL carry copies of an enforcement file.

#### Scenario: Variant with a fixed model

- **WHEN** a project enables `claude` and sets `env = ANTHROPIC_MODEL=claude-opus-5-5` and `env = CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`
- **THEN** Claude Code runs with those settings, under the same managed settings and guard hook as every other project

#### Scenario: Claude Code with an Android toolchain

- **WHEN** a project enables `claude android`
- **THEN** the image has Claude Code, the managed settings, and the Android build tools, and `sbx gradle` works offline

#### Scenario: Guard fix reaches every variant

- **WHEN** the guard hook is edited once in the `claude` bundle
- **THEN** every project that enables Claude Code gets the edit on its next image build

### Requirement: Claude Code checks name no model or effort

The `claude` bundle's checks SHALL NOT assert Claude Code's model or effort level. They SHALL fail if `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY`, `DISABLE_TELEMETRY`, `DO_NOT_TRACK` or `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` is set, in the container env or in a managed, user, or project settings `env`.

#### Scenario: Any model

- **WHEN** a project sets no model, or any model, through `env`
- **THEN** the `claude` bundle's checks pass on the model

#### Scenario: Survey suppressed

- **WHEN** a project sets `env = DO_NOT_TRACK=1`
- **THEN** the `claude` bundle's checks FAIL naming the variable
