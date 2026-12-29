#!/usr/bin/env bash
# ~/.claude/scripts/block-mcp-mutations.sh
#
# PreToolUse hook for MCP tools, matched with the regex "mcp__.*".
# block-mutations.sh guards Bash and never sees these calls. tests/guards.sh
# holds the cases this is checked against — run it after any change here.
#
# There is no command string to parse here. Every MCP server has its own input
# schema, so the decision keys on the tool NAME. That is sturdier than the Bash
# side rather than weaker: a name cannot hide behind `bash -c` or a pipe.
#
# Verdicts mirror block-mutations.sh: "ask" for the interactive session, "deny"
# for a subagent, since only the main session publishes. Who is asking
# is decided the same way there, and the reasoning lives in that script.
#
# Order of the checks, and why:
#   1. A shell-shaped tool (execute_shell_command, run_terminal, ...) is judged
#      even on an allowlisted server: a server trusted for reads is not trusted
#      to hand out a shell that bypasses both guards and the sandbox.
#   2. An allowlisted server passes: the built-in list, or a server the user
#      names in MORPH_READ_ONLY_SERVERS. Neither overrides check 1.
#   3. A write marker anywhere in the tool name asks.
#   4. A read marker passes. Checked after writes, so get_and_delete is a write.
#   5. Anything else asks: an unclassified tool gets no free pass.
#
# Requires jq. Fails CLOSED (exit 2) if jq is missing or the input is not a
# JSON object.
set -uo pipefail

# Servers whose whole surface is read-only, or whose writes are working-tree
# edits the implementer is meant to make (serena). Matched on the server
# segment of the tool name. The match is exact, never a prefix: another plugin's
# server must not be able to borrow a trusted name (a plugin server is named
# plugin_<plugin>_<server>, so only a plugin called morph can produce
# plugin_morph_context7).
READ_ONLY_SERVERS=(
  "context7"
  "awslabs_aws-documentation-mcp-server"
  "plugin_morph_context7"
  "plugin_devops_aws-documentation"
  "headroom"
  "serena"
)
# The user can extend the list with servers they trust, space-separated and exact
# (no globs, no prefixes), in MORPH_READ_ONLY_SERVERS: `env` of
# claude/settings.json or .claude/settings.local.json, managed settings, or their
# own shell. Same pattern as MORPH_INTERACTIVE_AGENTS below. It never overrides
# the shell-marker check, which runs first.
EXTRA_READ_ONLY_SERVERS=()
_extra_servers="${MORPH_READ_ONLY_SERVERS-}"
read -ra EXTRA_READ_ONLY_SERVERS <<<"${_extra_servers//$'\n'/ }" || true
for i in ${EXTRA_READ_ONLY_SERVERS[@]+"${EXTRA_READ_ONLY_SERVERS[@]}"}; do
  READ_ONLY_SERVERS+=("$i")
done

# `execute` alone is left off: execute_query and execute_workflow are writes,
# not shells, and are caught by WRITE_MARKERS with an honest reason.
SHELL_MARKERS='(^|_)(shell|exec|command|commands|terminal|spawn|process|subprocess)(_|$)'
WRITE_MARKERS='(^|_)(write|create|update|delete|remove|merge|complete|queue|run|trigger|deploy|apply|sync|restart|scale|set|put|post|patch|invoke|abandon|publish|push|approve|vote|execute|exec|insert|drop|replace|install|uninstall|terminate|kill|stop|start|reboot|cancel|archive|rename|move|upload|send|assign|grant|revoke|reset|rollback|restore|enable|disable|attach|detach)(_|$)'
READ_MARKERS='(^|_)(list|get|show|search|read|describe|find|view|status|diff|query|fetch|history)(_|$)'

LOG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/logs/mcp-guard.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null

INPUT_JSON="$(cat)"

if ! command -v jq >/dev/null 2>&1; then
  echo "block-mcp-mutations.sh: jq not found on PATH; failing closed." >&2
  exit 2
fi
# One jq call for validation and every field: this runs on every MCP call.
# @sh quotes each value as a single shell word, so the eval only ever assigns.
# A field that is neither a string nor absent fails closed like bad JSON.
if ! FIELDS="$(printf '%s' "$INPUT_JSON" | jq -r '
    def str: if . == null then "" elif type == "string" then . else error("not a string") end;
    if type != "object" then error("not an object") else
      @sh "TOOL_NAME=\(.tool_name | str)",
      @sh "AGENT_TYPE=\(.agent_type | str)",
      @sh "AGENT_ID=\(.agent_id | str)"
    end' 2>/dev/null)" || [[ -z "$FIELDS" ]]; then
  echo "block-mcp-mutations.sh: cannot read the hook input; failing closed." >&2
  exit 2
fi
eval "$FIELDS"

[[ "$TOOL_NAME" == mcp__* ]] || exit 0

# mcp__<server>__<tool>; the tool segment may itself contain underscores.
REST="${TOOL_NAME#mcp__}"
SERVER="${REST%%__*}"
TOOL="$(printf '%s' "${REST#*__}" | tr '[:upper:]-' '[:lower:]_')"

# Same rule as block-mutations.sh: an agent_id means subagent, and so does an
# agent_type outside the interactive list. Calls from the main session carry its
# agent's name, so the list is needed, and agent_id alone misses a headless
# top-level `claude -p --agent X`. "morph:morph" is the plugin's main agent.
# The list can grow: a main session started as another agent (the `agent` key
# overridden per repository) would otherwise be read as headless and denied
# every live write. The user opts in by naming such agents, space-separated and
# exact (no globs, no prefixes), in MORPH_INTERACTIVE_AGENTS, set in `env` of
# claude/settings.json or .claude/settings.local.json, or in their own shell.
# The agent_id check stays first, so no list entry can unblock a subagent.
INTERACTIVE_AGENTS=("morph:morph")
# read -a splits on whitespace without globbing; empty words vanish.
EXTRA_INTERACTIVE_AGENTS=()
_extra="${MORPH_INTERACTIVE_AGENTS-}"
read -ra EXTRA_INTERACTIVE_AGENTS <<<"${_extra//$'\n'/ }" || true
for i in ${EXTRA_INTERACTIVE_AGENTS[@]+"${EXTRA_INTERACTIVE_AGENTS[@]}"}; do
  INTERACTIVE_AGENTS+=("$i")
done
IS_HEADLESS=false
if [[ -n "$AGENT_ID" ]]; then
  IS_HEADLESS=true
elif [[ -n "$AGENT_TYPE" ]]; then
  IS_HEADLESS=true
  for i in "${INTERACTIVE_AGENTS[@]}"; do
    [[ "$AGENT_TYPE" == "$i" ]] && IS_HEADLESS=false
  done
fi

# Best effort and silent: a PreToolUse hook's stderr reaches the session.
log() {
  { printf '%s\t%s\tagent_type=%s\tagent_id=%s\t%s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$TOOL_NAME" "${AGENT_TYPE:-<none>}" \
      "$([[ -n "$AGENT_ID" ]] && echo yes || echo no)" "$1" >>"$LOG"; } 2>/dev/null || true
}

decide() {
  jq -n --arg d "$1" --arg reason "$2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $reason}}'
  exit 0
}

verdict() {
  if [[ "$IS_HEADLESS" == true ]]; then
    log "deny"
    decide deny "$1 [blocked: only the main session publishes or changes live systems; hand this step back]"
  fi
  log "ask"
  decide ask "$1"
}

if [[ "$TOOL" =~ $SHELL_MARKERS ]]; then
  verdict "MCP tool $TOOL_NAME hands out a shell, which bypasses the Bash guard and the sandbox."
fi

for s in "${READ_ONLY_SERVERS[@]}"; do
  if [[ "$SERVER" == "$s" ]]; then
    log "allow (read-only server)"
    exit 0
  fi
done

if [[ "$TOOL" =~ $WRITE_MARKERS ]]; then
  verdict "MCP tool $TOOL_NAME looks like a write."
fi

if [[ "$TOOL" =~ $READ_MARKERS ]]; then
  log "allow (read-shaped name)"
  exit 0
fi

verdict "MCP server '$SERVER' is not on the read-only list, and $TOOL_NAME does not read like a query."
