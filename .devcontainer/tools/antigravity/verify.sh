#!/bin/bash
#
# verify.sh (antigravity) - bundle check run by the base verify.sh (check 15),
# as node, in a child process. Asserts that agy runs the baked binary through
# the wrapper that installs the sandbox policy as its global rules, that the
# binary cannot be replaced from inside, that self-update is off, that its
# state volume is writable, and that the installed release is the one a
# `version` pin asked for.
#
# No `set -e`: every check runs and reports, whatever an earlier one found.

set -uo pipefail
. /usr/local/lib/sbx/verify-lib.sh

AGY_BIN=/usr/local/share/sbx/antigravity/antigravity
AGY_WRAPPER=/usr/local/share/sbx/bin/agy
AGY_STATE=/home/node/.gemini

if [ "$(command -v agy)" = "$AGY_WRAPPER" ] && grep -qF "$HOST_ONLY_POLICY" "$AGY_WRAPPER" && grep -qF "$AGY_BIN" "$AGY_WRAPPER"; then
  ok "antigravity: agy is $AGY_WRAPPER, which installs the sandbox policy and runs $AGY_BIN"
else
  bad "antigravity: agy resolves to '$(command -v agy)', not a wrapper that installs $HOST_ONLY_POLICY and runs $AGY_BIN"
fi

if [ -x "$AGY_BIN" ] && [ ! -w "$AGY_BIN" ] && [ ! -w "${AGY_BIN%/*}" ]; then
  ok "antigravity: $AGY_BIN is executable and not writable - it cannot replace itself"
else
  bad "antigravity: $AGY_BIN is missing or writable"
fi

if [ "${AGY_CLI_DISABLE_AUTO_UPDATE:-}" = true ]; then
  ok "antigravity: AGY_CLI_DISABLE_AUTO_UPDATE=true"
else
  bad "antigravity: AGY_CLI_DISABLE_AUTO_UPDATE is '${AGY_CLI_DISABLE_AUTO_UPDATE:-unset}', expected true"
fi

probe="$AGY_STATE/.verify-agy-probe.$$"
if ( : > "$probe" ) 2>/dev/null; then
  rm -f "$probe"
  ok "antigravity: $AGY_STATE is writable"
else
  bad "antigravity: $AGY_STATE is not writable - agy cannot keep sign-in or settings, and the wrapper cannot install the policy"
fi

# The binary directly: the wrapper would rewrite GEMINI.md, which is not this
# check's business. Its release is the first dotted version in the output.
out=$(HOME=/home/node timeout 20 "$AGY_BIN" --version 2>&1)
installed=$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+[0-9A-Za-z.+-]*' <<<"$out" | head -n 1)
if ! want=$(bundle_version antigravity); then
  bad "antigravity: no version entry in $TOOL_VERSIONS_LIST - cannot tell what was requested"
elif [ -z "$installed" ]; then
  bad "antigravity: '$AGY_BIN --version' printed no release"
  [ -n "$out" ] && info "$(head -n 1 <<<"$out")"
elif [ "$want" = latest ]; then
  ok "antigravity: installed release $installed (unpinned; latest when the image was built)"
elif [ "$installed" = "$want" ]; then
  ok "antigravity: installed release $installed matches the pin"
else
  bad "antigravity: installed release $installed, but the config pins $want"
fi

verify_finish
