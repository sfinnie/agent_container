#!/bin/bash
# Installed as /usr/local/bin/claude, ahead of ~/.local/bin on PATH.
#
# Every invocation of `claude` (interactive, `-p`, or from a script) carries the
# locked settings: claude.ai connectors disabled, plus the git push deny list.  The
# settings file is root-owned and outside the ~/.claude volume, so this holds however
# the volume's own settings.json has drifted.
#
# The deny list is a speed bump, not a boundary: `git -C . push`, `env git push` or a
# Python subprocess all get past a prefix rule.  What actually stops a push is that the
# container holds no write credentials (see run_claude_container.sh).
#
# Known gap: an explicit `--settings` from the caller overrides this one, which is why
# ENABLE_CLAUDEAI_MCP_SERVERS=false is also set in the image.
exec /home/claude/.local/bin/claude --settings /etc/claude-code/deny-settings.json "$@"
