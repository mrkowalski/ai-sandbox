#!/bin/bash
#
# configure.sh (tmux) - /etc/tmux.conf (the bundle's tmux.conf, then
# transcript.conf) and the transcript hook script. On the read-only rootfs, so
# nothing inside the container can change them. Runs as root at image build
# (config phase), from the bundle directory.

set -euo pipefail

install -d -m 0755 /etc/sbx/tmux
install -m 0755 transcript.sh /etc/sbx/tmux/transcript.sh
{
  printf '# Generated at image build from the sbx tmux bundle; edit\n'
  printf '# .devcontainer/tools/tmux/tmux.conf instead.\n\n'
  cat tmux.conf
  printf '\n'
  cat transcript.conf
} > /etc/tmux.conf
chmod 0644 /etc/tmux.conf
