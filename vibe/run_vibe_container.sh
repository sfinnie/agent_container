#!/bin/bash
set -euo pipefail

# Start a containerised Mistral Vibe session on the current directory.
#
# No host credential stores outside the workspace are mounted: no host Git/SSH/
# PAT/MCP/Vibe credentials, Vibe directory, or keyring. Files already inside the
# workspace (including .env, .npmrc, keys, and nested repository config) remain
# readable and can be exfiltrated over the permitted outbound network.
#
# Managed config and Bash denylists are secondary client-side controls; Vibe's
# auto-approve mode bypasses its normal per-call denylist/outside-workdir resolver.
# Review project scripts, hooks, nested repositories, and configuration before
# running them on the host. Volumes are scoped to the physical workspace pathname,
# not repository identity; the selected volume name is printed on every run.
#
# Each pathname also runs on a dedicated container network, so concurrent
# sessions cannot reach each other or containers on other networks. Egress is
# not restricted by this script: the container can still reach host services
# through the gateway, the local network, and cloud metadata endpoints. See the
# README for host-firewall guidance and the CONTAINER_NETWORK override.

die() { echo "run_vibe_container: $*" >&2; exit 1; }

CONTAINER_CLI="${CONTAINER_CLI:-docker}"
WORKSPACE="$(pwd -P)"
HOME_REAL="$(cd "$HOME" && pwd -P)"

# Mounting / or the home directory (or any parent of it) would hand the container
# ~/.ssh, ~/.bashrc, host credentials and everything else.
if [[ "$WORKSPACE" == "/" || "$HOME_REAL" == "$WORKSPACE" || "$HOME_REAL" == "$WORKSPACE"/* ]]; then
    die "refusing to mount $WORKSPACE: run this from a project directory, not / or your home directory"
fi

# The -v mount syntax uses commas for options and colons for field separation.
[[ "$WORKSPACE" != *,* && "$WORKSPACE" != *:* ]] \
    || die "refusing to mount $WORKSPACE: the path contains a comma or colon"

# Optional Podman/Docker SELinux relabeling is opt-in because it changes labels on
# host mount sources. z shares the label; Z gives the container a private label.
SELINUX="${CONTAINER_SELINUX:-}"
[[ -z "$SELINUX" || "$SELINUX" == "z" || "$SELINUX" == "Z" ]] \
    || die "CONTAINER_SELINUX must be unset, z, or Z"

# Safe workspace classification requires Git; do not fail open when it is absent.
command -v git >/dev/null 2>&1 \
    || die "git is required on the host for safe workspace inspection"

# Never mount a Git administrative directory itself as a writable workspace.
if [[ "$WORKSPACE" == */.git || "$WORKSPACE" == */.git/* ]]; then
    die "refusing to mount $WORKSPACE: workspaces at or below .git are not supported"
fi

# Check every ancestor for the standard bare/admin layout. This also covers bare
# repositories whose hooks or objects subdirectories are used as the workspace.
ANCESTOR="$WORKSPACE"
while true; do
    if [[ -f "$ANCESTOR/HEAD" && -d "$ANCESTOR/objects" && -d "$ANCESTOR/refs" && -f "$ANCESTOR/config" ]]; then
        die "refusing to mount $WORKSPACE: bare repository or Git administrative layout found at $ANCESTOR"
    fi
    [[ "$ANCESTOR" != "/" ]] || break
    ANCESTOR="$(dirname "$ANCESTOR")"
done

# Ask Git for both the administrative path and bare status with host Git environment
# overrides removed. safe.directory is used only for rev-parse path discovery, not
# to execute repository content. Only a positive non-repository response is accepted;
# every other inspection error refuses the workspace.
if GIT_INFO=$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE \
    git -c safe.directory='*' -C "$WORKSPACE" rev-parse --absolute-git-dir --is-bare-repository 2>&1); then
    mapfile -t GIT_LINES <<< "$GIT_INFO"
    [[ ${#GIT_LINES[@]} -eq 2 ]] \
        || die "unexpected Git inspection output for $WORKSPACE: $GIT_INFO"
    GIT_ADMIN="${GIT_LINES[0]}"
    GIT_BARE="${GIT_LINES[1]}"
    [[ "$GIT_BARE" != "true" ]] \
        || die "refusing to mount $WORKSPACE: bare repositories are not supported"
    [[ "$GIT_BARE" == "false" ]] \
        || die "unexpected Git bare-status output for $WORKSPACE: $GIT_BARE"
    GIT_ADMIN="$(readlink -f "$GIT_ADMIN")"
    if [[ "$WORKSPACE" == "$GIT_ADMIN" || "$WORKSPACE" == "$GIT_ADMIN"/* ]]; then
        die "refusing to mount $WORKSPACE: Git administrative directories are not supported"
    fi
else
    GIT_INSPECT_STATUS=$?
    if ! grep -qi 'not a git repository' <<<"$GIT_INFO"; then
        die "could not inspect Git metadata for $WORKSPACE (status $GIT_INSPECT_STATUS): $GIT_INFO"
    fi
    # Positive non-repository result: a plain directory is allowed.
fi

# Reject symlinked Git metadata before any test or mount can follow it outside the
# physical workspace. Read-only mounts limit writes, not disclosure of their source.
if [[ -L "$WORKSPACE/.git" ]]; then
    die "refusing to mount $WORKSPACE: symlinked .git metadata is not supported"
fi

if [[ -d "$WORKSPACE/.git" ]]; then
    for metadata in config hooks config.worktree commondir worktrees modules; do
        if [[ -L "$WORKSPACE/.git/$metadata" ]]; then
            die "refusing to mount $WORKSPACE: symlinked Git metadata (.git/$metadata) is not supported"
        fi
    done

    GIT_CONFIG="$WORKSPACE/.git/config"
    if [[ -f "$GIT_CONFIG" ]]; then
        # A token in a remote URL or an extra auth header would be readable by the agent.
        if grep -qiE \
                '://[^/@[:space:]]+:[^/@[:space:]]*@|extraheader|ghp_|gho_|github_pat_|glpat-' \
                "$GIT_CONFIG"; then
            die "$GIT_CONFIG appears to contain credentials (token in a remote URL, or an" \
                "http extraheader). Remove them and use a credential helper on the host instead."
        fi

        # Parse only the main file, with includes disabled. Included configuration and
        # config.worktree can contain credentials or host-executed settings too, so
        # reject those repositories rather than mounting an incomplete trust boundary.
        command -v git >/dev/null 2>&1 \
            || die "git is required on the host to inspect $GIT_CONFIG"
        if ! git config --no-includes -f "$GIT_CONFIG" --list >/dev/null 2>&1; then
            die "could not parse $GIT_CONFIG safely"
        fi
        if grep -qiE '^[[:space:]]*\[(include|includeIf)([[:space:]\"]|\])' "$GIT_CONFIG"; then
            die "refusing to mount $WORKSPACE: Git config includes are not supported"
        fi
        if git config --no-includes -f "$GIT_CONFIG" --get extensions.worktreeConfig >/dev/null 2>&1; then
            die "refusing to mount $WORKSPACE: extensions.worktreeConfig is not supported"
        fi
    fi

    [[ ! -e "$WORKSPACE/.git/config.worktree" ]] \
        || die "refusing to mount $WORKSPACE: .git/config.worktree is not supported"
    [[ ! -e "$WORKSPACE/.git/commondir" ]] \
        || die "refusing to mount $WORKSPACE: linked-worktree Git metadata is not supported"
    [[ ! -e "$WORKSPACE/.git/worktrees" ]] \
        || die "refusing to mount $WORKSPACE: .git/worktrees administrative metadata is not supported"
    [[ ! -e "$WORKSPACE/.git/modules" ]] \
        || die "refusing to mount $WORKSPACE: .git/modules administrative metadata is not supported"

    # Refuse in-progress rebase/cherry-pick state rather than mounting it
    # read-only: rebase todo files support `exec <command>` lines that host Git
    # runs through the shell when the operation continues, and this state is
    # normally writable by the container user. Refusing it at launch also means
    # the post-session check below can attribute anything it finds to this
    # session, and the agent never works against half-finished host state.
    for opstate in rebase-merge rebase-apply sequencer; do
        [[ ! -e "$WORKSPACE/.git/$opstate" ]] \
            || die "refusing to mount $WORKSPACE: .git/$opstate exists; finish or abort the in-progress rebase or cherry-pick on the host first"
    done

    # An alternates file redirects host object lookups to an object store
    # outside the workspace, which would be invisible and unwritable inside the
    # container and can silently retarget what host Git reads.
    [[ ! -e "$WORKSPACE/.git/objects/info/alternates" ]] \
        || die "refusing to mount $WORKSPACE: .git/objects/info/alternates redirects the object store outside the workspace"
elif [[ -f "$WORKSPACE/.git" ]]; then
    # A linked worktree or submodule points to a gitdir outside this workspace,
    # commonly by a host-absolute path. Mapping it safely would require additional
    # mounts and expose repository metadata beyond the workspace boundary.
    die "refusing to mount $WORKSPACE: worktrees and submodules with a .git file are not supported; use a standalone repository directory"
elif [[ -e "$WORKSPACE/.git" ]]; then
    die "refusing to mount $WORKSPACE: unsupported .git metadata type"
fi

# Volumes use the full physical-path hash and a bounded display name. This avoids
# short-hash collisions, but intentionally remains pathname-scoped: deleting one
# repository and cloning another at the same path reuses the old volume.
name="${WORKSPACE##*/}"
name="${name//[^A-Za-z0-9_.-]/_}"
name="${name:0:40}"
hash="$(printf '%s' "$WORKSPACE" | sha256sum | cut -d' ' -f1)"
VOLUME="vibe_home_${name}-${hash}"
NET="vibe_net_${name}-${hash}"
printf 'run_vibe_container: using volume %s for %s\n' "$VOLUME" "$WORKSPACE" >&2

SELINUX_VOLUME_SUFFIX="${CONTAINER_SELINUX:+:$CONTAINER_SELINUX}"
GIT_MOUNT_OPTIONS="ro${CONTAINER_SELINUX:+,$CONTAINER_SELINUX}"
MOUNTS=(
    -v "$WORKSPACE:/home/vibe/workspace${SELINUX_VOLUME_SUFFIX}"
    -v "$VOLUME:/home/vibe/.vibe${SELINUX_VOLUME_SUFFIX}"
)

# Read-only git config and hooks. Host git would otherwise run whatever the agent
# put there (core.fsmonitor, core.hooksPath, credential.helper, core.sshCommand,
# or a hook) with the host user's credentials. Commits and branches still work;
# changing remotes, upstreams, and other config does not.
if [[ -d "$WORKSPACE/.git" ]]; then
    mkdir -p "$WORKSPACE/.git/hooks"
    [[ ! -f "$WORKSPACE/.git/config" ]] \
        || MOUNTS+=(-v "$WORKSPACE/.git/config:/home/vibe/workspace/.git/config:$GIT_MOUNT_OPTIONS")
    MOUNTS+=(-v "$WORKSPACE/.git/hooks:/home/vibe/workspace/.git/hooks:$GIT_MOUNT_OPTIONS")
fi

HARDENING=(
    --cap-drop=ALL                       # the agent runs unprivileged and needs none
    --security-opt=no-new-privileges     # so setuid binaries cannot gain privileges
    --pids-limit=1024                    # contain fork bombs
    --init                               # reap orphaned subprocesses
)

# Rootless Podman needs keep-id to preserve the host user's workspace ownership;
# Docker instead uses the UID/GID build arguments above.
if [[ "$CONTAINER_CLI" == *podman* ]]; then
    HARDENING+=(--userns=keep-id)
fi

# -t only with a terminal, so `run_vibe_container.sh vibe -p '...' | ...` works.
TTY=(-i)
[[ -t 0 && -t 1 ]] && TTY=(-it)

# A dedicated network per pathname keeps concurrent sessions from reaching
# each other or containers on other networks (the default bridge is shared
# with every container). This isolates container-to-container access only; it
# does not restrict egress, and the container can still reach host services
# through the gateway, the local network, and cloud metadata endpoints.
# CONTAINER_NETWORK hands selection to the operator instead, for example a
# pre-created network behind host firewall rules; see the README.
if [[ -n "${CONTAINER_NETWORK:-}" ]]; then
    NETWORK=(--network "$CONTAINER_NETWORK")
    printf 'run_vibe_container: using network %s\n' "$CONTAINER_NETWORK" >&2
else
    if ! "$CONTAINER_CLI" network inspect "$NET" >/dev/null 2>&1; then
        if ! "$CONTAINER_CLI" network create "$NET" >/dev/null 2>&1; then
            # Losing a creation race with a concurrent session is fine;
            # anything else is fatal.
            "$CONTAINER_CLI" network inspect "$NET" >/dev/null 2>&1 \
                || die "could not create or find network $NET"
        fi
    fi
    NETWORK=(--network "$NET")
    printf 'run_vibe_container: using network %s; outbound egress is unrestricted (see README)\n' "$NET" >&2
fi

# Run without exec so host-visible Git state can be re-checked after the
# session; the container's own exit status is preserved.
set +e
"$CONTAINER_CLI" run "${TTY[@]}" --rm "${HARDENING[@]}" "${MOUNTS[@]}" "${NETWORK[@]}" vibe_container "$@"
RUN_STATUS=$?
set -e

# The container user can write Git state that host Git would act on. Rebase and
# cherry-pick todo files can carry `exec` lines that run through the host shell
# when the operation continues, and an alternates file can redirect the host
# object store. All of these were refused at launch, so anything found now was
# created during this session.
if [[ -d "$WORKSPACE/.git" ]]; then
    found_git_state=
    for opstate in rebase-merge rebase-apply sequencer; do
        [[ -e "$WORKSPACE/.git/$opstate" ]] || continue
        found_git_state=1
        todo="$WORKSPACE/.git/$opstate/git-rebase-todo"
        [[ -f "$todo" ]] || todo="$WORKSPACE/.git/$opstate/todo"
        if [[ -f "$todo" ]] && grep -qE '^[[:space:]]*(exec|x)([[:space:]]|$)' "$todo"; then
            printf 'run_vibe_container: WARNING: %s contains exec lines created this session.\n' "$todo" >&2
            printf 'Host Git would execute them when the operation continues (--continue/--skip). Remove the lines or abort the operation before working on the host.\n' >&2
        else
            printf 'run_vibe_container: note: .git/%s was created this session; inspect it before continuing the operation on the host.\n' "$opstate" >&2
        fi
    done
    if [[ -e "$WORKSPACE/.git/objects/info/alternates" ]]; then
        found_git_state=1
        printf 'run_vibe_container: note: .git/objects/info/alternates was created this session; verify it points where you expect before running Git on the host.\n' >&2
    fi
    if [[ -n "$found_git_state" ]]; then
        printf 'run_vibe_container: the workspace .git changed during this session; review it before running Git operations on the host.\n' >&2
    fi
fi

exit "$RUN_STATUS"
