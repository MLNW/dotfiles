#!/usr/bin/env bash
# Render representative Claude Code status payloads and verify key segments.
# Run from this source tree with: bash dot_claude/executable_statusline-smoke.sh
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STATUSLINE="$HERE/executable_statusline.sh"
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

require() {
  command -v "$1" >/dev/null 2>&1 || {
    printf 'missing required command: %s\n' "$1" >&2
    exit 1
  }
}

strip_ansi() {
  sed $'s/\033\\[[0-9;]*m//g'
}

run_case() {
  local name=$1 payload=$2 expected output plain
  shift 2

  output=$(printf '%s\n' "$payload" | bash "$STATUSLINE")
  plain=$(printf '%s' "$output" | strip_ansi)
  printf '%-12s %s\n' "$name" "${output//$'\n'/ ⏎ }"

  for expected in "$@"; do
    if ! grep -Fq -- "$expected" <<<"$plain"; then
      printf 'FAIL %s: expected %q in %q\n' "$name" "$expected" "$plain" >&2
      exit 1
    fi
  done
}

require bash
require jq
require git
require date
require awk
[ -f "$STATUSLINE" ] || { printf 'statusline not found: %s\n' "$STATUSLINE" >&2; exit 1; }

cat >"$TMPDIR/transcript.jsonl" <<'EOF'
{"type":"assistant","message":{"usage":{"cache_read_input_tokens":790,"cache_creation_input_tokens":110,"input_tokens":100}}}
EOF

now=$(date +%s)

run_case 'compact' \
  '{"model":{"display_name":"Sonnet"},"effort":{"level":"medium"},"workspace":{"current_dir":"/tmp"},"context_window":{"used_percentage":12,"context_window_size":200000},"cost":{"total_cost_usd":0.04}}' \
  'Sonnet medium [200k]' 'ctx 12%' '$0.04'

run_case 'limits' \
  "{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"/tmp\"},\"context_window\":{\"used_percentage\":55,\"context_window_size\":1000000},\"rate_limits\":{\"five_hour\":{\"used_percentage\":60,\"resets_at\":$((now + 9030))},\"seven_day\":{\"used_percentage\":40,\"resets_at\":$((now + 303000))}},\"cost\":{}}" \
  'Opus [1m]' 'ctx 55%' '60%~>120%' '40%~>80%'

weekly() {  # name, seconds until reset, date format of the expected label
  run_case "$1" \
    "{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"/tmp\"},\"rate_limits\":{\"seven_day\":{\"used_percentage\":40,\"resets_at\":$((now + $2))}},\"cost\":{}}" \
    "• $(date -d "@$((now + $2))" "+$3") 40%"
}
weekly 'week-far' 90000 '%a'
weekly 'week-near' 85800 '%H:%M'
weekly 'week-soon' 1800 '%H:%M'

run_case 'cache' \
  "{\"model\":{\"display_name\":\"Haiku\"},\"workspace\":{\"current_dir\":\"/tmp\"},\"transcript_path\":\"$TMPDIR/transcript.jsonl\",\"cost\":{}}" \
  'Haiku' 'cache 79%'

sed -i.bak 's/:790,/:800,/; s/:110,/:100,/' "$TMPDIR/transcript.jsonl"
if printf '{"model":{"display_name":"Haiku"},"transcript_path":"%s","cost":{}}' "$TMPDIR/transcript.jsonl" |
  bash "$STATUSLINE" | grep -q cache; then
  printf 'FAIL cache-high: cache must be hidden from 80%%\n' >&2; exit 1
fi

# Idle time shows only when the agent has stopped.
expect_idle() {  # name, expected text ("" = no idle segment), transcript lines on stdin
  local name=$1 expected=$2 actual
  cat >"$TMPDIR/idle.jsonl"
  actual=$(printf '{"model":{"display_name":"Opus"},"workspace":{"current_dir":"/tmp"},"transcript_path":"%s","cost":{}}' \
    "$TMPDIR/idle.jsonl" | bash "$STATUSLINE" | strip_ansi | grep -oE 'idle [0-9dhm ]*[dhm]' || true)
  printf '%-12s idle: %q\n' "$name" "$actual"
  [ "$actual" = "$expected" ] || {
    printf 'FAIL %s: expected %q, got %q\n' "$name" "$expected" "$actual" >&2; exit 1; }
}
iso() { jq -rn --argjson t "$((now - $1))" '$t | todateiso8601 | sub("Z$"; ".123Z")'; }
entry() {  # type, seconds ago, stop_reason, text
  jq -cn --arg type "$1" --arg ts "$(iso "$2")" --arg stop "$3" --arg text "$4" \
    '{type: $type, timestamp: $ts, message: {stop_reason: $stop, content: $text}}'
}
entry assistant 750 end_turn done | expect_idle 'idle-min' 'idle 12m'
entry assistant 11130 end_turn done | expect_idle 'idle-hours' 'idle 3h 5m'
entry assistant 187230 end_turn done | expect_idle 'idle-days' 'idle 2d 4h'
entry assistant 5 end_turn done | expect_idle 'idle-fresh' ''
entry assistant 750 tool_use '' | expect_idle 'idle-tool' ''
{ entry assistant 750 end_turn done; entry user 700 '' 'go on'; } | expect_idle 'idle-working' ''
{ entry assistant 750 end_turn done; entry user 700 '' '<command-name>/model</command-name>'; } | expect_idle 'idle-command' 'idle 12m'
{ echo '{"type":'; entry assistant 750 end_turn done; } | expect_idle 'idle-damaged' 'idle 12m'
entry user 750 '' '[Request interrupted by user]' | expect_idle 'idle-stopped' 'idle 12m'

{ sed 's/:800,/:100,/' "$TMPDIR/transcript.jsonl"; entry assistant 750 end_turn done
  echo '{"type":"system","subtype":"turn_duration","durationMs":3600000}'
  echo '{"type":"system","subtype":"turn_duration","durationMs":330000}'; } >"$TMPDIR/order.jsonl"
run_case 'order' \
  "{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"/tmp\"},\"context_window\":{\"used_percentage\":12},\"transcript_path\":\"$TMPDIR/order.jsonl\",\"cost\":{\"total_cost_usd\":0.04}}" \
  'ctx 12% • idle 12m • cache 33% • $0.04 • 1h 5m'

# Git info lives on row 2; a linked worktree adds "@<worktree dir>".
git init -q -b main "$TMPDIR/repo"
git -C "$TMPDIR/repo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$TMPDIR/repo" worktree add -q -b feature "$TMPDIR/wt" >/dev/null

row2() {  # payload -> second row, ANSI stripped ("" when there is only one row)
  printf '%s\n' "$1" | bash "$STATUSLINE" | sed -n 2p | strip_ansi
}
expect_row2() {
  local name=$1 payload=$2 expected=$3 actual
  actual=$(row2 "$payload")
  printf '%-12s row2: %q\n' "$name" "$actual"
  [ "$actual" = "$expected" ] || {
    printf 'FAIL %s: expected row 2 %q, got %q\n' "$name" "$expected" "$actual" >&2; exit 1; }
}

expect_row2 'git' \
  "{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"$TMPDIR/repo\"},\"pr\":{\"number\":42},\"cost\":{}}" \
  'main #42'

printf 'one\ntwo\n' >"$TMPDIR/repo/file"
git -C "$TMPDIR/repo" add file
git -C "$TMPDIR/repo" -c user.email=t@t -c user.name=t commit -q -m file
printf 'one\nthree\nfour\n' >"$TMPDIR/repo/file"
expect_row2 'git-changes' \
  "{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"$TMPDIR/repo\"},\"cost\":{}}" \
  'main +2/-1'

expect_row2 'worktree' \
  "{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"$TMPDIR/wt\"},\"cost\":{}}" \
  'feature @wt'

expect_row2 'no-git' \
  '{"model":{"display_name":"Opus"},"workspace":{"current_dir":"/tmp"},"cost":{}}' \
  ''

printf 'statusline smoke test passed\n'
