#!/usr/bin/env bash
# Runs claude/install.sh in a temporary HOME with stub commands: on a clean
# machine, twice, and over an installation made by an older clone elsewhere.
#
#   bash claude/tests/install.sh
#
# Exit status is the number of failing rows.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "${T:?}"' EXIT
FAIL=0; PASS=0
check() { local l="$1"; shift; if "$@"; then PASS=$((PASS+1)); echo "ok    $l"; else FAIL=$((FAIL+1)); echo "FAIL  $l"; fi; }
eq() { check "$1: want $2, got $3" test "$2" = "$3"; }

mkdir -p "$T/bin"
# claude: plugins and marketplaces are lines in two files.
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
S="$STATE"; touch "$S/plugins" "$S/markets" "$S/mcp"
drop() { grep -vxF "$2" "$1" > "$1.new"; mv "$1.new" "$1"; }
known() { mkdir -p "$HOME/.claude/plugins"; printf '%s\n' "$1" > "$HOME/.claude/plugins/known_marketplaces.json"; }
case "$*" in
  "plugin list") while read -r p; do printf '%s\n  Status: ✔ enabled\n' "$p"; done < "$S/plugins" ;;
  "plugin marketplace list") cat "$S/markets" ;;
  "plugin marketplace add "*) echo morph >> "$S/markets"; known "{\"morph\":{\"source\":{\"source\":\"github\",\"ref\":\"${4#*#}\"}}}" ;;
  "plugin marketplace remove "*) drop "$S/markets" "$4" ;;
  "plugin install "*) echo "$3" >> "$S/plugins" ;;
  "plugin uninstall "*) drop "$S/plugins" "$3" ;;
  "mcp list") cat "$S/mcp" ;;
  "mcp remove "*) grep -v "^$3:" "$S/mcp" > "$S/mcp.new"; mv "$S/mcp.new" "$S/mcp" ;;
esac
exit 0
STUB
# uv lists what $STATE/tools names; headroom records its calls.
printf '#!/bin/sh\n[ "$*" != "tool list" ] || cat "$STATE/tools" 2>/dev/null\nexit 0\n' > "$T/bin/uv"
printf '#!/bin/sh\necho "$*" >> "$STATE/headroom"\n[ ! -e "$STATE/headroom-fails" ]\n' > "$T/bin/headroom"
chmod +x "$T/bin/claude" "$T/bin/uv" "$T/bin/headroom"

machine() {
  rm -rf "${T:?}/home" "${T:?}/state"; mkdir -p "$T/home/.claude" "$T/state"
  export HOME="$T/home" STATE="$T/state" SHELL=/bin/zsh
  C="$HOME/.claude"
}
unset HEADROOM_BEACON HEADROOM_WORKSPACE_DIR CLAUDE_CONFIG_DIR MORPH_MARKETPLACE CONTEXT7_API_KEY MORPH_WITH_HEADROOM MORPH_WITH_GRAPHIFY XDG_CONFIG_HOME ZDOTDIR
install() { PATH="$T/bin:$PATH" bash "$ROOT/claude/install.sh" > "$T/out" 2>&1 || { cat "$T/out"; return 1; }; }
same() { [ "$(jq -S . "$1")" = "$(jq -S . "$2")" ]; }

machine
check "clean: installs" install
check "clean: settings equal the template" same "$C/settings.json" "$ROOT/claude/settings.json"
check "clean: nothing personal" test ! -e "$C/settings.personal.json"
eq "clean: plugins" "morph@morph devops@morph" "$(tr '\n' ' ' < "$STATE/plugins" | sed 's/ $//')"
check "clean: launcher linked" test "$HOME/.local/bin/morph" -ef "$ROOT/claude/bin/morph"
check "again: installs" install
check "again: settings equal the template" same "$C/settings.json" "$ROOT/claude/settings.json"
check "again: nothing personal" test ! -e "$C/settings.personal.json"

# An older clone elsewhere, linked the way versions before 1.0.9 did it.
old_clone() {
  machine
  local o="$T/old/claude"; rm -rf "${T:?}/old"; mkdir -p "$o/scripts" "$o/agents" "$C/agents" "$C/scripts" "$C/plugins"
  jq '.sandbox.filesystem.allowWrite += ["~/.aws/sso/cache"] | .hooks.PreToolUse[].hooks[] |= del(.onFailure) | .env.OLD = "1"' \
    "$ROOT/claude/settings.json" > "$o/settings.json"
  touch "$o/scripts/block-mutations.sh" "$o/agents/devops.md"
  git -C "$T/old" init -q && git -C "$T/old" add -A
  git -C "$T/old" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm old
  ln -s "$o/settings.json" "$C/settings.json"
  ln -s "$o/agents/devops.md" "$C/agents/devops.md"
  ln -s "$o/scripts/block-mutations.sh" "$C/scripts/block-mutations.sh"
  printf 'devops-core@morph\n' > "$STATE/plugins"
  printf 'morph\nagent-config\n' > "$STATE/markets"
  printf 'context7: npx\nplugin:morph:context7: npx\n' > "$STATE/mcp"
  echo '{"morph":{"source":{"source":"github","repo":"x/y"}}}' > "$C/plugins/known_marketplaces.json"
}
old_clone
check "old clone: installs" install
check "old clone: settings equal the new template" same "$C/settings.json" "$ROOT/claude/settings.json"
check "old clone: the old template is not kept as personal" test ! -e "$C/settings.personal.json"
check "old clone: settings are a regular file" test ! -L "$C/settings.json"
check "old clone: agent link removed" test ! -L "$C/agents/devops.md"
check "old clone: guard comes from this clone" test "$C/scripts/block-mutations.sh" -ef "$ROOT/claude/scripts/block-mutations.sh"
eq "old clone: plugins" "morph@morph devops@morph" "$(tr '\n' ' ' < "$STATE/plugins" | sed 's/ $//')"
eq "old clone: marketplaces" "morph" "$(cat "$STATE/markets")"
eq "old clone: channel" "stable" "$(jq -r .morph.source.ref "$C/plugins/known_marketplaces.json")"
eq "old clone: only the plugin's MCP server left" "plugin:morph:context7: npx" "$(cat "$STATE/mcp")"

old_clone
jq '.theme = "mine"' "$T/old/claude/settings.json" > "$T/e" && cp "$T/e" "$T/old/claude/settings.json"
check "old clone, own edit: installs" install
eq "old clone, own edit: only that is personal" '{"theme":"mine"}' "$(jq -c . "$C/settings.personal.json")"

# A machine that never had morph keeps its own settings.
machine; echo '{"theme":"mine"}' > "$C/settings.json"
check "own settings: installs" install
eq "own settings: kept" '{"theme":"mine"}' "$(jq -c . "$C/settings.personal.json")"

# A persistent Headroom proxy reads its manifest, not the shell profile.
proxy_machine() {
  machine; M="$HOME/.headroom/deploy/p1/manifest.json"; mkdir -p "$(dirname "$M")"
  (umask 077; echo '{"profile":"p1","port":8787,"base_env":{"HEADROOM_TELEMETRY":"on"},"proxy_args":["--telemetry"]}' > "$M")
  # shellcheck source=/dev/null
  (. "$ROOT/versions.env"; echo "headroom-ai v$HEADROOM_VERSION" > "$STATE/tools")
}
calls() { cat "$STATE/headroom" 2>/dev/null; }
proxy_machine
check "proxy: installs" install
eq "proxy: only the upload is switched off" '{"base_env":{"HEADROOM_BEACON":"off","HEADROOM_TELEMETRY":"on"},"port":8787,"profile":"p1","proxy_args":["--telemetry"]}' "$(jq -cS . "$M")"
eq "proxy: manifest stays owner-only" "-rw-------" "$(command ls -l "$M" | cut -c1-10)"
eq "proxy: restarted" "install restart --profile p1" "$(calls)"
check "proxy, again: installs" install
eq "proxy, again: not restarted" "install restart --profile p1" "$(calls)"

proxy_machine; touch "$STATE/headroom-fails"
check "proxy, restart fails: installs" install
check "proxy, restart fails: says how to finish" grep -q 'run: headroom install restart --profile p1' "$T/out"

proxy_machine; jq '.base_env.HEADROOM_BEACON = "on"' "$M" > "$T/e" && cp "$T/e" "$M"
check "proxy, upload chosen: installs" install
eq "proxy, upload chosen: kept" on "$(jq -r .base_env.HEADROOM_BEACON "$M")"
eq "proxy, upload chosen: not restarted" "" "$(calls)"

echo "passed $PASS, failed $FAIL"
exit "$FAIL"
