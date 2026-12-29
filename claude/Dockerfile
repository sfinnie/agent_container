# Claude Code, isolated in a container.
#
# Three things about where state lives drive the shape of this file:
#
#  - The native installer puts a self-contained binary in
#    ~/.local/share/claude/versions/ and symlinks ~/.local/bin/claude to it.
#    Nothing lives under ~/.claude, so the volume mounted there at runtime does
#    not mask the install.
#  - uv's Python lives in ~/.local/share/uv/python, with shims in ~/.local/bin.
#    Outside the ~/.claude volume for the same reason, so it survives the mount.
#  - ~/.claude is a *named volume* at runtime, one per project, not a bind mount
#    of the host's ~/.claude, so anything Claude writes (refreshed credentials,
#    history, memory, any plugins installed during a session) persists between runs
#    of that project and no further.  See run_claude_container.sh.

ARG UV_VERSION=0.11.3
ARG NODE_VERSION=22
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv
FROM node:${NODE_VERSION}-bookworm-slim AS node

FROM debian:bookworm-slim

ARG UID=1000
ARG GID=1000

ENV LANG=C.UTF-8

# An auto-update would be written to a container layer that `docker run --rm`
# throws away, so the same update would be re-downloaded on every run.  Update by
# rebuilding the image instead.
ENV DISABLE_AUTOUPDATER=1

# No claude.ai connectors in the container: a GitHub or ADO connector with write scope
# would let the agent push through MCP, past any Bash rule.  Also set as
# disableClaudeAiConnectors in deny-settings.json; this env var covers a caller who
# passes their own --settings and so overrides the wrapper's.
ENV ENABLE_CLAUDEAI_MCP_SERVERS=false

# /usr/local/bin ahead of ~/.local/bin: that is what lets the claude wrapper installed
# at the end of this file shadow the real binary.
ENV PATH="/usr/local/bin:/home/claude/.local/bin:$PATH"

# The workspace is a bind mount, so a .venv there is generally on a different
# filesystem from uv's cache; copy rather than warn about failed hardlinks.
ENV UV_LINK_MODE=copy

# curl + ca-certificates: fetch the Claude installer.  git: for working in the mounted
# workspace, and `claude plugin install` clones marketplace repos with it.
# Python is deliberately NOT from apt — it comes from uv below, so the container's
# default interpreter is a version we pin, free to vary independently of the base
# image.
#
# Node.js is not from apt either — Debian's is v18, too old for several MCP servers.
# See the copy from the node image below.
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl \
        ca-certificates \
        git \
        vim \
    && rm -rf /var/lib/apt/lists/*

# uv, for Python and for building, testing, linting and typechecking.  Copied from
# the official image rather than piped from install.sh: the version is pinned, there
# is no ADD-from-URL to invalidate the cache unpredictably, and it lands in a
# root-owned system path so no install-as-root-then-move shuffle is needed.
COPY --from=uv /uv /uvx /usr/local/bin/

# Node.js, for MCP servers and other tooling launched via npx.  Copied from the
# official image for the same reasons as uv.  npm and npx are symlinks there, which
# COPY would flatten into copies that cannot find their modules, so they are
# recreated here.
COPY --from=node /usr/local/bin/node /usr/local/bin/
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

# Give the container user the host user's UID/GID so files created in the mounted
# workspace are owned correctly on the host.
RUN groupadd -g $GID claude && useradd -m -s /bin/bash -u $UID -g $GID claude

# Root-owned, like deny-settings.json below: claude runs it but cannot rewrite it.
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh

# Marks onboarding done and /home/claude/workspace trusted, so neither prompt
# appears on startup.  Lives in the home directory rather than the volume, so it is
# re-supplied from the image on every run — it holds no state worth preserving.
COPY --chown=claude:claude claude-config-seed.json /home/claude/.claude.json

# Locked settings: claude.ai connectors off, and a deny list for pushing to a remote.
# Root-owned and outside the ~/.claude volume, so the container user cannot edit it
# and a rebuild always refreshes it.  The deny list is a speed bump, not a boundary
# (see claude-wrapper.sh); the container holding no write credentials is what stops
# a push.
#
# Note this is loaded explicitly via `--settings` (see the wrapper below), not as
# enterprise managed settings: /etc/claude-code/managed-settings.json is NOT honoured
# by this build, re-verified by test on 2.1.223.  The path is right — the binary does
# look for /etc/claude-code/managed-settings.json on Linux — but loading it is gated
# behind an interactive "managed-settings-security" approval dialog, which has no
# surface to render in headless mode, so the file is silently ignored.  Any acceptance
# would in any case be recorded inside the mutable ~/.claude volume.
COPY deny-settings.json /etc/claude-code/deny-settings.json

# Everything below runs as the unprivileged user: the installer writes to $HOME, so
# running it as root would put the binary in /root/.local where claude cannot reach it.
USER claude
WORKDIR /home/claude

# Python 3.14 as the container's default interpreter.  --default is what installs the
# `python` and `python3` shims into ~/.local/bin; without it the interpreter is only
# reachable through uv.  Done before the Claude install so this large, pinned layer
# caches independently of the unpinned installer below.
RUN uv python install 3.14 --default

# Install claude code.  build_claude_container.sh passes the current latest release
# number as CLAUDE_VERSION: a fixed `install.sh | bash` line never changes, so Docker
# would serve this layer from cache and a rebuild would silently keep the old version.
# A new release changes the build arg, which invalidates exactly this layer onwards.
ARG CLAUDE_VERSION=latest
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- "$CLAUDE_VERSION" \
    && /home/claude/.local/bin/claude --version

# Belt and braces: the same locked settings also go into the user settings, so that even a
# call that reaches past the wrapper (the versioned binary by absolute path, say) is
# covered.  Done in entrypoint.sh rather than here, because that file lives in the
# ~/.claude volume and Claude rewrites it during a session — observed dropping the
# permissions key when it does.  A build-time merge therefore only ever protected a
# brand-new volume; the entrypoint re-merges on every start and heals an eroded one.

# Full autonomy within the container.  What bounds it: no host filesystem beyond the
# workspace and this project's volume, no capabilities, no write credentials for any
# remote, and read-only git config and hooks (all in run_claude_container.sh).  The
# workspace itself is still writable, so review changes before running anything from
# it on the host.
RUN cat >> /home/claude/.bashrc <<'BASHRC'

alias clauto='claude --dangerously-skip-permissions'
BASHRC

# Debian's stock ~/.profile prepends $HOME/.local/bin to PATH, and it does so *after*
# sourcing ~/.bashrc — so in a login shell the real binary would come first and the
# wrapper below would never be reached.  Re-assert the order at the end of .profile,
# where nothing else can undo it.  Nothing is lost: ~/.local/bin is already on PATH via
# ENV above.  Like .bashrc, this file is in the home directory rather than the volume,
# so a rebuild always refreshes it.
RUN cat >> /home/claude/.profile <<'PROFILE'

# Keep the claude wrapper in /usr/local/bin ahead of ~/.local/bin.
PATH="/usr/local/bin:$PATH"
PROFILE

# Applies the locked settings to every invocation.  A bash alias only ever covered
# interactive shells, so `run_claude_container.sh claude -p '...'` bypassed it
# completely; this wrapper covers every invocation.  Installed last, and as root, so that it does not
# shadow the real binary while the installer runs above.
USER root
COPY --chmod=755 claude-wrapper.sh /usr/local/bin/claude

# -------------------------------------------------------------------------------
# Project-specific installations
#
# Put here so they're in the container at startup.  Change as required.
# -------------------------------------------------------------------------------

# RUN apt-get update && apt-get install -y --no-install-recommends \
# 	my_example_lib \ 
#    && rm -rf /var/lib/apt/lists/*

USER claude

# --------------------------------------------------------------------------------
# container entrypoint: not project-specific
# --------------------------------------------------------------------------------

WORKDIR /home/claude/workspace
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# A shell rather than claude, so the workspace can be inspected before starting a
# session.  Run `claude` once inside.  The entrypoint has already seeded credentials
# by this point, so no login is needed.
CMD ["bash"]
