#!/bin/bash
#
# install-root.sh (antigravity) - the Antigravity CLI binary selected by
# SBX_TOOL_VERSION, into /usr/local/share/sbx/antigravity. Runs as root at
# image build (install phase), from the bundle directory.
#
# Upstream's install.sh is not used: it always installs the newest release,
# into ~/.local/bin, and verifies nothing. Google's auto-updater manifest
# (one per platform) names the current release, its tarball and its sha512,
# but only for the current release; tarball paths carry a build id, so an
# older release cannot be derived from its version number.
#
# Guarantees:
#   - `latest`: the release the manifest names, checked against the manifest's
#     sha512;
#   - a pin: a PINS row for that release and architecture, checked against the
#     row's sha512; without a row, the pin installs only while it is the
#     manifest's current release. Any other pin fails the build, naming the
#     current release and the row to add;
#   - a sha512 mismatch, a missing manifest field, an unsupported architecture,
#     or a binary whose `--version` does not report the selected release fails
#     the build.
#
# Layout:
#   /usr/local/share/sbx/antigravity/antigravity   the binary; bin/agy execs it

set -euo pipefail

ver="${SBX_TOOL_VERSION:?install-root.sh (antigravity): SBX_TOOL_VERSION is not set}"

AGY_DIR=/usr/local/share/sbx/antigravity
MANIFEST_BASE=https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests

# Releases installable after they stop being current. One row per release and
# architecture: "<version> <amd64|arm64> <tarball url> <sha512>". Take url and
# sha512 from the manifest while the release is current, or compute the sha512
# from the tarball itself; never from a third party.
PINS=(
)

die() { printf 'install-root.sh (antigravity): %s\n' "$*" >&2; exit 1; }

arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64|arm64) ;;
  *) die "unsupported architecture '$arch'" ;;
esac

url= sum=
if [ "$ver" != latest ]; then
  for row in "${PINS[@]}"; do
    read -r p_ver p_arch p_url p_sum <<<"$row"
    if [ "$p_ver" = "$ver" ] && [ "$p_arch" = "$arch" ]; then
      url="$p_url" sum="$p_sum"
      break
    fi
  done
fi

if [ -z "$url" ]; then
  manifest="$(curl -fsSL "$MANIFEST_BASE/linux_$arch.json")" || die "cannot fetch $MANIFEST_BASE/linux_$arch.json"
  read -r m_ver m_url m_sum < <(
    jq -r '[.version, .url, .sha512] | map(. // "" | tostring) | join(" ")' <<<"$manifest"
  ) || true
  if [ -z "${m_ver:-}" ] || [ -z "${m_url:-}" ] || [ -z "${m_sum:-}" ]; then
    die "manifest lacks version, url or sha512; it reads: $(head -c 600 <<<"$manifest")"
  fi
  if [ "$ver" != latest ] && [ "$ver" != "$m_ver" ]; then
    die "release $ver is not the current one ($m_ver) and has no PINS row for $arch; add \"$ver $arch <tarball url> <sha512>\" to PINS, or pin $m_ver"
  fi
  ver="$m_ver" url="$m_url" sum="$m_sum"
fi

[[ "$url" == https://* ]] || die "tarball url is not https: $url"
[[ "$sum" =~ ^[0-9a-f]{128}$ ]] || die "not a sha512 for release $ver: $sum"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL -o "$work/agy.tar.gz" "$url"
printf '%s  %s\n' "$sum" "$work/agy.tar.gz" | sha512sum -c --quiet - || die "$url: sha512 mismatch"

mkdir "$work/x"
tar -xzf "$work/agy.tar.gz" -C "$work/x"
bin="$(find "$work/x" -type f -name antigravity | head -n 1)"
[ -n "$bin" ] || die "no 'antigravity' binary in $url"

rm -rf "$AGY_DIR"
install -d -m 0755 "$AGY_DIR"
install -m 0755 "$bin" "$AGY_DIR/antigravity"

# A throwaway HOME: the binary must not leave state in /root, and with the
# updater off it must not try to replace itself.
got="$(HOME="$work" AGY_CLI_DISABLE_AUTO_UPDATE=true timeout 30 "$AGY_DIR/antigravity" --version 2>&1)" \
  || die "'antigravity --version' failed: $got"
grep -qFw -- "$ver" <<<"$got" || die "installed binary reports '$got', expected release $ver"
printf 'install-root.sh (antigravity): installed %s for %s\n' "$ver" "$arch"
