<p align="center"><img src="images/morph.svg" width="200" alt="Morph"></p>

<h1 align="center">morph</h1>

<p align="center">An agent team for Claude Code that plans before it changes anything,<br>
and learns a domain from the plugins you switch on.</p>

## Install

```bash
git clone -b stable https://github.com/User-Piotr/morph.git ~/Repositories/morph
cd ~/Repositories/morph
cp .env.example .env      # optional: CONTEXT7_API_KEY
./install.sh
```

Two tools are optional: [Headroom](https://pypi.org/project/headroom-ai) compresses context, and
[graphify](docs/graphify.md) maps dependencies across repositories. Add them with
`MORPH_WITH_HEADROOM=1 MORPH_WITH_GRAPHIFY=1 ./install.sh`.

Start a session with `morph` (it runs `claude` through Headroom when that is
installed). Sessions start as **Morph**, the core agent. `morph --no-headroom`
skips Headroom for one session: use it for production and review work, because
compression can drop words from tool output. Morph switches off Headroom's usage
upload.

Domain knowledge comes from plugins. `devops` (Terraform, Helm, Kubernetes,
AWS) is on; switch domains on or off in `/plugin`. A domain applies in every
repository, to Morph or any other agent. A switch is personal: the next
`./install.sh` keeps it in `~/.claude/settings.personal.json`, outside this
repository. To change the default for everyone, edit `claude/settings.json`.

## Give a project its own credentials

By default the agent works with the credentials it can find on your machine. An
identity gives it a read-only AWS profile and kubeconfig instead, and hides
yours from the commands it runs:

```bash
morph identity add acme --aws-profile acme-agent --kubeconfig ~/.kube/acme-agent
cd ~/Repositories/acme && morph identity use acme
morph identity check      # signs in and lacks cluster-wide write access?
morph                     # sessions here now run as acme
```

A binding covers the repository or directory and everything under it, and the
nearest one wins. The agent needs its own AWS SSO session; see
[docs/reference.md#agent-identities](docs/reference.md#agent-identities) for the
role, the cluster access and the limits.

## What you get

![How it fits together](images/architecture.svg)

| Part | What it does |
|---|---|
| **morph** (plugin, always on) | `morph:morph` plans, asks for approval, delegates, reviews. `implementer` writes the code, `investigator` reads and diagnoses, `reviewer` grades the diff. Skills for branches, commits and PRs, and for keeping `AGENTS.md` learnings. |
| **devops** (plugin, on by default) | Terraform, Helm, Kubernetes, AWS and pipeline skills, the AWS docs server, and a short brief that tells every agent when to load them. |
| **morph identity** (command) | Read-only AWS and Kubernetes credentials for the agent, chosen per project. |
| **claude/** (policy) | Sandbox, permissions, and guards that make Terraform, Helm, Kubernetes, Argo CD, `git push` and GitHub writes ask first, and refuse them to subagents. They read the command, not what a script does, and leave the `aws` CLI to a read-only identity. |

## How a task goes

1. You ask. Morph reads the repo, then writes a plan to `.claude/plans/`.
2. You approve it. The implementer does the work and validates it (lint, dry-run, plan).
3. A reviewer checks shared changes. You get the exact commands for anything live.
4. When the task closes, anything worth remembering waits in `.claude/claude-md-review.md` for you to accept.

## Add your own domain

A domain is a plugin next to `devops`: skills, an MCP server, and a brief hook.
It depends on `morph` and changes nothing here. See
[docs/reference.md#your-own-plugin](docs/reference.md#your-own-plugin).

## More

- [docs/reference.md](docs/reference.md) — layout, settings, safety, updates, gateways and Bedrock
- [docs/graphify.md](docs/graphify.md) — the knowledge graph across repositories
- `bash claude/tests/guards.sh` — the guard test table

## License

[MIT](LICENSE). Bundled third-party parts are listed in
[THIRD_PARTY_NOTICES.md](plugins/morph/THIRD_PARTY_NOTICES.md).
