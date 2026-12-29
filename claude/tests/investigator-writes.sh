#!/usr/bin/env bash
# Checks plugins/morph/scripts/investigator-writes.sh: morph:investigator may
# write only inside its memory directory; nobody else is affected.
#
#   bash claude/tests/investigator-writes.sh
#
# Exit status is the number of failing rows.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$ROOT/plugins/morph/scripts/investigator-writes.sh"
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
git -C "$T" init -q
mkdir -p "$T/sub" "$T/.claude/agent-memory-local/morph-investigator"
MEM=".claude/agent-memory-local/morph-investigator"
FAIL=0; PASS=0

# row <want allow|deny> <who: main|top:NAME|sub:NAME> <tool> <path> [cwd]
row() {
  local want="$1" who="$2" tool="$3" path="$4" cwd="${5:-$T}" in out got key=file_path
  [[ "$tool" == NotebookEdit ]] && key=notebook_path
  in="$(jq -cn --arg t "$tool" --arg k "$key" --arg p "$path" --arg c "$cwd" --arg w "$who" '
    {tool_name: $t, cwd: $c, tool_input: {($k): $p}}
    + (if   ($w | startswith("sub:")) then {agent_type: ($w | ltrimstr("sub:")), agent_id: "x"}
       elif ($w | startswith("top:")) then {agent_type: ($w | ltrimstr("top:"))}
       else {} end)')"
  out="$(printf '%s' "$in" | bash "$HOOK" 2>/dev/null)"
  got="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "allow"' 2>/dev/null)"
  [[ -n "$got" ]] || got=allow
  if [[ "$got" == "$want" ]]; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); printf 'FAIL  want %-5s got %-5s  %s %s %s\n' "$want" "$got" "$who" "$tool" "$path"; fi
}

I=sub:morph:investigator
row allow "$I" Write "$T/$MEM/notes.md"
row allow "$I" Edit  "$MEM/notes.md"
row allow "$I" Edit  "../$MEM/notes.md" "$T/sub"            # relative from a subdirectory
row deny  "$I" Write "$T/README.md"
row deny  "$I" Edit  "$T/$MEM/../../settings.json"          # .. escapes the directory
row deny  "$I" Write "$T/.claude/agent-memory-local/morph-investigator-evil/x"   # prefix only
row deny  "$I" Write "$T/.claude/agent-memory-local/morph-implementer/x"
row deny  "$I" NotebookEdit "$T/nb.ipynb"
row deny  "$I" Write "/etc/passwd"
ln -s "$T/sub" "$T/$MEM/out"; ln -s loop "$T/$MEM/loop"
row deny  "$I" Write "$T/$MEM/out/x"                        # symlink out of the directory
row deny  "$I" Write "$T/$MEM/loop"                         # symlink loop
row deny  "$I" Write "$T/$MEM/missing/../../../x"           # .. below a missing directory
row allow "$I" Write "$T/$MEM/new/deep/x.md"                # parents not created yet
row allow sub:morph:implementer Write "$T/README.md"
row allow main Write "$T/README.md"
row allow top:morph:investigator Write "$T/README.md"       # no agent_id: not a subagent call

echo "passed $PASS, failed $FAIL"
exit "$FAIL"
