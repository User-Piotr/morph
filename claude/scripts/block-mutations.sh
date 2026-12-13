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
# `cat > deploy.sh <<EOF` still writes a script without being read as one.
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
      skip = (tolower($0) ~ "(^|[ |;&(/])(bash|sh|zsh|dash|ksh|ssh|su|eval)( |$)") ? 0 : 1
    }
  }')"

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
      if ! has "$DRY_RE" \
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

# --- agent credentials ----------------------------------------------------------
# Soft layer of the least-privilege recipe in docs/reference.md. Opt-in: with
# all three lists unset or empty, cred_check returns at once and nothing here
# changes a verdict. The lists are space-separated, exact (no globs), and set in
# `env` of the user's settings overlay or their shell:
#   MORPH_AGENT_AWS_PROFILES    profile names; AWS CLI selections outside the
#                               list get the verdict (--profile, AWS_PROFILE,
#                               static key variables, aws configure,
#                               aws-vault exec, assume, granted)
#   MORPH_AGENT_KUBECONFIGS     kubeconfig paths (~ and $HOME expanded, compared
#                               after realpath -m); --kubeconfig and KUBECONFIG
#   MORPH_AGENT_KUBE_CONTEXTS   context names; --context / --kube-context must
#                               name a listed one, kubectl and helm without one
#                               get the verdict, and `kubectl config
#                               use-context|set-*|delete-context` always do
# Unlike the mutation rules this runs on the RAW segment: names and paths are
# case-sensitive and a VAR=value assignment is a selection, not noise. Text
# matching like the rest: a segment that merely mentions the binary and the
# flag (`echo kubectl --context x`) is judged the same way. Values are never
# echoed into the reason, so a pasted key does not travel into the prompt.
# Names and paths with spaces cannot be listed.
in_words() { [[ -n "$2" && "$1" == *" $2 "* ]]; }

# Absolute, ~ and $HOME expanded, . and .. resolved. realpath -m when the
# system has it; a lexical fallback otherwise (BSD realpath lacks -m).
canon() {
  local p="$1" out="" seg
  local -a parts=()
  case "$p" in
    \~) p="$HOME" ;;
    \~/*) p="$HOME/${p#\~/}" ;;
    '$HOME') p="$HOME" ;;
    '$HOME/'*) p="$HOME/${p#'$HOME/'}" ;;
    '${HOME}') p="$HOME" ;;
    '${HOME}/'*) p="$HOME/${p#'${HOME}/'}" ;;
  esac
  [[ "$p" == /* ]] || p="$PWD/$p"
  if out="$(realpath -m -- "$p" 2>/dev/null)" && [[ -n "$out" ]]; then
    printf '%s' "$out"
    return
  fi
  out=""
  IFS=/ read -ra parts <<<"$p" || true
  for seg in ${parts[@]+"${parts[@]}"}; do
    case "$seg" in
      ''|.) ;;
      ..) out="${out%/*}" ;;
      *) out+="/$seg" ;;
    esac
  done
  printf '%s' "${out:-/}"
}

AWS_PROFILES_L=""; KUBECONFIGS_L=""; KUBE_CONTEXTS_L=""
_w=(); _l="${MORPH_AGENT_AWS_PROFILES-}"
read -ra _w <<<"${_l//$'\n'/ }" || true
if (( ${#_w[@]} )); then AWS_PROFILES_L=" ${_w[*]} "; fi
_w=(); _l="${MORPH_AGENT_KUBE_CONTEXTS-}"
read -ra _w <<<"${_l//$'\n'/ }" || true
if (( ${#_w[@]} )); then KUBE_CONTEXTS_L=" ${_w[*]} "; fi
_w=(); _l="${MORPH_AGENT_KUBECONFIGS-}"
read -ra _w <<<"${_l//$'\n'/ }" || true
for _p in ${_w[@]+"${_w[@]}"}; do KUBECONFIGS_L+=" $(canon "$_p")"; done
if [[ -n "$KUBECONFIGS_L" ]]; then KUBECONFIGS_L+=" "; fi

cred_say() {
  BIN="agent-credentials"
  verdict "Agent credentials: $1 This session may only use the credentials named in MORPH_AGENT_AWS_PROFILES, MORPH_AGENT_KUBECONFIGS and MORPH_AGENT_KUBE_CONTEXTS."
}

# KUBECONFIG value: every colon-separated part must be listed, and at least one
# part must exist (an empty value falls back to ~/.kube/config).
kubeconfig_listed() {
  local part ok=1
  local -a parts=()
  IFS=: read -ra parts <<<"$1" || true
  for part in ${parts[@]+"${parts[@]}"}; do
    [[ -z "$part" ]] && continue
    in_words "$KUBECONFIGS_L" "$(canon "$part")" || return 1
    ok=0
  done
  return "$ok"
}

# A variable named by `unset`, `env -u` or `env --unset`: the call falls back
# to a default profile or kubeconfig.
cred_unset_name() {
  case "$1" in
    AWS_PROFILE|AWS_DEFAULT_PROFILE)
      if [[ -n "$AWS_PROFILES_L" ]]; then cred_say "this unsets the AWS profile, which falls back to the default one."; fi ;;
    KUBECONFIG)
      if [[ -n "$KUBECONFIGS_L" ]]; then cred_say "this unsets KUBECONFIG, which falls back to ~/.kube/config."; fi ;;
  esac
}

# Index J of the program a wrapper runs: scan from $1, skipping flags, the
# values of the flags named in $2 (space-padded) and $3 leading positionals
# (timeout's duration, ssh's host). `--` ends the flags. -1 when there is none.
wrapped_cmd() {
  local k="$1" skip="$3" w
  J=-1
  for ((; k < n; k++)); do
    w="${t[k]}"
    case "$w" in
      --) J=$((k + 1)); (( J < n )) || J=-1; return 0 ;;
      -*) if [[ "$w" != *=* && "$2" == *" $w "* ]]; then k=$((k + 1)); fi ;;
      *)
        if (( skip > 0 )); then skip=$((skip - 1)); else J=$k; return 0; fi ;;
    esac
  done
  return 0
}

# Index BI of the aws, kubectl or helm that the command starting at word $1
# runs, directly or through wrappers; -1 when it runs none of them. Reads t, n.
resolve_bin() {
  local i="$1" w k
  BI=-1
  while :; do
    while (( i < n )); do
      case "${t[i]}" in
        do|then|else|elif|if|while|until|'!'|'{'|'}') i=$((i + 1)) ;;
        [A-Za-z_]*=*) i=$((i + 1)) ;;
        *) break ;;
      esac
    done
    (( i < n )) || return 0
    w="${t[i]##*/}"
    case "$w" in aws|kubectl|helm) BI=$i; return 0 ;; esac
    J=-1
    case "$w" in
      sudo|doas) wrapped_cmd $((i + 1)) " -u -g -h -p -C -U -r -t -D -R -T " 0 ;;
      env) wrapped_cmd $((i + 1)) " -u -C -S --unset --chdir --split-string " 0 ;;
      timeout) wrapped_cmd $((i + 1)) " -s -k --signal --kill-after " 1 ;;
      nice) wrapped_cmd $((i + 1)) " -n --adjustment " 0 ;;
      ionice) wrapped_cmd $((i + 1)) " -c -n -p -t -P -u " 0 ;;
      xargs) wrapped_cmd $((i + 1)) " -I -n -P -L -d -E -s -a -l --max-args --max-procs --max-lines --delimiter --arg-file --replace --eof " 0 ;;
      parallel) wrapped_cmd $((i + 1)) " -j -n -N -S -a -L -s --jobs --sshlogin " 0 ;;
      stdbuf) wrapped_cmd $((i + 1)) " -i -o -e " 0 ;;
      watch) wrapped_cmd $((i + 1)) " -n --interval " 0 ;;
      time) wrapped_cmd $((i + 1)) " -f -o --format --output " 0 ;;
      exec) wrapped_cmd $((i + 1)) " -a " 0 ;;
      caffeinate) wrapped_cmd $((i + 1)) " -t -w " 0 ;;
      nohup|command|builtin|noglob) wrapped_cmd $((i + 1)) "  " 0 ;;
      flock|chroot) wrapped_cmd $((i + 1)) " -w -E -n " 1 ;;
      ssh) wrapped_cmd $((i + 1)) " -p -l -i -o -F -J -L -R -D -b -c -E -e -I -m -O -S -W -w " 1 ;;
      eval) J=$((i + 1)) ;;
      bash|sh|zsh|dash|ksh|su|script)
        # Only the -c string runs; `bash script.sh kubectl` runs the script.
        for ((k = i + 1; k < n; k++)); do
          case "${t[k]}" in
            --|[!-]*) break ;;
            --*) ;;
            -*c*) J=$((k + 1)); break ;;
          esac
        done ;;
      find)
        for ((k = i + 1; k < n; k++)); do
          case "${t[k]}" in -exec|-execdir|-ok|-okdir) J=$((k + 1)); break ;; esac
        done ;;
      aws-vault|direnv|mise|asdf|devbox|doppler|op|dotenv)
        # `tool run -- cmd`; without `--`, the first of the three binaries.
        for ((k = i + 1; k < n; k++)); do
          if [[ "${t[k]}" == -- ]]; then J=$((k + 1)); break; fi
        done
        if (( J < 0 )); then
          for ((k = i + 1; k < n; k++)); do
            case "${t[k]##*/}" in aws|kubectl|helm) J=$k; break ;; esac
          done
        fi ;;
      *) return 0 ;;
    esac
    (( J >= 0 && J < n )) || return 0
    i=$J
  done
}

# Flags whose value is the next word, so `kubectl --context x config view` is
# not read as having the subcommand `x`. Used to find the first non-flag word.
CRED_VALUE_FLAGS=' --context --kube-context --kubeconfig -n --namespace --cluster --user --token -s --server --as --as-group --as-uid --certificate-authority --client-certificate --client-key --request-timeout --cache-dir --tls-server-name -v --v --kube-apiserver --kube-token --kube-as-user --kube-as-group --kube-ca-file --registry-config --repository-cache --repository-config --burst-limit --log-level '

# First non-flag word of the array t from index $1 on: KSUB, and KIDX, its index. Reads t and n from the caller.
first_words() {
  local k w
  KSUB=""; KIDX=$n
  for ((k = $1; k < n; k++)); do
    w="${t[k]}"
    case "$w" in
      -*)
        if [[ "$w" != *=* && "$CRED_VALUE_FLAGS" == *" $w "* ]]; then k=$((k + 1)); fi ;;
      *)
        KSUB="$w"; KIDX=$k; return 0 ;;
    esac
  done
  return 0
}

# $1 is one raw segment.
cred_check() {
  [[ -n "$AWS_PROFILES_L$KUBECONFIGS_L$KUBE_CONTEXTS_L" ]] || return 0
  local line="${1//\"/}" tok base w v i k n bi=-1 bin=""
  local ctx_flags=0 unsetting=0 offline=0 f
  local -a t=()
  line="${line//\'/}"
  read -ra t <<<"$line" || true
  n=${#t[@]}
  (( n )) || return 0

  # The binary is the command word (after shell keywords and VAR=value
  # assignments) or the program a wrapper runs. A path argument such as
  # `deploy/helm`, or a word the wrapper's program only receives, is not one.
  resolve_bin 0
  bi=$BI
  (( bi >= 0 )) && bin="${t[bi]##*/}"

  # Subcommands decide which calls never reach a cluster, and whether
  # `kubectl config` edits the kubeconfig.
  if [[ -n "$KUBE_CONTEXTS_L" ]]; then
    if [[ "$bin" == kubectl ]]; then
      first_words $((bi + 1))
      case "$KSUB" in
        config)
          first_words $((KIDX + 1))
          case "$KSUB" in
            ''|get-contexts|current-context|get-clusters|get-users|view) offline=1 ;;
            *) cred_say "this edits the kubeconfig contexts or credentials." ;;
          esac ;;
        kustomize|completion) offline=1 ;;
        version)
          for ((k = bi + 1; k < n; k++)); do
            case "${t[k]}" in --client|--client=true) offline=1 ;; esac
          done ;;
      esac
    elif [[ "$bin" == helm ]]; then
      first_words $((bi + 1))
      case "$KSUB" in
        template)
          # offline unless --validate, which asks the cluster for its API versions
          offline=1
          for ((k = bi + 1; k < n; k++)); do
            case "${t[k]}" in --validate|--validate=true) offline=0 ;; esac
          done ;;
        lint|package|show|dependency|dep|dependencies|create|version|env|repo|plugin|completion) offline=1 ;;
        search)
          first_words $((KIDX + 1))
          [[ "$KSUB" == repo ]] && offline=1 ;;
      esac
    fi
  fi

  for ((i = 0; i < n; i++)); do
    tok="${t[i]}"; base="${tok##*/}"; v="${t[i+1]-}"
    f="${tok%%=*}"
    # The AWS CLI accepts any prefix of --profile from --pr up.
    if [[ -n "$AWS_PROFILES_L" && "$bin" == aws && "$f" == --pr* && ${#f} -ge 4 && "--profile" == "$f"* ]]; then
      [[ "$tok" == *=* ]] && v="${tok#*=}"
      in_words "$AWS_PROFILES_L" "$v" || cred_say "this selects an AWS profile that is not in the list."
    fi
    # Credentials passed as flags override the listed context or file.
    if [[ ( -n "$KUBECONFIGS_L" || -n "$KUBE_CONTEXTS_L" ) && -n "$bin" && "$bin" != aws ]]; then
      case "$f" in
        --user|--cluster|--token|--server|--client-certificate|--client-key|--certificate-authority|--kube-apiserver|--kube-token|--kube-as-user|--kube-as-group|--kube-ca-file)
          cred_say "this overrides the listed kubeconfig or context with other credentials." ;;
      esac
      if [[ "$bin" == kubectl ]]; then
        case "$f" in
          -s|--as|--as-group) cred_say "this overrides the listed kubeconfig or context with other credentials." ;;
        esac
        # -s<value>, joined; not --server and friends, which start with --
        if [[ "$tok" == -s?* && "$tok" != --* ]]; then
          cred_say "this overrides the listed kubeconfig or context with other credentials."
        fi
      fi
    fi
    if [[ $unsetting -eq 1 ]]; then cred_unset_name "$tok"; fi
    case "$tok" in
      unset|-u|--unset) unsetting=1 ;;
      --unset=*) cred_unset_name "${tok#--unset=}" ;;
      -u?*) cred_unset_name "${tok#-u}" ;;
      AWS_CONFIG_FILE=*|AWS_SHARED_CREDENTIALS_FILE=*)
        if [[ -n "$AWS_PROFILES_L" ]]; then cred_say "this points the AWS CLI at other config or credential files."; fi ;;
      AWS_PROFILE=*|AWS_DEFAULT_PROFILE=*)
        if [[ -n "$AWS_PROFILES_L" ]] && ! in_words "$AWS_PROFILES_L" "${tok#*=}"; then
          cred_say "this sets an AWS profile that is not in the list."
        fi ;;
      AWS_ACCESS_KEY_ID=*|AWS_SECRET_ACCESS_KEY=*|AWS_SESSION_TOKEN=*)
        if [[ -n "$AWS_PROFILES_L" ]]; then cred_say "this passes static AWS credentials."; fi ;;
      KUBECONFIG=*)
        if [[ -n "$KUBECONFIGS_L" ]] && ! kubeconfig_listed "${tok#*=}"; then
          cred_say "this sets KUBECONFIG to a file that is not in the list."
        fi ;;
      HELM_KUBETOKEN=*|HELM_KUBEAPISERVER=*|HELM_KUBEASUSER=*|HELM_KUBEASGROUPS=*|HELM_KUBECAFILE=*)
        if [[ -n "$KUBECONFIGS_L$KUBE_CONTEXTS_L" ]]; then
          cred_say "this overrides the listed kubeconfig or context with other credentials."
        fi ;;
      HELM_KUBECONTEXT=*)
        if [[ -n "$KUBE_CONTEXTS_L" ]]; then
          [[ "$bin" == helm ]] && ctx_flags=$((ctx_flags + 1))
          in_words "$KUBE_CONTEXTS_L" "${tok#*=}" || cred_say "this selects a Kubernetes context that is not in the list."
        fi ;;
      --kubeconfig|--kubeconfig=*)
        if [[ -n "$KUBECONFIGS_L" && -n "$bin" && "$bin" != aws ]]; then
          [[ "$tok" == *=* ]] && v="${tok#*=}"
          { [[ -n "$v" ]] && in_words "$KUBECONFIGS_L" "$(canon "$v")"; } \
            || cred_say "this selects a kubeconfig that is not in the list."
        fi ;;
      --context|--context=*|--kube-context|--kube-context=*)
        if [[ -n "$KUBE_CONTEXTS_L" && -n "$bin" && "$bin" != aws ]]; then
          ctx_flags=$((ctx_flags + 1))
          [[ "$tok" == *=* ]] && v="${tok#*=}"
          in_words "$KUBE_CONTEXTS_L" "$v" || cred_say "this selects a Kubernetes context that is not in the list."
        fi ;;
      configure)
        # `list` and `list-profiles` only print names, which the agent needs to
        # pick one of its own profiles; every other subcommand can write.
        if [[ -n "$AWS_PROFILES_L" && "$bin" == aws && "$v" != list && "$v" != list-profiles ]]; then
          cred_say "'aws configure' changes the AWS credential files."
        fi ;;
    esac
    case "$base" in
      granted)
        if [[ -n "$AWS_PROFILES_L" ]]; then cred_say "granted selects any profile."; fi ;;
      aws-vault)
        # exec, export, login and rotate all reach a profile; only `list` does not.
        if [[ -n "$AWS_PROFILES_L" ]]; then
          for ((k = i + 1; k < n; k++)); do case "${t[k]}" in -*) ;; *) break ;; esac; done
          if (( k < n )) && [[ "${t[k]}" != list ]]; then
            cred_say "aws-vault reaches an AWS profile."
          fi
        fi ;;
      assume)
        if [[ -n "$AWS_PROFILES_L" ]]; then
          for ((k = i + 1; k < n; k++)); do case "${t[k]}" in -*) ;; *) break ;; esac; done
          in_words "$AWS_PROFILES_L" "${t[k]-}" || cred_say "assume names a profile that is not in the list, or none."
        fi ;;
    esac
  done
  if [[ -n "$KUBE_CONTEXTS_L" && -n "$bin" && "$bin" != aws && $ctx_flags -eq 0 && $offline -eq 0 ]]; then
    cred_say "kubectl or helm without --context or --kube-context uses whatever context is current."
  fi
  return 0
}

FIRST=""
while IFS= read -r RAW; do
  cred_check "$RAW"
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
