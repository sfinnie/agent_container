#!/bin/bash
set -euo pipefail

# Put run_vibe_container.sh on PATH so a containerised session can be started
# from any project directory (the current directory is what gets mounted).

cd "$(dirname "$(readlink -f "$0")")"

CONTAINER_CLI="${CONTAINER_CLI:-docker}"
TGT="$HOME/.local/bin"

if ! "$CONTAINER_CLI" info >/dev/null 2>&1; then
    echo "deploy: cannot access container runtime '$CONTAINER_CLI'" >&2
    exit 1
fi

# Copy only after inspection succeeds or positively reports that the image is absent.
# Permission, storage, and other runtime errors must not be reported as "No image".
if IMAGE_INSPECT_OUTPUT=$("$CONTAINER_CLI" image inspect vibe_container:latest 2>&1); then
    :
else
    IMAGE_INSPECT_STATUS=$?
    if grep -qiE 'no such image|image not found|image not known|no image found' <<<"$IMAGE_INSPECT_OUTPUT"; then
        echo "No vibe_container image yet: run build_vibe_container.sh before using it." >&2
    else
        printf 'deploy: could not inspect vibe_container:latest (status %d):\n%s\n' \
            "$IMAGE_INSPECT_STATUS" "$IMAGE_INSPECT_OUTPUT" >&2
        exit "$IMAGE_INSPECT_STATUS"
    fi
fi

echo "copying to ${TGT}"
mkdir -p "$TGT"
cp --force ./run_vibe_container.sh "$TGT"
