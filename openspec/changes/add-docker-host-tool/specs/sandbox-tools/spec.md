## MODIFIED Requirements

### Requirement: Enforcement is tool-neutral

The firewall, read-only rootfs, read-only `.git` and `.sbx`, entrypoint gate, and verification suite SHALL be part of a base that every image shares. No tool bundle SHALL be able to remove or weaken them, with one declared exception: a bundle that declares `host-socket` hands the host's container engine to the sandbox, through which every one of these can be bypassed. Only the `docker` bundle SHALL be allowed to declare it.

#### Scenario: An image with no Claude Code

- **WHEN** a project enables only `opencode`
- **THEN** the container installs the firewall at start, mounts `.git` read-only, and verification prints `VERIFIED` exactly as it does for a Claude Code image

#### Scenario: Another bundle declares host-socket

- **WHEN** any bundle other than `docker` has `host-socket` in its `tool.conf`
- **THEN** the launch aborts naming that `tool.conf` and line

## ADDED Requirements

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
