#!/bin/bash
#
# install-root.sh (docker) - the Docker CLI and its compose and buildx
# plugins from Docker's
# apt repository. Runs as root at image build (install phase), from the bundle
# directory.
#
# Guarantees:
#   - packages come from download.docker.com for this image's Debian release,
#     verified with Docker's repository signing key;
#   - only the clients are installed: docker-ce-cli, docker-compose-plugin and
#     docker-buildx-plugin, never the docker-ce daemon or containerd;
#   - `docker --version`, `docker compose version` and `docker buildx version`
#     run, or the build fails.

set -euo pipefail

die() { printf 'install-root.sh (docker): %s\n' "$*" >&2; exit 1; }

. /etc/os-release
[ "${ID:-}" = debian ] || die "unsupported distribution '${ID:-unknown}'; expected debian"
[ -n "${VERSION_CODENAME:-}" ] || die "no VERSION_CODENAME in /etc/os-release"

install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
chmod 0644 /etc/apt/keyrings/docker.asc
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian %s stable\n' \
  "$(dpkg --print-architecture)" "$VERSION_CODENAME" > /etc/apt/sources.list.d/docker.list

apt-get update
apt-get install -y --no-install-recommends docker-ce-cli docker-compose-plugin docker-buildx-plugin
apt-get clean
rm -rf /var/lib/apt/lists/*

docker --version
docker compose version
docker buildx version
