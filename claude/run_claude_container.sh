#!/bin/bash
set -euo pipefail

# Start a containerised Claude Code session on the current directory.
#
# What keeps the agent from writing to the git remote is that it holds no write
# credentials, not the deny list (a speed bump only).  This script's part in that:
#   - mount nothing from the host but the workspace, a per-project volume and the
#     Claude login (no SSH keys, git credentials, PATs or MCP tokens);
#   - refuse a workspace whose git config carries credentials of its own;
#   - mount the repo's git config and hooks read-only, so the agent cannot plant
#     anything that host git would later run with *your* credentials.
#
# Residual risk it cannot close: the workspace is otherwise writable, so review
# changes before running anything from it on the host (scripts, Makefiles,
# .claude/ hooks, .mcp.json, .vscode/, .envrc, a nested .git, .git/modules/*).

die() { echo "run_claude_container: $*" >&2; exit 1; }

WORKSPACE="$(pwd -P)"
HOME_REAL="$(cd "$HOME" && pwd -P)"

# Mounting / or the home directory (or any parent of it) would hand the container
# ~/.ssh, ~/.bashrc, host credentials and everything else.
if [[ "$WORKSPACE" == "/" || "$HOME_REAL" == "$WORKSPACE" || "$HOME_REAL" == "$WORKSPACE"/* ]]; then
    die "refusing to mount $WORKSPACE: run this from a project directory, not / or your home directory"
fi

# --mount takes comma-separated fields, so a comma in the path would break the
# read-only git mounts below.
[[ "$WORKSPACE" != *,* ]] || die "refusing to mount $WORKSPACE: the path contains a comma"

# A token in a remote URL (https://user:token@host/...) or an extra auth header would
# be readable by the agent, and would let it push.
if [[ -f "$WORKSPACE/.git/config" ]] && grep -qiE \
        '://[^/@[:space:]]+:[^/@[:space:]]*@|extraheader|ghp_|gho_|github_pat_|glpat-' \
        "$WORKSPACE/.git/config"; then
    die "$WORKSPACE/.git/config appears to contain credentials (token in a remote URL, or an" \
        "http extraheader).  Remove them and use a credential helper on the host instead."
fi

# One ~/.claude volume per project, so that hooks, skills, plugins or memory written
# by an agent in one project cannot follow you into another.  Name plus a hash of the
# full path, so two projects with the same directory name stay apart.
name="${WORKSPACE##*/}"
name="${name//[^A-Za-z0-9_.-]/_}"
hash="$(printf '%s' "$WORKSPACE" | sha256sum | cut -c1-8)"
VOLUME="claude_home_${name}-${hash}"

MOUNTS=(
    -v "$WORKSPACE:/home/claude/workspace"
    -v "$VOLUME:/home/claude/.claude"
)

# Read-only git config and hooks.  Host git would otherwise run whatever the agent
# put there (core.fsmonitor on every `git status`, core.hooksPath, credential.helper,
# core.sshCommand, a hook) with your credentials.  Commits and branches still work in
# the container; changing remotes, upstreams or other config does not.  A .git *file*
# (worktree or submodule) is pinned too, since repointing it would select a gitdir the
# agent controls.  The hooks directory is created if missing, or the agent could
# create it.
if [[ -d "$WORKSPACE/.git" ]]; then
    mkdir -p "$WORKSPACE/.git/hooks"
    [[ -f "$WORKSPACE/.git/config" ]] \
        && MOUNTS+=(--mount "type=bind,src=$WORKSPACE/.git/config,dst=/home/claude/workspace/.git/config,readonly")
    MOUNTS+=(--mount "type=bind,src=$WORKSPACE/.git/hooks,dst=/home/claude/workspace/.git/hooks,readonly")
elif [[ -f "$WORKSPACE/.git" ]]; then
    MOUNTS+=(--mount "type=bind,src=$WORKSPACE/.git,dst=/home/claude/workspace/.git,readonly")
fi

# The host's Claude login, read-only.  entrypoint.sh copies only the Claude OAuth entry
# out of it (not the MCP server tokens it also holds) and only when the host's is newer.
HOST_CREDENTIALS="$HOME/.claude/.credentials.json"
if [[ -f "$HOST_CREDENTIALS" ]]; then
    MOUNTS+=(-v "$HOST_CREDENTIALS:/run/host-credentials.json:ro")
else
    echo "No host credentials at $HOST_CREDENTIALS; you may need to /login in the container." >&2
fi

HARDENING=(
    --cap-drop=ALL                       # the agent runs unprivileged and needs none
    --security-opt=no-new-privileges     # so setuid binaries (su, mount) cannot gain any
    --pids-limit=1024                    # a fork bomb stops here rather than taking down WSL
    --init                               # reaps orphaned MCP servers and subprocesses
)

# -t only with a terminal, so `run_claude_container.sh claude -p '...' | ...` works.
TTY=(-i)
[[ -t 0 && -t 1 ]] && TTY=(-it)

exec docker run "${TTY[@]}" --rm "${HARDENING[@]}" "${MOUNTS[@]}" claude_container "$@"
