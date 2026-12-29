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

# resolve PATH: absolute path with symlinks followed; missing parts are allowed.
# `realpath -m` does this, but only in GNU coreutils. Fails on a symlink loop and
# on `..` below a missing directory.
resolve() {
  local p="${1%/}" rest="" link n=0
  while [[ ! -d "$p" || -L "$p" ]]; do
    if [[ -L "$p" ]]; then
      (( ++n <= 40 )) || return 1
      link="$(readlink "$p")"
      if [[ "$link" == /* ]]; then p="$link"; else p="$(dirname -- "$p")/$link"; fi
    else
      rest="/$(basename -- "$p")$rest"
      p="$(dirname -- "$p")"
    fi
  done
  [[ "$rest/" != */../* ]] || return 1
  p="$(cd -P -- "$p" && pwd -P)" && printf '%s%s' "${p%/}" "$rest"
}

ROOT="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$CWD")"
MEMORY="$(resolve "$ROOT/.claude/agent-memory-local/morph-investigator")" || MEMORY=""
[[ "$TARGET" == /* ]] || TARGET="$CWD/$TARGET"
TARGET="$(resolve "$TARGET")" || TARGET=""

[[ -n "$MEMORY" && "$TARGET" == "$MEMORY"/* ]] && exit 0
deny "morph:investigator is read-only outside $MEMORY; describe the change in your summary instead."
