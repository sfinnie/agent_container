#!/bin/bash
set -euo pipefail

# Put run_claude_container.sh on PATH, so a containerised session can be started
# from any project directory (the current directory is what gets mounted).

cd "$(dirname "$(readlink -f "$0")")"

TGT="$HOME/.local/bin"

echo "copying to ${TGT}"

mkdir -p "$TGT"
cp --force ./run_claude_container.sh "$TGT"

if ! docker image inspect claude_container >/dev/null 2>&1; then
    echo "No claude_container image yet: run build_claude_container.sh before using it." >&2
fi
