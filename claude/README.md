# Agent isolation containers

Docker (/podman) containers to run coding agents in a sandbox.  Intended to be run from a project directory, e.g. 

```bash
cd ~/projects/project1
run_claude_container.sh
clauto
```

This starts the container (`run_claude_container.sh`) then launches claude in with `--allow-dangerously-skip-permissions` (`clauto`).  

That means the agent will not prompt for permission to run tools such as bash scripts. 

**NOTE THAT COMES WITH RISKS**.  

Containerising the agent limits its file system access, and there are various other safeguards to prevent the agent escaping the container.  For example: the agent isn't permitted to push local changes to a remote git repo. Those are intended to minimise the risk of the agent doing undesirable things.  It can't, however, fully mitigate the risk that the agent finds a way to escape the intended boundaries.

## Setup

1. Install Docker
1. Clone this repo: `git clone https://github.com/sfinnie/agent_container`
1. `cd claude`
1. Run `build_claude_container.sh` to build the claude container 
1. Optional: run `deploy.sh` to copy `run_claude_container.sh` to `~/.local/bin` so it can be run from the PATH.  Copy elsewhere if preferred, it's self-contained.

## Usage

```
cd ~/projects/project1
run_claude_container.sh
clauto
```

 
