#!/bin/bash
#
# install-root.sh (opencode2) - ripgrep. Runs as root at image build (install
# phase), from the bundle directory.
#
# opencode downloads rg from github.com unless one is on PATH, and github.com
# is not whitelisted.

set -euo pipefail

apt-get update
apt-get install -y --no-install-recommends ripgrep
apt-get clean
rm -rf /var/lib/apt/lists/*
