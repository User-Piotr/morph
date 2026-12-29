#!/usr/bin/env bash
# plugins/morph/scripts/learnings-pending.sh
#
# SessionStart hook. Reports unapplied learnings proposals left by earlier
# sessions in this repository.
#
# SessionStart is one of the four events whose stdout Claude Code adds to the
# model's context (the others are UserPromptSubmit, UserPromptExpansion and
# PostModelSwitch). That is the whole reason review happens at the start of a
# session rather than at the end of the previous one: at SessionEnd there is
# nowhere to put the text.
set -uo pipefail

[[ -n "${CLAUDE_LEARNINGS_CHILD:-}" ]] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT="$(cat)"
CWD="$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null)"

REPO="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null)"
[[ -n "$REPO" ]] || exit 0

# learnings-queue.sh writes to the main checkout, a session in a worktree to the
# worktree: read the worktree's file, or the main checkout's when it has none.
REVIEW="$REPO/.claude/claude-md-review.md"
if [[ ! -f "$REVIEW" ]]; then
  COMMON="$(git -C "$CWD" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  REVIEW="${COMMON%/*}/.claude/claude-md-review.md"
fi

# Entry headings look like `## 2026-09-12 — title`; applied ones carry APPLIED.
# Count only DATED headings: a file titled `## Proposed learnings` would
# otherwise read as one pending entry forever, a reminder nobody can clear.
PENDING="$(grep -E '^## [0-9]{4}-[0-9]{2}-[0-9]{2}' "$REVIEW" 2>/dev/null | grep -vc 'APPLIED')" || PENDING=0

# Suggest consolidation, never run it: more than 5 unreviewed proposals, or an
# agent-maintained section past ~60 bullets or ~8 KB. Sections are the
# `## ... (agent-maintained)` headings of AGENTS.md, up to the next `## `.
BULLETS=0
BYTES=0
if [[ -f "$REPO/AGENTS.md" ]]; then
  read -r BULLETS BYTES < <(awk '
    /^## / { on = ($0 ~ /\(agent-maintained\)/); next }
    on { bytes += length($0) + 1; if ($0 ~ /^[-*] /) bullets++ }
    END { print bullets + 0, bytes + 0 }' "$REPO/AGENTS.md")
fi
SUGGEST=""
if [[ "$PENDING" -gt 5 || "${BULLETS:-0}" -gt 60 || "${BYTES:-0}" -gt 8192 ]]; then
  SUGGEST="The agent-maintained memory has grown (${PENDING} pending, ${BULLETS} bullets, ${BYTES} bytes); suggest consolidating it with morph:learnings when the task pauses, and do not run it unprompted."
fi
[[ "$PENDING" -gt 0 || -n "$SUGGEST" ]] || exit 0

if [[ "$PENDING" -gt 0 ]]; then

  printf '%s unapplied learnings proposal(s) sit in %s, queued by earlier sessions in this repository. Nothing there is in effect until a human moves it into AGENTS.md. Raise them when the current task reaches a natural pause — summarise each in a line and ask whether to apply, edit, or drop it. Do not apply them unprompted. Compare each against what AGENTS.md says now: an entry whose content is already there was applied and never marked, so offer to append " — APPLIED" to its heading instead of raising it again next session.\n' "$PENDING" "$REVIEW"
fi
[[ -z "$SUGGEST" ]] || printf '%s\n' "$SUGGEST"
exit 0
