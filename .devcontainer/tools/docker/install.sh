#!/bin/bash
#
# install.sh (docker) - nothing to do as node. Runs as node at image build.
#
# The CLI and its compose and buildx plugins are Debian packages from Docker's apt repository,
# installed by install-root.sh. install-tools.sh requires this file to exist.

set -euo pipefail
