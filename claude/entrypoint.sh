#!/bin/bash
set -euo pipefail

CLAUDE_DIR="$HOME/.claude"
CREDENTIALS="$CLAUDE_DIR/.credentials.json"
HOST_CREDENTIALS="/run/host-credentials.json"
DENY_SETTINGS="/etc/claude-code/deny-settings.json"

mkdir -p "$CLAUDE_DIR"

# Seed the Claude login from the host.
#
# The host file is mounted read-only, so the container can never clobber the host's
# token.  Only its claudeAiOauth entry is taken: the same file also holds the host's
# MCP server OAuth tokens (GitHub among them), which must not enter the container.
#
# Copied into the volume rather than used in place, so Claude's atomic write-and-rename
# on refresh works.  Taken only when the host's token is newer (later expiresAt): each
# project has its own volume, so whichever copy refreshed last wins, and a container
# whose refresh token has since been rotated out picks up the working one.
if [[ -r "$HOST_CREDENTIALS" ]]; then
    python3 -I - "$HOST_CREDENTIALS" "$CREDENTIALS" <<'PY' || \
        echo "entrypoint: WARNING - could not seed Claude credentials from host" >&2
import json, os, sys, tempfile

host_file, cred_file = sys.argv[1:3]
host = json.load(open(host_file)).get("claudeAiOauth")
if not host:
    sys.exit(0)

try:
    current = json.load(open(cred_file))
except FileNotFoundError:
    current = {}
mine = current.get("claudeAiOauth") or {}

if host.get("expiresAt", 0) > mine.get("expiresAt", 0):
    current["claudeAiOauth"] = host
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(cred_file))  # created 0600
    with os.fdopen(fd, "w") as f:
        json.dump(current, f)
    os.replace(tmp, cred_file)
    print("entrypoint: seeded Claude login from host", file=sys.stderr)
PY
fi

# Reassert the locked settings (connectors off, push deny list) into the volume's
# settings.json on every start.
#
# This has to happen at runtime rather than at build time: a running Claude session
# rewrites settings.json (adding skipDangerousModePermissionPrompt, plugin state) and
# has been observed to drop the permissions key when it does, so a build-time merge
# only ever protected a *new* volume and decayed from there.  Re-merging here heals an
# eroded volume on the next run.
#
# Belt to the wrapper's braces: /usr/local/bin/claude passes the same file via
# --settings, which also covers erosion that happens mid-session.
if [[ -r "$DENY_SETTINGS" ]]; then
    python3 -I - "$DENY_SETTINGS" "$CLAUDE_DIR/settings.json" <<'PY' || \
        echo "entrypoint: WARNING - could not reassert locked settings" >&2
import json, pathlib, sys

locked_file, settings_file = (pathlib.Path(p) for p in sys.argv[1:3])
locked = json.loads(locked_file.read_text())

if settings_file.exists():
    try:
        current = json.loads(settings_file.read_text())
    except json.JSONDecodeError:
        # Leave an unparseable file alone rather than clobber plugin state.
        sys.exit("settings.json is not valid JSON")
else:
    current = {}

before = json.dumps(current, sort_keys=True)
for key, value in locked.items():
    if key == "permissions":
        current.setdefault("permissions", {})["deny"] = value["deny"]
    else:
        current[key] = value
if json.dumps(current, sort_keys=True) != before:
    settings_file.write_text(json.dumps(current, indent=2) + "\n")
    print("entrypoint: reasserted locked settings in settings.json", file=sys.stderr)
PY
fi

exec "$@"
