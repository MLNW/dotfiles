# claude.ai connectors (Google Drive, Claude Docs) are off by default. Turn them on for one project
# with `mise set --file mise.local.toml ENABLE_CLAUDEAI_MCP_SERVERS=true`. Claude Code ignores this
# variable in a project's own .claude/settings files, so it is set in the shell.
export ENABLE_CLAUDEAI_MCP_SERVERS=false
