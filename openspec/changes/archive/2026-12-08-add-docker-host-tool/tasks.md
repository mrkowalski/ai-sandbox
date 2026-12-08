# Tasks

## 1. Bundle

- [x] 1.1 `.devcontainer/tools/docker/tool.conf`: `type = tool`, `bin = docker`, `host-socket = docker`, with a header comment saying the bundle removes containment and why (design.md). No `allowed-domains.txt`. Verify: after 2.1, `_sbx_load_tool docker` accepts it.
- [x] 1.2 `tools/docker/install-root.sh`: add Docker's apt repo (signed key, codename from `/etc/os-release`), install `docker-ce-cli` and `docker-compose-plugin` only, clean the apt lists, and end with `docker --version` and `docker compose version`. `install.sh`: no-op, with a header. Verify: `bash -n`; nothing installs `docker-ce` or `containerd` (`grep`).
- [x] 1.3 `tools/docker/verify.sh`: `/var/run/docker.sock` is a socket; `docker version --format '{{.Server.Version}}'` succeeds as `node` (FAIL otherwise, with the socket's group and `id` as info); `docker compose version` succeeds; `info` the server version and whether it is rootless (`docker info` security options). Ends with `verify_finish`. Verify: `bash -n`; run in this container (no socket) and confirm it FAILs cleanly with a trailer.

- [x] 1.4 Add `docker-buildx-plugin` to `install-root.sh` (ending with `docker buildx version`), `tmpfs = /home/node/.docker` to `tool.conf` (buildx state; `/home/node` is read-only), and a `docker buildx version` check to the bundle's `verify.sh`. Verify: `bash -n`; `_sbx_load_tool docker` accepts the tmpfs.

## 2. Host launcher

- [x] 2.1 `sbx-env.sh`: accept `host-socket` in `tool.conf` (value must be `docker`, at most once, and only when the bundle is `docker`; otherwise error with file:line) and set `SBX_HOST_SOCKET`. Update the header. Verify: a scratch bundle copy with `host-socket = docker` under another name errors with file:line; `sbx_resolve` on `tools = docker` sets it.
- [x] 2.2 `sbx-env.sh` `sbx_approve`: when `SBX_HOST_SOCKET` is set, print a `NOT CONTAINED` block saying the agent gets the host daemon's privileges (root on a rootful host). Verify: an unapproved scratch config `tools = docker` run without a terminal prints the block, then refuses.
- [x] 2.3 `bin/sbx`: when `SBX_HOST_SOCKET` is set, resolve the endpoint with `docker context inspect --format '{{.Endpoints.docker.Host}}'`, require `unix://` and a socket (`-S`), otherwise die naming the endpoint. Add the bind at `/var/run/docker.sock` and `--group-add <stat -c %g>` to the generated config, and print the stderr warning on every launch. Update the header guarantees. Verify: `bash -n bin/sbx`; reading the diff confirms nothing changes when `SBX_HOST_SOCKET` is empty.

## 3. Verification

- [x] 3.1 Base `verify.sh`: collect installed bundles whose `tool.conf` declares `host-socket`; if every check passes and the list is non-empty, print `VERIFIED (UNCONTAINED: <tools>)`. Add it to the header, and update the "no Docker socket inside" note in check 7 and in the container-name note. Verify: `bash -n`; `verify.sh` in this container still prints plain `VERIFIED` (no such bundle installed).

## 4. Policy and docs

- [x] 4.1 `.devcontainer/sandbox-policy.md`: add a short paragraph saying that where Docker is available it is not a way to run host-only commands, reach unlisted hosts, or write `.git`. Verify: `grep -n -i docker .devcontainer/sandbox-policy.md`.
- [x] 4.2 Root `CLAUDE.md` goal line ("safe unless the `docker` tool is enabled"); `.devcontainer/CLAUDE.md`: base vs config table row, section 5 summary line, section 7 (`host-socket`, the one exception), section 8 (socket resolution and warning). Verify: `grep -n 'host-socket\|UNCONTAINED' CLAUDE.md .devcontainer/CLAUDE.md`.
- [x] 4.3 README: the `docker` tool, what enabling it gives away, rootful vs rootless, the host-path and published-port caveats, and the `tool.conf` key table. Verify: `grep -n 'host-socket' README.md`.

## 5. Host verification (user)

- [x] 5.1 (host) `tools = claude docker` in a scratch project: approval shows the not-contained block, the launch warning prints on stderr, verification ends `VERIFIED (UNCONTAINED: docker)`, and `sbx docker ps` lists the host's containers.
- [x] 5.2 (host) A compose file with `./src:/app` and a published port: `sbx docker compose up -d` binds the workspace folder; the port is reachable from the host.
- [x] 5.3 (host) A project without `docker`: no socket in the container, plain `VERIFIED`, and the container is not recreated compared to before this change except for the image hash.
- [x] 5.4 (host) `DOCKER_HOST=tcp://127.0.0.1:2375 sbx --up` in the scratch project: fails naming the endpoint, nothing starts.
- [x] 5.5 (host) With `docker` enabled, make the daemon unreachable for the check only: `sbx bash -c 'DOCKER_HOST=unix:///tmp/no-daemon.sock verify.sh'` prints `NOT VERIFIED` naming the docker check. (Stopping the host daemon cannot be tested: the sandbox container runs on it, so it stops too.)
- [x] 5.6 (host) `sbx --rebuild --up` with `tools = claude docker`: the bundle check reports buildx; a compose service with `build: .` builds with `sbx docker compose build` without a legacy-builder warning or a read-only-filesystem error.
