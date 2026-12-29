#!/bin/bash
set -euo pipefail

# The claude_home_* volumes (one per project) hold the container's credentials,
# history, memory and any plugins installed since the image was built, so they are
# kept unless --all is given.

docker image rm claude_container:latest

if [[ "${1:-}" == "--all" ]]; then
    # Includes the legacy shared claude_home volume, if it is still there.
    mapfile -t volumes < <(docker volume ls -q --filter 'name=^claude_home')
    if (( ${#volumes[@]} )); then
        docker volume rm "${volumes[@]}"
    fi
else
    echo "Kept the claude_home_* volumes (authentication, history, memory). Use --all to remove them too."
fi
