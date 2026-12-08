#!/bin/bash
#
# install.sh (mitmproxy) - nothing to do as node. Runs as node at image build.
#
# mitmproxy is installed by install-root.sh: its directory,
# /usr/local/share/sbx/mitmproxy, sits under /usr/local/share/sbx, which is
# owned by root when this step runs. install-tools.sh requires this file to
# exist.

set -euo pipefail
