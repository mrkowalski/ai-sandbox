#!/bin/bash
#
# install.sh (codex) - the Codex CLI and its ACP adapter, into the npm prefix.
# Runs as node at image build.
#
# SBX_TOOL_VERSION (set by install-tools.sh from the config's `version` line,
# `latest` by default) selects the @openai/codex release. Its native binary
# comes from a platform package that npm installs as an optional dependency;
# a pinned release that npm cannot install, that installs as anything else, or
# whose binary does not report it, fails the build.
#
# The ACP adapter is always latest. It depends on its own @openai/codex and
# runs it unless CODEX_PATH is set (tool.conf sets it to the binary above).
# That copy's platform packages (its native binaries) are removed after the
# install (npm installs them even with --omit=optional), so a lost CODEX_PATH
# makes the adapter fail rather than run another release.

set -euo pipefail

ver="${SBX_TOOL_VERSION:?install.sh (codex): SBX_TOOL_VERSION is not set}"

npm install -g "@openai/codex@$ver"

prefix="$(npm prefix -g)"
pkg="$(npm root -g)/@openai/codex"
want="$(node -p "require('$pkg/package.json').version")"
if [ "$ver" != latest ] && [ "$want" != "$ver" ]; then
  printf 'install.sh (codex): requested %s, npm installed %s\n' "$ver" "$want" >&2
  exit 1
fi
# A throwaway CODEX_HOME: the build must not leave state in the image.
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
got="$(CODEX_HOME="$home" "$prefix/bin/codex" --version 2>/dev/null)" || got="exit $?: $got"
if [ "$got" != "codex-cli $want" ]; then
  printf 'install.sh (codex): bin/codex is not the native %s binary: %s\n' "$want" "$got" >&2
  exit 1
fi

npm install -g @agentclientprotocol/codex-acp@latest

acp="$(npm root -g)/@agentclientprotocol/codex-acp"
nested="$acp/node_modules/@openai"
[ -f "$nested/codex/bin/codex.js" ] || {
  printf 'install.sh (codex): %s has no bundled @openai/codex; the layout changed, check how it finds codex\n' "$acp" >&2
  exit 1
}
rm -rf "$nested"/codex-*
if CODEX_HOME="$home" node "$nested/codex/bin/codex.js" --version >/dev/null 2>&1; then
  printf 'install.sh (codex): the ACP adapter'"'"'s bundled codex still runs after removing its binaries\n' >&2
  exit 1
fi
