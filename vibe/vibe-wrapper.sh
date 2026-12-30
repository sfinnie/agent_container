#!/bin/bash
# Installed as /usr/local/bin/vibe, ahead of ~/.local/bin on PATH.
#
# Trust only the current invocation's working directory. This lets project
# configuration load without a persistent trust prompt while keeping trust
# decisions out of the per-project volume. It covers interactive, headless, and
# scripted invocations that reach Vibe through PATH.
#
# This wrapper is a convenience, not a security boundary. Invoking the real
# binary by absolute path bypasses the temporary trust flag (and therefore may
# leave project config untrusted), but /etc/mistral-vibe/managed_config.toml is
# still loaded by Vibe itself.
exec /home/vibe/.local/bin/vibe --trust "$@"
