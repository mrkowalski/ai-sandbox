#!/bin/bash
#
# install.sh (claude-byo-spike) - Claude Code and its ACP server, into the npm prefix;
# a copy of the `claude-byo` bundle's install.sh, keep the two in step.
# Runs as node at image build.
#
# claude-code's bin/claude.exe is a placeholder stub; its postinstall
# (install.cjs) links the platform's native binary, already installed as an
# optional dependency, over it. Newer npm gates install scripts behind
# allowScripts, and install.cjs exits 0 leaving the stub when the native
# package is missing. So the postinstall is run here explicitly, and the build
# fails unless `claude --version` reports the installed package version.
#
# SBX_TOOL_VERSION (set by install-tools.sh from the config's `version` line,
# `latest` by default) selects the Claude Code release. A pinned release that
# npm cannot install, or that installs as anything else, fails the build. The
# ACP adapter is always latest.

set -euo pipefail

ver="${SBX_TOOL_VERSION:?install.sh (claude-byo-spike): SBX_TOOL_VERSION is not set}"

npm install -g --ignore-scripts "@anthropic-ai/claude-code@$ver"

pkg="$(npm root -g)/@anthropic-ai/claude-code"
(cd "$pkg" && node ./install.cjs)

want="$(node -p "require('$pkg/package.json').version")"
if [ "$ver" != latest ] && [ "$want" != "$ver" ]; then
  printf 'install.sh (claude-byo-spike): requested %s, npm installed %s\n' "$ver" "$want" >&2
  exit 1
fi
got="$("$pkg/bin/claude.exe" --version 2>&1)" || got="exit $?: $got"
if [ "$got" != "$want (Claude Code)" ]; then
  printf 'install.sh (claude-byo-spike): bin/claude.exe is not the native %s binary: %s\n' "$want" "$got" >&2
  exit 1
fi

npm install -g @agentclientprotocol/claude-agent-acp@latest
