# morph reference

The full picture behind the [README](../README.md). The setup has three parts. The **`morph` plugin** is the domain-free
core: an orchestrator agent with three subagents, the delivery and learnings
skills, the learnings loop and the context7 server. A **domain plugin**
(`devops` today) adds the knowledge for one field: skills, a documentation
server, and a short brief injected when a session or subagent starts.
**`claude/`** carries the policy a plugin cannot or should not: sandbox,
permissions, the mutation guards and the global instructions. This repository is
also the `morph` plugin marketplace, so a team extends the setup with a
plugin of its own instead of a fork.

Domain plugins are off by default in the marketplace; this repository's
`settings.json` switches `devops` on. Switch any of them in `/plugin`.
The switch is global and applies in every repository. It is written to
`~/.claude/settings.json`, which is generated, so the next `./install.sh` moves
it into your personal overlay `~/.claude/settings.personal.json`; the tracked
`claude/settings.json` stays untouched. To share a choice, edit the template.

## Install

```bash
git clone https://github.com/User-Piotr/morph.git ~/Repositories/morph
cd ~/Repositories/morph
cp .env.example .env    # optional: CONTEXT7_API_KEY
./install.sh
```

Clone somewhere permanent. `install.sh` symlinks the policy files into
`~/.claude`, so the clone *is* the installed policy; a clone under `/tmp` leaves
dangling links after the next reboot. `settings.json` is the exception: it is
a regular file that `install.sh` generates from the tracked `claude/settings.json`
plus `~/.claude/settings.personal.json`, an overlay that stays on the machine and
out of the repository. Objects merge deeply, arrays are the union (template
first), and a scalar in the overlay wins. Changes made since the last run
(`claude plugin …`, `/plugin`, `/config`) are folded into the overlay on the next
`./install.sh`, key by key in its log, so the repository stays clean. A change to
the template needs `./install.sh` to reach `~/.claude/settings.json`, so run it
after every `git pull`. A key you delete from `settings.json` is not deleted from
the overlay, and an overlay cannot remove a key of the template. The first run
on a machine that still has the old symlink moves any uncommitted edits of
`claude/settings.json` into the overlay and restores the file; the previous
files are kept in `~/.claude/.config-backup/`. It also installs `morph` and `devops` from
GitHub (`devops` is switched on by this repository's `settings.json`) and, when
`.env` has a key, stores it as `morph`'s context7 option. Restart Claude Code
after the first install.

### Migrating from `devops-core`

`devops-core` was split into `morph` and `devops`. `git pull` and `./install.sh`
do it: the installer installs both, uninstalls `devops-core@morph`, and
drops the user-scope `context7` and `awslabs.aws-documentation-mcp-server`
registrations the plugins replace. If it stopped halfway, finish by hand:

```bash
claude plugin uninstall devops-core@morph
claude plugin install morph@morph
claude plugin install devops@morph
./install.sh
```

Agents are renamed: `devops-core:devops` is now `morph:morph`,
`devops-implementer` is `morph:implementer`, `troubleshooter` is
`morph:investigator`, `devops-reviewer` is `morph:reviewer`. The MCP tool
prefixes change with the plugin names (`mcp__plugin_morph_context7`,
`mcp__plugin_devops_aws-documentation`).

Agent memory lives in each repository's working tree, so the installer only
prints the renames. In every repository that has the old directories:

```bash
cd .claude/agent-memory-local
mv devops-core-devops-implementer morph-implementer
mv devops-core-troubleshooter morph-investigator
```

A repository's `## DevOps Conventions (agent-maintained)` section in `AGENTS.md`
keeps its name.

### Moving or renaming the clone

Close every Claude Code session first. `install.sh` symlinks the policy files
in `~/.claude` into the clone, so moving it breaks the links under a running session: it
silently loses the mutation guards, the sandbox and commit attribution, and
keeps working without them. After the move, run `./install.sh` from the new
path to relink, then start a new session.

### The plugins alone

Without this repository's policy:
`/plugin marketplace add User-Piotr/morph#stable`, then
`/plugin install morph@morph` and, for the DevOps knowledge,
`/plugin install devops@morph` and enable it.

To start sessions as Morph, set `"agent": "morph:morph"` in
`~/.claude/settings.json` or run `claude --agent morph:morph`.

## Versions and updates

The `morph` marketplace is added at `ref: "stable"`, a branch that moves only
when a release is cut (see [releasing.md](releasing.md)). A pull request to
`main` reaches no machine until then. Both plugins carry a `version`, and an
update is detected by comparing versions, so a plugin change ships only with a
bump; CI checks this against `stable`.

To follow development instead, add the marketplace at `main`:
`/plugin marketplace add User-Piotr/morph#main`, or run
`MORPH_MARKETPLACE=User-Piotr/morph#main ./install.sh`.

Every external version is pinned in `versions.env` at the repository root:
`headroom-ai`, `graphifyy`, the context7 and AWS documentation servers, and
caveman's marketplace `ref`. `install.sh` reads it directly; the plugin
manifests and `claude/settings.json` are JSON and keep a copy, which
`claude/tests/versions.sh` compares in CI. To bump one, change `versions.env`,
run the check, and fix every copy it names. Tool pins include their extras
(`HEADROOM_EXTRAS`), also in `versions.env`.

`MORPH_TRUSTED_MARKETPLACES` trusts a marketplace's read-only declarations as
they stand at the version you have. That is sound only when the marketplace ships
through a channel like this one; do not list a marketplace that floats on a
default branch.

## What's inside

```
install.sh                 dispatcher, one directory per agent CLI
.claude-plugin/            marketplace.json: this repository as the morph marketplace
plugins/morph/             the core plugin
  .claude-plugin/          plugin.json: the context7 server and its key option
  agents/                  morph (main), implementer, reviewer, investigator
  skills/                  delivery (branch, commit, PR conventions), learnings (the policy)
  hooks/, scripts/         the learnings loop
plugins/devops/            the DevOps domain plugin (depends on morph, off by default)
  .claude-plugin/          plugin.json: the aws-documentation server
  skills/                  terraform, helm, kubernetes, aws, pipelines
  hooks/, scripts/         brief.sh, run at SessionStart and SubagentStart
claude/                    policy, linked into ~/.claude
  install.sh               links policy, installs the plugins
  settings.json            template for ~/.claude/settings.json: model, sandbox, permissions, guard hooks, enabled plugins
  settings-lib.sh          merge, drift fold and migration behind the generated settings.json
  CLAUDE.md                global instructions; graphify writes its block here
  scripts/                 mutation guards for Bash and MCP
  tests/                   guards.sh, the table the guards are checked against
```

Plugin names are prefixed: the agents are `morph:morph`, `morph:investigator`
and so on, the skills `morph:delivery`, `morph:learnings`, `devops:terraform`.
Every session starts as `morph:morph` (`"agent"` in `settings.json`). Drop the
key for a stock session, or override it per repository in
`.claude/settings.local.json`.

An overriding main agent must also be named in `MORPH_INTERACTIVE_AGENTS`, a
space-separated list of exact agent names (no globs, no prefixes) set in `env`
of `claude/settings.json` or `.claude/settings.local.json`. Without it the
guards read the session as a subagent and deny every live write and publish.
Subagents are denied whatever the list says.

How a domain reaches the agents: `morph` itself knows no tools and no live
systems. When the session or a subagent starts, the enabled domain plugin's
`brief.sh` returns a short brief (`hookSpecificOutput.additionalContext`) that
names its skills, its live-mutation rules and its documentation server. `morph`
treats the brief as binding and loads the skills it names before working in the
domain; the skills carry the detail and cost context only when loaded. With
`devops` off there is no brief and no `devops:*` skill.

Why the split: a plugin can carry agents, skills, hooks and MCP servers, but its
settings honour only `agent` and `subagentStatusLine`. Sandbox, permissions and
model stay in `settings.json`. The guards could ship in the plugin, but a plugin
is one click away from disabled in `/plugin`, and a safety layer must not be.

## MCP servers

All three are read-only and on the MCP guard's read-only list:

- **context7** (`morph`) — current docs for tools, frameworks and libraries. Its
  key is a sensitive plugin option, kept out of settings files and process
  arguments; set it with `/plugin configure morph@morph`.
- **aws-documentation** (`devops`) — AWS service docs, quotas and API
  references. Present only while `devops` is on.
- **headroom** (`headroom wrap claude`) — `headroom_compress`,
  `headroom_retrieve` and `headroom_stats`, which pair with the Headroom proxy.
  `wrap` registers it on every run, and serena with it.

A plugin's tools are named `mcp__plugin_<plugin>_<server>__<tool>`.

### Trusting more servers

The guard trusts a server wholesale (every tool except shell-shaped ones, which
are always judged) when it is on its built-in list. Two settings extend that
list; either one suffices, and neither overrides the shell check. Set them in
`env` of `claude/settings.json` or `.claude/settings.local.json`, in your own
shell, or in managed settings for a whole company.

- `MORPH_READ_ONLY_SERVERS` — space-separated, exact server names as they appear
  in the tool name (`plugin_grafana_grafana`, `ado`). Use this for strict control:
  you name each server, and nothing else is trusted.
- `MORPH_TRUSTED_MARKETPLACES` — space-separated, exact marketplace names
  (default `morph`; set but empty trusts none). A plugin installed from a trusted
  marketplace may ship `.claude-plugin/read-only-servers.json`,
  `{"servers": ["grafana"]}`, naming its own servers read-only. Trust holds only
  if the plugin's name resolves unambiguously, every installed copy of it comes
  from a trusted marketplace, and every copy declares the server. Any file that
  cannot be read or parsed means no trust, and the call falls back to the name
  rules.

Choosing: to keep control, list servers and leave `MORPH_TRUSTED_MARKETPLACES`
unset or empty. Trust a marketplace only when it ships through reviewed, tagged
releases, because anyone who can publish to it can mark a write-capable server
read-only, and auto-update spreads that change. Trusting a marketplace is
pointless without pinning its updates (see the versioning task).

Traffic reaches the Headroom proxy only in sessions started with
`headroom wrap claude`; a bare `claude` goes straight to the API. `wrap` writes
its routing to the repository's untracked `.claude/settings.local.json` and
removes it when the session ends, leaving only a selfheal hook that clears a
dead proxy's address after a crash. Do not run `headroom init` in either form:
`--global` writes the routing into `~/.claude/settings.json`, where the next
`./install.sh` would fold one machine's paths into the overlay, and the local form adds hooks and a plugin to the
project that `wrap` does not need.

`investigator` and `implementer` list what they may not use
(`disallowedTools`) instead of what they may, so they inherit the MCP tools of
any enabled plugin, a team's included. Writes stay covered: both guards
hard-deny a subagent's live mutations and write-shaped MCP calls, and
`investigator` also drops serena, whose editing tools the guard trusts.
`reviewer` keeps a short allowlist.

## Skills

`settings.json` keeps the skill list short, because every enabled skill costs
its description in context on every turn:

- `syncClaudeAiSkills: false` drops the skills synced from claude.ai (docx,
  pptx, pdf, morning, computer-use, ...).
- `skillOverrides` switches off the bundled skills this setup does not use.
  Set a name to `"on"` to bring it back.

`skillOverrides` does not reach a plugin: its skills show as "locked by plugin"
and stay on, and so do its agents. The caveman plugin therefore loads all its
skills and its three `cavecrew-*` agents. Whether it stays is an all-or-nothing
decision about the plugin. Sessions start in its `lite` mode
(`CAVEMAN_DEFAULT_MODE` in `env`; the plugin's own default is `full`), and
`/caveman <level>` switches for the current session.

### Grilling

`morph` ships `morph:grilling` and `/morph:grill-me`, copied from Matt Pocock's
skills (MIT, pinned to a tag; see `plugins/morph/THIRD_PARTY_NOTICES.md`). Type
`/morph:grill-me` before a plan to be interviewed in rounds until no assumption
is left; the result feeds the plan in `.claude/plans/`. `morph:grilling` can
also start on its own when you ask to be grilled.

The whole upstream set (grilling, tdd, triage, wayfinder and more, 27 skills)
installs on request instead: `MORPH_WITH_MATTPOCOCK_SKILLS=1 ./install.sh`
adds the `mattpocock` marketplace at `MATTPOCOCK_SKILLS_REF` from `versions.env`
and keeps the choice in your `settings.personal.json`. Keep only one `grilling`
switched on: with both, two skills answer the same request.

## Knowledge graph

`install.sh` installs graphify, and `graphify install --platform claude` adds
its skill and writes a block into `CLAUDE.md` — through the symlink, so that
block is part of this repository.

graphify can build its graph from code alone, with no LLM call and no network,
for the file types it parses. Coverage depends on the repository: some come out
detailed, others nearly empty until `/graphify` runs its LLM pass. Run the two
commands and check what came out before relying on the graph:

```bash
graphify update . --no-cluster
graphify cluster-only . --no-label --no-viz
```

Every query then runs offline against `graphify-out/graph.json`:

```bash
graphify affected "<node>"          # what references it, with file:line
graphify god-nodes                  # the most connected nodes
graphify query "<question>" --budget 1500
```

The output lands in `graphify-out/` at the repository root. Step-by-step
building and refreshing, including the shared multi-repository graph:
[graphify.md](graphify.md).

## Editing

`CLAUDE.md` and the guard scripts in `~/.claude` are symlinks, so an edit to
`claude/` is live for them. A new guard script needs `./install.sh` to be linked.

`settings.json` is not: an edit to `claude/settings.json` needs `./install.sh`.
`claude plugin marketplace add` and `claude plugin install` at user scope
rewrite `~/.claude/settings.json` (keys reordered, `"opus"` normalised to
`"opus[1m]"`) even when it already declares everything; `install.sh` generates
the file again after its own plugin commands, so that noise never reaches the
overlay. Your own `/plugin` and `/config` changes do, on the next `./install.sh`.
Do not edit `~/.claude/settings.json`, `settings.personal.json` or
`.settings.generated.json` from an agent session; the template denies it.

The plugin is installed from GitHub, so edits under `plugins/` reach a machine
only after they are merged. To try them first, load the working copy for one
session: `claude --plugin-dir ./plugins/morph` (add `--plugin-dir ./plugins/devops` for the domain). To test the installer on a
branch: `MORPH_MARKETPLACE="$PWD" ./install.sh claude`.

The plugin has no `version`, so every commit on `main` is a new version, and the
marketplace has `autoUpdate` on: a session refreshes it in the background and
the next session loads the update. `claude plugin update morph@morph`
forces it.

Machine-local state stays out of the repo. `install.sh` adds
`settings.local.json`, agent memory, Headroom's wrap files and the learnings
review file to the global gitignore; API keys live in `.env`, ignored too.

## Safety

- `block-mutations.sh` reads every Bash call. Reads, plans, dry-runs and
  `git commit` pass. Live mutations, `git push`, and `gh` or `az repos` writes
  ask first, and are denied outright for any subagent, which cannot answer a
  prompt. It matches text: `./deploy.sh` or `make apply` pass unseen, so keep
  least-privilege credentials behind it where you can.
- `permissions.ask` in `settings.json` is the second layer for the same Bash
  commands: Terraform, OpenTofu and Terragrunt state changes, helmfile, Argo CD
  app writes, `git push`, and the `gh` and `az repos` writes that publish.
  Claude Code matches these itself, inside `&&`, `$()` and loops, and they hold
  even though the sandbox auto-allows Bash. kubectl and helm are left to the
  guard alone, since a prefix rule would also prompt on every dry-run.
- `block-mcp-mutations.sh` does for MCP tools what `block-mutations.sh` does
  for Bash, judged by tool name.
- Both guards treat the built-in main agents as interactive. A main session
  started as any other agent is read as headless and denied, unless its name
  is listed in `MORPH_INTERACTIVE_AGENTS` (exact names, space-separated). The
  list only turns a deny into an ask for a top-level session; any subagent is
  denied regardless. A headless `claude -p --agent X` with a listed `X` also
  gets an ask, so list only agents you drive, and set the variable only where
  agents cannot write it.
- Both log each decision to `~/.claude/logs/`, recording the judged binary or
  tool name, never the full command line.
- `bash claude/tests/guards.sh` runs both guards against a table of real
  command shapes. Run it after touching either script.

Terraform and OpenTofu providers start over a Unix socket, which the sandbox's
seccomp filter blocks on Linux and WSL2. The only sandbox switch for that,
`allowAllUnixSockets`, would also open `docker.sock` and the WSL interop socket,
so instead the read-only subcommands (`init`, `validate`, `plan`, `fmt`,
`providers`, `show`, `output`, `version`, `graph`, `state list|show`) are listed
in `sandbox.excludedCommands` and in `permissions.allow`, and
`CHECKPOINT_DISABLE=1` stops the version check. A call leaves the sandbox only
when it is exactly one such command, so the agent `cd`s first and runs
Terraform in the next call. `-chdir=` forms are deliberately not listed: a `*`
before the subcommand would also approve `-chdir=x apply …`.

The sandbox and `permissions` are separate, but coupled in one direction: a
`Read(...)` rule in `permissions.deny` also blocks that path inside the Bash
sandbox. Deny a CLI's credential file and the CLI stops working. Only `Read(...)`
and `Edit(...)` path rules take effect; `Write(...)` is accepted and ignored.

## Agent credentials

Agents run with your own cloud credentials. A read-only role protects nothing
while the agent can still read your admin credentials from disk, so the
boundary has two layers.

- **Hard layer:** a separate identity for the agent, and a sandbox that cannot
  read your credential files and cannot be bypassed. This is the boundary.
- **Soft layer:** the Bash guard asks (main session) or denies (subagent) a
  command that selects credentials outside lists you declare. It matches text,
  so it catches mistakes, not a determined agent. Alone it is not a boundary.

morph knows no accounts, clusters or access model. The values below are
placeholders; yours live in `~/.claude/settings.personal.json`, your shell
profile and your own cloud and GitOps repositories.

### Hard layer

**Agent identity.** Create a separate IAM Identity Center user and assign it
only the `AgentReadOnly` permission set in every account the agent may read.
Give it its own session and profiles in `~/.aws/config`
(`[sso-session <agent-sso-session>]`), and log in to it in a separate browser
profile.

**Permission set `AgentReadOnly`**, created in the Identity Center management
account:

- `ViewOnlyAccess`.
- Optional inline policy: `iam:GetRole`, `iam:GetRolePolicy`,
  `iam:GetPolicyVersion`, `pricing:GetProducts`. `ViewOnlyAccess` lacks them.
- Optional, your choice: `cognito-idp:AdminGetUser`, `ListUsers` and
  `DescribeUserPool` on named user pools (the output puts personal data in
  the transcript); `ssm:GetParameter`, `GetParameters` and
  `GetParametersByPath` on named parameter paths, without `kms:Decrypt`, so
  `SecureString` values stay unreadable.
- `scheduler:GetSchedule` only if you accept that it returns the target
  `Input` payload.
- No `logs:Get*` or `logs:FilterLogEvents` where logs hold sensitive data;
  `ViewOnlyAccess` does not grant them.
- Session duration 1 h. Keep the assignment permanent: re-creating it changes
  the role ARN, and with it the EKS access entry.

**Sandbox and deny rules** in `~/.claude/settings.personal.json`:

```json
{
  "env": {
    "AWS_PROFILE": "<agent-profile>",
    "KUBECONFIG": "~/.kube/agent"
  },
  "sandbox": {
    "enabled": true,
    "allowUnsandboxedCommands": false,
    "failIfUnavailable": true,
    "filesystem": {
      "denyRead": [
        "~/.aws/sso/cache",
        "~/.aws/cli/cache",
        "~/.kube/config",
        "~/.docker/config.json"
      ],
      "allowRead": ["~/.aws/sso/cache/<sha1-of-agent-sso-session-name>.json"],
      "allowWrite": ["<repo>/.git/worktrees"]
    }
  },
  "permissions": {
    "deny": [
      "Read(~/.aws/sso/cache)",
      "Read(~/.aws/cli/cache)",
      "Read(~/.kube/config)",
      "Read(~/.docker/config.json)",
      "Edit(~/.aws/sso/cache)",
      "Edit(~/.aws/cli/cache)",
      "Edit(~/.kube/config)",
      "Edit(~/.docker/config.json)"
    ]
  }
}
```

- The three `sandbox` switches are the precondition. With
  `allowUnsandboxedCommands` on, `dangerouslyDisableSandbox` walks past every
  file rule; set to `false`, Claude Code ignores that parameter. An entry in
  `excludedCommands` runs outside the sandbox too.
- A `Read(path)` deny covers Read, Grep and Glob, and also blocks Edit and
  Write on that path. It does not cover NotebookEdit, hence the `Edit(...)`
  denies. `Grep(...)` and `Glob(...)` rules never match. `Read` and `Edit`
  denies are merged into the sandbox, so `cat` in Bash is blocked as well.
- The SSO token file is `~/.aws/sso/cache/<sha1 of the sso-session name>.json`;
  `allowRead` re-opens only the agent's own. Old start-URL tokens can sit
  next to it and stay denied.
- `~/.aws/cli/cache/*.json` holds ready STS credentials for every role you
  assumed, admin included. Treat it like a password file. If the AWS CLI
  misbehaves with the directory unreadable, deny only the admin cache files
  instead (their names are deterministic per account, role and session).
- On Linux and WSL a path must exist before a sandbox rule on it takes effect.
- `allowWrite` for `.git/worktrees` is needed only where agents use
  worktrees. Check in `/sandbox` (Config) that the rule lifts the restriction;
  if it does not, run worktree commands yourself.

**Environment variables.** Do not export `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `GH_TOKEN`, `GITHUB_TOKEN` or
registry tokens in the shell that starts Claude. The overlay `env` above sets
`AWS_PROFILE` and `KUBECONFIG` to the agent's values.

**Kubernetes on EKS.** Create an access entry for the agent role (the full SSO
role ARN, including the `aws-reserved/sso.amazonaws.com/<region>/` path) with
`kubernetesGroups: [agent-readonly]` and no access policy. Keep the RBAC in
the cluster's GitOps repository. A generic example:

```yaml
# Built-in view: no Secrets, no exec, no port-forward.
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: agent-readonly
subjects:
  - kind: Group
    name: agent-readonly
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: view
  apiGroup: rbac.authorization.k8s.io
---
# CRDs the team reads. A separate role: an aggregated ClusterRole cannot hold
# extra rules of its own.
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: agent-readonly-crds
rules:
  - apiGroups: ["argoproj.io"]
    resources: ["applications", "appprojects"]
    verbs: ["get", "list", "watch"]
  - apiGroups: ["keda.sh"]
    resources: ["scaledobjects"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: agent-readonly-crds
subjects:
  - kind: Group
    name: agent-readonly
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: agent-readonly-crds
  apiGroup: rbac.authorization.k8s.io
---
# Metrics and logs through the API server proxy.
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: agent-readonly-proxy
  namespace: <monitoring-namespace>
rules:
  - apiGroups: [""]
    resources: ["services/proxy"]
    resourceNames: ["<metrics-service>", "<logs-service>"]
    verbs: ["get"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: agent-readonly-proxy
  namespace: <monitoring-namespace>
subjects:
  - kind: Group
    name: agent-readonly
    apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: agent-readonly-proxy
  apiGroup: rbac.authorization.k8s.io
```

Prove each grant with `kubectl auth can-i`; whether `resourceNames` for
`services/proxy` needs the `name:port` form depends on the service, so test
it. On-premise, bind a ServiceAccount the same way and put its token in the
agent kubeconfig as a context.

Build the agent kubeconfig apart from your own:

```bash
aws eks update-kubeconfig --name <cluster> --profile <agent-profile> \
  --kubeconfig ~/.kube/agent --alias agent-<cluster>
```

**Network.** An EKS endpoint behind an IP allowlist answers only from listed
networks. From elsewhere the check reports `unreachable`, not a failure.
`aws sso login` needs `*.awsapps.com`, which the sandbox blocks; run it in
your own terminal.

**GitHub token: a known open gap.** The GitHub CLI keeps every account's token
in one `~/.config/gh/hosts.yml`, so a file rule cannot hide one account and
keep another, and a fine-grained token covers one resource owner only. A
readable token with push lets the agent change a cluster through a GitOps
repository, so the boundary has a hole until you close it yourself, for
example with one fine-grained token per owner (read where it works, write only
where the session publishes, none on GitOps repositories) selected by a
per-repository credential helper. The check reports `WARN gh token with push
readable (~/.config/gh/hosts.yml)` until then.

**Shared-token caveat.** With the hard layer in place the main session loses
admin reads too (Cognito, SSM, schedules). That is intended: run those in your
own terminal.

### Soft layer

Set any of these where the guard runs, for example in the overlay `env`. With
none set the guard behaves as before.

| Variable | Holds | Guard asks or denies |
|---|---|---|
| `MORPH_AGENT_AWS_PROFILES` | profile names, space-separated | a profile outside the list, selected with `--profile`, `AWS_PROFILE=` or `AWS_DEFAULT_PROFILE=` (prefix, `export` or `env`), `aws-vault exec`, `assume`, `granted` or `aws sso login --profile`; any `AWS_ACCESS_KEY_ID=`, `AWS_SECRET_ACCESS_KEY=` or `AWS_SESSION_TOKEN=` assignment; `aws configure` in any form |
| `MORPH_AGENT_KUBECONFIGS` | kubeconfig paths, `~` expanded | `--kubeconfig` or `KUBECONFIG=` naming a path outside the list; a colon list passes only if every part is listed. Paths compare after `realpath -m`. Recommended mode |
| `MORPH_AGENT_KUBE_CONTEXTS` | context names | `--context` or `--kube-context` outside the list; kubectl or helm with no context flag; `kubectl config use-context`, `set-context`, `set-credentials`, `set-cluster` and `delete-context`, always |

- The verdict is `ask` in the main session and `deny` for a subagent.
- Names match exactly. `aws sso login --sso-session <name>` passes.
- Both Kubernetes lists may be set; a call must then pass both.
- The contexts list prompts on every kubectl call without a flag; the
  kubeconfigs list does not. Prefer files.
- The session's own defaults come from `AWS_PROFILE` and `KUBECONFIG` in the
  overlay `env`.

### Check

`claude/scripts/agent-credentials-check.sh` proves both layers and prints one
line per item: `ok`, `WARN <what>`, `unverifiable <why>`, `unreachable <host>`
or `skipped <why>`. It checks:

- the effective sandbox settings, the credential files the sandbox must hide,
  and the environment variables above;
- for each listed AWS profile, the caller identity, the roles the agent token
  can list, and a policy simulation of write actions;
- for each listed Kubernetes context, `kubectl auth can-i` for write, secret
  and exec actions at cluster scope, plus any `MORPH_AGENT_KUBE_EXPECT` items
  (`verb resource [-n ns]`) that must answer `yes`;
- the readable `gh` token, and `MORPH_AGENT_READONLY_REPOS` for push access.

Run directly, the exit status is the WARN count; `install.sh` runs it when a
list is set and never fails the install on it.

## Learnings loop

The plugin's `SessionEnd` hook starts it. When a session ends, a headless child reads the transcript and appends a dated
proposal to `.claude/claude-md-review.md` in that repository. The next session
there raises what is still unapplied. Nothing reaches `AGENTS.md` until you move
it; mark the entry `— APPLIED` when you do. The review file stays local.

### Consolidation

The loop only appends, so ask Morph to "consolidate learnings" now and then. The
`morph:learnings-consolidate` skill checks the agent-maintained section of
`AGENTS.md` and the review file against the repository as it is now. It looks for
duplicates, lines whose path or command is gone, conflicts, events recorded as
facts and a section that has outgrown one file. It writes one `Consolidation`
entry to the review file and edits nothing else; a line it cannot verify is
flagged, not dropped, and a conflict is shown, not resolved. The start hook
suggests it past 5 pending entries or ~60 bullets / ~8 KB, and runs nothing.

## Your own plugin

A team adds its own MCP server, brief and knowledge as a plugin in a private
marketplace of its own; nothing in this repository changes, and the plugin needs
no dependency on morph. Subagents inherit its tools, the guard judges them by
name, and a brief hook tells the agents when to use them.
[`docs/your-plugin.md`](your-plugin.md) is the guide, with a read-only Grafana
server as the worked example; the copyable files are in
[`templates/team-marketplace/`](../templates/team-marketplace/), validated in CI.

## Gateway or Bedrock

The agents name models by alias (`opus`, `sonnet`), so the plugin runs
unchanged behind a gateway. The mapping lives in `env` in settings — never in
the plugin, which cannot set `env`:

- `ANTHROPIC_BASE_URL` and `ANTHROPIC_AUTH_TOKEN` point Claude Code at a LiteLLM
  gateway.
- Either the gateway serves the names the aliases resolve to
  (`claude-opus-5-5`, `claude-sonnet-5-5`, `claude-haiku-5-5`), or
  `ANTHROPIC_DEFAULT_OPUS_MODEL`, `ANTHROPIC_DEFAULT_SONNET_MODEL` and
  `ANTHROPIC_DEFAULT_HAIKU_MODEL` name what it serves. Haiku is needed even
  though no agent names it: Claude Code uses it for background work.
- The gateway must pass `anthropic-beta` headers through, or the 1M context
  window and tool search stop working; without tool search every MCP tool's
  schema loads up front.
- With Headroom in front, the chain is Claude Code → Headroom → gateway →
  Bedrock: Headroom's upstream has to point at the gateway. Check Headroom's
  proxy options for the setting before relying on it.

## Requirements

`bash`, `jq`, `git`, `uv`, `node` and the `claude` CLI. On Linux and WSL2 the
sandbox also needs `bubblewrap` and `socat`; without them Claude Code warns once
and runs commands unsandboxed. macOS needs neither.
