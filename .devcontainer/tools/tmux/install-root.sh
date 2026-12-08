#!/bin/bash
#
# install-root.sh (tmux) - tmux from Debian. Runs as root at image build
# (install phase), from the bundle directory.
#
# Guarantees: /usr/bin/tmux exists and runs, or the build fails.

set -euo pipefail

apt-get update
apt-get install -y --no-install-recommends tmux
apt-get clean
rm -rf /var/lib/apt/lists/*

/usr/bin/tmux -V
