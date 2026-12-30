# Mistral Vibe Code container

Docker/Podman container to run Mistral Vibe Code in a sandbox. It is intended to be run from a project directory:

```bash
cd ~/projects/project1
run_vibe_container.sh
vibe --setup       # first use for each project pathname
vauto              # explicit auto-approve mode
```

`run_vibe_container.sh` maps the current host directory to `/home/vibe/workspace` in the container and gives the project pathname its own named `~/.vibe` volume. The default command is a shell, so the workspace can be inspected before starting Vibe.

Each pathname also runs on a dedicated container network, so concurrent sessions cannot reach each other or containers on other networks. That isolates container-to-container access only: outbound access is unrestricted, so the container can still reach host services through the network gateway, the local network, and cloud metadata endpoints, and workspace secrets and the pathname volume's credential can be exfiltrated to any destination the host allows. Restrict egress at the host firewall where your environment supports it (for example DOCKER-USER rules for the session network's subnet), or set `CONTAINER_NETWORK=<name>` to place sessions on a network you have configured and locked down yourself. On Docker Desktop the host firewall is usually not reachable; treat egress as open there.

Git workspaces with in-progress rebase or cherry-pick state (`.git/rebase-merge`, `.git/rebase-apply`, `.git/sequencer`) or an `.git/objects/info/alternates` file are refused: rebase todo files can carry `exec` lines that host Git would run through the shell when the operation continues, and that state is normally writable by the container user. After every session the runner re-checks for exactly that state and warns if the session left `exec` lines behind; remove them, or abort the operation, before continuing it on the host.

The objective is to minimise unintended consequences from the LLM's actions.  Vibe is run with full iauto-approve permissions so can act autonomously; running in a container, with only the project dir mapped in, reduces the scope of changes the agent can make.  Furthermore, the agent is prevented from making changes to any remote git repository; local commits must be pushed in a separate shell.

**This still comes with risks.** No host credential stores outside the workspace are mounted, but secrets already inside the workspace (`.env`, `.npmrc`, keys, nested repository configuration, and similar files) are readable by the agent and can be exfiltrated over the permitted outbound network. The workspace is writable, project `.vibe` configuration is trusted for the invocation, and containerisation cannot fully mitigate malicious content or container escapes. Review scripts, hooks, nested repositories, and configuration before running them on the host. Remove workspace-resident secrets where possible and use a dedicated, minimally scoped API key rather than account sign-in: the credential stored in the pathname volume by `vibe --setup` is readable by anything the agent runs, remains valid after the session ends, and should be rotated if a workspace turns out to be malicious.

## Setup

Requirements: Docker or Podman, `curl`, Python 3, and Git on the host. Git is required for every workspace because the runner uses it to classify the directory safely; repository config is inspected with includes disabled.

1. Clone this repository: `git clone https://github.com/sfinnie/agent_container`
1. `cd vibe`
1. Run `./build_vibe_container.sh`
1. Optional: run `./deploy.sh` to copy `run_vibe_container.sh` to `~/.local/bin` so it can be run from `PATH`. The copied script is self-contained.

The build resolves the latest `mistral-vibe` release from PyPI and passes it as a build argument so a new release invalidates the cached install layer. It then verifies that the image reports exactly the requested version. To select a release explicitly:

```bash
VIBE_VERSION=3.2.9 ./build_vibe_container.sh
```

Rebuild the image to update Vibe; update checks inside a running container are disabled because they would be lost on termination and downloaded again on the next run.

### Podman

The scripts use Docker by default.  To use podman instead, set `CONTAINER_CLI=podman` for each command:

```bash
CONTAINER_CLI=podman ./build_vibe_container.sh
CONTAINER_CLI=podman ./deploy.sh
CONTAINER_CLI=podman run_vibe_container.sh
```

Rootless Podman runs with `--userns=keep-id` to preserve workspace ownership. The deployment script does not embed this setting in the copied run script, so set it when invoking that script too.

On SELinux-enforcing systems, labels must permit the container to read the mount sources. The runner leaves labels unchanged by default. Opt into Podman/Docker relabeling with `CONTAINER_SELINUX=Z` for a private container label or `CONTAINER_SELINUX=z` for a shared label:

```bash
CONTAINER_SELINUX=Z CONTAINER_CLI=podman run_vibe_container.sh
```

Relabeling changes labels on host mount sources; review that effect before using either option on shared systems.

## Usage

```bash
cd ~/projects/project1
run_vibe_container.sh
vibe --setup       # first use for each project pathname; choose sign-in or API key
vibe               # managed accept-edits default
# or:
vauto              # explicit auto-approve inside the container
```

No host Vibe configuration directory, credential store, or keyring outside the workspace is mounted. Authentication and state are therefore separate for each project pathname. `VIBE_TOKEN_STORE=file` keeps token storage in the pathname's named volume; API-key setup can also use `~/.vibe/.env` there.

Volumes use a bounded display name and the full SHA-256 hash of the physical workspace pathname, and the runner prints the selected volume name. **State is pathname-scoped, not repository-scoped.** Deleting one repository and cloning an unrelated repository at the same pathname reuses the old volume, including credentials, configuration, hooks, and plugins. Use a fresh pathname or explicitly remove the old volume shown by the runner before reusing a path. `rm_vibe_container.sh --all` removes all matching Vibe volumes, so removing a specific old volume may be preferable.

Headless invocation is supported through the same wrapper:

```bash
run_vibe_container.sh vibe --prompt 'Find TODO comments in this project' --auto-approve
```

The image loads root-owned policy from `/etc/mistral-vibe/managed_config.toml`. It disables MCP servers, connectors, update checks, telemetry, and OTel; pins `accept-edits` and disables config-driven permission bypass; configures outside-workspace denial and Git/GitHub command denylists for permission-checking modes; and preserves Vibe's default denylist entries. External monitoring is also disabled through Vibe's highest-precedence launch setting. These are client-side speed bumps, not the security boundary: auto-approve bypasses the per-call denylist/outside-workdir resolver, command prefix rules can be bypassed, and Vibe's local `web_fetch` is separate from connector disablement. The actual boundary is the container's minimal mounts, dropped privileges, and lack of host/remote write credentials outside the workspace.

## Removal

1. Run `./rm_vibe_container.sh` to delete the Docker/Podman image and the per-pathname `vibe_net_*` session networks if present (with `CONTAINER_CLI=podman` when applicable). It is safe to rerun when the image is already absent.
1. Delete `run_vibe_container.sh` from `~/.local/bin` (or wherever it was deployed).

Project volumes containing authentication, history, logs, configuration, and plugins are kept by default. To delete the image if present and all volumes matching the exact `vibe_home_*` namespace:

```bash
./rm_vibe_container.sh --all
```

Runtime, image-inspection, volume-listing, and network-listing failures return a nonzero status rather than being silently ignored; only an explicitly reported missing image is treated as already absent. Volume and network names are matched with anchored patterns in the script itself, so cleanup behaves identically on Docker's substring-based name filters and Podman's regex-based ones.
