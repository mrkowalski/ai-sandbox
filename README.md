# SBX - sandbox and gitops for coding agents

## What is it?

A Docker dev container that restricts a coding agent (Claude Code, opencode, ...) to the current folder and a whitelist of hosts.

### Whatever runs inside it:

- cannot modify the project's git repository: `.git` is bind-mounted read-only. `git push` is impossible too: no SSH key, no credential helper, no egress
- has a read-only filesystem except for the project, volumes, and tmpfs
- has no outbound network access except to the hosts and IPv4 ranges in its resolved config
- cannot change the config that governs it: `.sbx/` and the firewall policy are mounted read-only

None of this holds in a project that enables `docker`: see [Docker (uncontained)](#docker-uncontained).

### Base vs config

Anything that only restricts the sandbox, or is harmless on its own, is baked into the base image and cannot be configured: the firewall, the read-only rootfs and `.git`, the host-only guard, git, gh, node/npm, uv/python. Anything that widens what the sandbox can reach is config: which tools are installed, which hosts it can reach, whether it can reach the Docker host, and which extra host folders it sees. The one exception is `version`, which picks the release of an enabled tool and grants nothing.

## Setup

```bash
npm install -g @devcontainers/cli                               # host requirements: docker, devcontainer, jq
git clone https://github.com/mrkowalski/sandbox ~/tools/sandbox
echo 'export PATH="$HOME/tools/sandbox/bin:$PATH"' >> ~/.bashrc
```

## Usage

```
sbx [--rebuild] [--up] [--] <cmd> [args...]
sbx [--rebuild] --up
```

`sbx` brings up the sandbox for the current folder if needed and runs `<cmd>` in it exactly as given. There is no default command, and its exit status is the command's. Everything `sbx` prints itself goes to stderr.

```bash
sbx claude              # Claude Code, permission prompts bypassed by its baked settings
sbx claude --resume
sbx opencode            # also needs its model provider's host, e.g. `allow = api.anthropic.com`
sbx bash                # a shell; a second sbx in another terminal joins the same container
sbx --up                # bring the container up (and approve a new config) without running anything
sbx --rebuild claude    # rebuild the image without cache (refreshes tools pinned to latest), then run
sbx -- --weird-name     # `--` ends sbx's options
```

The container is reused as long as the resolved config and image are unchanged; otherwise `sbx` recreates it. A command that is not installed fails with the shell's command-not-found status: the shipped defaults enable no tools, so a project needs `tools = claude` (or the defaults file edited) before `sbx claude` works.

## Config

Two files, both `key = value` with `#` comments. They are parsed, never sourced: an unknown key or invalid value aborts the launch naming the file and line.

- `.devcontainer/sbx-defaults.conf` - the defaults for every project (no tools; npm, PyPI, and Cloudflare docs hosts). Edit it to widen every project at once.
- `<project>/.sbx/config` - optional, applied on top.

| Key | Meaning |
|---|---|
| `tools = <name> ...` | tool bundles to install; the project value replaces the default |
| `allow = <entry>` | add a hostname, or a public IPv4 address or CIDR range no wider than /16 (repeatable) |
| `deny = <entry>` | remove an entry from the whitelist (repeatable); denying a host an enabled tool requires is an error |
| `host-network = on \| off` | accept the Docker host's /24, e.g. for a local model server (default off) |
| `mount = <abs path>[:rw]` | bind a host folder at the same path, read-only unless `:rw` (repeatable) |
| `env = KEY=VALUE` | set a container environment variable for every process, `sbx <cmd>` and ACP included (repeatable). The project's line for a key replaces the defaults' line; a key an enabled tool's `tool.conf` sets is refused. Shown at approval. Values may not contain `$`, a backtick or a double quote. The keys in [Blocked env keys](#blocked-env-keys) are refused |
| `version = <tool> <version>` | install that release of a tool whose bundle declares `versioned = on` (currently `claude`, `antigravity` and `codex`); one line per tool, default `latest`. The project's line for a tool replaces the defaults' line; a defaults line for a tool the project does not enable is ignored |

The effective whitelist is the defaults' `allow` entries, plus the hosts of every enabled tool, plus the project's `allow` entries, minus `deny`. Private, loopback, link-local, CGNAT, and multicast ranges are rejected; the Docker host is reached through `host-network` only. `mount` refuses `/`, container system paths, an ancestor of the project, and the project's `.git`/`.sbx`; `:rw` is refused for this repo, `~/.local/state/sbx`, and their ancestors.

`version` grants nothing; it selects which release of an enabled tool goes into the image. The versions are part of the image's content hash, so changing a pin builds a new image on the next launch. `latest` is resolved when the image is built and stays as built until `sbx --rebuild`. A pinned release that cannot be installed fails the build. Pinning an old release can lose agent-level settings the release predates (for Claude Code, newer `managed-settings.json` keys), never the firewall or other base restrictions.

### Blocked env keys

`env` is refused for a key that moves state, loads code into bash, node or the dynamic loader, changes TLS trust, steers git or Docker, carries a credential, or controls Claude Code's settings, plugins, hooks or permissions. The launch aborts naming the line and the group:

| Group | Keys |
|---|---|
| Sandbox identity and paths | `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `DEVCONTAINER`, `BROWSER`, `HOST_ONLY_GUARD_BYPASS`, `SBX_*`, `SUDO_*` |
| State locations | `XDG_*`, `CLAUDE_CONFIG_DIR`, `ANTHROPIC_CONFIG_DIR`, `CLAUDE_SECURESTORAGE_CONFIG_DIR`, `NPM_CONFIG_{PREFIX,CACHE,USERCONFIG,GLOBALCONFIG}`, `UV_{CACHE_DIR,PYTHON_INSTALL_DIR,PYTHON_BIN_DIR,PYTHON_DOWNLOADS,PYTHON_PREFERENCE,TOOL_DIR,TOOL_BIN_DIR}` |
| Code loaded into the enforcement path | `LD_*`, `GCONV_PATH`, `LOCPATH`, `NLSPATH`, `BASH_ENV`, `ENV`, `PROMPT_COMMAND`, `PS4`, `SHELLOPTS`, `BASHOPTS`, `IFS`, `CDPATH`, `GLOBIGNORE`, `NODE_OPTIONS`, `NODE_PATH`, `OPENSSL_{CONF,MODULES,ENGINES}` |
| TLS trust and verification | `NODE_EXTRA_CA_CERTS`, `NODE_TLS_REJECT_UNAUTHORIZED`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `REQUESTS_CA_BUNDLE`, `CURL_CA_BUNDLE`, `UV_INSECURE_HOST` |
| Git | `GIT_*` |
| Docker and credentials | `DOCKER_*`, `SSH_AUTH_SOCK`, `SSH_ASKPASS`, `AWS_*`, any key ending `_KEY`, `_TOKEN`, `_SECRET`, `_PASSWORD` or `_CREDENTIALS` |
| Claude Code controls | `CLAUDE_CODE_MANAGED_SETTINGS_PATH`, `CLAUDE_CODE_HOST_*`, `CLAUDE_CODE_PLUGIN_{DIRS,SEED_DIR,CACHE_DIR}`, `CLAUDE_CODE_LAUNCH_FOLDER_PLUGINS_TRUSTED`, `CLAUDE_CODE_REMOTE_MCP_CONFIG`, `CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS`, `CLAUDE_CODE_AGENT_PROXY_*`, `CLAUDE_CODE_POLICY_HELPER_*`, `CLAUDE_HOOK_GATE_*` |

Model, effort and Claude Code feature switches (`ANTHROPIC_MODEL`, `CLAUDE_CODE_EFFORT_LEVEL`, `CLAUDE_CODE_DISABLE_AGENT_VIEW`, ...) are allowed. The list is `_SBX_ENV_BLOCKED` in `sbx-env.sh`.

Example `.sbx/config`:

```
tools = claude opencode
allow = api.openai.com       # a model provider for opencode (claude brings api.anthropic.com)
allow = example.com
allow = 203.0.113.0/24       # a provider reached by address range
deny = developers.cloudflare.com
host-network = on            # opencode talks to a model server on the host
mount = /home/me/docs        # read-only reference folder
version = claude 2.1.0       # pin Claude Code (the ACP adapter stays latest)
env = ANTHROPIC_MODEL=claude-sonnet-5-5   # container environment, set per project
```

### Approval

The first time `sbx` sees a project's `.sbx/config`, and whenever its content changes, it prints what the config changes relative to the defaults (tools, tool versions, added and removed hosts and ranges, host-network, mounts, environment variables) and asks `Apply this config? [y/N]`. Without a terminal it refuses, so run `sbx --up` once interactively before an editor launches the project over ACP. The approved hash is kept in `~/.local/state/sbx/<slug>/approved`.

## Tool bundles

Each tool is one directory under `.devcontainer/tools/<name>/`, enabled as a unit by `tools`. A project's image contains only the tools its config enables; images are tagged `sbx-img:<content hash>` and shared by projects with the same tools. Bundles come only from this repo.

Shipped bundles: `claude` (Claude Code, its ACP adapter and the sandbox's managed settings; the only bundle that installs Claude Code. A variant is `claude` plus project `env` lines such as `ANTHROPIC_MODEL`, `CLAUDE_CODE_EFFORT_LEVEL`, `CLAUDE_CODE_DISABLE_AGENT_VIEW=1` and `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, see `config-templates/claude-byo`; flags and `/model` still override. Its check fails if `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY`, `DISABLE_TELEMETRY`, `DO_NOT_TRACK` or `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` is set, in the container env or a managed, user or project settings `env`, since any of them hides the feedback survey; versioned as `version = claude <release>`), `android` (JDK, Gradle, Android SDK with a baked library cache, the Vosk speech model, ffmpeg and espeak-ng; enable it next to `claude`, as in `config-templates/claude-with-android`; Gradle, `~/.android` and a JVM temp dir are volumes; hosts `dl.google.com`, `maven.google.com`, `repo.maven.apache.org`), `claude-opus-5-medium` (a wrapper; needs `claude`), `claude-session` (moves a Claude Code session to another machine as one archive, see [Moving a Claude session to another machine](#moving-a-claude-session-to-another-machine); needs `claude`, and its check fails unless `claude` is on `PATH` and `CLAUDE_CONFIG_DIR` is set; no hosts of its own), `antigravity` (Google's Antigravity CLI, run as `agy`; versioned, but a pin installs only while it is the current release unless its `install-root.sh` has a `PINS` row for it; sign in with Google on first run; the Gemini API-key route needs `allow = generativelanguage.googleapis.com`), `codex` (OpenAI's Codex CLI and its ACP adapter `codex-acp`; versioned by the npm release of `@openai/codex`, the adapter stays latest but runs the pinned binary; sign in with `codex login --device-auth`, since the default browser login redirects to a port inside the container, or with `codex login --with-api-key`), `opencode` (v1, `opencode-ai`), `opencode2` (v2, `@opencode/cli`, run as `opencode2`; cannot be enabled together with `opencode`, since both keep state at the same paths), `openspec` (the OpenSpec CLI, telemetry off, no hosts of its own), `go` (Go pinned by `GO_VERSION` in its `install-root.sh`, plus gopls, for Claude Code's `gopls-lsp` plugin; no hosts of its own, so a project with dependencies adds `allow = proxy.golang.org` and `allow = sum.golang.org`; `GOTOOLCHAIN=local`), `tmux` (see [tmux sessions and transcripts](#tmux-sessions-and-transcripts); no hosts of its own), `mitmproxy` (mitmproxy, mitmdump and mitmweb; a CA generated at image build is in the system trust store, so curl, git and other OpenSSL clients trust what it intercepts, but Node and certifi-based Python clients do not; the CA's key is readable inside the container and changes on every rebuild; `~/.mitmproxy` is a volume; no hosts of its own), and `docker` (the Docker CLI with the compose and buildx plugins, against the host's daemon; **not contained**, see [Docker (uncontained)](#docker-uncontained)).

| File | Purpose |
|---|---|
| `tool.conf` | declarations (below) |
| `install.sh` | runs as `node` at build; installs into the npm prefix |
| `install-root.sh` | optional; runs as root at build; downloads and system packages |
| `configure.sh` | optional; runs as root at build, after the install scripts; baked settings, hooks, plugins under `/etc`. Changing it, or any bundle file other than the two install scripts, does not reinstall the tools |
| `bin/` | optional scripts, first on `PATH`: helpers, or a wrapper with the same name as the tool's binary that `exec`s it with extra arguments. Wrappers are how a bundle aliases a command, since `sbx <cmd>` and ACP run no interactive shell. A script may not shadow a base command or another bundle's script; the build fails |
| `shell.sh` | optional aliases and functions for interactive shells (`sbx bash`) only |
| `allowed-domains.txt` | hostnames and public IPv4 ranges the tool requires whatever the project's configuration; not a model provider the user chooses, which the project adds with `allow` |
| `verify.sh` | the bundle's own start-time checks, run by the base `verify.sh` as `node`. Sources `/usr/local/lib/sbx/verify-lib.sh`, reports with `ok`/`bad`/`warn`/`info`, and ends with `verify_finish`; a script that crashes, hangs or never finishes fails the launch. Required for an agent (it is where the host-only guard wiring is checked), optional otherwise |

`tool.conf` keys:

| Key | Meaning |
|---|---|
| `type = agent \| tool` | required; an agent must declare `acp` and load the sandbox policy |
| `bin = <name>` | a binary the tool provides (repeatable, checked on `PATH` by `verify.sh`) |
| `acp = <command> [args...]` | the ACP server on stdio; the first word must be a `bin` |
| `volume = <kind>:<path>` | persistent state, volume `sbx-<tool>-<kind>-<slug>-<id>` (repeatable) |
| `tmpfs = <path>` | writable scratch, `noexec`, discarded on recreation (repeatable) |
| `env = KEY=VALUE` | container environment (repeatable) |
| `probe = <url>` | endpoint `verify.sh` requires to be reachable |
| `versioned = on` | the bundle accepts a config `version` line (see below) |
| `host-socket = docker` | bind the host's Docker socket into the container and add its group; removes containment. Accepted only from the `docker` bundle |

A versioned bundle's `install.sh` and `install-root.sh` get the selected release as `SBX_TOOL_VERSION` (`latest` when the config has no line for it). They must fail when a pinned release cannot be installed or installs as anything else. Its `verify.sh` compares the installed release with `bundle_version <tool>` (from `verify-lib.sh`, which reads `/usr/local/share/sbx/versions.list`) and fails on a mismatch. See `tools/claude/`.

## ACP

Every agent bundle declares its ACP server, so any enabled agent can be driven from an editor. Configure the editor's agent command as, run from the project folder:

```bash
~/tools/sandbox/sbx-acp.sh claude      # or: sbx-acp.sh opencode
```

It refuses a tool that is not an enabled agent (naming the enabled ones), then runs the agent's `acp` command through `sbx`. Diagnostics go to `$SBX_ACP_LOG` (default `/tmp/sbx-acp.log`).

## Firewall

The firewall is installed by the image entrypoint, from the policy `sbx` resolves on the host and mounts read-only at `/usr/local/etc/sbx`. The image carries no whitelist, so a bare `devcontainer up` stops at start. If the firewall script fails, the container stops; see `docker logs sbx-<slug>`. If you need a shell inside an image whose container will not start, bypass the entrypoint from the host:

```bash
docker run --rm -it --entrypoint /bin/bash <image>   # no firewall installed
```

## Commands that must run outside the sandbox

Some commands cannot work in the sandbox due to credentials, APIs, etc. `.devcontainer/host-only-commands.txt` is the list of those commands. One matcher, `host-only-check`, applies it for every agent that has a pre-execution hook: Claude Code's and Codex's `PreToolUse` hooks and opencode's guard plugin (one per major version: v2 has a different plugin API).

To add one, add a line to `.devcontainer/host-only-commands.txt` and rebuild:

```
<pattern>  ::  <what the user should be told>
```

`<pattern>` is a POSIX ERE matched against the start of each command in the line the agent submitted, after `npx`-style runners are stripped - so a pattern reading `wrangler ... deploy` also catches `cd app && npx wrangler deploy`. The file's header documents the format and the normalization in full.

If a pattern turns out to be too broad, you do not need a rebuild to get past it - prefix the command with the bypass, which applies to that one invocation:

```bash
HOST_ONLY_GUARD_BYPASS=1 npx wrangler deploy
```

## Maintenance

### Names

Everything for one project carries a slug of its path: the absolute path with the leading `/` stripped, lowercased, and every character outside `[a-z0-9_.-]` replaced by `-`. Launching in `/home/marcin/tools/sandbox` with `tools = claude` produces:

```
sbx-home-marcin-tools-sandbox                                   # container
sbx-npm-home-marcin-tools-sandbox-<devcontainerId>              # base volumes
sbx-uv-home-marcin-tools-sandbox-<devcontainerId>
sbx-claude-config-home-marcin-tools-sandbox-<devcontainerId>    # one per tool volume
sbx-home-marcin-tools-sandbox:latest                            # image tag, next to sbx-img:<hash>
```

A tool's volumes survive disabling it and are mounted again when it is re-enabled. Host state lives in `~/.local/state/sbx/<slug>/`.

#### Cleanup

```bash
docker volume ls | grep home-marcin-tools-sandbox   # one project's volumes
docker volume ls | grep sbx-npm-                     # every project's npm caches
docker volume rm <volume-name>                      # container must be stopped
docker images sbx-img                               # content-tagged images, one per tool and version combination
docker image rm sbx-img:<hash>                      # prune an old one
docker images | grep '^sbx-'                        # per-project tags
```

## Claude golang plugin

1. Temporarily add GitHub in .sbx/config:
```
tools = claude openspec go
allow = github.com
```
2. Approve the changed config: `sbx --up`
3. Add the marketplace (one time per volume): `sbx claude plugin marketplace add anthropics/claude-plugins-official`
4. Install the plugin: `sbx claude plugin install gopls-lsp@claude-plugins-official`
5. Remove allow = github.com again and run `sbx --up`. The plugin stays in the volume. Only claude plugin marketplace update needs GitHub again later.

You can also run steps 3 and 4 from a `sbx claude` session or `sbx bash`. They write only to the claude volume, so the sandbox doesn't block them.

## tmux sessions and transcripts

With `tools = claude tmux` (any agent works), start a session and run the agent inside it:

```bash
sbx tmux                 # then, inside: claude
sbx tmux attach          # back into a session after the terminal was closed
```

The session lives in the container, so closing the terminal detaches it and the agent keeps running until the container is stopped or recreated.

The configuration is `.devcontainer/tools/tmux/tmux.conf`, baked as the first part of `/etc/tmux.conf`; editing it rebuilds the image on the next `sbx` run. The bundle's own `transcript.conf` follows it and sets `remain-on-exit on`, a `pane-died` hook, and `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1` for processes in tmux (Claude Code's fullscreen renderer would otherwise keep the conversation out of the scrollback).

When a pane's command exits (the shell you started `claude` from, or a command given to `tmux new`), its whole scrollback is saved as plain text in the folder `sbx` was started from:

```
<project>/.tmux-transcripts/<YYYYmmdd-HHMMSS>-<session>-<window>.<pane>-<pid>.txt
```

The directory holds a `.gitignore` of `*`, so transcripts stay out of `git status`. Caveats:

- Only scrollback is saved: up to `history-limit` lines, and anything a program cleared from the history is gone.
- A pane removed without its command exiting (`kill-pane`, `kill-session`, `kill-server`, a container stop or recreation) is not saved. Exit the shell instead.
- The folder is in the workspace, so the agent can read and edit transcripts, including earlier sessions' output.

## Moving a Claude session to another machine

With `claude-session` and `claude` enabled on both machines (`tools = claude claude-session`), a session moves as one file and continues where it stopped. Do it for one session at a time; repeat it as often as you switch.

**Keep the project at the same absolute path on every machine** (same username, same folder). The project is mounted at its host path, so every path in the conversation history is a host path: on a box where the project lives elsewhere, those paths do not exist and Claude tries to read and edit files that are not there. Import warns and asks before installing such a session.

On the machine you leave:

```bash
# exit the claude session first, so the export holds all of it
sbx claude-session export            # lists this project's sessions: id, last modified, title
sbx claude-session export <id>       # writes <id>.claude-session.tar.gz in the project folder
```

Move the file to the other machine (scp, USB, a cloud drive), then in the same project there:

```bash
sbx claude-session import <id>.claude-session.tar.gz
sbx claude --resume <id>
```

The archive holds the session's transcript (`<id>.jsonl`) and its side folder (subagent transcripts, tool results) when it has one. Nothing else travels: not prompt history, settings or login, and not project files. Uncommitted changes, ignored files and anything in `/tmp` stay on the old machine unless you move them yourself.

The session keeps its id, and `--resume` keeps appending to the same transcript, so after any number of round trips each machine holds one continuous jsonl. Import guards that:

- `export` never picks a session: without an id it only lists them.
- A new session installs without a question. One that already exists here, with different content, is replaced only after you confirm at the terminal; an identical copy reports nothing changed.
- If the local copy has history the incoming one lacks (the session was continued on both machines), import refuses. `import --force <file>` replaces it anyway after you confirm, keeping the local copy as `<id>.jsonl.bak-<time>` (and `<id>.bak-<time>/`) in the volume.
- A session recorded in another folder, or a confirmation with no terminal, is refused; run import from a terminal.
- Import refuses while the session is open in a running `claude` on this machine; export only warns.

The archive lands in the project folder: move it out, or add `*.claude-session.tar.gz` to `.gitignore`, so it is not committed.

## Docker (uncontained)

With `tools = claude docker`, the agent gets the Docker CLI, `docker compose` and `docker buildx`, talking to the **host's** Docker daemon through its socket. No daemon runs in the sandbox, and the bundle adds no hosts: pulls and builds happen in the host daemon, outside the firewall.

**This gives up containment.** Whoever can use the socket can run `docker run --privileged --network host -v /:/host ...`: every guarantee above (firewall, read-only `.git`, no credentials, read-only config) can be bypassed. On a rootful host that is root on the host; with [rootless Docker](https://docs.docker.com/engine/security/rootless/) it is the host user's account, which is still everything the user can reach. The sandbox policy asks agents not to use Docker to get around the host-only rules, but nothing enforces that. Enable it only for a project and agent you would trust with that.

What `sbx` does when `docker` is enabled:

- the approval prompt adds a `NOT CONTAINED` block, and every launch prints a `NOT CONTAINED` warning on stderr (including when the defaults enable `docker` and there is no prompt);
- the socket is the one the host's own CLI would use (`docker context inspect`: `DOCKER_HOST`, then the current context), so rootful (`/var/run/docker.sock`), rootless (`$XDG_RUNTIME_DIR/docker.sock`) and Desktop all work. It is bound at `/var/run/docker.sock` and its group is added to `node`. A `tcp://` or `ssh://` endpoint, or a socket that does not exist, stops the launch;
- verification ends `VERIFIED (UNCONTAINED: docker)`, and `NOT VERIFIED` when the host daemon is unreachable.

Caveats:

- **Paths are host paths.** The daemon resolves bind mounts on the host. Paths in the workspace work (`./src:/app` in a compose file), since the project sits at the same path on both sides; paths under the sandbox's `/tmp`, its volumes, or `/home/node` do not exist on the host.
- **Published ports listen on the host**, not in the sandbox. To reach one from inside, set `host-network = on` and use the Docker host's gateway address. Attaching the sandbox to a compose network is not supported.
- `~/.docker` (CLI config, buildx state) is a tmpfs: a `docker login` lasts until the container is recreated. Registry credentials come from the CLI's config, not the daemon, so pulling a private image needs a `docker login` inside the sandbox after each recreation.
- Projects without `docker` are unaffected: no CLI, no socket, plain `VERIFIED`.
