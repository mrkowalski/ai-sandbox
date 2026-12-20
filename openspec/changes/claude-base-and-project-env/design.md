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

## Migration Plan

Remove the model and effort checks and add `env` first (no bundle breaks), then move variants, then delete `claude-byo`. Rollback is a revert; volumes of the removed bundles stay on the host until the user deletes them.
