#!/bin/bash
#
# install-root.sh (go) - the Go toolchain pinned by GO_VERSION and gopls,
# into /usr/local/share/sbx/go. Runs as root at image build (install phase),
# from the bundle directory.
#
# Guarantees:
#   - the toolchain is exactly GO_VERSION: the official go.dev archive for
#     this architecture, checked against the sha256 go.dev publishes for it;
#     an unknown version, a mismatch, or an unsupported architecture fails
#     the build;
#   - gopls is built with that toolchain and fails the build unless it runs;
#   - the build-time GOPATH and GOCACHE are removed, so the image carries
#     only GOROOT (root/) and the gopls binary (bin/).
#
# Layout:
#   /usr/local/share/sbx/go/root    GOROOT; bin/ wrappers exec root/bin/go, gofmt
#   /usr/local/share/sbx/go/bin     gopls

set -euo pipefail

GO_VERSION=1.27.4

GO_DIR=/usr/local/share/sbx/go

die() { printf 'install-root.sh (go): %s\n' "$*" >&2; exit 1; }

arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64|arm64) ;;
  *) die "unsupported architecture '$arch'" ;;
esac

read -r file sum < <(
  curl -fsSL 'https://go.dev/dl/?mode=json&include=all' |
  jq -r --arg v "go$GO_VERSION" --arg a "$arch" '
    .[] | select(.version == $v) | .files[]
    | select(.os == "linux" and .arch == $a and .kind == "archive")
    | "\(.filename) \(.sha256)"'
) || true
[ -n "${file:-}" ] && [ -n "${sum:-}" ] || die "no go$GO_VERSION linux-$arch archive in the go.dev release list"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL -o "$work/$file" "https://go.dev/dl/$file"
printf '%s  %s\n' "$sum" "$work/$file" | sha256sum -c --quiet - || die "$file: sha256 mismatch"

rm -rf "$GO_DIR"
install -d -m 0755 "$GO_DIR/root" "$GO_DIR/bin"
tar -xzf "$work/$file" -C "$GO_DIR/root" --strip-components=1

GOPATH="$work/gopath" GOCACHE="$work/cache" GOBIN="$GO_DIR/bin" \
  GOTOOLCHAIN=local GOFLAGS=-trimpath CGO_ENABLED=0 \
  "$GO_DIR/root/bin/go" install golang.org/x/tools/gopls@latest

[ "$("$GO_DIR/root/bin/go" env GOVERSION)" = "go$GO_VERSION" ] || die "installed toolchain is not go$GO_VERSION"
"$GO_DIR/bin/gopls" version || die "gopls was built but does not run"
