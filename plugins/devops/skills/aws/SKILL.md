---
name: aws
description: AWS service work, covering EKS, Aurora, OpenSearch, IAM and cost. Use when a change or problem depends on AWS service behaviour, limits, quotas or permissions.
---

# AWS

The repository's own `AGENTS.md` outranks everything here. Read it first.

- Look up service behaviour, quotas and API shapes with `mcp__plugin_devops_aws-documentation` (`search_documentation`, `read_documentation`, `read_sections`, `search_table` for quotas). Do not answer version- or limit-specific questions from memory.
- IAM: least privilege. Flag any widened policy, wildcard action or resource, and trust-policy change. For pods, prefer the cluster's workload-identity mechanism (IRSA or Pod Identity) already in use over static keys.
- EKS: addon and control-plane versions have upgrade order and skew rules; check the documentation for the exact versions involved.
- Aurora and OpenSearch: changes to parameter groups, instance classes, engine versions or snapshots can restart or replace a cluster. Say so in the plan.
- Cost: note changes that scale spend (instance classes, NAT gateways, log retention, cross-AZ traffic).
- AWS CLI: reads (`describe-*`, `list-*`, `get-*`) are fine. Anything that creates, modifies or deletes is a live mutation: hand the user the exact command.
- Credentials: use the session's own. For another account, list the profiles (`aws configure list-profiles`) and use the one for that account; when more than one fits, or none does, ask the user (a subagent names the gap in its summary). Never set `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` or `AWS_SESSION_TOKEN`, or change the AWS configuration. On AccessDenied, report it; never retry with another profile.
- Lambda configuration and ECS task definitions can hold plaintext secrets in environment variables. Read them only when the task needs them, never echo a value that looks like a secret, and report each one as a finding: it belongs in Secrets Manager or an SSM SecureString.
- S3: prefer metadata (`list-objects-v2`, `head-object`) over contents. Download an object only when the task is about its contents, and never print what looks like credentials or personal data.
