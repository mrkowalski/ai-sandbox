#!/bin/bash
#
# verify.sh (go) - bundle check run by the base verify.sh (check 15), as node,
# in a child process. Asserts that go and gopls run from the baked GOROOT,
# that toolchain downloads are off, that the Go state directories are
# writable, and that `go run` builds and executes a program offline (which
# needs GOTMPDIR to be exec-capable).
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

GO_DIR=/usr/local/share/sbx/go

if v=$(go version 2>&1); then
  ok "go: $v"
else
  bad "go: 'go version' failed"
  info "$(head -n 1 <<<"$v")"
fi

goroot=$(go env GOROOT 2>/dev/null)
if [ "$goroot" = "$GO_DIR/root" ]; then
  ok "go: GOROOT is $goroot"
else
  bad "go: GOROOT is '${goroot:-unknown}', expected $GO_DIR/root"
fi

toolchain=$(go env GOTOOLCHAIN 2>/dev/null)
if [ "$toolchain" = local ]; then
  ok "go: GOTOOLCHAIN=local - no toolchain downloads"
else
  bad "go: GOTOOLCHAIN is '${toolchain:-unknown}', expected local - a go.mod could make go download and execute a toolchain"
fi

if v=$(gopls version 2>&1); then
  ok "go: $(head -n 1 <<<"$v")"
else
  bad "go: 'gopls version' failed"
  info "$(head -n 1 <<<"$v")"
fi

for dir in "$(go env GOPATH 2>/dev/null)" "$(go env GOCACHE 2>/dev/null)" /home/node/.cache/gopls; do
  probe="$dir/.verify-go-probe.$$"
  if [ -n "$dir" ] && ( : > "$probe" ) 2>/dev/null; then
    rm -f "$probe"
    ok "go: $dir is writable"
  else
    bad "go: '${dir:-<unset>}' is not writable - go or gopls fails with EROFS"
  fi
done

# The source may sit on the noexec /tmp; only GOTMPDIR, where go links and
# runs the binary, has to be exec-capable. GOPROXY=off keeps it offline.
src=$(mktemp -d)
printf 'module sbxverify\n\ngo 1.21\n' > "$src/go.mod"
printf 'package main\n\nfunc main() { println("go-run-ok") }\n' > "$src/main.go"
out=$(cd "$src" && GOPROXY=off GOFLAGS= timeout 40 go run . 2>&1)
rc=$?
rm -rf "$src"
if [ "$rc" -eq 0 ] && grep -qx 'go-run-ok' <<<"$out"; then
  ok "go: 'go run' builds and executes offline (GOTMPDIR $(go env GOTMPDIR 2>/dev/null))"
else
  bad "go: 'go run' failed (exit $rc) - 126 means GOTMPDIR is noexec"
  [ -n "$out" ] && info "$(tail -n 1 <<<"$out")"
fi

verify_finish
