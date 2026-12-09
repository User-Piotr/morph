#!/usr/bin/env bash
# plugins/morph/scripts/learnings-reply.sh
#
# Sourced by learnings-queue.sh and claude/tests/learnings-reply.sh.
# learnings_parse <reply> sets MARK (line of the marker, empty if none),
# FIRST (that line without whitespace) and ENTRY (everything after it).
# The marker should be the first line, but the child sometimes writes a
# sentence before it; take the first line that is a marker, and what follows.

# shellcheck disable=SC2034  # FIRST and ENTRY are read by the caller
learnings_parse() {
  local reply="$1"
  MARK="$(printf '%s\n' "$reply" | grep -n -m1 -E '^[[:space:]]*(PROPOSAL[[:space:]]*$|NOTHING)' | cut -d: -f1)"
  FIRST="$(printf '%s\n' "$reply" | sed -n "${MARK:-1}p" | tr -d '[:space:]')"
  ENTRY="$(printf '%s\n' "$reply" | tail -n +"$(( ${MARK:-1} + 1 ))")"
}
