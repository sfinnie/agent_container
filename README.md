# Agent isolation containers

Docker (/podman) containers to run coding agents in a sandbox.  Intended to be run from a project directory, e.g. 

```bash
cd ~/projects/project1
run_claude_container.sh
clauto
```

This starts the container (`run_claude_container.sh`), mapping the current directory into it at `~/workspace`.  Note it  launches claude in with `--allow-dangerously-skip-permissions` (`clauto`) within the container.

That means the agent will not prompt for permission to run tools such as bash scripts.  That would be a very bad idea normally; the agent would have full access to your filesystem and would not prompt for permission for any actions it took.  The container reduces that risk, ensuring the agent can only access the current directory. 

**NOTE IT STILL COMES WITH RISKS**.  

Containerising the agent limits its file system access, and there are various other safeguards to prevent it escaping the container.  For example: the agent isn't permitted to push local changes to a remote git repo. Those are intended to minimise the risk of the agent doing undesirable things.  It can't, however, fully mitigate the risk that the agent finds a way to escape the intended boundaries.

See the sub-dirs for agent-specific setup and use.

