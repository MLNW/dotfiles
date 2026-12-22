#!/bin/sh
# Install the Claude Code plugins this dotfile repo expects.
# `claude plugin marketplace add` / `install` write extraKnownMarketplaces and
# enabledPlugins into ~/.claude/settings.json themselves, which is why
# dot_claude/modify_settings.json does not manage those keys.
# Runs on every apply, so plugins removed by hand come back unless dropped from the list below.
set -eu

if ! command -v claude >/dev/null 2>&1; then
  printf 'claude not installed; skipping plugin setup\n' >&2
  exit 0
fi

settings_file="$HOME/.claude/settings.json"

# Reads settings.json and prints the name of the marketplace that comes from GitHub repo $1.
# The CLI stores the source as either {repo} or {url}, depending on its version.
marketplace_name() {
  [ -f "$settings_file" ] || return 0
  jq -r --arg repo "$1" '
    [.extraKnownMarketplaces // {} | to_entries[] |
      select(.value.source.repo == $repo or
        ((.value.source.url // "") | rtrimstr(".git")) == "https://github.com/" + $repo) |
      .key][0] // empty
  ' "$settings_file"
}

# The CLI has no flag for auto-update, so set the key it reads.
enable_auto_update() {
  jq -e --arg name "$1" '.extraKnownMarketplaces[$name].autoUpdate == true' "$settings_file" >/dev/null && return
  updated=$(jq --arg name "$1" '.extraKnownMarketplaces[$name].autoUpdate = true' "$settings_file")
  printf '%s\n' "$updated" >"$settings_file"
}

plugin_is_enabled() {
  [ -f "$settings_file" ] &&
    jq -e --arg plugin "$1" '.enabledPlugins?[$plugin] == true' "$settings_file" >/dev/null
}

install_plugins() {
  for plugin in "$@"; do
    plugin_is_enabled "$plugin" && continue
    claude plugin install "$plugin" || printf 'plugin install failed: %s\n' "$plugin" >&2
  done
}

# Usage: install_marketplace [--auto-update] <github-repo> [plugin...]
install_marketplace() {
  auto_update=false
  if [ "$1" = --auto-update ]; then
    auto_update=true
    shift
  fi
  repo=$1
  shift

  if [ -z "$(marketplace_name "$repo")" ]; then
    claude plugin marketplace add "$repo" || { printf 'marketplace add failed: %s\n' "$repo" >&2; return; }
  fi
  if [ "$auto_update" = true ]; then
    name=$(marketplace_name "$repo")
    if [ -n "$name" ]; then
      enable_auto_update "$name"
    else
      printf 'auto-update not set, marketplace not in settings: %s\n' "$repo" >&2
    fi
  fi
  install_plugins "$@"
}

install_marketplace --auto-update 'mattpocock/skills' \
  'mattpocock-skills@mattpocock'

install_marketplace --auto-update 'DietrichGebert/ponytail' \
  'ponytail@ponytail'

install_marketplace --auto-update 'JuliusBrussee/caveman' \
  'caveman@caveman'

install_marketplace --auto-update 'cursor/plugins' \
  'pstack@cursor-plugins'

install_marketplace 'karanb192/claude-code-hooks'
# Hook guards
install_plugins \
  'case-insensitive-guard@claude-code-hooks' \
  'instructions-audit@claude-code-hooks' \
  'protect-secrets@claude-code-hooks'
# Logging and auditing
install_plugins \
  'cache-tax@claude-code-hooks' \
  'context-hogs@claude-code-hooks' \
  'dead-rules-audit@claude-code-hooks' \
  'session-logger@claude-code-hooks'
