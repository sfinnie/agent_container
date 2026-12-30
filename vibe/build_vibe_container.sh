#!/bin/bash
set -euo pipefail

# The build context is this directory, wherever the script is run from.
cd "$(dirname "$(readlink -f "$0")")"

CONTAINER_CLI="${CONTAINER_CLI:-docker}"

# Pin the install to the current PyPI release so a new release invalidates the
# cached install layer. Override with VIBE_VERSION=x.y.z if needed.
if [[ -z "${VIBE_VERSION:-}" ]]; then
    if ! VIBE_VERSION="$(curl -fsSL https://pypi.org/pypi/mistral-vibe/json \
        | python3 -c 'import json, sys; print(json.load(sys.stdin)["info"]["version"])')"; then
        echo "Could not determine the latest Mistral Vibe version" >&2
        exit 1
    fi
fi
if [[ ! "$VIBE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9.-]*$ ]]; then
    echo "Invalid Mistral Vibe version '$VIBE_VERSION'" >&2
    exit 1
fi
echo "Building with Mistral Vibe $VIBE_VERSION"

# --pull refreshes base images so a rebuild also picks up their security fixes.
"$CONTAINER_CLI" build --pull \
    --build-arg UID="$(id -u)" \
    --build-arg GID="$(id -g)" \
    --build-arg VIBE_VERSION="$VIBE_VERSION" \
    -t vibe_container .

if ! INSTALLED_VERSION=$("$CONTAINER_CLI" run --rm --entrypoint /home/vibe/.local/bin/vibe vibe_container --version); then
    echo "Could not verify the Vibe version in image vibe_container" >&2
    exit 1
fi
if [[ "$INSTALLED_VERSION" != "vibe $VIBE_VERSION" ]]; then
    echo "Expected vibe $VIBE_VERSION in image vibe_container, got '$INSTALLED_VERSION'" >&2
    exit 1
fi
echo "Image vibe_container now has: $INSTALLED_VERSION"
