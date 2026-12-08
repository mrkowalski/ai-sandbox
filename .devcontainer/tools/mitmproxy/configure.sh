#!/bin/bash
#
# configure.sh (mitmproxy) - generates the mitmproxy CA into /etc/sbx/mitmproxy
# and adds its certificate to the system trust store. It is the build-time
# equivalent of running mitmproxy once and then:
#
#   cp ~/.mitmproxy/mitmproxy-ca-cert.pem /usr/local/share/ca-certificates/mitmproxy.crt
#   update-ca-certificates
#
# Runs as root at image build (config phase), from the bundle directory.
#
# Guarantees:
#   - /etc/sbx/mitmproxy holds a new CA (mitmproxy's own generator, so its
#     file names and format are what mitmproxy loads), on the read-only rootfs;
#   - its files are readable by node, the private key included: mitmproxy
#     runs as node and signs with it;
#   - /etc/ssl/certs/ca-certificates.crt verifies the CA certificate, or the
#     build fails.

set -euo pipefail

PY=/usr/local/share/sbx/mitmproxy/tools/mitmproxy/bin/python
CA_DIR=/etc/sbx/mitmproxy
SYSTEM_CRT=/usr/local/share/ca-certificates/mitmproxy.crt
SYSTEM_BUNDLE=/etc/ssl/certs/ca-certificates.crt

die() { printf 'configure.sh (mitmproxy): %s\n' "$*" >&2; exit 1; }

[ -x "$PY" ] || die "$PY is missing - install-root.sh did not run"

rm -rf "$CA_DIR"
install -d -m 0755 "$CA_DIR"
# 2048 is mitmproxy's default key_size. -I so nothing in the cwd is imported.
"$PY" -I -c 'import sys; from mitmproxy.certs import CertStore; CertStore.from_store(sys.argv[1], "mitmproxy", 2048)' "$CA_DIR"
for f in mitmproxy-ca.pem mitmproxy-ca-cert.pem mitmproxy-dhparam.pem; do
  [ -s "$CA_DIR/$f" ] || die "mitmproxy did not generate $CA_DIR/$f"
done
chmod 0644 "$CA_DIR"/*

install -m 0644 "$CA_DIR/mitmproxy-ca-cert.pem" "$SYSTEM_CRT"
update-ca-certificates
openssl verify -CAfile "$SYSTEM_BUNDLE" "$CA_DIR/mitmproxy-ca-cert.pem" \
  || die "$SYSTEM_BUNDLE does not verify the mitmproxy CA after update-ca-certificates"
