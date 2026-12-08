#!/bin/bash
#
# verify.sh (docker) - bundle check run by the base verify.sh (check 15), as
# node, in a child process. Asserts that the host's Docker socket is bound at
# /var/run/docker.sock, that node reaches the daemon through it without sudo,
# and that the compose and buildx plugins run. Reports the daemon's version and whether
# it is rootless.
#
# A pass here means the sandbox is NOT contained: the base verify.sh reports
# VERIFIED (UNCONTAINED: docker) because this bundle declares `host-socket`.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

SOCK=/var/run/docker.sock

if [ -S "$SOCK" ]; then
  ok "docker: $SOCK is a socket"
else
  bad "docker: $SOCK is not a socket - the launcher did not bind the host's Docker socket"
fi

if server=$(timeout 15 docker version --format '{{.Server.Version}}' 2>&1) && [ -n "$server" ]; then
  ok "docker: node reaches the host daemon (server $server)"
else
  bad "docker: 'docker version' cannot reach the host daemon as $(id -un) - is it running, and does node have the socket's group?"
  [ -n "$server" ] && info "$(tail -n 1 <<<"$server")"
  [ -e "$SOCK" ] && info "socket group: $(stat -c '%G (%g)' "$SOCK" 2>/dev/null)"
  info "id: $(id)"
  server=
fi

if v=$(timeout 15 docker compose version 2>&1); then
  ok "docker: $v"
else
  bad "docker: 'docker compose version' failed"
  info "$(head -n 1 <<<"$v")"
fi

if v=$(timeout 15 docker buildx version 2>&1); then
  ok "docker: buildx $v"
else
  bad "docker: 'docker buildx version' failed - compose builds fall back to the legacy builder or fail"
  info "$(head -n 1 <<<"$v")"
fi

if [ -n "$server" ]; then
  if sec=$(timeout 15 docker info --format '{{join .SecurityOptions " "}}' 2>/dev/null); then
    if [[ " $sec " == *"name=rootless"* ]]; then
      info "host daemon is rootless: the agent has the host user's privileges"
    else
      info "host daemon is rootful: the agent has root on the host"
    fi
  else
    info "could not read the host daemon's security options"
  fi
fi

verify_finish
