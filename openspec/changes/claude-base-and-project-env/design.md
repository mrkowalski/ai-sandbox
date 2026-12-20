# Design

## Context

Observed: `claude-byo` differs from `claude` only by five `env` lines, a survey-variable check and its name; `claude-byo-spike` is `claude-byo` plus an Android toolchain. `managed-settings.json`, `host-only-guard.sh`, `install.sh` and `configure.sh` exist three times, each "keep in step" by comment. Bundles cannot be enabled together only because each copy declares `/home/node/.claude`. Config has no `env` key; env exists only in `tool.conf`.

## Goals / Non-Goals

**Goals:** one copy of every Claude Code enforcement file; new Claude-based variants without copying; per-project env.
**Non-Goals:** bundle inheritance in the launcher; changing what any bundle may grant; a model or effort policy.

## Decisions

1. **`claude` is the base; variants compose.** Composition (`tools = claude android`, `env` lines) already exists and `claude-opus-5-medium` and `claude-session` use it. The common structure is therefore a rule that needs no new machinery: only `claude` may install Claude Code or bake its settings and hook; everything else is a `type = tool` bundle or project `env`. Alternatives: a `extends = claude` key in `tool.conf` (needs merge rules, a second install phase and verify chaining in `install-tools.sh`, `sbx-env.sh` and the Dockerfile for a gain composition already gives); shared files by symlink (breaks in the build context copy); a generator that stamps copies (still three copies in the image).

2. **Project `env` is config.** It restricts nothing, and it can carry a credential, a base URL or a proxy, so it is approved and shown like `allow`. It lives in `.sbx/config`, which is read-only inside the container; Claude Code's own settings `env` sits in the writable workspace and the agent can edit it. Validation mirrors `tool.conf` (`PATH`, `SBX_*`, `LD_*`, no `$`) plus `BASH_ENV`/`ENV` and secret-shaped names, because config is committed and the sandbox holds no credentials. Alternatives: no denylist for secrets (a token in a repo file); env in a writable project file (agent could rewrite it).

3. **Conflicts abort, layers override.** A key also set by an enabled tool aborts (the bundle owns `CLAUDE_CONFIG_DIR`, `DISABLE_UPDATES`, tool paths); a project line replaces a defaults line, like `version`. Consequence: `ANTHROPIC_MODEL` and `CLAUDE_CODE_EFFORT_LEVEL` leave `tool.conf` and live in project env, which is where a per-project model belongs. Alternatives: project always wins (can break a bundle's paths); tool always wins (the motivating case would be impossible).

4. **Env delivery is tested on the host.** `verify.sh` attests end-state guarantees an agent depends on. A missing env variable weakens none of them (Claude would run with its defaults), and `sbx` generates `containerEnv` deterministically, so a failure is a launcher bug. The per-bundle env lists in `claude-byo`/`claude-byo-spike` go away with those bundles; no generic replacement and no `project.env` in the policy mount. Model and effort have no check anywhere. The survey-variable check stays in `claude` (it guards a user-visible feature, and applies to every variant). Alternatives: a generic check of `tool.conf` and project env in `verify.sh` (guards a launcher bug at the cost of a policy-mount file and a check on every launch).

5. **`claude-byo-spike` becomes `android`** (name confirmed). Its Gradle, SDK, Vosk, ffmpeg and espeak parts move unchanged into `tools/android` (`type = tool`, no Claude Code, no managed settings); its Android checks move with it. `claude-byo` is deleted.

## Assessment against the sandbox's vision

- **Reusable environments:** supported. The reusable unit stays the bundle; the per-project part becomes data in `.sbx/config`. Variants stop being forks.
- **Safe unrestricted agents:** supported, and the copies were the weak point: a guard fix missed in one copy would silently weaken that variant. `env` adds no capability: the firewall, read-only `.git`/`.sbx`, no credentials and the guard are untouched, nothing in config can alter them, and the env arrives through the approved, read-only path. Residual risk: a project can point `ANTHROPIC_BASE_URL` or a proxy variable at an allowed host. Reach is still the whitelist, so it is bounded by `allow`, which is already approved.
- **Tension to accept:** the base rule says config holds "only reach-widening settings". `env` joins `version` as a setting that grants nothing by itself; the rule text in `.devcontainer/CLAUDE.md` and the spec change to say so explicitly.

## Risks / Trade-offs

- [Volume rename: `sbx-claude-byo-config-*` becomes `sbx-claude-config-*`, so logins and history of `claude-byo` projects are not carried over] → export sessions with `claude-session` first (it works on both), log in again; documented in the README.
- [`.sbx/config` files naming `claude-byo` or `version = claude-byo ...` abort at launch] → the error names the line; this repo's own `.sbx/config` is updated in the same change.
- [Deleting `claude-byo` removes the "cannot be enabled together" pair] → intended; only `opencode`/`opencode2` keep that restriction.
- [Secret-name filter is a heuristic] → it catches the common mistake; the guarantee itself is that the sandbox mounts no credential stores.

## Blocked env keys

A key is blocked when changing it can relocate state, put code into the enforcement path (bash, node, the dynamic loader, openssl; the guard, matcher and entrypoint are bash scripts and `claude` is node), weaken TLS, steer git or Docker, or carry a credential. The list lives in `sbx-env.sh` as data, grouped by these reasons, one anchored bash ERE per group matched with `[[ $key =~ ^(...)$ ]]` (the form `tool.conf` env validation uses today), so `GIT_.*`, `XDG_.*` and `.*_(KEY|TOKEN|SECRET|PASSWORD|CREDENTIALS)` are single entries and the table's `*` stands for `.*`; a key an enabled tool sets is also rejected (decision 3); the image's own state and path variables are in the list.

| Group | Keys |
|---|---|
| Sandbox identity and paths | `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `DEVCONTAINER`, `BROWSER`, `HOST_ONLY_GUARD_BYPASS`, `SBX_*`, `SUDO_*` |
| State locations (history, caches) | `XDG_*`, `CLAUDE_CONFIG_DIR`, `NPM_CONFIG_PREFIX`, `NPM_CONFIG_CACHE`, `NPM_CONFIG_USERCONFIG`, `NPM_CONFIG_GLOBALCONFIG`, `UV_CACHE_DIR`, `UV_PYTHON_INSTALL_DIR`, `UV_PYTHON_BIN_DIR`, `UV_PYTHON_DOWNLOADS`, `UV_PYTHON_PREFERENCE`, `UV_TOOL_DIR`, `UV_TOOL_BIN_DIR` |
| Code loaded into the enforcement path | `LD_*`, `GCONV_PATH`, `LOCPATH`, `NLSPATH`, `BASH_ENV`, `ENV`, `PROMPT_COMMAND`, `PS4`, `SHELLOPTS`, `BASHOPTS`, `IFS`, `CDPATH`, `GLOBIGNORE`, `NODE_OPTIONS`, `NODE_PATH`, `OPENSSL_CONF`, `OPENSSL_MODULES`, `OPENSSL_ENGINES` |
| TLS trust and verification | `NODE_EXTRA_CA_CERTS`, `NODE_TLS_REJECT_UNAUTHORIZED`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `REQUESTS_CA_BUNDLE`, `CURL_CA_BUNDLE`, `UV_INSECURE_HOST` |
| Git (read-only `.git`, host-only contract) | `GIT_*` |
| Docker and credentials | `DOCKER_*`, `SSH_AUTH_SOCK`, `SSH_ASKPASS`, `AWS_*`, and any key ending `_KEY`, `_TOKEN`, `_SECRET`, `_PASSWORD`, `_CREDENTIALS` |
| Claude Code settings, plugin, hook and permission control | `CLAUDE_CODE_MANAGED_SETTINGS_PATH`, `CLAUDE_CODE_HOST_*`, `CLAUDE_CODE_PLUGIN_DIRS`, `CLAUDE_CODE_PLUGIN_SEED_DIR`, `CLAUDE_CODE_PLUGIN_CACHE_DIR`, `CLAUDE_CODE_LAUNCH_FOLDER_PLUGINS_TRUSTED`, `CLAUDE_CODE_REMOTE_MCP_CONFIG`, `CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS`, `CLAUDE_CODE_AGENT_PROXY_*`, `CLAUDE_CODE_POLICY_HELPER_*`, `CLAUDE_HOOK_GATE_*`, plus `ANTHROPIC_CONFIG_DIR` and `CLAUDE_SECURESTORAGE_CONFIG_DIR` in the state row |

Rationale for the less obvious rows: `NODE_OPTIONS=--require <workspace file>` runs agent-writable code inside every node process, `claude` included, which could switch off the hook on the next start; `BASH_ENV`, `ENV` and `PS4` run code in every bash script, the guard among them; `TMPDIR` points at a `noexec` tmpfs and breaks exec-capable caches; `GIT_*` covers `GIT_DIR`, `GIT_CONFIG_*` (hooks and `core.fsmonitor` run commands) and `GIT_EXEC_PATH`; `DOCKER_*` keeps the uncontained state tied to the approved `docker` bundle; `NODE_EXTRA_CA_CERTS` and friends belong to a bundle (`mitmproxy` declares its own in `tool.conf`).

Left allowed, and listed at approval like every `env` line: model and Claude Code feature switches, `NODE_ENV`, `HTTP(S)_PROXY`, `ANTHROPIC_BASE_URL`, `PYTHON*`, `JAVA_TOOL_OPTIONS`. These reach only hosts in `allow` or run in processes outside the enforcement path. Exported bash functions (`BASH_FUNC_*%%`) cannot be written, since the key pattern excludes `%`.

The Claude Code rows come from the variable names in the installed binary, so they are names that exist today; a later release can add more, and the list is edited in one place.

## History impact

Session history lives in each tool's config volume, `sbx-<tool>-config-<slug>-<devcontainerId>`, and survives container recreation. The name depends on the bundle name, the project slug (workspace path) and the generated config's location; it does not depend on `env`.

| Change | History |
|---|---|
| Add, edit or remove a project `env` line | kept: only the container is recreated, the volume is reattached |
| Change `version`, `allow`, `mount`, other tools | kept |
| `sbx --rebuild` | kept |
| `claude-byo` becomes `claude` (this change) | **lost from view**: new volume `sbx-claude-config-...`; the old one stays on the host, unmounted |
| `claude-byo-spike` becomes `android` (this change) | the Gradle cache is rebuilt from the baked offline cache; the debug signing key in `~/.android` is **lost from view**: uninstall the app on the phone before the next install, or copy `~/.android/debug.keystore` into the new `sbx-android-android-...` volume first |
| Move or rename the workspace folder | lost from view: new slug |

The `claude-byo` and `claude-byo-spike` steps are the only ones in this change that hide state. The blocked-key list below (`HOME`, `XDG_*`, `CLAUDE_CONFIG_DIR`, tool cache paths) keeps a project `env` line from redirecting state paths.

## Migration Plan

Remove the model and effort checks and add `env` first (no bundle breaks), then move variants, then delete `claude-byo`. Before the `claude-byo` step, export each session worth keeping with `claude-session`. Rollback is a revert; volumes of the removed bundles stay on the host until the user deletes them.
