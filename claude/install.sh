#!/usr/bin/env bash
# Install this directory's Claude Code configuration into ~/.claude.
# See ../docs/reference.md for what lands where and why.
set -euo pipefail
shopt -s nullglob   # an empty directory must skip its loop, not link a literal glob

CONF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_HOME="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
BACKUP_DIR="$CLAUDE_HOME/.config-backup/$(date +%Y%m%d-%H%M%S)"
# Every pinned third-party version lives in versions.env at the repository root.
# shellcheck source=../versions.env
. "$CONF_DIR/../versions.env"
# shellcheck source=settings-lib.sh
. "$CONF_DIR/settings-lib.sh"

log()  { printf '  %s\n' "$*"; }
step() { printf '\n%s\n' "$*"; }

link() {
  local src="$1" dst="$CLAUDE_HOME/$2"
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    mkdir -p "$BACKUP_DIR"
    mv "$dst" "$BACKUP_DIR/"
  fi
  mkdir -p "$(dirname "$dst")"
  ln -sfn "$src" "$dst"
  log "$2"
}

step "Linking config"
# Policy is linked: the global instructions and the two mutation guards.
# settings.json is generated, not linked (below). Agents, skills and the learnings loop ship in the
# morph plugin (../plugins/morph); the DevOps knowledge in the devops plugin
# (../plugins/devops). Both are installed below.
link "$CONF_DIR/CLAUDE.md"                 CLAUDE.md
for f in "$CONF_DIR"/scripts/*.sh; do
  link "$f" "scripts/$(basename "$f")"
  chmod +x "$f"
done

# settings.json is a regular file generated from claude/settings.json plus
# ~/.claude/settings.personal.json, which stays out of the repository. Changes
# Claude Code made to it since the last run are folded into the overlay first.
settings_sync

# Earlier versions linked agents/, skills/, docs/ and the learnings scripts from
# this directory. Those files moved into the plugin, so their links now point
# at nothing; a leftover agent would also shadow the plugin's under its old
# name. Remove only dangling links that point into this directory.
for l in "$CLAUDE_HOME"/agents/* "$CLAUDE_HOME"/skills/* "$CLAUDE_HOME"/docs/* "$CLAUDE_HOME"/scripts/*; do
  [ -L "$l" ] && [ ! -e "$l" ] || continue
  case "$(readlink "$l")" in
    "$CONF_DIR"/*) rm "$l"; log "removed stale ${l#"$CLAUDE_HOME"/}" ;;
  esac
done

step "Plugins"
CORE="morph@morph"
DOMAIN="devops@morph"
# Override to test a branch before it is on GitHub, e.g. with a local checkout:
#   MORPH_MARKETPLACE="$PWD" ./install.sh claude
# The default follows the stable channel: it moves only on a tagged release.
# Follow main instead with MORPH_MARKETPLACE=User-Piotr/morph#main.
MARKETPLACE="${MORPH_MARKETPLACE:-${AGENT_CONFIG_MARKETPLACE:-User-Piotr/morph#stable}}"
# Before the rename the marketplace was called agent-config.
OLD_MARKETPLACE="agent-config"

# `claude plugin marketplace add` and `claude plugin install` at user scope
# rewrite ~/.claude/settings.json — keys reordered, "opus" turned into
# "opus[1m]" — even when it already declares the marketplace and enables the
# plugin, which it does. That is noise, not a choice, so the file is generated
# again after the plugin commands instead of being folded into the overlay.
# `marketplace update` and `plugin update` do not write it.

plugin_present() { claude plugin list 2>/dev/null | grep -qF "$1"; }

# One-time migration from the agent-config marketplace; devops goes first
# because it depends on morph. Whether devops was on cannot be carried over:
# the pull that brought this script already replaced the old plugin ids in the
# template. The message below says how to switch it on.
if claude plugin marketplace list 2>/dev/null | grep -qw "$OLD_MARKETPLACE"; then
  for p in "devops@$OLD_MARKETPLACE" "morph@$OLD_MARKETPLACE" "devops-core@$OLD_MARKETPLACE"; do
    plugin_present "$p" && claude plugin uninstall "$p" >/dev/null && log "uninstalled $p"
  done
  claude plugin marketplace remove "$OLD_MARKETPLACE" >/dev/null && log "removed marketplace $OLD_MARKETPLACE (renamed to morph)"
fi

# One-time migration to the release channel: a marketplace registered without a
# ref follows main. Re-add it at the ref; the install loop below restores any
# plugin the removal took with it. Only for a ref-bearing GitHub spec, so a
# local-path override is left alone.
KNOWN_MARKETPLACES="$CLAUDE_HOME/plugins/known_marketplaces.json"
# Never remove a working marketplace for a ref that does not resolve: before the
# first release there is no stable branch, and a failed re-add would leave the
# machine with no marketplace and no plugins. Fall back to the default branch.
case "$MARKETPLACE" in
  *#*)
    MP_REF="${MARKETPLACE#*#}"
    if ! git ls-remote --exit-code "https://github.com/${MARKETPLACE%%#*}.git" \
         "refs/heads/$MP_REF" "refs/tags/$MP_REF" >/dev/null 2>&1; then
      log "ref $MP_REF not found for ${MARKETPLACE%%#*}; staying on the default branch"
      MARKETPLACE="${MARKETPLACE%%#*}"
    fi ;;
esac
case "$MARKETPLACE" in
  *#*)
    if claude plugin marketplace list 2>/dev/null | grep -qw morph \
       && [ -f "$KNOWN_MARKETPLACES" ] \
       && [ -z "$(jq -r '.morph.source.ref // empty' "$KNOWN_MARKETPLACES" 2>/dev/null)" ]; then
      claude plugin marketplace remove morph >/dev/null \
        && log "marketplace morph followed main; re-adding at ${MARKETPLACE#*#}"
    fi ;;
esac

claude plugin marketplace list 2>/dev/null | grep -qw morph \
  || claude plugin marketplace add "$MARKETPLACE" >/dev/null || true

# morph is the core team. devops is a domain plugin: off by default in the
# marketplace (defaultEnabled: false), switched on here by settings.json.
# A present plugin is updated here too: removing a marketplace does not uninstall
# its plugins, so after a channel change they would stay on the old commit.
INSTALLED_PLUGINS="$CLAUDE_HOME/plugins/installed_plugins.json"
plugin_version() {
  jq -r --arg p "$1" '.plugins[$p][0].version // empty' "$INSTALLED_PLUGINS" 2>/dev/null || true
}
for p in "$CORE" "$DOMAIN"; do
  if plugin_present "$p"; then
    before=$(plugin_version "$p")
    if claude plugin update "$p" >/dev/null 2>&1; then
      after=$(plugin_version "$p")
      if [ "$before" != "$after" ]; then
        log "$p ${before:-?} -> ${after:-?}"
      else
        log "$p ${after:-present} (up to date)"
      fi
    else
      log "$p update failed — run: claude plugin update $p"
    fi
  elif claude plugin install "$p" >/dev/null; then
    log "installed $p"
  else
    log "install failed — run: claude plugin install $p"
  fi
done

# The key goes in on stdin, never as an argument: an argument is visible to
# anyone who runs `ps`. A sensitive option is stored outside settings files.
if [ -n "${CONTEXT7_API_KEY:-}" ]; then
  jq -n --arg k "$CONTEXT7_API_KEY" '{context7_api_key: $k}' \
    | claude plugin configure "$CORE" --values-stdin >/dev/null \
    && log "context7 key set" || log "context7 key not set — run /plugin configure $CORE"
else
  log "no CONTEXT7_API_KEY in .env — context7 runs unauthenticated (lower rate limit)"
fi

# Optional third-party skills: Matt Pocock's set (grilling, grill-me, tdd, …),
# pinned to a tag in versions.env, installed only on request:
#   MORPH_WITH_MATTPOCOCK_SKILLS=1 ./install.sh
# morph ships its own copy of grilling and grill-me; with this set on as well
# the two `grilling` skills compete, so keep one of them switched on.
# The choice is personal: it goes to the overlay, never to the template.
if [ "${MORPH_WITH_MATTPOCOCK_SKILLS:-}" = 1 ]; then
  MP_SPEC="mattpocock/skills#$MATTPOCOCK_SKILLS_REF"
  have_ref="$(jq -r '.mattpocock.source.ref // empty' "$KNOWN_MARKETPLACES" 2>/dev/null || true)"
  if [ -n "$have_ref" ] && [ "$have_ref" != "$MATTPOCOCK_SKILLS_REF" ]; then
    claude plugin marketplace remove mattpocock >/dev/null && log "mattpocock skills $have_ref -> $MATTPOCOCK_SKILLS_REF"
  fi
  claude plugin marketplace list 2>/dev/null | grep -qw mattpocock \
    || claude plugin marketplace add "$MP_SPEC" >/dev/null || log "marketplace add failed — run: claude plugin marketplace add $MP_SPEC"
  if plugin_present mattpocock-skills@mattpocock; then
    claude plugin update mattpocock-skills@mattpocock >/dev/null 2>&1 || true
  else
    claude plugin install mattpocock-skills@mattpocock >/dev/null && log "installed mattpocock-skills@mattpocock ($MATTPOCOCK_SKILLS_REF)"
  fi
  MP_DELTA="$(mktemp)"
  jq -n --arg r "$MATTPOCOCK_SKILLS_REF" '{
    extraKnownMarketplaces: {mattpocock: {source: {source: "github", repo: "mattpocock/skills", ref: $r}}},
    enabledPlugins: {"mattpocock-skills@mattpocock": true}}' > "$MP_DELTA"
  OVERLAY="$CLAUDE_HOME/settings.personal.json"
  [ -f "$OVERLAY" ] || echo '{}' > "$OVERLAY"
  if [ "$(settings_merge "$OVERLAY" "$MP_DELTA" | jq -S .)" != "$(jq -S . "$OVERLAY")" ]; then
    settings_fold "$MP_DELTA" "$OVERLAY" "kept in settings.personal.json"
  fi
  rm -f "$MP_DELTA"
fi

settings_generate
PLUGIN_STATE="$(claude plugin list 2>/dev/null | grep -A4 -F "$CORE" || true)"
case "$PLUGIN_STATE" in
  *enabled*) log "$CORE enabled" ;;
  "")        log "WARNING: $CORE is not installed — agents and skills are missing" ;;
  *)         log "WARNING: $CORE is installed but not enabled — check /plugin" ;;
esac
case "$(claude plugin list 2>/dev/null | grep -A4 -F "$DOMAIN" || true)" in
  *"Status: ✔"*) log "$DOMAIN enabled — switch it off in /plugin if you do not need it" ;;
  *)             log "$DOMAIN is installed but off. Switch it on in /plugin, or: claude plugin enable $DOMAIN" ;;
esac
log "(a plugin you switch later is kept in ~/.claude/settings.personal.json by the next ./install.sh)"

# The plugins now provide context7 and aws-documentation. The user-scope copies
# earlier versions registered would run beside them (and an identical one hides
# the plugin's), so they go once the plugin is in place. Matched at line start:
# a plugin's own entry is listed as plugin:morph:context7.
INSTALLED=$(claude mcp list 2>/dev/null || true)
if plugin_present "$CORE"; then
  for n in context7 awslabs.aws-documentation-mcp-server; do
    if printf '%s\n' "$INSTALLED" | grep -q "^$n:"; then
      claude mcp remove "$n" --scope user >/dev/null && log "removed user-scope MCP $n"
    fi
  done
fi

# Agent memory lives in each repository's working tree, so it is not moved from
# here. Name the renames; run them in every repository that has the old paths.
log "in each repository with .claude/agent-memory-local/devops-core-*, rename:"
log "  devops-core-devops-implementer -> morph-implementer"
log "  devops-core-troubleshooter     -> morph-investigator"

step "Global gitignore"
# Claude Code drops machine-local files next to whatever repository it runs
# in. Ignoring them once here beats editing .gitignore in every work tree.
IGNORE="$(git config --global core.excludesFile 2>/dev/null || true)"
IGNORE="${IGNORE/#\~/$HOME}"
[ -n "$IGNORE" ] || IGNORE="${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore"
mkdir -p "$(dirname "$IGNORE")"
# `**/` because a pattern with a slash in the middle is anchored to the
# repository root, and a session started in a subdirectory drops its own .claude/.
for pat in '**/.claude/settings.local.json' '**/.claude/agent-memory/' '**/.claude/agent-memory-local/' '**/.claude/.headroom_wrap_*' '**/.claude/claude-md-review.md'; do
  grep -qxF "$pat" "$IGNORE" 2>/dev/null || { printf '%s\n' "$pat" >> "$IGNORE"; log "$pat"; }
done
log "in $IGNORE"

step "Sandbox dependencies"
# settings.json enables the Bash sandbox. On macOS it needs nothing — Seatbelt
# is part of the OS. On Linux and WSL2 it needs bubblewrap for filesystem
# isolation and socat to relay network traffic; without both, `failIfUnavailable`
# keeps Claude Code from starting.
# Not installed here because it needs root.
if [ "$(uname -s)" = "Darwin" ]; then
  log "macOS: Seatbelt is built in, nothing to install"
else
  MISSING=""
  for b in bwrap socat; do command -v "$b" >/dev/null 2>&1 || MISSING="$MISSING $b"; done
  if [ -n "$MISSING" ]; then
    log "missing:$MISSING"
    log "Claude Code will not start without the sandbox. Install with: sudo apt-get install$MISSING"
  else
    log "bubblewrap and socat present"
  fi
fi

step "Optional tools"
# Routing goes through `headroom wrap claude`, run per session: it writes
# ANTHROPIC_BASE_URL and its selfheal hook to <repo>/.claude/settings.local.json,
# which is project-local and untracked. When the session ends it removes the
# routing and keeps the selfheal hook, which clears a dead proxy's address.
#
# `headroom init --global claude` is deliberately not run. It writes the same
# routing permanently into ~/.claude/settings.json, where the next install
# would fold one machine's paths into settings.personal.json.
# There is no user-level settings.local.json to send it to instead: Claude Code
# reads that file only as the local settings of the project it was started in.
#
# `wrap` also registers headroom's MCP server in ~/.claude.json on every run,
# with the proxy's current port, so nothing here registers it.
# Pinned in versions.env (read at the top), extras included: `uv tool install
# --force` replaces the whole tool environment, so a pin without its extras
# drops them. A different installed version is replaced, up or down, so every
# machine runs the pin. A matching version is also reinstalled when the probe
# module cannot be imported, which repairs an environment that lost its extras.
# uv tool list prints "<name> v<version>" per tool.
# Usage: pin_tool <name> <version> [extras] [probe-module]
pin_tool() {
  local name="$1" version="$2" extras="${3:-}" probe="${4:-}" have spec py
  spec="$name==$version"
  [ -n "$extras" ] && spec="${name}[${extras}]==${version}"
  have=$(uv tool list 2>/dev/null | awk -v n="$name" '$1 == n { sub(/^v/, "", $2); print $2 }')
  if [ "$have" = "$version" ]; then
    [ -n "$probe" ] || return 1
    py="$(uv tool dir 2>/dev/null)/$name/bin/python"
    # No python at the expected path: say so, but do not reinstall, or an
    # unfamiliar uv layout would reinstall on every run.
    if [ ! -x "$py" ]; then
      log "$name $have: cannot check its extras ($extras), no python at $py"
      return 1
    fi
    "$py" -c "import $probe" >/dev/null 2>&1 && return 1
    log "$name $have is missing extras ($extras); reinstalling"
  elif [ -n "$have" ]; then
    log "$name $have -> $version"
  fi
  uv tool install --force "$spec"
}
# Both tools are installed only on request, and one that is already here is kept
# at the pin:
#   MORPH_WITH_HEADROOM=1 MORPH_WITH_GRAPHIFY=1 ./install.sh
# Usage: wanted <flag value> <tool>
wanted() { [ "$1" = 1 ] || uv tool list 2>/dev/null | awk -v n="$2" '$1 == n { found = 1 } END { exit !found }'; }
# Headroom uploads usage statistics unless told not to. bin/morph turns that off
# for its own sessions; this line covers `headroom` started by hand. A setting
# already in the profile is left alone.
beacon_off() {
  local rc sh="${SHELL:-}"
  case "${sh##*/}" in
    zsh) rc="${ZDOTDIR:-$HOME}/.zshrc" ;;
    bash) if [ "$(uname -s)" = Darwin ]; then rc="$HOME/.bash_profile"; else rc="$HOME/.bashrc"; fi ;;
    *) log "add to your shell profile: export HEADROOM_BEACON=off"; return 0 ;;
  esac
  if grep -qsE '^[^#]*HEADROOM_BEACON=' "$rc"; then
    log "HEADROOM_BEACON already set in $rc"
  elif printf '\n# Added by morph: no usage upload from Headroom\nexport HEADROOM_BEACON=off\n' >> "$rc"; then
    log "Headroom usage upload switched off in $rc (open a new terminal)"
  else
    log "could not write $rc — add: export HEADROOM_BEACON=off"
  fi
}
if wanted "${MORPH_WITH_HEADROOM:-}" headroom-ai; then
  pin_tool headroom-ai "$HEADROOM_VERSION" "$HEADROOM_EXTRAS" mcp || true
  HEADROOM_PY="$(uv tool dir 2>/dev/null)/headroom-ai/bin/python"
  if [ ! -x "$HEADROOM_PY" ] || ! "$HEADROOM_PY" -c 'import mcp' >/dev/null 2>&1; then
    log "headroom MCP extras missing or unverifiable — run: uv tool install --force 'headroom-ai[$HEADROOM_EXTRAS]==$HEADROOM_VERSION'"
  fi
  log "headroom $HEADROOM_VERSION    verify with: headroom doctor"
  beacon_off
else
  log "headroom not installed (optional): MORPH_WITH_HEADROOM=1 ./install.sh"
fi
# pin_tool returns 1 when the pin is already healthy, so graphify's skill
# is registered only after a fresh install or a version change.
if wanted "${MORPH_WITH_GRAPHIFY:-}" graphifyy; then
  if pin_tool graphifyy "$GRAPHIFY_VERSION" "$GRAPHIFY_EXTRAS"; then graphify install --platform claude; fi
  log "graphify $GRAPHIFY_VERSION"
else
  log "graphify not installed (optional): MORPH_WITH_GRAPHIFY=1 ./install.sh"
fi

step "Launcher"
# The launcher is a symlink into this clone, like the guards. An unrelated
# `morph` already on that path is left alone.
BIN_DIR="$HOME/.local/bin"
mkdir -p "$BIN_DIR"
if [ -e "$BIN_DIR/morph" ] && [ ! -L "$BIN_DIR/morph" ]; then
  log "$BIN_DIR/morph exists and is not ours — start sessions with: bash $CONF_DIR/bin/morph"
else
  ln -sfn "$CONF_DIR/bin/morph" "$BIN_DIR/morph"
  log "start sessions with: morph"
  log "give agents their own AWS and Kubernetes access: morph identity help"
  case ":$PATH:" in *":$BIN_DIR:"*) ;; *) log "$BIN_DIR is not on PATH — add it to your shell profile" ;; esac
fi

step "Done"
log "restart Claude Code to pick up hooks and env changes"
[ -d "$BACKUP_DIR" ] && log "files replaced on first install are in $BACKUP_DIR"
exit 0
