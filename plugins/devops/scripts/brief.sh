#!/usr/bin/env bash
# plugins/devops/scripts/brief.sh
#
# SessionStart and SubagentStart hook. Injects the DevOps brief into the main
# agent's or the subagent's context through hookSpecificOutput.additionalContext.
# The brief stays short on purpose: it names the skills to load, and the skills
# carry the detail, so their cost is paid only when the work reaches them.
set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0

EVENT="$(jq -r '.hook_event_name // empty' 2>/dev/null)"
case "$EVENT" in
  SessionStart|SubagentStart) ;;
  *) exit 0 ;;
esac

BRIEF='DevOps domain brief (plugin devops). Binding.
- Load the matching skill before working in its area: devops:terraform, devops:helm, devops:kubernetes (manifests, cluster symptoms, Argo CD), devops:aws (services, IAM), devops:pipelines.
- Live systems: Terraform state and infrastructure, Helm releases, Kubernetes clusters, Argo CD apps, AWS accounts. Reads, plan, template, lint, diff and dry-run are fine; every change belongs to the user, as an exact command.
- Shared charts, modules and pipeline templates have many consumers: name them in the plan and check them in review. Reviewers also flag RBAC and IAM widening.
- Plans name the validation commands from the skill, plus Trivy or Semgrep where the repository uses them, and a staging smoke test before production.
- Investigations: look for Grafana, Loki or Prometheus tools before searching from scratch.
- AWS behaviour, limits and APIs: mcp__plugin_devops_aws-documentation.'

jq -n --arg e "$EVENT" --arg c "$BRIEF" \
  '{hookSpecificOutput: {hookEventName: $e, additionalContext: $c}}'
exit 0
