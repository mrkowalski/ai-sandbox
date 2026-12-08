## Why

Agents in the sandbox cannot use Docker, so a project that builds images or runs services with `docker compose` cannot be worked on there. The simplest way to provide it is the host's Docker socket. That gives the agent root on the host, so it is a deliberate exception to containment, which the user opts into per project and is told about in plain words every time.

## What Changes

- New `docker` tool bundle: the Docker CLI with the compose and buildx plugins, with no daemon and no hosts.
- New `tool.conf` key `host-socket = docker`, the one bundle key that removes containment. The launcher accepts it only from the `docker` bundle.
- When it is enabled, `bin/sbx` bind-mounts the host's Docker socket (whatever endpoint the host's current Docker context uses, so both rootful and rootless) and gives `node` the socket's group. If there is no usable Unix socket, the launch fails.
- The approval prompt and every launch warn that the container is not contained. `verify.sh` runs every check as before but ends with `VERIFIED (UNCONTAINED: docker)`.
- The sandbox policy text tells agents that Docker is not a way around the host-only rules.
- Docs (`CLAUDE.md`, `.devcontainer/CLAUDE.md`, README) state the exception, and that "safe" no longer holds for a project that enables `docker`.

## Capabilities

### New Capabilities

### Modified Capabilities
- `sandbox-tools`: enforcement stays tool-neutral except for one declared, uncontained bundle; new `docker` bundle requirement; verification reports the uncontained state.
- `sandbox-config`: the approval prompt and each launch warn when the resolved config enables an uncontained tool.
- `sandbox-launcher`: passes the host Docker socket and its group only to a bundle that declares `host-socket`, and fails loudly when there is no usable socket.

## Impact

New `.devcontainer/tools/docker/`. Changes `sbx-env.sh` (parse and validate `host-socket`, approval warning), `bin/sbx` (socket mount, `--group-add`, launch warning), `.devcontainer/verify.sh` (summary line), `.devcontainer/sandbox-policy.md`, `CLAUDE.md`, `.devcontainer/CLAUDE.md`, `README.md`. Projects that do not enable `docker` are unaffected.
