#!/bin/bash
#
# install.sh (go) - nothing to do as node. Runs as node at image build.
#
# The toolchain and gopls are installed by install-root.sh: their directory,
# /usr/local/share/sbx/go, sits under /usr/local/share/sbx, which is owned by
# root when this step runs. install-tools.sh requires this file to exist.

set -euo pipefail
