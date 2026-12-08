#!/bin/bash
#
# ca-link.sh (mitmproxy) - points the CA files in ~/.mitmproxy (the bundle's
# volume, mitmproxy's confdir) at the CA baked into /etc/sbx/mitmproxy, the
# one the system trust store holds. The bin/ wrappers run it before every
# start.
#
# Guarantees:
#   - every baked mitmproxy-* file has a symlink of the same name in
#     ~/.mitmproxy pointing at it, so mitmproxy never generates a CA of its own
#     there;
#   - a CA already in the volume (from an earlier image, or a run outside the
#     wrappers) is replaced, so after a rebuild the CA in use is the trusted
#     one;
#   - everything else in the volume (command_history, wireguard.conf,
#     config.yaml) is left alone.
#
# Invocation: bash /usr/local/share/sbx/tools/mitmproxy/ca-link.sh

set -euo pipefail

CA_DIR=/etc/sbx/mitmproxy
CONF=/home/node/.mitmproxy

die() { printf 'mitmproxy (sbx): %s\n' "$*" >&2; exit 1; }

compgen -G "$CA_DIR/mitmproxy-*" >/dev/null || die "no baked CA in $CA_DIR - the image was not built with the mitmproxy bundle's configure.sh"
[ -d "$CONF" ] && [ -w "$CONF" ] || die "$CONF is not a writable directory - the bundle's volume is not mounted"

for f in "$CA_DIR"/mitmproxy-*; do
  link="$CONF/${f##*/}"
  [ "$(readlink "$link" 2>/dev/null)" = "$f" ] && continue
  ln -sfn "$f" "$link" || die "cannot link $link to $f"
done
