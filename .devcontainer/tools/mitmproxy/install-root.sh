#!/bin/bash
#
# install-root.sh (mitmproxy) - the latest mitmproxy from PyPI, as a uv tool on
# the image's baked Python, into /usr/local/share/sbx/mitmproxy. Runs as root
# at image build (install phase), from the bundle directory.
#
# Guarantees:
#   - mitmproxy, mitmdump and mitmweb exist and run, or the build fails;
#   - the build-time uv cache is removed, so the image carries only the tool
#     environment (tools/) and its entry points (bin/). The environment holds
#     copies of the packages (UV_LINK_MODE=copy from the Dockerfile), not
#     links into the deleted cache.
#
# Layout:
#   /usr/local/share/sbx/mitmproxy/tools/mitmproxy  the tool's venv
#   /usr/local/share/sbx/mitmproxy/bin              mitmproxy, mitmdump, mitmweb

set -euo pipefail

MITM_DIR=/usr/local/share/sbx/mitmproxy

die() { printf 'install-root.sh (mitmproxy): %s\n' "$*" >&2; exit 1; }

# Not the image's UV_CACHE_DIR: that is node's volume mount point, and root's
# files would be left in it.
cache="$(mktemp -d)"
trap 'rm -rf "$cache"' EXIT

rm -rf "$MITM_DIR"
install -d -m 0755 "$MITM_DIR"
UV_CACHE_DIR="$cache" UV_TOOL_DIR="$MITM_DIR/tools" UV_TOOL_BIN_DIR="$MITM_DIR/bin" \
  uv tool install mitmproxy

for b in mitmproxy mitmdump mitmweb; do
  [ -x "$MITM_DIR/bin/$b" ] || die "uv installed no $MITM_DIR/bin/$b"
done
"$MITM_DIR/bin/mitmdump" --version || die "mitmdump was installed but does not run"
