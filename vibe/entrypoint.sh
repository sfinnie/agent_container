#!/bin/bash
set -euo pipefail

# Vibe expects its home to be private. The named volume is initialized from the
# image directory with the runtime user's ownership; tighten it on every start.
VIBE_HOME="${VIBE_HOME:-$HOME/.vibe}"
mkdir -p "$VIBE_HOME"
chmod 700 "$VIBE_HOME"

# Managed policy lives at /etc/mistral-vibe/managed_config.toml, outside this
# mutable volume, and Vibe reloads it for every session. No settings merge or
# host credential copy is needed here.
exec "$@"
