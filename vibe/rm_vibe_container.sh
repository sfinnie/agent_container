#!/bin/bash
set -euo pipefail

CONTAINER_CLI="${CONTAINER_CLI:-docker}"
ACTION="${1:-}"

if [[ -n "$ACTION" && "$ACTION" != "--all" ]] || (( $# > 1 )); then
    echo "Usage: rm_vibe_container.sh [--all]" >&2
    exit 2
fi

if ! "$CONTAINER_CLI" info >/dev/null 2>&1; then
    echo "rm_vibe_container: cannot access container runtime '$CONTAINER_CLI'" >&2
    exit 1
fi

# Only a positively identified not-found response is treated as an absent image.
# Permission, storage, and other inspection failures must not trigger volume removal.
if IMAGE_INSPECT_OUTPUT=$("$CONTAINER_CLI" image inspect vibe_container:latest 2>&1); then
    "$CONTAINER_CLI" image rm vibe_container:latest
else
    IMAGE_INSPECT_STATUS=$?
    if grep -qiE 'no such image|image not found|image not known|no image found' <<<"$IMAGE_INSPECT_OUTPUT"; then
        echo "No vibe_container:latest image to remove"
    else
        printf 'rm_vibe_container: could not inspect vibe_container:latest (status %d):\n%s\n' \
            "$IMAGE_INSPECT_STATUS" "$IMAGE_INSPECT_OUTPUT" >&2
        exit "$IMAGE_INSPECT_STATUS"
    fi
fi

# Session networks hold no state; remove them alongside the image. `network ls
# -q` prints IDs on Docker but names on Podman, so ask for names explicitly
# and anchor the match here in the shell: Docker's name filters are substring
# matches, so a regex there silently matches nothing.
if ! NETWORK_LIST=$("$CONTAINER_CLI" network ls --format '{{.Name}}' 2>&1); then
    NETWORK_LS_STATUS=$?
    printf 'rm_vibe_container: could not list networks (status %d):\n%s\n' \
        "$NETWORK_LS_STATUS" "$NETWORK_LIST" >&2
    exit "$NETWORK_LS_STATUS"
fi
networks=()
if [[ -n "$NETWORK_LIST" ]]; then
    NETWORK_MATCHES=$(grep -E '^vibe_net_[^/]+$' <<<"$NETWORK_LIST" || true)
    if [[ -n "$NETWORK_MATCHES" ]]; then
        mapfile -t networks <<< "$NETWORK_MATCHES"
    fi
fi
if (( ${#networks[@]} )); then
    "$CONTAINER_CLI" network rm "${networks[@]}"
fi

if [[ "$ACTION" == "--all" ]]; then
    # List everything and anchor the match in the shell for the same reason:
    # a regex in Docker's volume name filter silently matches nothing, and the
    # credential-bearing volumes must not survive the cleanup. Requiring the
    # underscore excludes names like vibe_homeowner.
    if ! VOLUME_LS_OUTPUT=$("$CONTAINER_CLI" volume ls -q 2>&1); then
        VOLUME_LS_STATUS=$?
        printf 'rm_vibe_container: could not list volumes (status %d):\n%s\n' \
            "$VOLUME_LS_STATUS" "$VOLUME_LS_OUTPUT" >&2
        exit "$VOLUME_LS_STATUS"
    fi
    volumes=()
    if [[ -n "$VOLUME_LS_OUTPUT" ]]; then
        VOLUME_MATCHES=$(grep -E '^vibe_home_[^/]+$' <<<"$VOLUME_LS_OUTPUT" || true)
        if [[ -n "$VOLUME_MATCHES" ]]; then
            mapfile -t volumes <<< "$VOLUME_MATCHES"
        fi
    fi
    if (( ${#volumes[@]} )); then
        "$CONTAINER_CLI" volume rm "${volumes[@]}"
    fi
else
    echo "Kept the vibe_home_* volumes (authentication, history, configuration). Use --all to remove them too."
fi
