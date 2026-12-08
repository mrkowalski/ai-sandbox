#!/bin/bash
#
# verify.sh (mitmproxy) - bundle check run by the base verify.sh (check 15),
# as node, in a child process. Asserts that the baked CA is read-only and in
# the system trust store, that ~/.mitmproxy is writable, and, offline on
# loopback, that mitmdump (through its wrapper) intercepts TLS with a
# certificate curl accepts using only the system store.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

CA_DIR=/etc/sbx/mitmproxy
CA_CERT="$CA_DIR/mitmproxy-ca-cert.pem"
CONF=/home/node/.mitmproxy
SYSTEM_CRT=/usr/local/share/ca-certificates/mitmproxy.crt
SYSTEM_BUNDLE=/etc/ssl/certs/ca-certificates.crt

if v=$(mitmdump --version 2>&1); then
  ok "mitmproxy: $(head -n 1 <<<"$v")"
else
  bad "mitmproxy: 'mitmdump --version' failed"
  info "$(head -n 1 <<<"$v")"
fi

if [ -r "$CA_DIR/mitmproxy-ca.pem" ] && [ -r "$CA_CERT" ] && [ ! -w "$CA_DIR" ] && [ ! -w "$CA_CERT" ]; then
  ok "mitmproxy: CA baked read-only in $CA_DIR, key readable by node"
else
  bad "mitmproxy: CA in $CA_DIR is missing, unreadable, or writable"
fi

if cmp -s "$CA_CERT" "$SYSTEM_CRT" && openssl verify -CAfile "$SYSTEM_BUNDLE" "$CA_CERT" >/dev/null 2>&1; then
  ok "mitmproxy: CA is $SYSTEM_CRT and in $SYSTEM_BUNDLE"
else
  bad "mitmproxy: the baked CA is not the one in the system trust store - intercepted TLS would be rejected"
fi

probe="$CONF/.verify-mitmproxy-probe.$$"
if ( : > "$probe" ) 2>/dev/null; then
  rm -f "$probe"
  ok "mitmproxy: $CONF is writable"
else
  bad "mitmproxy: $CONF is not writable - mitmproxy fails with EROFS"
fi

# End to end, loopback only: mitmdump in reverse mode, with TLS to the client,
# in front of a local HTTP server. curl gets no --cacert, so it succeeds only
# if mitmproxy signs with the baked CA and the system store trusts it.
scratch=$(mktemp -d)
read -r up_port mitm_port < <(python3 -I -c '
import socket
s = [socket.socket() for _ in range(2)]
for x in s: x.bind(("127.0.0.1", 0))
print(*(x.getsockname()[1] for x in s))')
printf 'sbx-mitmproxy-probe\n' > "$scratch/index.html"
python3 -I -m http.server "$up_port" --bind 127.0.0.1 --directory "$scratch" >/dev/null 2>&1 &
up_pid=$!
mitmdump --mode "reverse:http://127.0.0.1:$up_port" --listen-host 127.0.0.1 -p "$mitm_port" >"$scratch/mitm.log" 2>&1 &
mitm_pid=$!

for _ in $(seq 1 75); do
  (exec 3<>"/dev/tcp/127.0.0.1/$mitm_port") 2>/dev/null \
    && (exec 3<>"/dev/tcp/127.0.0.1/$up_port") 2>/dev/null && break
  sleep 0.2
done
out=$(curl -sS --max-time 10 "https://localhost:$mitm_port/index.html" 2>&1)
if [ "$out" = sbx-mitmproxy-probe ]; then
  ok "mitmproxy: intercepted TLS on loopback is trusted through the system store"
else
  bad "mitmproxy: curl through mitmdump failed - its certificate is not trusted or it did not start"
  info "$(tail -n 1 <<<"$out")"
  [ -s "$scratch/mitm.log" ] && info "$(tail -n 1 "$scratch/mitm.log")"
fi
kill "$mitm_pid" "$up_pid" 2>/dev/null
wait "$mitm_pid" "$up_pid" 2>/dev/null

linked=1
for f in "$CA_DIR"/mitmproxy-*; do
  if [ "$(readlink "$CONF/${f##*/}" 2>/dev/null)" != "$f" ]; then
    bad "mitmproxy: $CONF/${f##*/} does not link to $f - mitmproxy would sign with an untrusted CA"
    linked=0
  fi
done
if [ "$linked" -eq 1 ]; then ok "mitmproxy: $CONF links to the baked CA files"; fi

rm -rf "$scratch"
verify_finish
