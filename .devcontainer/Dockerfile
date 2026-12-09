ARG UV_VERSION=0.13.9
ARG BASE_IMAGE=node:26-trixie-slim

# Named stage so the version can come from an ARG; COPY --from cannot expand one.
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

# The bundles' install-phase scripts only. The final stage copies /out, and
# BuildKit keys that copy on content, so an edit to any other bundle file
# reruns this cheap stage but leaves the tool install layers cached.
FROM ${BASE_IMAGE} AS tool-install-files
COPY tools/ /src/
RUN set -e; cd /src; mkdir /out; \
    for f in */install.sh */install-root.sh; do \
      if [ -f "$f" ]; then install -D -m 0644 "$f" "/out/$f"; fi; \
    done

FROM ${BASE_IMAGE}

ARG PYTHON_VERSION=3.14

RUN apt-get update && apt-get install -y --no-install-recommends \
  less \
  make \
  git \
  procps \
  sudo \
  fzf \
  unzip \
  gnupg2 \
  gh \
  iptables \
  ipset \
  iproute2 \
  dnsutils \
  aggregate \
  jq \
  nano \
  vim \
  wget \
  curl \
  ca-certificates \
  && update-ca-certificates && apt-get clean && rm -rf /var/lib/apt/lists/*

RUN npm install -g npm@latest && npm cache clean --force

# Ensure default node user has access to /usr/local/share. The npm prefix's bin
# and node_modules exist even when no bundle installs into them, so the PATH
# snapshot and verify.sh see the same layout with or without tools.
RUN mkdir -p /usr/local/share/npm-global/bin /usr/local/share/npm-global/lib/node_modules && \
  chown -R node:node /usr/local/share

ARG USERNAME=node

# In-memory history only: the rootfs is read-only, so writing ~/.bash_history
# would fail on every shell exit.
RUN echo 'unset HISTFILE' >> /home/$USERNAME/.bashrc \
  && chown $USERNAME:$USERNAME /home/$USERNAME/.bashrc

# Set `DEVCONTAINER` environment variable to help with orientation
ENV DEVCONTAINER=true

# /workspace gets overriden by the devcontainer. ~/.npm is a volume mount point;
# pre-created so the first mount inherits node's ownership.
RUN mkdir -p /workspace /home/node/.npm && \
  chown -R node:node /workspace /home/node/.npm

WORKDIR /workspace

USER node

# Install global packages. Bundle scripts (/usr/local/share/sbx/bin) come first
# on PATH so a bundle wrapper wins over the binary it wraps.
ENV NPM_CONFIG_PREFIX=/usr/local/share/npm-global
ENV PATH=/usr/local/share/sbx/bin:$PATH:/usr/local/share/npm-global/bin

ENV EDITOR=vim
ENV VISUAL=vim

# No display and no browser: tools that open a URL (logins, docs links) run
# this instead, which prints the URL for the user to open on the host.
ENV BROWSER=/usr/local/bin/sbx-browser

USER root

# uv and a uv-managed Python, baked into the read-only rootfs. Interpreter
# downloads come from GitHub, which the firewall blocks, so runtime downloads
# are switched off (ENV below): a missing version then fails at once with a
# plain "no interpreter" error. The cache is a volume
# (devcontainer.json); the directory is pre-created so the first mount
# inherits node's ownership. UV_LINK_MODE=copy because a project .venv sits on
# the workspace bind mount, a different filesystem from the cache, where
# hardlinking fails with a warning on every install.
COPY --from=uv /uv /uvx /usr/local/bin/
ENV UV_PYTHON_INSTALL_DIR=/usr/local/share/uv/python \
    UV_PYTHON_BIN_DIR=/usr/local/bin
RUN UV_CACHE_DIR=/root/.cache/uv-build uv python install "$PYTHON_VERSION" && \
    ln -sf "$(uv python find "$PYTHON_VERSION")" /usr/local/bin/python3 && \
    ln -sf python3 /usr/local/bin/python && \
    rm -rf /root/.cache/uv-build && \
    chmod -R a+rX /usr/local/share/uv && \
    mkdir -p /home/node/.cache/uv && \
    chown -R node:node /home/node/.cache
ENV UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON_PREFERENCE=only-managed \
    UV_CACHE_DIR=/home/node/.cache/uv \
    UV_LINK_MODE=copy

# Interactive shells (`sbx bash`) load each installed bundle's shell.sh.
# Appended after Debian's non-interactive early return, so `sbx <cmd>` and ACP
# never see these; bundle wrappers in bin/ are what applies there.
RUN printf '%s\n' \
      '' \
      '# sbx tool bundles' \
      'if [ -r /usr/local/share/sbx/tools.list ]; then' \
      '  while IFS= read -r _sbx_tool; do' \
      '    if [ -r "/usr/local/share/sbx/tools/$_sbx_tool/shell.sh" ]; then' \
      '      . "/usr/local/share/sbx/tools/$_sbx_tool/shell.sh"' \
      '    fi' \
      '  done < /usr/local/share/sbx/tools.list' \
      '  unset _sbx_tool' \
      'fi' >> /etc/bash.bashrc

# Layers below run in order of how rarely their inputs change, so an edit
# rebuilds only what follows it: bundle install phase (slow: npm, downloads,
# packages), then the base sandbox scripts, then bundle config. Every layer
# above TOOLS is shared by every tool combination. See install-tools.sh for
# what a bundle may install and what fails the build.
#
# Install phase: sees only each bundle's install.sh and install-root.sh, so
# editing a bundle's settings, hooks or bin/ does not reinstall the tools.
ARG TOOLS=
# "<tool>=<version> ..." for the enabled bundles that declare `versioned = on`;
# install-tools.sh hands each its own as SBX_TOOL_VERSION. A changed pin
# reinstalls from here down.
ARG TOOL_VERSIONS=
COPY install-tools.sh /usr/local/share/sbx/install-tools.sh
COPY --from=tool-install-files /out/ /usr/local/share/sbx/tools/
USER node
# npm's cache is a BuildKit cache mount, so downloaded tarballs stay out of the
# layer and survive --no-cache. The image's /home/node/.npm stays the empty
# mount point for the runtime volume.
RUN --mount=type=cache,target=/home/node/.npm,uid=1000,gid=1000 \
    bash /usr/local/share/sbx/install-tools.sh install-user $TOOLS
USER root
RUN bash /usr/local/share/sbx/install-tools.sh install-root $TOOLS

COPY sbx-browser /usr/local/bin/
COPY init-firewall.sh /usr/local/bin/
COPY entrypoint.sh /usr/local/bin/
COPY verify.sh /usr/local/bin/
COPY verify-lib.sh /usr/local/lib/sbx/verify-lib.sh
COPY host-only-check /usr/local/bin/
COPY host-only-commands.txt /usr/local/etc/

# The agent-neutral sandbox policy, on the read-only rootfs and outside the
# workspace. Each agent bundle points its agent at it (or copies it where the
# agent looks), so no project can switch it off.
COPY sandbox-policy.md /etc/sbx/sandbox-policy.md

# Login shells reset PATH in /etc/profile, so the ENV PATH above is restated.
#
# /usr/local/etc/sbx is an empty mount point: the image carries no whitelist.
# The launcher binds the host-resolved policy (allowed-domains.txt,
# firewall.conf) over it read-only; a launch without that bind aborts firewall
# installation on the unreadable whitelist, and the container stops.
RUN echo 'export PATH="/usr/local/share/sbx/bin:$PATH:/usr/local/share/npm-global/bin"' \
      > /etc/profile.d/npm-global-path.sh && \
    chmod 0644 /etc/profile.d/npm-global-path.sh && \
    chmod 0644 /usr/local/etc/host-only-commands.txt && \
    chmod 0644 /etc/sbx/sandbox-policy.md && \
    mkdir -p /usr/local/etc/sbx && \
    chmod +x /usr/local/bin/host-only-check && \
    chmod +x /usr/local/bin/sbx-browser && \
    chmod +x /usr/local/bin/init-firewall.sh && \
    chmod +x /usr/local/bin/entrypoint.sh && \
    chmod +x /usr/local/bin/verify.sh && \
    chmod 0644 /usr/local/lib/sbx/verify-lib.sh && \
    echo "node ALL=(root) NOPASSWD: /usr/local/bin/init-firewall.sh" > /etc/sudoers.d/node-firewall && \
    echo "node ALL=(root) NOPASSWD: /usr/local/bin/verify.sh" > /etc/sudoers.d/verify && \
    chmod 0440 /etc/sudoers.d/node-firewall && \
    chmod 0440 /etc/sudoers.d/verify

# Config phase: the whole bundles, after the base scripts, because the base
# command snapshot must see them and configure.sh may read the sandbox policy.
COPY tools/ /usr/local/share/sbx/tools/
RUN bash /usr/local/share/sbx/install-tools.sh config $TOOLS

# The enforcement point. An image ENTRYPOINT runs on every container start -
# `docker start` and a post-reboot restart included - which is what postStartCommand
# cannot do, since iptables state does not survive a stop/start. It installs the
# firewall, verifies the ruleset offline, and only then execs the container command;
# a failure never reaches the exec, so the container stops.
# Exec form on purpose: no shell in between to mangle the composed arguments.
# It needs no sudoers entry of its own - it reuses the two granted just above.
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# The keep-alive the entrypoint execs, and the other half of devcontainer.json's
# "overrideCommand": false. With the override off the CLI supplies no command,
# so "$@" falls through to the image CMD - and the base image's is `node`, a
# REPL that exits immediately without a TTY and stops the container. This has to
# exist for the container to stay up at all.
#
# The `sleep 1 &` + `wait` idiom is what the loop is for. PID 1
# ignores signals it has no handler for, so a plain `sleep infinity` would sit
# out `docker stop`'s SIGTERM and be SIGKILLed ten seconds later on every stop.
# `wait` is interruptible, so the trap runs immediately and the container exits
# 0. This is the same shape as the devcontainer CLI's own shim, minus its
# `exec "$@"` - which is what lets verify.sh tell the two apart.
CMD ["/bin/sh", "-c", "echo 'sandbox keep-alive (image CMD)'; trap 'exit 0' TERM INT; while sleep 1 & wait $!; do :; done"]

USER node
