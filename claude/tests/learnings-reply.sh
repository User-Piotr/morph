#!/usr/bin/env bash
# Checks learnings_parse in plugins/morph/scripts/learnings-reply.sh.
#
#   bash claude/tests/learnings-reply.sh
#
# Exit status is the number of failing rows.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../plugins/morph/scripts/learnings-reply.sh
. "$ROOT/plugins/morph/scripts/learnings-reply.sh"
FAIL=0; PASS=0

# row <label> <reply> <want FIRST> <want first line of ENTRY>
row() {
  learnings_parse "$2"
  local got_entry; got_entry="$(printf '%s\n' "$ENTRY" | head -n 1)"
  if [[ "$FIRST" == "$3" && "$got_entry" == "$4" ]]; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); printf 'FAIL  %s: FIRST=%q ENTRY=%q\n' "$1" "$FIRST" "$got_entry"; fi
}

row "marker first, proposal"      $'PROPOSAL\n## 2026-12-09 — x\n- a'  PROPOSAL '## 2026-12-09 — x'
row "text before proposal"        $'Note.\nPROPOSAL\n## 2026-12-09 — x'  PROPOSAL '## 2026-12-09 — x'
row "marker first, nothing"       $'NOTHING\nwhy'                      NOTHING  why
row "text before nothing"         $'Preamble.\nNOTHING\nwhy'           NOTHING  why
row "nothing with inline reason"  'NOTHING. reason'                    NOTHING.reason ''
row "no marker stays unparsed"    $'Just prose.\nMore prose.'          Justprose. 'More prose.'
row "PROPOSAL inside prose is not a marker" $'I would PROPOSAL x\nNOTHING\nwhy' NOTHING why

echo "passed $PASS, failed $FAIL"
exit "$FAIL"
