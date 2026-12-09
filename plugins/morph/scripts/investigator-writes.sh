#!/usr/bin/env bash
# plugins/morph/scripts/investigator-writes.sh
#
# PreToolUse hook on Edit, Write and NotebookEdit. morph:investigator is
# read-only apart from its own memory directory; its prompt says so, and this
# makes the file tools hold to it. Every other agent, and the main session,
# passes untouched.
#
# Bash is not covered: a shell redirect or `sed -i` can still write inside the
# sandbox's writable paths. This closes the file tools, the obvious route.
set -uo pipefail

deny() {
  jq -n --arg r "$1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
  exit 0
}

INPUT="$(cat)"
if ! command -v jq >/dev/null 2>&1; then
  # Cannot tell who is asking; refuse only what is plainly the investigator.
  [[ "$INPUT" == *'"morph:investigator"'* ]] && { echo "investigator-writes.sh: jq not found; failing closed." >&2; exit 2; }
  exit 0
fi

AGENT_TYPE="$(jq -r '.agent_type // empty' <<<"$INPUT" 2>/dev/null)"
AGENT_ID="$(jq -r '.agent_id // empty' <<<"$INPUT" 2>/dev/null)"
[[ "$AGENT_TYPE" == "morph:investigator" && -n "$AGENT_ID" ]] || exit 0

CWD="$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null)"
TARGET="$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$INPUT" 2>/dev/null)"
[[ -n "$CWD" && -n "$TARGET" ]] || deny "morph:investigator is read-only; describe the change in your summary instead."

ROOT="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$CWD")"
MEMORY="$(realpath -m -- "$ROOT/.claude/agent-memory-local/morph-investigator")"
[[ "$TARGET" == /* ]] || TARGET="$CWD/$TARGET"
TARGET="$(realpath -m -- "$TARGET")"

[[ "$TARGET" == "$MEMORY"/* ]] && exit 0
deny "morph:investigator is read-only outside $MEMORY; describe the change in your summary instead."
