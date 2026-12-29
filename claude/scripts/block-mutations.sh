#!/usr/bin/env bash
# ~/.claude/scripts/block-mutations.sh
#
# PreToolUse hook for the Bash tool. Guards live-environment mutations and
# forge writes. Referenced by morph.md, implementer.md and
# investigator.md; tests/guards.sh holds the cases it is checked against —
# run it after any change here.
#
# Verified 2026-09-23: an "ask" verdict reaches the human even when the
# session runs in auto mode, where a request to disable the Bash sandbox is
# answered by a classifier instead. Two different gates; "ask" is the one
# that still costs a person a decision. Do not water it down to "allow" on
# the assumption that nobody is looking.
#
# Two verdicts, chosen by WHO is running the command:
#   - a subagent: DENY. Publishing and live changes stay with the main
#     session, where the plan was approved; a subagent hands back edits.
#   - the interactive session: "ask", so Claude Code prompts first.
# `git commit` is deliberately unguarded: committing is expected and undoable
# locally. Publishing and live mutations are what other people see.
#
# This script is the first layer. settings.json carries permissions.ask rules
# as the second, for the commands with no dry-run form an agent runs routinely:
# Claude Code's own parser splits compound commands, subshells and loops more
# reliably, so a miss here can still be caught there. kubectl and helm have no
# rules, because a prefix rule cannot say "unless --dry-run" and would prompt
# on every dry-run. The rules do not see `sudo`, `bash -c "..."`, absolute
# paths or global flags before the subcommand (`terraform -chdir=x apply`),
# and cannot give a subagent a hard deny — which is why this script stays.
# Cloud CLIs (aws, eksctl, az outside repos) are outside both layers' scope.
#
# How a command is read. Text matching, not a shell parser:
#   1. Heredoc bodies are dropped, so a document that merely mentions
#      `terraform apply` does not trip the guard.
#   2. The rest splits on newlines, && || ; | & ( ) ` and $(, so every
#      sub-command is judged, including loop bodies and subshells.
#   3. Each piece loses quotes, leading shell keywords (do, then, if, !),
#      VAR=value assignments and a path in front of the binary.
#   4. Verbs are looked for anywhere after the binary, so global flags in
#      front of the verb (`kubectl --context prod apply`,
#      `terraform -chdir=x apply`, `helm -n prod upgrade`) are still seen.
#   5. A wrapper (sudo, env, timeout, bash -c, xargs, ssh, find -exec, ...)
#      is searched for a guarded binary and judged from there.
#
# Blind by construction to what a script file or a Makefile does
# (`./deploy.sh`, `make apply`) and to deliberate obfuscation. Keep
# least-privilege credentials behind it wherever you can.
#
# Requires jq. Fails CLOSED (exit 2) if jq is missing or the input is not a
# JSON object: a guard that cannot read the call must not wave it through.
set -uo pipefail

# One line per call: time, judged binary, agent fields, verdict. Only the
# binary is recorded — never the command line, which can carry a secret.
LOG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/logs/mutations-guard.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null

INPUT_JSON="$(cat)"

if ! command -v jq >/dev/null 2>&1; then
  echo "block-mutations.sh: jq not found on PATH; failing closed." >&2
  exit 2
fi
# One jq call for validation and every field: this runs on every Bash call.
# @sh quotes each value as a single shell word, so the eval only ever assigns.
# A field that is neither a string nor absent fails closed like bad JSON.
if ! FIELDS="$(printf '%s' "$INPUT_JSON" | jq -r '
    def str: if . == null then "" elif type == "string" then . else error("not a string") end;
    if type != "object" then error("not an object") else
      @sh "TOOL_NAME=\(.tool_name | str)",
      @sh "COMMAND=\(.tool_input.command | str)",
      @sh "AGENT_TYPE=\(.agent_type | str)",
      @sh "AGENT_ID=\(.agent_id | str)"
    end' 2>/dev/null)" || [[ -z "$FIELDS" ]]; then
  echo "block-mutations.sh: cannot read the hook input; failing closed." >&2
  exit 2
fi
eval "$FIELDS"

[[ "$TOOL_NAME" == "Bash" ]] || exit 0
[[ -n "$COMMAND" ]] || exit 0

# --- who is asking ------------------------------------------------------------
# Observed in real traffic (mutations-guard.log, 2026-09-23..25): agent_type is
# set both inside subagents AND in a top-level session started as an agent —
# 62 calls from this very session carried agent_type=devops. So agent_type
# alone cannot tell a human from a subagent.
#
# agent_id is present only inside a subagent, and the log bears that out
# (2026-09-25..10-04): all 151 subagent calls carried one, no top-level call
# did. It is still not enough on its own. A top-level session started headless
# with another agent — `claude -p --agent X` from a script, cron or schedule —
# has no agent_id either, and without the list it would get ask, not deny.
# So both rules apply: an agent_id means subagent, and so does any agent_type
# outside the list of agents a human drives. The list names the INTERACTIVE
# agents, so a renamed fork fails closed — an earlier version listed the
# headless ones, and a fork that renamed them silently lost the deny.
# "morph:morph" is the plugin's name for the main agent; "devops"
# and "devops-core:devops" stay until every machine has migrated to morph.
# The list can grow: a main session started as another agent (the `agent` key
# overridden per repository) would otherwise be read as headless and denied
# every live write. The user opts in by naming such agents, space-separated and
# exact (no globs, no prefixes), in MORPH_INTERACTIVE_AGENTS, set in `env` of
# claude/settings.json or .claude/settings.local.json, or in their own shell.
# The agent_id check stays first, so no list entry can unblock a subagent.
INTERACTIVE_AGENTS=("devops" "devops-core:devops" "morph:morph")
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

# --- verdicts -----------------------------------------------------------------
BIN="?"

# Best effort and silent: a PreToolUse hook's stderr reaches the session, so a
# failed write to an unwritable log directory would read as the guard failing.
log() {
  { printf '%s\t%s\tagent_type=%s\tagent_id=%s\t%s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$BIN" "${AGENT_TYPE:-<none>}" \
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

# --- reading the command ------------------------------------------------------
# Heredoc bodies: keep the line that opens one, drop the lines up to its
# terminator — a body is data, and a document that mentions `terraform apply`
# is not a command. Except when the opening line feeds the heredoc to a shell
# (`bash <<EOF`, `cat <<EOF | sh`, `ssh host <<EOF`): then the body runs, and
# is judged like any other command. The shell has to stand as its own word, so
# `cat > deploy.sh <<EOF` still writes a script without being read as one. An
# opening line that continues on the next may name its shell there, so its body
# is judged too.
# `<<<` is a here-string, not a heredoc, and is left alone.
BODY="$(printf '%s\n' "$COMMAND" | awk -v q="'" '
  skip { t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t); if (t == term) skip = 0; next }
  { print }
  {
    if (match($0, "(^|[^<])<<-?[ \t]*[\"" q "]?[A-Za-z_][A-Za-z0-9_]*")) {
      s = substr($0, RSTART, RLENGTH)
      sub(/^[^<]*<<-?[ \t]*/, "", s)
      gsub("[\"" q "]", "", s)
      term = s
      skip = (tolower($0) ~ "(^|[ |;&(/])(bash|sh|zsh|dash|ksh|ssh|su|eval)( |$)" || $0 ~ /\\$/) ? 0 : 1
    }
  }')"

# A backslash at the end of a line continues the command, so
# `kubectl --context prod \` + `delete pod x` is judged as one. After heredocs,
# whose terminator must stay on its own line. An even number of backslashes is
# not a continuation, and neither is one in a comment: a line with a `#` word is
# judged both joined and alone, because the `#` may also stand in quotes.
BODY="$(printf '%s\n' "$BODY" | awk '
  {
    line = $0; n = 0
    while (substr(line, length(line) - n, 1) == "\\" && n < length(line)) n++
    cont = n % 2
    if (cont) line = substr(line, 1, length(line) - 1)
    if (cont && line ~ /(^|[ \t;&|(])#/) alone = 1
    if (alone) print line
    if (cont) { buf = buf line; open = 1; next }
    if (open) print buf line; else if (!alone) print line
    buf = ""; open = 0; alone = 0
  }
  END { if (open) print buf }')"

# The replacement is a backslash followed by a real newline, not \n: \n on the
# right-hand side is a GNU extension, and BSD sed on macOS writes a literal
# "n" instead, which would collapse every chain into one piece.
SPLIT="$(printf '%s\n' "$BODY" | sed -E 's/(&&|\|\||;|\||&|`|\$\(|\(|\))/\
/g')"

RE_KEYWORD='^(do|then|else|elif|if|while|until|!|\{|\}) +(.*)$'
RE_ASSIGN='^[a-z_][a-z0-9_]*=[^ ]* +(.*)$'
RE_PATH='^[^ ]*/([^/ ]+)( .*)?$'

normalize() {
  local s prev=""
  s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -s '[:space:]' ' ')"
  s="${s//\"/}"; s="${s//\'/}"
  s="${s# }"; s="${s% }"
  while [[ "$s" != "$prev" ]]; do
    prev="$s"
    if   [[ "$s" =~ $RE_KEYWORD ]]; then s="${BASH_REMATCH[2]}"
    elif [[ "$s" =~ $RE_ASSIGN  ]]; then s="${BASH_REMATCH[1]}"
    fi
  done
  [[ "$s" =~ $RE_PATH ]] && s="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  printf '%s' "$s"
}

is_guarded() {
  case "$1" in terraform|tofu|terragrunt|helm|helmfile|kubectl|argocd|git|gh|az) return 0 ;; esac
  return 1
}

is_wrapper() {
  case "$1" in
    sudo|doas|env|nice|ionice|nohup|time|timeout|stdbuf|command|exec|builtin|noglob|\
    xargs|bash|sh|zsh|dash|eval|ssh|watch|find|parallel|su|script|flock|chroot|caffeinate|\
    aws-vault|direnv|mise|asdf|devbox|doppler|op|dotenv) return 0 ;;
  esac
  return 1
}

# S holds one normalized sub-command whose first word is a guarded binary.
S=""
has()   { local re=" ($1) ";  [[ " $S " =~ $re ]]; }
first() { local re="^[^ ]+ ($1)( |$)"; [[ "$S" =~ $re ]]; }

# kubectl auth can-i VERB names a verb without running it. One kubectl only, so
# a second command in the same segment is still judged.
can_i() {
  local re='^(.* )?kubectl( -[^ ]+( [^- ][^ ]*)?)* auth can-i( |$)'
  [[ "$S" =~ $re && "${S#*kubectl}" != *kubectl* ]]
}

DRY_RE='--dry-run|--dry-run=(client|server|true)|--server-dry-run'

gh_api_writes() {
  local a=" $S " re
  re=' (-x *|--method[= ])(post|put|patch|delete) ';           [[ "$a" =~ $re ]] && return 0
  re=' (-x *|--method[= ])get ';                               [[ "$a" =~ $re ]] && return 1
  re=' graphql ';                  if [[ "$a" =~ $re ]]; then re='[^a-z]mutation[^a-z]'; [[ "$a" =~ $re ]]; return; fi
  re=' (-f|--field|--raw-field|--input)[ =]';                  [[ "$a" =~ $re ]]
}

git_subcommand() {
  local rest="${S#git}" re='^ (-c [^ ]+|--git-dir=[^ ]+|--work-tree=[^ ]+|--namespace=[^ ]+|--no-pager|--bare|-p|--paginate|--no-replace-objects)(.*)$'
  while [[ "$rest" =~ $re ]]; do rest="${BASH_REMATCH[2]}"; done
  rest="${rest# }"
  printf '%s' "${rest%% *}"
}

judge() {
  BIN="${S%% *}"
  case "$BIN" in
    terraform|tofu|terragrunt)
      if has 'apply|destroy|import|taint|untaint|force-unlock' \
      || has 'state (rm|mv|push|replace-provider)' || has 'workspace delete'; then
        verdict "$BIN changes infrastructure or state. 'plan', 'state list' and 'state show' read without changing anything."
      fi ;;
    helm)
      if ! has "$DRY_RE" && has 'install|upgrade|uninstall|rollback|delete'; then
        verdict "helm release change. Use 'helm template', 'helm lint' or --dry-run to see the diff."
      fi ;;
    helmfile)
      if has 'apply|sync|destroy|delete'; then
        verdict "helmfile release change. 'helmfile diff' or 'template' reads without changing anything."
      fi ;;
    kubectl)
      if ! has "$DRY_RE" && ! can_i \
      && { has 'apply|delete|patch|scale|replace|edit|drain|cordon|uncordon|create|annotate|label|taint|expose|autoscale|run|exec|debug|attach|cp|set' \
           || has 'rollout (restart|undo|pause|resume)'; }; then
        verdict "kubectl mutation. Use 'kubectl diff --server-side' or --dry-run=client|server to see the diff."
      fi ;;
    argocd)
      if has 'app (sync|delete|rollback|patch|set|create|terminate-op)'; then
        verdict "argocd app mutation."
      fi ;;
    git)
      if [[ "$(git_subcommand)" == push ]] && ! has '--dry-run|-n'; then
        verdict "git push writes to the remote."
      fi ;;
    gh)
      if has 'pr (create|merge|close|reopen|comment|review|edit|ready)' \
      || has 'issue (create|close|reopen|comment|edit|delete|transfer|lock|unlock|pin)' \
      || has 'workflow (run|enable|disable)' || has 'run (cancel|rerun|delete)' \
      || has 'release (create|delete|upload|edit)' \
      || has 'repo (create|delete|edit|fork|archive|unarchive|rename|sync)' \
      || has 'secret (set|delete|remove)' || has 'variable (set|delete)' \
      || has 'label (create|edit|delete|clone)' || has 'cache delete'; then
        verdict "gh write subcommand."
      fi
      if first api && gh_api_writes; then
        verdict "gh api call that writes: an explicit write method, a GraphQL mutation, or fields that make it POST by default."
      fi ;;
    az)
      if first repos && { has 'pr (create|update|set-vote)' || has 'pr (reviewer|work-item) (add|remove)' \
         || has 'repos (create|delete|update)' || has 'import create' || has 'ref (create|delete)' \
         || { has 'policy' && has 'create|update|delete'; }; }; then
        verdict "az repos write subcommand."
      fi ;;
  esac
}

# A wrapper hides the binary it runs. Find the first guarded binary among its
# arguments and judge from there: `timeout 5 git push --dry-run` is a dry run,
# `sudo -u root kubectl delete pod x` is not.
judge_wrapped() {
  local -a toks
  local k t
  read -ra toks <<< "$1"
  for ((k = 1; k < ${#toks[@]}; k++)); do
    t="${toks[k]##*/}"
    if is_guarded "$t"; then
      S="$t ${toks[*]:k+1}"
      S="${S% }"
      judge
      return
    fi
  done
}

FIRST=""
while IFS= read -r RAW; do
  SEG="$(normalize "$RAW")"
  [[ -z "$SEG" ]] && continue
  [[ -z "$FIRST" ]] && FIRST="${SEG%% *}"
  HEAD="${SEG%% *}"
  if is_guarded "$HEAD"; then
    S="$SEG"; judge
  elif is_wrapper "$HEAD"; then
    judge_wrapped "$SEG"
  fi
done <<< "$SPLIT"

BIN="${FIRST:-?}"
log "allow"
exit 0
