#!/usr/bin/env bash
# Table-driven test for both PreToolUse guards. Every row is a real command
# shape, most of them bypasses found in review. Run after any change to
# either guard:
#
#   bash claude/tests/guards.sh
#
# Exit status is the number of failing rows.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASH_GUARD="$HERE/../scripts/block-mutations.sh"
MCP_GUARD="$HERE/../scripts/block-mcp-mutations.sh"

# Keep the guards' logs out of the real ~/.claude while testing.
CLAUDE_CONFIG_DIR="$(mktemp -d)"
export CLAUDE_CONFIG_DIR
trap 'rm -rf "$CLAUDE_CONFIG_DIR"' EXIT

# A value inherited from the caller's shell would colour every row.
unset MORPH_INTERACTIVE_AGENTS MORPH_READ_ONLY_SERVERS MORPH_TRUSTED_MARKETPLACES

FAIL=0
PASS=0

# who: ""            plain interactive session, no agent fields
#      top:NAME      top-level session started as agent NAME
#      sub:NAME      call made inside subagent NAME
input() {
  local tool="$1" field="$2" value="$3" who="$4"
  jq -cn --arg t "$tool" --arg f "$field" --arg v "$value" --arg w "$who" '
    {tool_name: $t, tool_input: {($f): $v}}
    + (if   ($w | startswith("top:")) then {agent_type: ($w | ltrimstr("top:"))}
       elif ($w | startswith("sub:"))  then {agent_type: ($w | ltrimstr("sub:")), agent_id: "test-agent-id"}
       else {} end)'
}

verdict() {
  local out rc
  out="$(cat | bash "$1" 2>/dev/null)"; rc=$?
  if [[ $rc -eq 2 ]]; then echo deny; return; fi
  if [[ -z "$out" ]]; then echo allow; return; fi
  printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "allow"' 2>/dev/null || echo allow
}

check() {
  local want="$1" got="$2" label="$3"
  if [[ "$want" == "$got" ]]; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); printf 'FAIL  want %-5s got %-5s  %s\n' "$want" "$got" "$label"
  fi
}

b() { check "$1" "$(input Bash command "$3" "$2" | verdict "$BASH_GUARD")" "bash[$2] $(printf '%q' "$3")"; }
m() { check "$1" "$(input "$3" x x "$2" | verdict "$MCP_GUARD")" "mcp[$2] $3"; }

# --- Bash: live mutations must ask -------------------------------------------
b ask ""  $'cd infra\nterraform apply -auto-approve'
b ask ""  "kubectl --context prod apply -f x.yaml"
b ask ""  "kubectl -n prod delete deploy api"
b ask ""  "terraform -chdir=infra apply"
b ask ""  "helm -n prod upgrade rel ./chart"
b ask ""  'for p in a b; do kubectl delete pod $p; done'
b ask ""  "(kubectl delete pod x)"
b ask ""  "sleep 1 & kubectl delete pod x"
b ask ""  "time terraform apply"
b ask ""  "sudo kubectl delete pod x"
b ask ""  "kubectl delete pod x --dry-run=none"
b ask ""  "helm upgrade rel ./chart --dry-run=false"
b ask ""  "tofu apply"
b ask ""  "terragrunt apply"
b ask ""  "helmfile apply"
b ask ""  "kubectl run tmp --image=busybox"
b allow "" "kubectl auth can-i create pods --subresource=exec -A"
b allow "" "kubectl --context prod -n web auth can-i delete pods"
b ask ""  "kubectl auth can-i create pods && kubectl delete pod x"
b ask ""  'kubectl auth can-i create "$(kubectl delete pod x)"'
b ask ""  "kubectl delete pod can-i"
# A command continued on the next line is one command.
b ask  "" $'kubectl --context prod \\\n delete pod x'
b deny sub:morph:implementer $'kubectl --context prod \\\n delete pod x'
b ask  "" $'terraform -chdir=x \\\n  apply'
b ask  "" $'kube\\\nctl delete pod x'
b ask  "" $'helm \\\n -n web \\\n upgrade a ./c'
b ask  "" $'bash -c "kubectl --context prod \\\n delete pod x"'
b allow sub:morph:implementer $'helm upgrade a ./c \\\n --dry-run'
b allow "" $'kubectl get pods \\\n -n delete-me'
b ask  "" $'cat <<EOF | \\\n sh\nkubectl delete pod x\nEOF'
# Not a continuation: the next line runs on its own.
b ask  "" $'echo a\\\\\nkubectl delete pod x'
b ask  "" $'# note \\\nkubectl delete pod x'
b ask  "" $'kubectl -l "a #b" \\\n delete pod x'
b ask  "" $'cat > f <<\'EOF\'\nx \\\nEOF\nkubectl delete pod x'
b ask ""  "echo hi && terraform apply"
b ask ""  'echo $(terraform destroy)'
b ask ""  'bash -c "helm upgrade rel ./chart"'
b ask ""  "git -C /repo push origin main"
b ask ""  "az repos pr create --title x"
b ask ""  "sudo -u root kubectl delete pod x"
b ask ""  "env AWS_PROFILE=prod terraform apply"
b ask ""  "/usr/local/bin/terraform apply"
b ask ""  'ssh bastion "kubectl delete pod x"'
b ask ""  "find . -name '*.yaml' -exec kubectl apply -f {} ;"
b ask ""  $'terraform plan\nterraform apply'
b ask ""  "aws-vault exec prod -- terraform apply"
b ask ""  "direnv exec . terraform apply"
b ask ""  "mise exec -- kubectl delete pod x"
b ask ""  "doppler run -- helm upgrade rel ./chart"
b ask ""  "op run -- terraform apply"
b ask ""  $'bash <<EOF\nterraform apply -auto-approve\nEOF'
b ask ""  $'cat <<EOF | sh\nkubectl delete pod x\nEOF'
b ask ""  $'ssh bastion <<\'EOF\'\nkubectl delete pod x\nEOF'
b ask ""  $'sudo bash <<EOF\nhelm uninstall rel\nEOF'

# --- Bash: forge writes must ask ---------------------------------------------
b ask ""  "gh pr create --title x"
b ask ""  "gh api repos/o/r/issues -f title=x"
b ask ""  "gh api --method=POST repos/o/r/issues"
b ask ""  "gh api graphql -f query='mutation { addStar(input:{}) { clientMutationId } }'"
b ask ""  "gh repo archive o/r"
b ask ""  "gh run cancel 123"

# --- Bash: reads must pass ---------------------------------------------------
b allow "" "terraform plan"
b allow "" "tofu plan"
b allow "" "terraform state list"
b allow "" "kubectl --context prod get pods"
b allow "" "kubectl -n prod describe deploy api"
b allow "" "helm template ./chart"
b allow "" "helm upgrade rel ./chart --dry-run"
b allow "" "helm upgrade rel ./chart --dry-run=server"
b allow "" "kubectl apply -f x.yaml --dry-run=client"
b allow "" "git push --dry-run"
b allow "" "timeout 30 terraform plan"
b allow "" "gh api repos/o/r/pulls"
b allow "" "gh api graphql -f query='query { viewer { login } }'"
b allow "" "gh run list"
b allow "" "az repos pr list"
b allow "" "timeout 5 git push --dry-run"
b allow "" "aws-vault exec prod -- terraform plan"
b allow "" "aws-vault exec prod -- aws s3 ls"
b allow "" "git stash push -m wip"
b allow "" "git log --grep push"
b allow "" 'grep -rn "terraform apply" docs/'
b allow "" "echo terraform apply"
b allow "" "terraform plan -destroy"
b allow "" "xargs -I{} kubectl describe pod {}"
b allow "" $'cat > notes.md <<\'EOF\'\nRun terraform apply only after review.\nkubectl delete pod x is how you restart it.\nEOF'
b allow "" "cat <<< 'terraform apply'"
b allow "" $'cat > deploy.sh <<\'EOF\'\nterraform apply -auto-approve\nEOF'
b allow "" $'python3 - <<\'PY\'\nprint("terraform apply")\nPY'
b allow "" $'tee notes.md <<EOF\nkubectl delete pod x restarts it.\nEOF'

# --- Bash: accepted false positives ------------------------------------------
# Known, deliberate: each prompts though nothing live happens. Fixing any of
# them means changing how commands are split or matched, and every such change
# has opened a real bypass somewhere else. Change a row here only on purpose.
b ask ""  'git commit -m "fix; terraform apply docs"'   # ";" splits inside quotes
b ask ""  "kubectl get pod apply"                        # a pod named like a verb
b ask ""  "helm plugin install https://example.com/p"    # "install" read as a release verb

# --- Bash: who is asking -----------------------------------------------------
b ask  "top:devops"                 "git push origin main"
# Fail-closed until the log proves agent_id alone tells a subagent apart:
# a top-level session under an agent name nobody listed is treated as headless.
b deny "top:some-other-agent"       "git push origin main"
b deny "sub:devops-implementer"      $'cd infra\nterraform apply -auto-approve'
b deny "sub:forked-implementer"       "kubectl apply -f x.yaml"
b deny "sub:general-purpose"         "gh pr create --title x"
# The plugin's agent names: the main session asks, everything else is headless.
b ask  "top:morph:morph"                   "git push origin main"
b deny "sub:morph:investigator"            "kubectl apply -f x.yaml"
b deny "top:morph:anything-else"           "git push origin main"
# The old plugin's names are look-alikes now and fail closed.
b ask  "top:devops-core:devops"            "git push origin main"

# MORPH_INTERACTIVE_AGENTS adds exact names to the interactive list. Each row
# sets it as a prefix assignment, which lasts for that one call and cannot leak.
MORPH_INTERACTIVE_AGENTS="team:lead" b ask  "top:team:lead"         "git push origin main"
MORPH_INTERACTIVE_AGENTS="team:lead" m ask  "top:team:lead"         mcp__ado__repo_pull_request_write
MORPH_INTERACTIVE_AGENTS="team:lead" b deny "sub:team:lead"         "git push origin main"
MORPH_INTERACTIVE_AGENTS="team:lead" m deny "sub:team:lead"         mcp__ado__repo_pull_request_write
MORPH_INTERACTIVE_AGENTS="team:lead" b deny "top:team:lead-x"       "git push origin main"
MORPH_INTERACTIVE_AGENTS="team:lead" m deny "top:team:lead-x"       mcp__ado__repo_pull_request_write
MORPH_INTERACTIVE_AGENTS="team:lead" b deny "top:team"              "git push origin main"
MORPH_INTERACTIVE_AGENTS="team:lead" m deny "top:team"              mcp__ado__repo_pull_request_write
MORPH_INTERACTIVE_AGENTS="team:*"    b deny "top:team:lead"         "git push origin main"
MORPH_INTERACTIVE_AGENTS="  team:lead  other " b ask "top:other"    "git push origin main"
MORPH_INTERACTIVE_AGENTS="  team:lead  other " m ask "top:team:lead" mcp__ado__repo_pull_request_write
MORPH_INTERACTIVE_AGENTS="" b deny "top:team:lead"                  "git push origin main"
# Unset: today's behaviour.
b deny "top:team:lead"                                              "git push origin main"
m deny "top:team:lead"                                              mcp__ado__repo_pull_request_write

# --- Bash: bad input fails closed --------------------------------------------
check deny "$(printf 'not json' | verdict "$BASH_GUARD")" "bash invalid JSON"
check deny "$(printf 'not json' | verdict "$MCP_GUARD")" "mcp invalid JSON"
check deny "$(printf '' | verdict "$BASH_GUARD")" "bash empty input"
check deny "$(printf '' | verdict "$MCP_GUARD")" "mcp empty input"
check deny "$(printf '[]' | verdict "$BASH_GUARD")" "bash JSON array"
check deny "$(printf '[]' | verdict "$MCP_GUARD")" "mcp JSON array"

# --- Bash: the parsed fields are only ever assigned, never run ----------------
CANARY="$CLAUDE_CONFIG_DIR/canary"
b ask ""  "terraform apply -var 'x=y'\"; touch $CANARY; #"
check deny "$(jq -cn --arg c "touch $CANARY" '{tool_name:"Bash",tool_input:{command:["terraform apply",$c]}}' \
  | verdict "$BASH_GUARD")" "bash command given as an array"
if [[ -e "$CANARY" ]]; then
  FAIL=$((FAIL+1)); echo "FAIL  a field from the hook input was executed"
else PASS=$((PASS+1)); fi

# --- Bash: the log never records a secret ------------------------------------
input Bash command "GITHUB_TOKEN=ghp_secret123 gh pr list" "" | bash "$BASH_GUARD" >/dev/null 2>&1
if grep -rq 'ghp_secret123' "$CLAUDE_CONFIG_DIR/logs" 2>/dev/null; then
  FAIL=$((FAIL+1)); echo "FAIL  secret from a VAR=value prefix reached the log"
else PASS=$((PASS+1)); fi

# --- MCP ---------------------------------------------------------------------
m allow ""  mcp__context7__query-docs
m allow ""  mcp__serena__find_symbol
m allow ""  mcp__serena__replace_content
m allow ""  mcp__ado__repo_list_pull_requests
m allow ""  mcp__ado__repo_get_pull_request
m ask   ""  mcp__ado__repo_pull_request_write
m ask   ""  mcp__x__execute_query
m ask   ""  mcp__x__search_and_replace
m ask   ""  mcp__x__get_and_terminate_instances
m ask   ""  mcp__serena__execute_shell_command
m ask   ""  mcp__unknown__frobnicate
m deny  "sub:devops-implementer" mcp__ado__repo_pull_request_write
m deny  "sub:devops-implementer" mcp__serena__execute_shell_command
m allow "sub:devops-implementer" mcp__serena__replace_content
# morph's own MCP server is trusted by exact name; no other plugin's server, and
# no extension of the name, gets the same pass. (devops is trusted through its
# declaration; see (j). search_documentation passes here as a read anyway.)
m allow "sub:morph:investigator" mcp__plugin_morph_context7__query-docs
m allow "sub:morph:investigator" mcp__plugin_devops_aws-documentation__search_documentation
m ask   ""                       mcp__plugin_other_context7__create_page
m ask   ""                       mcp__plugin_morph_context7_extra__create_page
m deny  "sub:morph:investigator" mcp__plugin_other_context7__create_page
# The devops-core servers stay trusted until every machine has migrated to morph.
m allow ""                       mcp__plugin_devops-core_context7__create_page
m ask   "top:morph:morph"        mcp__ado__repo_pull_request_write
m deny  "top:morph:anything-else" mcp__ado__repo_pull_request_write

# --- MCP: servers a plugin declares read-only ----------------------------------
# Fixtures live under the per-run CLAUDE_CONFIG_DIR. decl DIR SERVER... writes a
# plugin's declaration file; installed JSON writes installed_plugins.json.
PLUGINS="$CLAUDE_CONFIG_DIR/plugins"
mkdir -p "$PLUGINS"
decl() { local d="$PLUGINS/$1"; shift; mkdir -p "$d/.claude-plugin"
  jq -cn '{servers: $ARGS.positional}' --args "$@" >"$d/.claude-plugin/read-only-servers.json"; }
installed() { printf '%s\n' "$1" >"$PLUGINS/installed_plugins.json"; }
ent() { printf '[{"scope":"user","installPath":"%s/%s","version":"1"}]' "$PLUGINS" "$1"; }
DL=mcp__plugin_grafana_grafana__generate_deeplink   # no read marker in the name
decl grafana grafana; decl grafana-other grafana; decl undeclared other
decl a b_c; decl a_b c

installed "{\"version\":2,\"plugins\":{\"grafana@team\":$(ent grafana)}}"
MORPH_TRUSTED_MARKETPLACES=team m allow ""        $DL
MORPH_TRUSTED_MARKETPLACES=team m allow "sub:x"   $DL
m ask  ""      $DL
m deny "sub:x" $DL
MORPH_TRUSTED_MARKETPLACES="other" m ask ""       $DL
MORPH_TRUSTED_MARKETPLACES="team other" m allow "" $DL
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         mcp__plugin_grafana_grafana__run_shell
MORPH_TRUSTED_MARKETPLACES=team m deny "sub:x"    mcp__plugin_grafana_grafana__run_shell
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         mcp__plugin_grafana_grafana2__generate_deeplink
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         mcp__plugin_grafana_other__generate_deeplink
# a write-shaped name on a declared server is trusted wholesale, like any allowlisted server
MORPH_TRUSTED_MARKETPLACES=team m allow ""        mcp__plugin_grafana_grafana__delete_dashboard

# (c) the same plugin from a second, untrusted marketplace voids trust
installed "{\"version\":2,\"plugins\":{\"grafana@team\":$(ent grafana),\"grafana@other\":$(ent grafana-other)}}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL
MORPH_TRUSTED_MARKETPLACES=team m deny "sub:x"    $DL
MORPH_TRUSTED_MARKETPLACES="team other" m allow "" $DL

# (d) trusted marketplace, server not declared
installed "{\"version\":2,\"plugins\":{\"grafana@team\":$(ent undeclared)}}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL

# (f) unreadable or unexpected installed_plugins.json
installed "{\"version\":3,\"plugins\":{\"grafana@team\":$(ent grafana)}}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL
installed "not json {"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL
installed "{\"version\":2,\"plugins\":[]}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL
rm -f "$PLUGINS/installed_plugins.json"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL
MORPH_TRUSTED_MARKETPLACES=team m deny "sub:x"    $DL

# (h) ambiguous split: a@team declares b_c, a_b@team declares c
installed "{\"version\":2,\"plugins\":{\"a@team\":$(ent a),\"a_b@team\":$(ent a_b)}}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         mcp__plugin_a_b_c__generate_deeplink
MORPH_TRUSTED_MARKETPLACES=team m deny "sub:x"    mcp__plugin_a_b_c__generate_deeplink

# (l) two installs, the second without installPath: partial output must not trust
installed "{\"version\":2,\"plugins\":{\"grafana@team\":[{\"scope\":\"user\",\"installPath\":\"$PLUGINS/grafana\"},{\"scope\":\"project\"}]}}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL
MORPH_TRUSTED_MARKETPLACES=team m deny "sub:x"    $DL
# an install whose declaration file is missing voids trust too
installed "{\"version\":2,\"plugins\":{\"grafana@team\":[{\"installPath\":\"$PLUGINS/grafana\"},{\"installPath\":\"$PLUGINS/nowhere\"}]}}"
MORPH_TRUSTED_MARKETPLACES=team m ask  ""         $DL

# (i) servers the user lists directly, marketplace untrusted
installed "{\"version\":2,\"plugins\":{\"grafana@team\":$(ent undeclared)}}"
MORPH_READ_ONLY_SERVERS=plugin_grafana_grafana m allow ""      $DL
MORPH_READ_ONLY_SERVERS=plugin_grafana_grafana m allow "sub:x" $DL
MORPH_READ_ONLY_SERVERS="x  plugin_grafana_grafana" m allow "" $DL
MORPH_READ_ONLY_SERVERS=plugin_grafana_graf    m ask  ""       $DL
MORPH_READ_ONLY_SERVERS="plugin_grafana_*"     m ask  ""       $DL
MORPH_READ_ONLY_SERVERS=plugin_grafana_grafana m ask  ""       mcp__plugin_grafana_grafana__run_shell
MORPH_READ_ONLY_SERVERS=plugin_grafana_grafana m deny "sub:x"  mcp__plugin_grafana_grafana__run_shell

# (j) an empty MORPH_TRUSTED_MARKETPLACES trusts none, devops included: its
#     server is no longer hardcoded, only declared
installed "{\"version\":2,\"plugins\":{\"devops@morph\":$(ent devops)}}"
decl devops aws-documentation other
DD=mcp__plugin_devops_other__generate_deeplink
m allow "" $DD                                   # default marketplace is morph
MORPH_TRUSTED_MARKETPLACES="" m ask  ""   $DD
MORPH_TRUSTED_MARKETPLACES="" m deny "sub:x" $DD
m allow "sub:x" mcp__plugin_devops_aws-documentation__generate_deeplink   # declared, morph trusted
MORPH_TRUSTED_MARKETPLACES="" m ask  ""      mcp__plugin_devops_aws-documentation__generate_deeplink
MORPH_TRUSTED_MARKETPLACES="" m deny "sub:x" mcp__plugin_devops_aws-documentation__generate_deeplink

echo "passed $PASS, failed $FAIL"
exit "$FAIL"
