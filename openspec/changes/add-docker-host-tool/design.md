## Context

Every guarantee today rests on the container's own boundaries: the netfilter rules in its network namespace, its mounts, and the absence of credentials. A process that can talk to the host's Docker daemon can create a container outside all of them (`--network host`, `-v /:/host`, `--privileged`). No in-sandbox control survives that, so this change does not try to keep containment. It makes the loss explicit, opt-in per project, and visible every time.

## Goals / Non-Goals

**Goals:** Docker CLI and compose working against the host daemon with no extra setup; nothing changes for projects that do not enable `docker`; the uncontained state is visible at approval, at launch, in `verify.sh`, and in the docs.

**Non-Goals:** limiting what the agent can do through the socket; attaching the sandbox to compose networks (`docker network connect`); Docker Desktop or remote contexts beyond rejecting non-Unix endpoints.

## Decisions

**Host socket, not a daemon in the sandbox.** Rejected alternatives: Docker-in-Docker needs `--privileged`; a root `dockerd` inside the sandbox shares its network namespace and `NET_ADMIN`, so `docker run --net=host --cap-add NET_ADMIN` flushes the firewall anyway; rootless Podman was ruled out by the user; a socket proxy (docker-socket-proxy) cannot stop bind mounts or `--privileged` on `containers/create`, which compose needs. All of them cost more and none of them restore containment.

**A `tool.conf` key, accepted from one bundle.** `host-socket = docker` keeps the bundle self-describing, the same as `volume` and `tmpfs`. `sbx-env.sh` rejects it from any other bundle, so that adding a second uncontained bundle takes a deliberate launcher edit, not just a new folder. A config key (`docker-socket = on`) was rejected: it would be one more thing to set besides `tools`, and enabling the bundle without it would be useless.

**Endpoint from the host's Docker context.** `docker context inspect --format '{{.Endpoints.docker.Host}}'` resolves `DOCKER_HOST` and the current context the same way the host's own CLI does. That covers rootful (`/var/run/docker.sock`), rootless (`$XDG_RUNTIME_DIR/docker.sock`) and Desktop, with no guessing between paths. Only `unix://` endpoints whose path is a socket are accepted.

**Fixed path inside, numeric group.** The socket is always bound at `/var/run/docker.sock`, so the CLI needs no `DOCKER_HOST`. The host socket's gid (`stat -c %g`) goes in as `--group-add <gid>`. A numeric gid needs no matching group in the image and does not depend on `node`'s uid matching the host user. The socket path and gid end up in the generated config, so the existing `sbx.config` label recreates the container when either changes.

**CLI from Docker's apt repo.** `docker-ce-cli`, `docker-compose-plugin` and `docker-buildx-plugin` (compose builds need buildx) from `download.docker.com`, with the repo's signed key, for the image's Debian release. Install only: no `docker-ce`, no `containerd`. The bundle has no `allowed-domains.txt`, because pulls and builds run in the host daemon. `~/.docker` is a bundle `tmpfs`, since buildx keeps builder state there and `/home/node` is read-only; it does not persist, so neither does a `docker login`.

**Uncontained state derived from the image.** `verify.sh` decides on the summary line from installed bundles whose `tool.conf` declares `host-socket`, the same way it derives everything else, and has no list of its own. The bundle's `verify.sh` asserts that the socket exists, that `docker version` reaches a server as `node`, and that `docker compose version` works.

**Warning on every launch, not only at approval.** Approval only fires for a project config that differs from the defaults, so if the defaults enabled `docker` there would be no prompt at all. A stderr line on every launch covers that case and keeps stdout clean for ACP.

## Risks / Trade-offs

- [The agent has host root (rootful daemon)] → accepted by design. Stated in the approval prompt, the launch warning, the `verify.sh` result and the docs. The policy text asks agents not to use Docker to get around the rules, but nothing enforces that. Running Docker rootless on the host reduces the damage to the host user's account.
- [Binding onto a missing file on the `--read-only` rootfs] → Docker creates bind-mount targets before the rootfs goes read-only, so this is expected to work. If it does not on the host, bind under a launcher-owned tmpfs instead and set `DOCKER_HOST` through the bundle's `env`. Untested until host verification.
- [`--group-add` might not reach `devcontainer exec` processes] → Docker applies `HostConfig.GroupAdd` to exec'd processes too. The bundle check runs `docker version` as `node`, so a failure shows up as `NOT VERIFIED`.
- [Paths in compose files are host paths] → workspace-relative binds work because the workspace path is the same on both sides. Paths under the sandbox's `/tmp` or its volumes do not exist on the host. This goes in the README, not in code.
- [Published ports listen on the host, not in the sandbox] → reaching them needs `host-network = on` and the gateway address. Documented; `docker network connect` stays out of scope.

## Migration Plan

Additive. No existing project changes until it lists `docker` in `tools`. Rollback: remove it from `tools`, and the next `sbx` recreates the container without the socket.
