#!/bin/bash
set -euo pipefail

# The build context is this directory, wherever the script is run from.
cd "$(dirname "$(readlink -f "$0")")"

# Pin the install to the latest release, so that a new release invalidates the cached
# install layer (see the Dockerfile).  Override with CLAUDE_VERSION=x.y.z if needed.
CLAUDE_VERSION="${CLAUDE_VERSION:-$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)}"
if [[ ! "$CLAUDE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[^[:space:]]+)?$ ]]; then
    echo "Could not determine the latest Claude Code version (got '$CLAUDE_VERSION')" >&2
    exit 1
fi
echo "Building with Claude Code $CLAUDE_VERSION"

# --pull refreshes the base images, so a rebuild also picks up their security fixes.
docker build --pull \
    --build-arg UID="$(id -u)" \
    --build-arg GID="$(id -g)" \
    --build-arg CLAUDE_VERSION="$CLAUDE_VERSION" \
    -t claude_container .

echo "Image claude_container now has: $(docker run --rm --entrypoint /home/claude/.local/bin/claude claude_container --version)"
