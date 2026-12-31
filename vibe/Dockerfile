# Mistral Vibe, isolated in a container.
#
# State lives in three distinct places:
#
#  - uv installs Vibe and Python under ~/.local, outside the ~/.vibe volume, so
#    mounting project state does not mask the installation.
#  - ~/.vibe is a named volume at runtime, one per physical workspace pathname.
#    Configuration, credentials, history, logs, plugins, and other state persist
#    for that pathname. Reusing a pathname reuses its state; see the runner/README.
#  - /etc/mistral-vibe/managed_config.toml is root-owned and outside the volume.
#    Vibe loads it above project, user, environment, and CLI configuration.
#
# No host Vibe directory, credential store, or keyring outside the workspace is
# mounted. Authenticate inside the container on first use per pathname;
# VIBE_TOKEN_STORE=file keeps token storage in that pathname's volume.

ARG UV_VERSION=0.11.3
ARG NODE_VERSION=22
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv
FROM node:${NODE_VERSION}-bookworm-slim AS node

FROM debian:bookworm-slim

ARG UID=1000
ARG GID=1000

ENV LANG=C.UTF-8

# Keep all Vibe state in the per-pathname volume. The managed settings below are
# the authoritative policy; these environment values are a fallback if that file
# is unavailable or ignored. Client-side settings are not the security boundary.
ENV VIBE_HOME=/home/vibe/.vibe \
    VIBE_TOKEN_STORE=file \
    VIBE_ACTIVE_MODEL=mistral-5-flash \
    VIBE_ENABLE_MCP=false \
    VIBE_ENABLE_CONNECTORS=false \
    VIBE_ENABLE_UPDATE_CHECKS=false \
    VIBE_ENABLE_TELEMETRY=false \
    VIBE_ENABLE_OTEL=false \
    VIBE_DISABLE_EXTERNAL_MONITORING=1 \
    VIBE_DEFAULT_APPROVAL_POLICY=accept-edits \
    VIBE_BYPASS_TOOL_PERMISSIONS=false \
    VIBE_ENABLED_AGENTS='["re:.*"]' \
    VIBE_OUTSIDE_WORKDIR=deny

# /usr/local/bin ahead of ~/.local/bin lets the wrapper shadow the real binary.
ENV PATH="/usr/local/bin:/home/vibe/.local/bin:$PATH"

# The workspace is a bind mount, so a .venv there is generally on a different
# filesystem from uv's cache; copy rather than warn about failed hardlinks.
ENV UV_LINK_MODE=copy

# curl + ca-certificates: fetch resources and validate TLS. git: work in the
# mounted workspace. Python comes from uv and Node.js from the official image,
# independently of the Debian base image's older packages.
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl \
        ca-certificates \
        git \
        vim \
    && rm -rf /var/lib/apt/lists/*

# Pin uv rather than piping an installer into a shell.
COPY --from=uv /uv /uvx /usr/local/bin/

# Node.js is useful for project tooling. Recreate npm/npx symlinks because COPY
# would otherwise flatten them into copies that cannot find their modules.
COPY --from=node /usr/local/bin/node /usr/local/bin/
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

# Match the host user's UID/GID so files created in the workspace are owned
# correctly on the host when using Docker.
RUN groupadd -g $GID vibe && useradd -m -s /bin/bash -u $UID -g $GID vibe

# Root-owned runtime policy and startup files; the container user cannot rewrite
# them. Managed config is loaded by Vibe itself on every invocation, so unlike
# the Claude container no mutable settings.json needs to be healed at startup.
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh
COPY --chmod=644 managed-config.toml /etc/mistral-vibe/managed_config.toml

USER vibe
WORKDIR /home/vibe

# Python 3.14 is the default interpreter and the version recommended by Vibe's
# installation documentation. --default installs python/python3 shims.
RUN uv python install 3.14 --default

# Install an exact Vibe release through uv. build_vibe_container.sh resolves the
# current PyPI release and passes it as VIBE_VERSION, invalidating this layer when
# the release changes instead of silently reusing an unpinned cached install.
ARG VIBE_VERSION=3.2.9
RUN uv tool install --python 3.14 "mistral-vibe==${VIBE_VERSION}" \
    && /home/vibe/.local/bin/vibe --version

# Create the mount points with the runtime user's ownership. Docker/Podman copy
# the .vibe directory's ownership into a newly created named volume.
RUN install -d -m 700 /home/vibe/.vibe \
    && install -d -m 755 /home/vibe/workspace

# Full autonomy is explicit and intended only inside this disposable container.
# Normal `vibe` sessions retain Vibe's default approval policy. Auto-approve
# bypasses Vibe's per-call denylist/outside-workdir resolver; the container is
# the boundary in that mode.
RUN cat >> /home/vibe/.bashrc <<'BASHRC'

alias vauto='vibe --auto-approve'
BASHRC

# Debian's stock ~/.profile prepends ~/.local/bin after sourcing ~/.bashrc.
# Re-assert the wrapper's position for login shells.
RUN cat >> /home/vibe/.profile <<'PROFILE'

# Keep the vibe wrapper in /usr/local/bin ahead of ~/.local/bin.
PATH="/usr/local/bin:$PATH"
PROFILE

# Install last and as root so the wrapper does not shadow the binary while uv
# installs it. The wrapper adds one-invocation workspace trust; managed config
# applies even when someone bypasses the wrapper by absolute path.
USER root
COPY --chmod=755 vibe-wrapper.sh /usr/local/bin/vibe

# -------------------------------------------------------------------------------
# Project-specific installations
#
# Put here so they're in the container at startup. Change as required.
# -------------------------------------------------------------------------------

# RUN apt-get update && apt-get install -y --no-install-recommends \
#       my_example_lib \
#    && rm -rf /var/lib/apt/lists/*

USER vibe

# --------------------------------------------------------------------------------
# Container entrypoint: not project-specific
# --------------------------------------------------------------------------------

WORKDIR /home/vibe/workspace
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# Start a shell so the workspace can be inspected before launching Vibe. Run
# `vibe --setup` on first use, then `vibe` or `vauto`.
CMD ["bash"]
