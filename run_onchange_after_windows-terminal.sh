#!/bin/sh
# Merge my settings into Windows Terminal's settings.json on the Windows host of a WSL machine.
# Profiles and the default profile differ per machine, so they are left alone.
# Exits 0 where there is nothing to do. Exits 1 on real failures, so chezmoi retries on the next apply.
# Keep this script's name sorting last: a failing script stops the ones after it.
set -eu

skip() { printf 'windows-terminal: %s; skipping\n' "$1" >&2; exit 0; }
fail() { printf 'windows-terminal: %s\n' "$1" >&2; exit 1; }

if ! command -v powershell.exe >/dev/null 2>&1 || ! command -v wslpath >/dev/null 2>&1; then
  skip 'no Windows host reachable'
fi
command -v jq >/dev/null 2>&1 || fail 'jq is missing; install it and run chezmoi apply again'

# shellcheck disable=SC2016 # PowerShell expands $env, not sh
win_dir=$(timeout 30 powershell.exe -NoProfile -NonInteractive -Command \
  '[Console]::OutputEncoding = [Text.Encoding]::UTF8; $env:LOCALAPPDATA' </dev/null | tr -d '\r')
[ -n "$win_dir" ] || fail 'could not get LOCALAPPDATA from powershell.exe'
app_data=$(wslpath -u "$win_dir") || fail "could not convert path: $win_dir"
[ -d "$app_data" ] || fail "not reachable from WSL: $app_data"

# sendInput ESC + CR is Alt+Enter, which Claude Code reads as a newline, also inside tmux.
# The null id unbinds ctrl+v, so terminal apps receive it.
managed=$(cat <<'JSON'
{
  "copyFormatting": "none",
  "copyOnSelect": false,
  "profiles": { "defaults": { "font": { "face": "MesloLGS NF", "size": 10 } } },
  "actions": [
    { "id": "User.sendInput.shiftEnter", "command": { "action": "sendInput", "input": "\u001b\r" } },
    { "id": "User.splitPane.A6751878", "command": { "action": "splitPane", "split": "auto", "splitMode": "duplicate" } },
    { "id": "User.find", "command": "find" },
    { "id": "User.copy.644BA8F2", "command": { "action": "copy", "singleLine": false } }
  ],
  "keybindings": [
    { "id": "User.sendInput.shiftEnter", "keys": "shift+enter" },
    { "id": "User.splitPane.A6751878", "keys": "alt+shift+d" },
    { "id": "User.find", "keys": "ctrl+shift+f" },
    { "id": null, "keys": "ctrl+v" },
    { "id": "User.copy.644BA8F2", "keys": "ctrl+c" }
  ]
}
JSON
)

tmp=
trap '[ -z "$tmp" ] || rm -f "$tmp"' EXIT

merge() {
  # -e also rejects an empty file, which jq otherwise accepts.
  current=$(jq -e . "$1") || fail "not plain JSON (comments?), left unchanged: $1"
  merged=$(printf '%s\n' "$current" | jq --indent 4 --argjson m "$managed" '
    def replace_by(f; $new): map(select(f as $k | any($new[]; f == $k) | not)) + $new;
    . as $old | . * $m
    | .actions = (($old.actions // []) | replace_by(.id; $m.actions))
    | .keybindings = (($old.keybindings // []) | replace_by(.keys; $m.keybindings))
  ') || fail "could not merge, left unchanged: $1"
  [ "$(printf '%s\n' "$merged" | jq .)" != "$current" ] || return 0

  # Write beside the target, then rename, so an interrupted run never leaves a partial file.
  tmp=$(mktemp "$1.XXXXXX") || fail "cannot write beside $1"
  printf '%s\n' "$merged" >"$tmp" || fail "could not write $tmp"
  cp "$1" "$1.chezmoi.bak" || fail "could not back up $1"
  mv "$tmp" "$1" || fail "could not replace $1"
  tmp=
  printf 'windows-terminal: updated %s\n' "$1"
}

found=false
# Store release, Store preview, unpackaged install
for file in \
  "$app_data/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json" \
  "$app_data/Packages/Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe/LocalState/settings.json" \
  "$app_data/Microsoft/Windows Terminal/settings.json"; do
  [ -f "$file" ] || continue
  found=true
  merge "$file"
done
[ "$found" = true ] || skip 'no Windows Terminal settings.json found'
