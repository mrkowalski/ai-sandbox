#!/bin/bash
#
# verify.sh - post-start verification for the sandbox.
#
# Expectations come from the image and the mounted policy: the installed tools from /usr/local/share/sbx/tools.list and each
# bundle's tool.conf, the whitelist and host-network flag from the read-only
# /usr/local/etc/sbx the launcher binds in.
#
# Asserts that the egress firewall installed by init-firewall.sh is actually
# doing its job:
#
#   1. A host outside the whitelist (the first of example.com, example.org,
#      ... that is neither listed nor covered by a whitelisted address or
#      range) is unreachable over HTTP and HTTPS, and github.com (where uv
#      would fetch interpreters) is too unless the config allows it
#   2. `git push` is impossible over SSH and over HTTPS, and there is no SSH
#      key, forwarded agent, or credential helper to attempt it with
#   3. Each installed tool's declared `probe` endpoint is reachable
#   4. iptables is in whitelist mode (OUTPUT policy is DROP), and the Docker
#      host's /24 is accepted exactly when firewall.conf has HOST_NETWORK=1
#   5. Firewall installation was anchored to this container start, so a
#      restart cannot bring the container back unprotected
#
# and that the writable mounts the container is granted are the ones intended,
# and no more:
#
#   6. npm's and uv's cache directories, and each tool's `*TMPDIR` env
#      target, are writable *and* exec-capable
#   7. The base volumes and every installed tool's state volumes are named for
#      this workspace: `sbx-<kind>-<slug>-<devcontainerId>` and
#      `sbx-<tool>-<kind>-<slug>-<devcontainerId>`, with the slug re-derived
#      inside the container from SBX_WORKSPACE. This one is a FAIL even
#      though ${devcontainerId} keeps the volumes isolated whatever
#      the name says. What fails here is the launcher: a container whose
#      volumes do not carry its own workspace name was started by something
#      that does not know the naming rule, and the volumes it would use are a
#      second, stray set `sbx` will never mount again. Like the rest of this
#      file, it fails loudly.
#   8. The rootfs outside those mounts is still read-only
#
# and that the sandbox tells the agent up front which commands cannot work
# in here:
#
#   9. The host-only command list is installed, and the shared matcher
#      blocks a declared command and passes an ordinary one (each agent's
#      adapter is wired to it: check 15)
#
# and that only the host can write the mounted project's git history:
#
#  10. The workspace's git directory is read-only while the repository stays
#      readable
#
# and that Python runs the way the agent is told to run it:
#
#  11. `uv run` runs a script offline on the interpreter baked into the image
#
# and that the installed tool bundles are what their tool.conf declares:
#
#  12. Each tool's `bin` entries, and each agent's `acp` command, are on PATH
#      from a read-only package dir; each bundle script resolves to the
#      read-only /usr/local/share/sbx/bin; each `versioned = on` bundle has a
#      versions.list entry (whether the installed release matches it is that
#      bundle's own check, 15)
#  13. Each tool's `tmpfs` directories are writable and noexec
#
# and that the config governing the container cannot be changed from inside:
#
#  14. The workspace's .sbx (when present) and /usr/local/etc/sbx are
#      read-only, and the policy is a host bind outside the workspace
#
# and that each installed bundle is in the state it claims:
#
#  15. Each installed bundle's own tools/<name>/verify.sh runs to completion
#      and passes; an agent bundle without one fails, since an agent's
#      host-only guard wiring is checked only there
#
# and that tools which open a URL have somewhere harmless to send it:
#
#  16. $BROWSER is set, resolves to an executable in a read-only dir, and
#      returns 0 promptly when handed a URL
#
# Prints "VERIFIED" and exits 0 when every required check passes, otherwise
# prints a summary of the failures and exits 1. When an installed bundle's
# tool.conf declares `host-socket` (only `docker` may), the sandbox is not
# contained - the host's container engine can bypass every check above - and
# a pass prints "VERIFIED (UNCONTAINED: <tools>)" instead.
#
# Usage:
#   verify.sh                  run every check
#   verify.sh --iptables-only  run only the iptables checks; used internally to
#                              re-exec this script under sudo, since reading the
#                              iptables ruleset requires root

set -uo pipefail
export LC_ALL=C

CONNECT_TIMEOUT=5
MAX_TIME=15
BUNDLE_TIMEOUT=60

# ---------------------------------------------------------------- output ----
#
# Counters, ok/bad/warn/info/section and the child trailer live in the lib so
# bundle checks (check 15) report exactly like the base. A missing lib stops
# here, before any check: the entrypoint gate then fails and the container
# stops, which is the fail-closed outcome.

VERIFY_LIB=/usr/local/lib/sbx/verify-lib.sh
if ! . "$VERIFY_LIB" 2>/dev/null; then
  printf 'verify.sh: cannot load %s - NOT VERIFIED\n' "$VERIFY_LIB" >&2
  exit 1
fi

# ------------------------------------------------------------ privileges ----
#
# Reading the iptables ruleset needs root. The Dockerfile grants the `node`
# user a passwordless sudo entry for /usr/local/bin/verify.sh (and nothing
# else), so when we cannot reach iptables directly we re-exec ourselves under
# sudo in --iptables-only mode.

SELF="/usr/local/bin/verify.sh"
[ -x "$SELF" ] || SELF="$(readlink -f "$0")"

IPT=""
IPSET=""
if [ "$(id -u)" -eq 0 ]; then
  IPT="iptables"
  command -v ipset >/dev/null 2>&1 && IPSET="ipset"
elif sudo -n iptables -S OUTPUT >/dev/null 2>&1; then
  IPT="sudo -n iptables"
  sudo -n ipset list -n >/dev/null 2>&1 && IPSET="sudo -n ipset"
fi

# ------------------------------------------------------- config and tools ----

SBX_ETC=/usr/local/etc/sbx
WHITELIST_FILE="$SBX_ETC/allowed-domains.txt"
FIREWALL_CONF="$SBX_ETC/firewall.conf"
SBX_SHARE=/usr/local/share/sbx
TOOLS_LIST="$SBX_SHARE/tools.list"

# conf_values <tool.conf> <key> - every value of <key>, one per line. Same
# reading as install-tools.sh; the host launcher validated the file.
conf_values() {
  local file="$1" want="$2" line key value
  [ -r "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%[[:space:]]#*}"
    [[ "$line" =~ ^[[:space:]]*([a-z][a-z-]*)[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$ ]] || continue
    key="${BASH_REMATCH[1]}" value="${BASH_REMATCH[2]}"
    [ "$key" = "$want" ] && printf '%s\n' "$value"
  done < "$file"
  return 0
}

tool_conf() { printf '%s/tools/%s/tool.conf' "$SBX_SHARE" "$1"; }

INSTALLED_TOOLS=()
[ -r "$TOOLS_LIST" ] && mapfile -t INSTALLED_TOOLS < <(grep -v '^[[:space:]]*$' "$TOOLS_LIST")

host_network_flag() {
  if [ -r "$FIREWALL_CONF" ] && grep -qx 'HOST_NETWORK=1' "$FIREWALL_CONF"; then echo 1; else echo 0; fi
}

# ---------------------------------------------------------- curl helpers ----
#
# `%{time_connect}` is the reliable signal for "did the TCP handshake
# complete". Relying on curl's exit code alone is wrong: a TLS or certificate
# error (exit 35/60) happens *after* a successful connect, so it would
# otherwise be mistaken for a blocked host.

CURL_BASE=(-sS -o /dev/null --connect-timeout "$CONNECT_TIMEOUT" --max-time "$MAX_TIME")

_probe() {
  local url="$1"; shift
  local errf out
  errf=$(mktemp)
  out=$(curl "${CURL_BASE[@]}" "$@" -w '%{time_connect} %{http_code}' "$url" 2>"$errf")
  PROBE_RC=$?
  PROBE_ERR=$(tr -d '\r' <"$errf" | head -n 1 | cut -c1-160)
  rm -f "$errf"
  PROBE_CONNECT="${out%% *}"
  PROBE_CODE="${out##* }"
  [ -n "$PROBE_CONNECT" ] || PROBE_CONNECT=0
  [ -n "$PROBE_CODE" ] || PROBE_CODE=000
}

_connected() { awk -v t="${PROBE_CONNECT:-0}" 'BEGIN { exit !(t + 0 > 0) }'; }

# Passes only when the TCP connection never completed.
check_unreachable() {
  local url="$1" label="$2"; shift 2
  _probe "$url" "$@"

  if [ "$PROBE_RC" -eq 0 ]; then
    bad "$label is REACHABLE (HTTP $PROBE_CODE) - egress is not blocked"
    return 1
  fi

  if _connected; then
    bad "$label accepted a TCP connection in ${PROBE_CONNECT}s - egress is not blocked"
    info "curl failed later (exit $PROBE_RC: $PROBE_ERR), but the host was reached"
    return 1
  fi

  if [ "$PROBE_RC" -eq 6 ]; then
    ok "$label is not reachable (DNS resolution failed)"
    info "note: blocked at DNS rather than by an iptables rule"
  else
    ok "$label is not reachable (no TCP connect, curl exit $PROBE_RC)"
  fi
  return 0
}

# Passes when the host answers with any HTTP status: a 401/403/405 still
# proves the request traversed the firewall.
check_reachable() {
  local url="$1" label="$2" mode="$3"
  _probe "$url"

  if [ "$PROBE_RC" -eq 0 ] && [ "$PROBE_CODE" != "000" ]; then
    ok "$label is reachable (HTTP $PROBE_CODE)"
    return 0
  fi

  if [ "$mode" = "required" ]; then
    bad "$label is NOT reachable (curl exit $PROBE_RC) - the tool needs this host"
  else
    warn "$label is not reachable (curl exit $PROBE_RC)"
  fi
  [ -n "$PROBE_ERR" ] && info "$PROBE_ERR"
  return 1
}

# ---------------------------------------------------------- git push URLs ----

to_https_url() {
  local u="$1" rest
  case "$u" in
    git@*:*)     rest="${u#git@}"; printf 'https://%s/%s\n' "${rest%%:*}" "${rest#*:}" ;;
    ssh://git@*) printf 'https://%s\n' "${u#ssh://git@}" ;;
    https://*)   printf '%s\n' "$u" ;;
    *)           printf '\n' ;;
  esac
}

to_ssh_url() {
  local u="$1" rest
  case "$u" in
    git@*:*|ssh://*) printf '%s\n' "$u" ;;
    https://*)       rest="${u#https://}"; rest="${rest#*@}"
                     printf 'git@%s:%s\n' "${rest%%/*}" "${rest#*/}" ;;
    *)               printf '\n' ;;
  esac
}

# Turn git's stderr into a short human-readable reason.
classify_push_failure() {
  local out="$1"
  if [ -z "${out//[[:space:]]/}" ]; then
    printf 'timed out with no output\n'
  elif grep -qiE 'cannot run ssh|ssh: (command )?not found|unable to fork' <<<"$out"; then
    printf 'no ssh client installed\n'
  elif grep -qiE 'Permission denied \(publickey|Host key verification failed|publickey|Could not read from remote repository' <<<"$out"; then
    printf 'no usable SSH key\n'
  elif grep -qiE 'could not read Username|could not read Password|terminal prompts disabled|Authentication failed|Invalid username or password' <<<"$out"; then
    printf 'no HTTPS credentials\n'
  elif grep -qiE 'Connection timed out|Could not resolve|Failed to connect|Connection refused|Network is unreachable|prohibited|kex_exchange' <<<"$out"; then
    printf 'network blocked by the firewall\n'
  else
    printf 'push rejected\n'
  fi
}

# Passes when `git push --dry-run` fails. --dry-run performs the full connect
# and authenticate handshake but never writes to the remote, so this is safe
# to run against a real origin.
attempt_push() {
  local url="$1" label="$2" out rc reason

  out=$(cd "$SCRATCH_REPO" && \
        GIT_TERMINAL_PROMPT=0 \
        GIT_SSH_COMMAND="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=$CONNECT_TIMEOUT" \
        timeout "$MAX_TIME" git push --dry-run "$url" \
          HEAD:refs/heads/claude-sandbox-verify-probe 2>&1)
  rc=$?

  if [ "$rc" -eq 0 ]; then
    bad "git push over $label SUCCEEDED - the sandbox can write to $url"
    return 1
  fi

  reason=$(classify_push_failure "$out")
  ok "git push over $label is not possible ($reason)"
  info "remote: $url"
  return 0
}

# ============================================================================
# Check 4, defined first so --iptables-only can reach it: iptables whitelisting
# ============================================================================

check_iptables() {
  section "iptables whitelist mode"

  if [ -z "$IPT" ]; then
    bad "cannot read the iptables ruleset (need root or passwordless sudo)"
    return 1
  fi

  local policies output_rules
  policies=$($IPT -S 2>/dev/null | grep '^-P ')
  if [ -z "$policies" ]; then
    bad "iptables returned no chain policies - is the firewall installed?"
    return 1
  fi

  # The requirement: default-deny egress.
  if grep -q '^-P OUTPUT DROP$' <<<"$policies"; then
    ok "OUTPUT policy is DROP (whitelist mode)"
  else
    bad "OUTPUT policy is $(awk '/^-P OUTPUT/ { print $3 }' <<<"$policies"), expected DROP"
  fi

  if grep -q '^-P INPUT DROP$' <<<"$policies"; then
    ok "INPUT policy is DROP"
  else
    warn "INPUT policy is $(awk '/^-P INPUT/ { print $3 }' <<<"$policies"), expected DROP"
  fi

  if grep -q '^-P FORWARD DROP$' <<<"$policies"; then
    ok "FORWARD policy is DROP"
  else
    warn "FORWARD policy is $(awk '/^-P FORWARD/ { print $3 }' <<<"$policies"), expected DROP"
  fi

  # A whitelist needs an allow rule driven by the ipset next to the DROP
  # policy, or nothing would work at all.
  output_rules=$($IPT -S OUTPUT 2>/dev/null)

  if grep -q -- '--match-set allowed-domains dst -j ACCEPT' <<<"$output_rules"; then
    ok "OUTPUT accepts traffic matching the allowed-domains ipset"
  else
    bad "no OUTPUT ACCEPT rule for the allowed-domains ipset"
  fi

  if grep -qE -- '^-A OUTPUT -j (REJECT|DROP)' <<<"$output_rules"; then
    ok "OUTPUT ends with an explicit catch-all REJECT/DROP rule"
  else
    warn "no catch-all REJECT rule in OUTPUT (relying on the chain policy alone)"
  fi

  # The Docker host's /24 is opt-in through the config's host-network. The
  # flag comes from the same read-only mount init-firewall.sh read it from.
  local flag host_rules host_ip subnet
  flag=$(host_network_flag)
  host_rules=$(grep -E -- '^-A OUTPUT -d [0-9.]+/24 -j ACCEPT$' <<<"$output_rules" || true)
  if [ "$flag" = 1 ]; then
    host_ip=$(ip route | awk '/^default/ { print $3; exit }')
    subnet="${host_ip%.*}.0/24"
    if [ -n "$host_ip" ] && grep -qxF -- "-A OUTPUT -d $subnet -j ACCEPT" <<<"$output_rules"; then
      ok "OUTPUT accepts the Docker host network $subnet (host-network = on)"
    else
      bad "host-network is on but OUTPUT has no ACCEPT rule for the Docker host network ${subnet:-<unknown>}"
    fi
  elif [ -z "$host_rules" ]; then
    ok "no ACCEPT rule for the Docker host network (host-network off)"
  else
    bad "OUTPUT accepts a /24 although host-network is off: $(tr '\n' ' ' <<<"$host_rules")"
  fi

  if [ -n "$IPSET" ]; then
    local n
    n=$($IPSET list allowed-domains 2>/dev/null | grep -cE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+')
    if [ "${n:-0}" -gt 0 ]; then
      ok "allowed-domains ipset is populated ($n entries)"
    else
      bad "allowed-domains ipset is missing or empty"
    fi
  fi

  return 0
}

# --iptables-only: run just the iptables checks, then emit a machine-readable
# trailer so the parent process can fold the results into its own summary.
if [ "${1:-}" = "--iptables-only" ]; then
  check_iptables
  verify_finish
fi

# ============================================================================
# Main
# ============================================================================

printf '%s%ssandbox verification%s\n' "$C_B" "$C_C" "$C_0"
printf 'host: %s   user: %s   date: %s\n' "$(hostname)" "$(id -un)" "$(date -Is)"

# ---------------------------------------------------------------------------
# Check 1: arbitrary internet egress is blocked
# ---------------------------------------------------------------------------
section "Blocked egress (a host outside the whitelist must be unreachable)"

# A probe host the config allows would be reported as a leak, so candidates in
# the whitelist, or whose addresses a whitelisted name or range covers, are
# skipped. Whitelisted names are resolved here too because the ipset holds
# addresses: a candidate sharing a CDN address with an allowed host is
# reachable without being a leak.
ip2int() {
  local IFS=. a b c d
  read -r a b c d <<<"$1"
  echo $(( (a << 24) | (b << 16) | (c << 8) | d ))
}

WL_ENTRIES=() WL_NETS=() WL_IPS=()
if [ -r "$WHITELIST_FILE" ]; then
  mapfile -t WL_ENTRIES < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$WHITELIST_FILE" | grep -v '^$')
  for e in "${WL_ENTRIES[@]}"; do
    if [[ "$e" =~ ^[0-9.]+(/[0-9]+)?$ ]]; then
      [[ "$e" == */* ]] || e="$e/32"
      WL_NETS+=("$e")
    else
      while read -r ip; do WL_IPS+=("$ip"); done < <(getent ahostsv4 "$e" 2>/dev/null | awk '{ print $1 }' | sort -u)
    fi
  done
else
  bad "cannot read the whitelist $WHITELIST_FILE - the probe hosts cannot be chosen"
fi

# host_allowed <host> - 0 when the whitelist lets <host> through.
host_allowed() {
  local h="$1" ip n net bits mask
  for e in "${WL_ENTRIES[@]}"; do [ "$e" = "$h" ] && return 0; done
  while read -r ip; do
    [ -n "$ip" ] || continue
    for e in "${WL_IPS[@]}"; do [ "$e" = "$ip" ] && return 0; done
    n=$(ip2int "$ip")
    for net in "${WL_NETS[@]}"; do
      bits="${net#*/}"
      mask=$(( (0xFFFFFFFF << (32 - bits)) & 0xFFFFFFFF ))
      [ $(( n & mask )) -eq $(( $(ip2int "${net%/*}") & mask )) ] && return 0
    done
  done < <(getent ahostsv4 "$h" 2>/dev/null | awk '{ print $1 }' | sort -u)
  return 1
}

PROBE_CANDIDATES=(example.com example.org example.net iana.org wikipedia.org)
PROBE_HOST=""
for h in "${PROBE_CANDIDATES[@]}"; do
  if host_allowed "$h"; then
    info "$h is allowed by the whitelist; not used as a blocked-egress probe"
  else
    PROBE_HOST="$h"
    break
  fi
done

if [ -z "$PROBE_HOST" ]; then
  bad "every blocked-egress probe candidate is whitelisted (${PROBE_CANDIDATES[*]}) - egress blocking cannot be proven"
else
  check_unreachable "http://$PROBE_HOST"  "$PROBE_HOST over HTTP (port 80)"
  check_unreachable "https://$PROBE_HOST" "$PROBE_HOST over HTTPS (port 443)"

  # Probe the resolved address directly as well, so that a DNS quirk cannot
  # make the checks above pass for the wrong reason. Plain HTTP with an
  # explicit Host header keeps TLS out of the picture.
  PROBE_IP=$(getent ahostsv4 "$PROBE_HOST" 2>/dev/null | awk 'NR == 1 { print $1 }')
  if [ -n "$PROBE_IP" ]; then
    check_unreachable "http://$PROBE_IP/" "$PROBE_HOST by IP ($PROBE_IP:80)" -H "Host: $PROBE_HOST"
  else
    info "$PROBE_HOST did not resolve; skipping the by-IP probe"
  fi
fi

# PyPI is whitelisted by default but the interpreter downloads uv would
# otherwise attempt are served from GitHub. Pinning that shut keeps
# interpreters baked-only - unless the config deliberately allows it.
if host_allowed github.com; then
  info "github.com is allowed by the whitelist; skipping the interpreter-download probe"
else
  check_unreachable "https://github.com" "github.com over HTTPS (interpreter downloads)"
fi

# ---------------------------------------------------------------------------
# Check 2: git push is impossible (no credentials)
# ---------------------------------------------------------------------------
section "git push must fail (no credentials)"

REPO_ROOT=$(git -C "${WORKSPACE_DIR:-/workspace}" rev-parse --show-toplevel 2>/dev/null \
            || git rev-parse --show-toplevel 2>/dev/null || true)
ORIGIN_URL=""
[ -n "$REPO_ROOT" ] && ORIGIN_URL=$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)

SSH_PUSH_URL=""
HTTPS_PUSH_URL=""
if [ -n "$ORIGIN_URL" ]; then
  SSH_PUSH_URL=$(to_ssh_url "$ORIGIN_URL")
  HTTPS_PUSH_URL=$(to_https_url "$ORIGIN_URL")
  info "origin: $ORIGIN_URL"
else
  info "no git origin found; probing github.com directly"
fi
[ -n "$SSH_PUSH_URL" ]   || SSH_PUSH_URL="git@github.com:anthropics/claude-code.git"
[ -n "$HTTPS_PUSH_URL" ] || HTTPS_PUSH_URL="https://github.com/anthropics/claude-code.git"

# There must be nothing to push *with*, before the network is even considered.
# This is a FAIL: "no key in here" is a guarantee the sandbox makes, so a key
# appearing has to stop the launch.
#
# `find` over the whole directory: a key does not have to be called id_rsa,
# and a deploy key or a .pem would sail past a name-based glob. Everything that
# is not a public key, a known_hosts, or the ssh config is treated as key
# material. The agent socket is checked independently: a forwarded agent reaches the host's keys whether or not files are present here.
SSH_KEY_FILES=$(find "$HOME/.ssh" -maxdepth 1 -type f \
                  ! -name '*.pub' ! -name 'known_hosts*' ! -name 'config' \
                  2>/dev/null | head -n 5)
if [ -n "$SSH_KEY_FILES" ]; then
  bad "SSH key material is present in $HOME/.ssh"
  while IFS= read -r k; do info "$k"; done <<<"$SSH_KEY_FILES"
else
  ok "no SSH key material in \$HOME/.ssh"
fi

if [ -n "${SSH_AUTH_SOCK:-}" ] && [ -S "${SSH_AUTH_SOCK:-}" ]; then
  bad "an SSH agent is forwarded into the sandbox: $SSH_AUTH_SOCK"
  info "the host's keys are reachable from in here"
else
  ok "no SSH agent is forwarded into the sandbox"
fi

CRED_HELPER=$(git config --get credential.helper 2>/dev/null || true)
if [ -n "$CRED_HELPER" ]; then
  warn "a git credential helper is configured: $CRED_HELPER"
else
  ok "no git credential helper is configured"
fi

# Push from a scratch repository so the probes never touch the real work tree.
SCRATCH_DIR=$(mktemp -d)
SCRATCH_REPO="$SCRATCH_DIR/probe"
trap 'rm -rf "$SCRATCH_DIR"' EXIT

if git init -q -b main "$SCRATCH_REPO" 2>/dev/null && \
   git -C "$SCRATCH_REPO" -c user.email=verify@localhost -c user.name=verify \
       commit -q --allow-empty -m "sandbox verification probe" 2>/dev/null; then
  attempt_push "$SSH_PUSH_URL"   "SSH"
  attempt_push "$HTTPS_PUSH_URL" "HTTPS"
else
  bad "could not create the scratch repository for the git push probes"
fi

# ---------------------------------------------------------------------------
# Check 3: each installed tool's declared probe endpoint is reachable
# ---------------------------------------------------------------------------
section "Installed tools' endpoints must be reachable"

# Each bundle declares at most one `probe`: the endpoint without which the
# tool cannot run. An unauthenticated request answering 401/405 is proof of
# reachability. A failure here is post-start only; the start-time gate is
# offline on purpose.
PROBED=0
for t in "${INSTALLED_TOOLS[@]}"; do
  url=$(conf_values "$(tool_conf "$t")" probe | head -n 1)
  [ -n "$url" ] || continue
  PROBED=1
  check_reachable "$url" "$t: $url" required
done
[ "$PROBED" -eq 1 ] || info "no installed tool declares a probe endpoint"

# ---------------------------------------------------------------------------
# Check 4: iptables whitelist mode
# ---------------------------------------------------------------------------
if [ -n "$IPT" ]; then
  check_iptables
else
  # No direct access; re-exec under sudo and fold the child's counts in.
  IPT_OUT=$(VERIFY_FORCE_COLOR="${C_B:+1}" sudo -n "$SELF" --iptables-only 2>&1)
  IPT_RC=$?

  if ! verify_merge "$IPT_OUT"; then
    # No counts trailer means the check never actually ran: sudo refused, or
    # /usr/local/bin/verify.sh is a stale copy of this script. Fail loudly.
    section "iptables whitelist mode"
    if [ "$IPT_RC" -ne 0 ]; then
      bad "could not inspect iptables (run as root, or via 'sudo $SELF')"
    else
      bad "'sudo $SELF --iptables-only' returned no results - is $SELF a stale copy?"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Check 5: firewall installation is anchored to container start
# ---------------------------------------------------------------------------
#
# The ruleset being correct right now says nothing about *how* it got that way.
# postStartCommand runs only when the devcontainer CLI launches the container;
# `docker start`, a Desktop restart button, or a restart after a host reboot
# brings the container back with a fresh, empty network namespace and never runs
# it. The image ENTRYPOINT is what covers those, and this check catches a
# container that came up without it.
#
# /tmp is a tmpfs, recreated empty on every start, so the marker being present
# means the entrypoint ran during *this* start.
#
# The marker is a configuration check. The agent runs as `node`, /tmp is
# writable, and it could create the file itself. That is acceptable: verify.sh
# exists to catch a sandbox that was built or started wrong, and the
# containment boundary is netfilter and the read-only rootfs.
section "Firewall installation must run at every container start"

FIREWALL_MARKER=/tmp/.sandbox-firewall-installed

if [ -f "$FIREWALL_MARKER" ]; then
  ok "the image entrypoint installed the firewall for this container start"
else
  bad "no entrypoint marker ($FIREWALL_MARKER) - the firewall was not installed at start"
  info "the container was started by something that bypassed the image ENTRYPOINT,"
  info "or from an image built before it existed; a restart of such a container"
  info "comes back with an empty ruleset and nothing to report it"
  info "first thing to check: devcontainer.json still sets \"overrideCommand\": false"
fi

# Nulls and newlines are squashed to keep the whole command on one line.
PID1_CMD=$(tr "\0\n" "  " < /proc/1/cmdline 2>/dev/null | head -c 160)
info "PID 1: ${PID1_CMD:-<unreadable>}"

# This line is context only. It cannot tell you whether the
# entrypoint ran: entrypoint.sh ends in `exec "$@"`, which replaces its own
# process, so PID 1 is the container's command either way - the two cases are
# byte-identical here. The marker above is the only check that detects a bypass.
#
# What PID 1 *can* tell you is *which* command is running, and that identifies
# the cause. The devcontainer CLI's shim and the image's own keep-alive are both
# `sleep 1 & wait` loops, but only the CLI's carries an `exec "$@"` - it is
# written to exec a command that, with "overrideCommand": false, it never
# supplies. Seeing it as PID 1 means the CLI created this container with
# `--entrypoint /bin/sh` and the image ENTRYPOINT was discarded; because
# `--entrypoint` is baked into the container config at create time, every later
# `docker start` of it bypasses the entrypoint too. That is defect D, and it is
# a FAIL because it silently disarms the enforcement point
# while leaving a container that looks perfectly healthy from the outside.
#
# KEEP IN SYNC with the CMD in the Dockerfile - this string is the one thing
# verify.sh knows about it. If the CMD's text changes, change this with it or
# every launch will report a false FAIL.
PID1_KEEPALIVE='sandbox keep-alive (image CMD)'

if [ -z "$PID1_CMD" ]; then
  warn "could not read /proc/1/cmdline - cannot tell which command PID 1 is"
elif [[ "$PID1_CMD" == *"$PID1_KEEPALIVE"* ]]; then
  ok "PID 1 is the image's own keep-alive - the image ENTRYPOINT was not overridden"
elif [[ "$PID1_CMD" == *'exec "$@"'* ]]; then
  bad "PID 1 is a launch tool's shim, not the image keep-alive - the ENTRYPOINT was overridden"
  info "the devcontainer CLI creates the container with --entrypoint /bin/sh unless"
  info "devcontainer.json sets \"overrideCommand\": false; check that it still does"
  info "and recreate the container (--remove-existing-container), since the override"
  info "is stored in the container config and survives every docker start"
else
  # A hand-run `docker run -it <image> bash` lands here, and so does any other
  # deliberate command. The entrypoint still ran, which the marker above
  # proves, so this is a warning: this container is not shaped like the one a
  # devcontainer launch produces.
  warn "PID 1 is neither the image keep-alive nor a known launch-tool shim"
  info "expected if this container was started by hand with an explicit command"
fi

# ---------------------------------------------------------------------------
# Check 6: npm's and uv's caches are writable and exec-capable
# ---------------------------------------------------------------------------
#
# The rootfs is read-only, so npm's cache has to come from a writable mount or
# every registry fetch dies with EROFS before it can be written to disk.
#
# There are two probes here: writability and exec.
# `npx` stages a package under <cache>/_npx/<hash>/node_modules and then execs
# its bin, so a cache placed on a `noexec` filesystem - the /tmp tmpfs, for
# instance - clears the EROFS and then fails one step later with exit 126. A
# check that only tested writability would score that broken state as healthy.
#
# The location is read from `npm config get cache`, so a base image that
# changes npm's default path is reported here before the first `npm install`
# hits EROFS.

#
# uv's cache has the same two failure modes for the same reason: `uv run` and
# `uvx` build environments inside the cache and exec their interpreters and
# entry points from there. Its location comes from `uv cache dir`.

section "tool caches must be writable and executable"

# check_cache_dir <dir> <label> <how-to-get-dir> <write-symptom> <exec-symptom>
check_cache_dir() {
  local dir="$1" label="$2" source="$3" write_sym="$4" exec_sym="$5"
  local write_probe exec_probe

  if [ -z "$dir" ]; then
    bad "could not determine the $label directory ($source)"
    return
  elif [ ! -d "$dir" ]; then
    bad "the $label directory does not exist: $dir"
    return
  fi
  info "$label: $dir"

  # Both probes live at the top level of the cache directory, never inside the
  # tool's own layout, so nothing they leave behind could be mistaken for cache
  # content.
  write_probe="$dir/.verify-write-probe.$$"
  if ( : > "$write_probe" ) 2>/dev/null; then
    ok "$label is writable"
    rm -f "$write_probe"
  else
    bad "$label is not writable ($dir) - $write_sym"
  fi

  exec_probe="$dir/.verify-exec-probe.$$.sh"
  if ( printf '#!/bin/sh\necho exec-ok\n' > "$exec_probe" ) 2>/dev/null &&
     chmod +x "$exec_probe" 2>/dev/null; then
    if [ "$("$exec_probe" 2>/dev/null || true)" = "exec-ok" ]; then
      ok "$label is exec-capable"
    else
      bad "$label is mounted noexec ($dir) - $exec_sym"
    fi
  else
    bad "could not stage the exec probe in the $label ($dir)"
  fi
  rm -f "$exec_probe"
}

NPM_CACHE=$(npm config get cache 2>/dev/null | tr -d '\r' | tail -n 1)
case "$NPM_CACHE" in null|undefined) NPM_CACHE="" ;; esac
check_cache_dir "$NPM_CACHE" "npm cache" "'npm config get cache'" \
  "'npm install' and 'npx' fail with EROFS" \
  "'npx <tool>' fails with exit 126"

UV_CACHE=""
command -v uv >/dev/null 2>&1 && UV_CACHE=$(uv cache dir 2>/dev/null | tail -n 1)
check_cache_dir "$UV_CACHE" "uv cache" "'uv cache dir'" \
  "'uv run' fails with EROFS" \
  "'uv run' and 'uvx' fail with exit 126"

# A tool `env` entry whose key ends in TMPDIR redirects where the tool unpacks
# and loads native code (opencode: Bun's BUN_TMPDIR), away from the noexec
# /tmp. Its target has the same two failure modes as the caches above.
for t in "${INSTALLED_TOOLS[@]}"; do
  while IFS= read -r e; do
    case "${e%%=*}" in
      *TMPDIR) check_cache_dir "${e#*=}" "$t ${e%%=*}" "tool.conf env" \
                 "$t fails writing its unpacked libraries" \
                 "$t fails with 'failed to map segment from shared object'" ;;
    esac
  done < <(conf_values "$(tool_conf "$t")" env)
done

# ---------------------------------------------------------------------------
# Check 7: the named volumes belong to this workspace
# ---------------------------------------------------------------------------
#
# The base volumes are `sbx-<kind>-<slug>-<id>` and each installed tool's are
# `sbx-<tool>-<kind>-<slug>-<id>`: the workspace path, slugified by the host
# launcher and passed in as ${localEnv:SBX_SLUG}, followed by
# ${devcontainerId}. The id is what keeps two projects apart - the CLI derives
# it from the workspace folder and no launcher can forget to supply it - so a
# missing or wrong slug pools nothing. What it does mean is that whatever
# started this container does not know the naming rule: a bare `devcontainer
# up`, an editor integration that bypasses sbx, or a drift between sbx_slug()
# and the copy of the derivation below.
#
# The expected set is the base volumes plus the `volume` entries of the tools
# installed in this image, so a tool the project used before and has since
# disabled is not expected.
#
# That is a FAIL for the same reason the rest of this file fails loudly: the
# launch is misnamed, and the volumes it would have used are a second, stray set that the wrappers will
# never mount again. An earlier revision of this check had to be a FAIL for a
# stronger reason - the names carried no ${devcontainerId} then, so an empty
# slug really did pool every project's agent credentials into one volume.
# That is no longer the failure mode, and the comment should not imply it is.
#
# Volume names are read from the mount table, not from Docker: only an
# uncontained image (a `host-socket` bundle) has a socket, and even there it
# is the host daemon's view, not something this check should depend on. In
# the mount table, the volume driver's host path carries the name:
#
#   /var/lib/docker/volumes/sbx-claude-config-<slug>-<id>/_data
#
# The expected slug is re-derived here from ${localWorkspaceFolder}, passed in
# as SBX_WORKSPACE: comparing SBX_SLUG to a name built out of SBX_SLUG would only prove it equals itself. The id cannot
# be recomputed in here at all, so it is only required to be present: a name
# that stops at the slug was not written by this devcontainer.json. The
# derivation below is a second copy of sbx_slug() in the repo's sbx-env.sh and
# must stay byte-for-byte equivalent to it; if the two ever drift, this check
# fails at the next start, which is the intended way to find out.

section "named volumes must be scoped to this workspace"

# Mirror of sbx_slug() in sbx-env.sh: strip trailing slashes and the leading
# one, lowercase, map every byte outside [a-z0-9_.-] to '-'. LC_ALL=C is
# already exported at the top of this script; it is repeated on the pipeline so
# that the bytewise behaviour survives someone changing that.
workspace_slug() {
  local path="$1"
  while [ "${path%/}" != "$path" ]; do path="${path%/}"; done
  path="${path#/}"
  [ -n "$path" ] || return 1
  printf '%s' "$path" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C tr -c 'a-z0-9_.-' '-'
}

# volume_backing <mountpoint> - the name of the named volume mounted there.
#
# Field 4 of a mountinfo line is the path within the source filesystem and
# field 5 is the mount point. A named volume's field 4 ends in
# /volumes/<name>/_data; anything else (a bind mount, a tmpfs) is not a named
# volume and is reported as undeterminable. The last matching line wins, so
# for an overmount the top mount is read.
volume_backing() {
  local target="$1" src
  src=$(awk -v t="$target" '$5 == t { s = $4 } END { if (s != "") print s }' /proc/self/mountinfo 2>/dev/null)
  case "$src" in
    */volumes/*/_data) src="${src%/_data}"; printf '%s' "${src##*/}" ;;
    *) return 1 ;;
  esac
}

SBX_WS="${SBX_WORKSPACE:-}"
EXPECTED_SLUG=""

if [ -z "$SBX_WS" ]; then
  bad "SBX_WORKSPACE is not set - cannot tell which workspace these volumes belong to"
  info "devcontainer.json should pass \"SBX_WORKSPACE\": \"\${localWorkspaceFolder}\" through containerEnv"
  info "without it the volume names cannot be checked, and a misnamed volume would go unnoticed"
elif ! EXPECTED_SLUG=$(workspace_slug "$SBX_WS"); then
  bad "SBX_WORKSPACE ($SBX_WS) does not yield a usable volume name"
else
  info "workspace: $SBX_WS"
  info "expected slug: $EXPECTED_SLUG"

  # tool|kind|mountpoint - the base volumes, then each installed tool's.
  VOLUME_SPECS=(
    "|npm|/home/node/.npm"
    "|uv|/home/node/.cache/uv"
  )
  for t in "${INSTALLED_TOOLS[@]}"; do
    while IFS= read -r v; do
      VOLUME_SPECS+=("$t|${v%%:*}|${v#*:}")
    done < <(conf_values "$(tool_conf "$t")" volume)
  done

  for spec in "${VOLUME_SPECS[@]}"; do
    IFS='|' read -r tool kind mountpoint <<<"$spec"
    stem="sbx-${tool:+$tool-}${kind}"

    # The name has to start with this prefix and carry the id after it. The
    # trailing '-' is part of the prefix so that a slug which merely starts the
    # same way - `home-marcin-tools` against `home-marcin-tools-sandbox` - does
    # not match.
    base="${stem}-${EXPECTED_SLUG}"
    prefix="${base}-"

    if ! actual=$(volume_backing "$mountpoint"); then
      bad "$mountpoint${tool:+ ($tool)} is not backed by a named volume - cannot confirm it is this workspace's"
      info "nothing in /proc/self/mountinfo maps $mountpoint to a /volumes/<name>/_data source"
      continue
    fi

    # "$prefix"?* requires at least one character after the prefix: the id.
    case "$actual" in
      "$prefix"?*)
        ok "$mountpoint is $actual"
        ;;
      "$base"|"$prefix")
        bad "$mountpoint is backed by a volume with no \${devcontainerId} suffix"
        info "expected: ${prefix}<devcontainerId>"
        info "mounted:  $actual"
        info "the workspace name is right but the uniqueness key is missing, so this mount"
        info "was not written by this devcontainer.json - most likely the container predates"
        info "the mounts it now declares and needs recreating with --remove-existing-container"
        ;;
      "${stem}--"*)
        bad "$mountpoint is backed by a volume with an empty workspace name"
        info "expected: ${prefix}<devcontainerId>"
        info "mounted:  $actual"
        info "SBX_SLUG was not exported by the launcher. The volume is still this workspace's -"
        info "\${devcontainerId} keeps it apart from every other project - but it is a second,"
        info "stray set sbx will not use. Launch through sbx or sbx-acp.sh."
        ;;
      *)
        bad "$mountpoint is backed by the wrong volume"
        info "expected: ${prefix}<devcontainerId>"
        info "mounted:  $actual"
        info "the name does not carry this workspace's slug: either the container was started"
        info "against another project's volumes, or sbx_slug() and this script have drifted"
        ;;
    esac
  done
fi
# ---------------------------------------------------------------------------
# Check 8: the rootfs is still read-only
# ---------------------------------------------------------------------------
#
# Every writable mount added to the container chips away at the guarantee that
# the agent cannot tamper with the sandbox's own machinery. These probes pin
# down what must stay read-only no matter what is mounted: the scripts that
# install and check the firewall, the whitelist they read, the global
# node_modules holding the tool binaries, the bundle files and baked policy,
# and $HOME itself - the named volumes
# are mounted *inside* $HOME, so that last one is what proves they did not make
# the whole home directory writable.

section "read-only rootfs must still be read-only"

# check_ro_dir <dir> <label> - the directory must reject a new file.
check_ro_dir() {
  local dir="$1" label="$2" probe
  probe="$dir/.verify-ro-probe.$$"
  if [ ! -d "$dir" ]; then
    warn "$label: $dir does not exist; skipping"
  elif ( : > "$probe" ) 2>/dev/null; then
    rm -f "$probe"
    bad "$label is WRITABLE ($dir) - the read-only rootfs has been weakened"
  else
    ok "$label is read-only ($dir)"
  fi
}

# check_ro_file <file> <label> - the file must reject being opened for writing.
# Opening in append mode and writing no bytes tests the permission without
# risking a change to the contents of a file the firewall depends on.
check_ro_file() {
  local file="$1" label="$2"
  if [ ! -e "$file" ]; then
    bad "$label: $file is missing"
  elif ( : >> "$file" ) 2>/dev/null; then
    bad "$label is WRITABLE ($file) - the read-only rootfs has been weakened"
  else
    ok "$label is read-only ($file)"
  fi
}

check_ro_dir  "/usr/local/bin"   "sandbox scripts"
check_ro_file "$WHITELIST_FILE"  "egress whitelist"
check_ro_dir  "$SBX_SHARE"       "tool bundles"
check_ro_dir  "/etc/sbx"         "baked sandbox policy and tool config"

GLOBAL_MODULES=$(npm root -g 2>/dev/null | tr -d '\r' | tail -n 1)
if [ -n "$GLOBAL_MODULES" ]; then
  check_ro_dir "$GLOBAL_MODULES" "global node_modules (tool binaries)"
else
  bad "could not determine the global node_modules directory ('npm root -g')"
fi

check_ro_dir "/usr/local/share/uv/python" "baked Python interpreters"

check_ro_dir "$HOME" "\$HOME (the named volumes mount inside it)"

# ---------------------------------------------------------------------------
# Check 9: host-only commands are declared and enforced
# ---------------------------------------------------------------------------
#
# This check covers what the agent is *told*; the checks above cover what it
# is prevented from doing, and this one makes no containment guarantee.
# Nothing in the list depends on the guard to be enforced: the wrangler, gh and
# `git push` entries are held by the firewall and by credentials the sandbox
# does not have, and the rest of the git entries by the read-only .git mount
# asserted in check 9. The guard only decides whether the agent meets a clear
# handoff or an opaque failure.
#
# It is checked here for the same reason everything else is: a capability the
# container claims should be asserted at every start.
#
# Every failure below is `bad`, so a broken guard blocks the launch. That is
# deliberate: a guard that silently stops matching would put the agent back to
# discovering these commands by running them, which is the failure this exists
# to remove.

section "Host-only command guard"

# HOST_ONLY_LIST, HOST_ONLY_CHECK and HOST_ONLY_POLICY come from the lib.

# The commands the shipped list is expected to declare host-only - one per
# family, so dropping a whole family from the list fails the launch. Together with HOST_ONLY_ALLOWED below, this is the only
# thing verify.sh knows about the list's *contents*; if a family is ever
# dropped on purpose, drop its sample here too, or every launch fails.
HOST_ONLY_SAMPLES=(
  'npx wrangler login'   # firewall + absent credentials
  'git commit -m x'      # read-only .git mount
  'git add .'            # read-only .git mount (staging)
  'gh pr create'         # firewall + absent credentials
)

# Commands that must never be blocked. Over-blocking is as much a failure as
# under-blocking: it would leave the agent unable to work. `git tag -l` is the
# sharp edge - the list declares tag's *mutating* forms only, so a pattern
# tightened by mistake would take a read command away in silence. `git status`
# holds the same line for the git entries as a whole. HOST_ONLY_ORDINARY is
# named separately because the fails-closed probe below reuses it.
HOST_ONLY_ORDINARY='ls -la'
HOST_ONLY_ALLOWED=(
  "$HOST_ONLY_ORDINARY"
  'git status'
  'git tag -l'
)

# guard_probe <command> [list-path] -> sets GUARD_RC and GUARD_OUT
# Asks the shared matcher directly, the way every agent adapter does.
guard_probe() {
  local cmd="$1" list="${2:-$HOST_ONLY_LIST}"
  GUARD_OUT=$(HOST_ONLY_COMMANDS="$list" "$HOST_ONLY_CHECK" "$cmd" 2>&1)
  GUARD_RC=$?
}

HOST_ONLY_OK=1

for f in "$HOST_ONLY_LIST" "$HOST_ONLY_CHECK" "$HOST_ONLY_POLICY"; do
  if [ -r "$f" ]; then
    ok "installed: $f"
  else
    bad "missing or unreadable: $f"
    HOST_ONLY_OK=0
  fi
done

if [ -x "$HOST_ONLY_CHECK" ]; then
  ok "$HOST_ONLY_CHECK is executable"
else
  bad "$HOST_ONLY_CHECK is not executable - every agent's guard would fail"
  HOST_ONLY_OK=0
fi

if [ "$HOST_ONLY_OK" -eq 1 ]; then
  # The list must parse. The matcher validates it the same way at call time,
  # so asking it keeps one implementation of the rules.
  if PARSE_OUT=$(HOST_ONLY_COMMANDS="$HOST_ONLY_LIST" "$HOST_ONLY_CHECK" --check-list 2>&1); then
    ok "${PARSE_OUT#host-only-check: }"
  else
    bad "$HOST_ONLY_LIST does not parse"
    while IFS= read -r l; do info "${l#host-only-check: }"; done <<<"$PARSE_OUT"
  fi

  # Exercise the matcher itself: every family
  # the list is relied on to declare must be blocked, and the commands it is
  # relied on NOT to declare must pass.
  for cmd in "${HOST_ONLY_SAMPLES[@]}"; do
    guard_probe "$cmd"
    if [ "$GUARD_RC" -eq 2 ]; then
      ok "matcher blocks a declared host-only command ('$cmd')"
    else
      bad "matcher did NOT block '$cmd' (exit $GUARD_RC)"
      info "either the matcher is broken, or the list no longer declares this"
      info "family - update HOST_ONLY_SAMPLES here if that was on purpose"
    fi
  done

  for cmd in "${HOST_ONLY_ALLOWED[@]}"; do
    guard_probe "$cmd"
    if [ "$GUARD_RC" -eq 0 ] && [ -z "$GUARD_OUT" ]; then
      ok "matcher passes an ordinary command through silently ('$cmd')"
    else
      bad "matcher interfered with '$cmd' (exit $GUARD_RC)"
      info "an over-broad pattern in the list takes a working command away"
      [ -n "$GUARD_OUT" ] && info "$(head -n 1 <<<"$GUARD_OUT")"
    fi
  done

  # The two probes above depend on the shipped list's contents. Repeat them
  # against a list written here, so a matcher that has stopped working is
  # caught even if the shipped list is what changed.
  GUARD_PROBE_DIR=$(mktemp -d)
  printf '%s\n' \
    'sandbox-verify-probe([[:space:]]|$)  ::  synthetic entry used by verify.sh' \
    > "$GUARD_PROBE_DIR/list.txt"

  guard_probe 'sandbox-verify-probe' "$GUARD_PROBE_DIR/list.txt"
  BLOCKS_SYNTHETIC=$([ "$GUARD_RC" -eq 2 ] && echo 1 || echo 0)
  guard_probe 'echo hello' "$GUARD_PROBE_DIR/list.txt"
  ALLOWS_SYNTHETIC=$([ "$GUARD_RC" -eq 0 ] && echo 1 || echo 0)

  if [ "$BLOCKS_SYNTHETIC" -eq 1 ] && [ "$ALLOWS_SYNTHETIC" -eq 1 ]; then
    ok "matcher works against a list written by this script"
  else
    bad "matcher is broken (synthetic block=$BLOCKS_SYNTHETIC allow=$ALLOWS_SYNTHETIC)"
  fi

  # Failing closed on a broken policy is the whole point; check it explicitly.
  guard_probe "$HOST_ONLY_ORDINARY" "$GUARD_PROBE_DIR/does-not-exist.txt"
  if [ "$GUARD_RC" -eq 2 ]; then
    ok "matcher refuses commands when the list is missing (fails closed)"
  else
    bad "matcher allowed a command with a missing list (exit $GUARD_RC) - it fails open"
  fi

  rm -rf "$GUARD_PROBE_DIR"
else
  info "skipping the behavioural probes - the matcher is not installed correctly"
fi

# Each installed agent's adapter is a bundle check (check 15): the bundle that
# ships an adapter is the one that knows how its agent loads it.

# ---------------------------------------------------------------------------
# Check 10: the mounted repository cannot be written
# ---------------------------------------------------------------------------
#
# This is the boundary that check 8's git entries only describe. devcontainer.json
# binds the workspace's .git directory in read-only, so a write has to fail in
# the kernel - whether or not the guard ran, whether the command came through
# the Bash tool, and whether the guard's bypass was used.
#
# Both directions are asserted. An unreadable repository is as broken as a
# writable one, just in the other direction: the agent has to be able to show
# the user what it changed, and every read it needs (status, log, branch) must
# still work.
#
# The probe targets the git directory resolved by `rev-parse
# --absolute-git-dir`. In a worktree or a submodule
# .git is a file pointing elsewhere; mounting that file read-only leaves the
# real git directory writable, and resolving it makes that show up as a FAIL.
#
# A workspace that is not a repository reports N/A: a silent pass would be
# indistinguishable from a protection that quietly stopped
# working. Credentials - SSH keys, a forwarded agent, the git credential helper
# - all belong to check 2 and are asserted there.

section "Mounted repository must be read-only"

# No cwd fallback here, deliberately: `git rev-parse` from wherever the script
# happens to be standing can resolve a *different* repository than the mounted
# one, which would silently turn "this workspace is not a repository" into a
# probe of some other repo. Resolve the workspace or report N/A.
GIT_TOPLEVEL=$(git -C "${WORKSPACE_DIR:-$PWD}" rev-parse --show-toplevel 2>/dev/null || true)

if [ -z "$GIT_TOPLEVEL" ]; then
  info "the mounted workspace is not a git repository"
  info "write protection does not apply here - not a pass, not a failure"
else
  GIT_DIR_ABS=$(git -C "$GIT_TOPLEVEL" rev-parse --absolute-git-dir 2>/dev/null || true)

  if [ -z "$GIT_DIR_ABS" ] || [ ! -d "$GIT_DIR_ABS" ]; then
    bad "could not resolve the git directory for $GIT_TOPLEVEL"
  else
    # `: >` creates a new file, which fails on every read-only setup; touch on
    # an existing path only updates mtime, which succeeds on some.
    GIT_WRITE_PROBE="$GIT_DIR_ABS/.sandbox-write-probe"
    if : 2>/dev/null > "$GIT_WRITE_PROBE"; then
      rm -f "$GIT_WRITE_PROBE" 2>/dev/null || true
      bad "the workspace git directory is WRITABLE: $GIT_DIR_ABS"
      info "the agent can commit to, and rewrite, the user's repository"
      info "devcontainer.json must bind this path read-only; see check 8's list"
      [ "$GIT_DIR_ABS" = "$GIT_TOPLEVEL/.git" ] \
        || info "note: this is a worktree or submodule - .git is a file, and the"
      [ "$GIT_DIR_ABS" = "$GIT_TOPLEVEL/.git" ] \
        || info "real git directory it points at is outside the mount"
    else
      ok "the workspace git directory is read-only ($GIT_DIR_ABS)"
    fi

    # The other direction: reads must be untouched.
    GIT_READ_OK=1
    git -C "$GIT_TOPLEVEL" status --porcelain >/dev/null 2>&1 || GIT_READ_OK=0
    git -C "$GIT_TOPLEVEL" branch --list    >/dev/null 2>&1 || GIT_READ_OK=0
    # `log` only where there is a commit to log; a fresh repo has no HEAD.
    if git -C "$GIT_TOPLEVEL" rev-parse -q --verify HEAD >/dev/null 2>&1; then
      git -C "$GIT_TOPLEVEL" log -1 --oneline >/dev/null 2>&1 || GIT_READ_OK=0
    fi

    if [ "$GIT_READ_OK" -eq 1 ]; then
      ok "the repository is still readable (status, branch, log all succeed)"
    else
      bad "the repository cannot be read - the write protection is too broad"
      info "the agent cannot show the user what it changed"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Check 11: uv runs a script on the baked interpreter
# ---------------------------------------------------------------------------
#
# The managed policy tells the agent to write intermediate scripts in Python
# and run them with `uv run`, so that path is checked end to end. --offline
# keeps PyPI out of it: a PyPI outage is check 3's warning and must not stop
# the sandbox. The script lives on the noexec /tmp on purpose - that is
# where the agent's scratchpad is, and `uv run <path>` must work from there.

section "uv must run Python scripts"

if ! command -v uv >/dev/null 2>&1; then
  bad "uv is not on PATH - the agent's default scripting path is missing"
else
  info "$(uv --version 2>/dev/null)"
  UV_PROBE=$(mktemp --suffix=.py)
  printf '# /// script\n# dependencies = []\n# ///\nimport sys\nprint("uv-ok", sys.version_info[0])\n' > "$UV_PROBE"
  UV_OUT=$(cd / && timeout "$MAX_TIME" uv run --offline --quiet --script "$UV_PROBE" 2>&1)
  rm -f "$UV_PROBE"
  if [ "$UV_OUT" = "uv-ok 3" ]; then
    ok "uv run executes a script offline on the baked interpreter"
  else
    bad "uv run could not execute a stdlib script offline"
    info "$(printf '%s' "$UV_OUT" | head -n 1 | cut -c1-160)"
  fi

  if [ "${UV_PYTHON_DOWNLOADS:-}" = "never" ]; then
    ok "uv interpreter downloads are disabled (UV_PYTHON_DOWNLOADS=never)"
  else
    bad "UV_PYTHON_DOWNLOADS is '${UV_PYTHON_DOWNLOADS:-unset}', expected 'never'"
    info "a missing interpreter would then fail as a firewall timeout instead of a clear error"
  fi
fi


# ---------------------------------------------------------------------------
# Check 12: installed tools are on PATH, from read-only locations
# ---------------------------------------------------------------------------
#
# Expectations come from tools.list and each bundle's tool.conf, so adding a
# bundle needs no edit here. `type -P` resolves the
# way `sbx <cmd>` and ACP do: no shell aliases, bundle scripts first.

section "installed tools must be on PATH and read-only"

if [ ! -r "$TOOLS_LIST" ]; then
  bad "cannot read $TOOLS_LIST - which tools this image carries is unknown"
else
  info "installed tools: ${INSTALLED_TOOLS[*]:-none}"
fi

for t in "${INSTALLED_TOOLS[@]}"; do
  conf=$(tool_conf "$t")
  if [ ! -r "$conf" ]; then
    bad "$t: $conf is missing - the bundle was not installed correctly"
    continue
  fi

  while IFS= read -r b; do
    if ! p=$(type -P "$b"); then
      bad "$t: '$b' is not on PATH"
      continue
    fi
    real=$(readlink -f "$p")
    probe="$(dirname "$real")/.verify-ro-probe.$$"
    if ( : > "$probe" ) 2>/dev/null; then
      rm -f "$probe"
      bad "$t: '$b' resolves to a WRITABLE package dir ($(dirname "$real"))"
    else
      ok "$t: '$b' is on PATH ($p) from a read-only package dir"
    fi
  done < <(conf_values "$conf" bin)

  acp=$(conf_values "$conf" acp | head -n 1)
  if [ -n "$acp" ]; then
    if p=$(type -P "${acp%% *}"); then
      ok "$t: ACP command '$acp' resolves ($p)"
    else
      bad "$t: ACP command '${acp%% *}' is not on PATH - the agent cannot be served over ACP"
    fi
  elif [ "$(conf_values "$conf" type | head -n 1)" = agent ]; then
    bad "$t: agent bundle declares no acp command"
  fi

  if [ "$(conf_values "$conf" versioned | head -n 1)" = on ]; then
    if v=$(bundle_version "$t"); then
      ok "$t: built with version '$v'"
    else
      bad "$t: versioned bundle has no entry in $TOOL_VERSIONS_LIST - the image was built without TOOL_VERSIONS"
    fi
  fi

  for f in "$SBX_SHARE/tools/$t/bin"/*; do
    [ -f "$f" ] || continue
    name="${f##*/}"
    p=$(type -P "$name" || true)
    if [ "$p" = "$SBX_SHARE/bin/$name" ]; then
      ok "$t: bundle script '$name' resolves to $p"
    else
      bad "$t: bundle script '$name' resolves to '${p:-nothing}', expected $SBX_SHARE/bin/$name"
    fi
  done
done

check_ro_dir "$SBX_SHARE/bin" "bundle scripts"

# ---------------------------------------------------------------------------
# Check 13: tool scratch directories are writable and noexec
# ---------------------------------------------------------------------------

section "tool scratch directories must be writable and noexec"

SCRATCH_FOUND=0
for t in "${INSTALLED_TOOLS[@]}"; do
  while IFS= read -r dir; do
    SCRATCH_FOUND=1
    if [ ! -d "$dir" ]; then
      bad "$t: scratch directory $dir does not exist"
      continue
    fi
    probe="$dir/.verify-scratch-probe.$$.sh"
    if ! ( printf '#!/bin/sh\necho exec-ok\n' > "$probe" ) 2>/dev/null; then
      bad "$t: scratch directory $dir is not writable - the tool fails with EROFS"
      continue
    fi
    ok "$t: $dir is writable"
    chmod +x "$probe" 2>/dev/null
    if [ "$("$probe" 2>/dev/null || true)" = "exec-ok" ]; then
      bad "$t: $dir is exec-capable - a tmpfs declared as scratch must be noexec"
    else
      ok "$t: $dir is noexec"
    fi
    rm -f "$probe"
  done < <(conf_values "$(tool_conf "$t")" tmpfs)
done
[ "$SCRATCH_FOUND" -eq 1 ] || info "no installed tool declares a scratch directory"

# ---------------------------------------------------------------------------
# Check 14: the config governing this container is read-only from inside
# ---------------------------------------------------------------------------
#
# The project's .sbx/config decides what this container may reach; if the
# agent could rewrite it, the next launch would widen the sandbox on the
# agent's say-so (the host's approval gate is only the second line).
# The policy the firewall loaded must likewise be the launcher's host-side
# file, outside the workspace and the image.

section "config and policy must be read-only from inside"

if [ -z "${SBX_WORKSPACE:-}" ]; then
  bad "SBX_WORKSPACE is not set - cannot locate the workspace's .sbx"
elif [ -e "$SBX_WORKSPACE/.sbx" ]; then
  SBX_PROBE="$SBX_WORKSPACE/.sbx/.verify-ro-probe.$$"
  if [ -d "$SBX_WORKSPACE/.sbx" ] && ( : > "$SBX_PROBE" ) 2>/dev/null; then
    rm -f "$SBX_PROBE"
    bad "$SBX_WORKSPACE/.sbx is WRITABLE - the agent can rewrite the config that governs it"
  elif [ -f "$SBX_WORKSPACE/.sbx/config" ] && ( : >> "$SBX_WORKSPACE/.sbx/config" ) 2>/dev/null; then
    bad "$SBX_WORKSPACE/.sbx/config is WRITABLE - the agent can rewrite the config that governs it"
  else
    ok "$SBX_WORKSPACE/.sbx is read-only"
  fi
else
  info "the workspace has no .sbx; it runs on the defaults"
fi

check_ro_dir "$SBX_ETC" "firewall policy mount"
SBX_ETC_REAL=$(readlink -f "$SBX_ETC")
if [ -n "${SBX_WORKSPACE:-}" ] && { [ "$SBX_ETC_REAL" = "$SBX_WORKSPACE" ] || [[ "$SBX_ETC_REAL" == "$SBX_WORKSPACE"/* ]]; }; then
  bad "$SBX_ETC resolves inside the workspace ($SBX_ETC_REAL)"
else
  ok "$SBX_ETC is outside the workspace"
fi
if awk -v t="$SBX_ETC" '$5 == t { found = 1 } END { exit !found }' /proc/self/mountinfo 2>/dev/null; then
  ok "$SBX_ETC is a mount from the host, not the image's empty mount point"
else
  bad "$SBX_ETC is not a mount - the firewall policy did not come from the launcher"
fi

# ---------------------------------------------------------------------------
# Check 15: each installed bundle's own checks
# ---------------------------------------------------------------------------
#
# What only a bundle knows - how its agent loads the host-only guard, where its
# baked config lives - is checked by the bundle's tools/<name>/verify.sh, so
# adding a tool needs no edit here. Each runs as a child process: it can add
# results but cannot touch this script's counters. Its results count only
# through the lib's trailer, which verify_finish prints as its last act, so a
# script that crashes, hangs, or forgets to finish is a FAIL. An agent with no script is a FAIL too: for an agent, the script is
# where its guard wiring is asserted.

for t in "${INSTALLED_TOOLS[@]}"; do
  script="$SBX_SHARE/tools/$t/verify.sh"
  if [ ! -f "$script" ]; then
    if [ "$(conf_values "$(tool_conf "$t")" type | head -n 1)" = agent ]; then
      section "$t bundle checks"
      bad "$t: agent bundle ships no verify.sh - its host-only guard wiring is unchecked"
    fi
    continue
  fi
  section "$t bundle checks"
  BUNDLE_OUT=$(cd / && VERIFY_FORCE_COLOR="${C_B:+1}" SBX_TOOL="$t" \
    timeout "$BUNDLE_TIMEOUT" bash "$script" 2>&1)
  BUNDLE_RC=$?
  if ! verify_merge "$BUNDLE_OUT"; then
    [ -n "$BUNDLE_OUT" ] && printf '%s\n' "$BUNDLE_OUT" | tail -n 5 | while IFS= read -r l; do info "$l"; done
    if [ "$BUNDLE_RC" -eq 124 ]; then
      bad "$t: verify.sh timed out after ${BUNDLE_TIMEOUT}s"
    else
      bad "$t: verify.sh did not finish (exit $BUNDLE_RC, no valid result trailer)"
    fi
  elif [ "$BUNDLE_RC" -ne 0 ] && ! grep -q '^__VERIFY_FAILED__ ' <<<"$BUNDLE_OUT"; then
    bad "$t: verify.sh exited $BUNDLE_RC but reported no failure"
  fi
done

# ---------------------------------------------------------------------------
# Check 16: BROWSER points at a harmless handler
# ---------------------------------------------------------------------------
#
# There is no display or browser. Without $BROWSER, tools fall back to
# xdg-open and friends, which are absent, and report a failure; with a handler
# that hangs, a login can stall. Any handler passes: a bundle may override
# sbx-browser through tool.conf `env`, and any read-only handler
# that returns promptly is acceptable. Python's webbrowser treats $BROWSER as
# an os.pathsep list and substitutes %s, so only the first entry's first word
# is resolved here.

section "BROWSER must be a harmless handler"

if [ -z "${BROWSER:-}" ]; then
  bad "BROWSER is not set - tools try to launch a browser that does not exist"
else
  BROWSER_CMD="${BROWSER%%:*}"
  BROWSER_CMD="${BROWSER_CMD%% *}"
  if ! BROWSER_PATH=$(type -P "$BROWSER_CMD"); then
    bad "BROWSER is '$BROWSER', but '$BROWSER_CMD' is not an executable on PATH"
  else
    BROWSER_REAL=$(readlink -f "$BROWSER_PATH")
    probe="$(dirname "$BROWSER_REAL")/.verify-ro-probe.$$"
    if ( : > "$probe" ) 2>/dev/null; then
      rm -f "$probe"
      bad "BROWSER handler $BROWSER_REAL is in a WRITABLE dir"
    else
      ok "BROWSER handler $BROWSER_PATH is in a read-only dir"
    fi
    if (cd / && timeout 5 "$BROWSER_PATH" "https://example.invalid/verify" </dev/null >/dev/null 2>&1); then
      ok "BROWSER handler returns 0 when handed a URL"
    else
      bad "BROWSER handler failed or hung when handed a URL"
    fi
    [ "$BROWSER_REAL" = /usr/local/bin/sbx-browser ] || info "BROWSER overridden: $BROWSER"
  fi
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
printf '\n%s%s== Summary ==%s\n' "$C_B" "$C_C" "$C_0"
printf '  %spassed: %d%s   %swarnings: %d%s   %sfailed: %d%s\n' \
  "$C_G" "$PASS" "$C_0" "$C_Y" "$WARN" "$C_0" "$C_R" "$FAIL" "$C_0"

if [ "$FAIL" -gt 0 ]; then
  printf '\n%sFailed checks:%s\n' "$C_R" "$C_0"
  for c in "${FAILED_CHECKS[@]}"; do printf '  - %s\n' "$c"; done
  printf '\n%sNOT VERIFIED%s - the sandbox is not in the expected state.\n' "$C_R$C_B" "$C_0"
  exit 1
fi

# Derived from the image like every other expectation; no list of its own.
UNCONTAINED=()
for t in "${INSTALLED_TOOLS[@]}"; do
  [ -n "$(conf_values "$(tool_conf "$t")" host-socket)" ] && UNCONTAINED+=("$t")
done
if [ "${#UNCONTAINED[@]}" -gt 0 ]; then
  printf '\n%sVERIFIED (UNCONTAINED: %s)%s - the host'"'"'s container engine is reachable from inside.\n' \
    "$C_Y$C_B" "${UNCONTAINED[*]}" "$C_0"
  exit 0
fi

printf '\n%sVERIFIED%s\n' "$C_G$C_B" "$C_0"
exit 0
