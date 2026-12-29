---
name: learnings
description: Propose durable learnings for a repository's AGENTS.md, or consolidate the ones it has. Use when a session produced something worth recording, when closing out a session headlessly, or when asked to "consolidate learnings" or "clean up AGENTS.md".
---

# Proposing Learnings

Read this when the closing step of a task has found something worth recording. It holds what qualifies, where the draft goes, and how to word it. The draft is always a proposal for the user to review — never a direct edit to `AGENTS.md` or `CLAUDE.md`.

To merge duplicates, drop stale lines or split a grown section, follow [consolidate.md](consolidate.md) instead.

## What qualifies

- Verified commands with their exact path/context; conventions and patterns confirmed this session; gotchas and how they were resolved; a short imperative rule whenever you or a subagent did something that should not happen again.
- **Record what someone could meet again, not what happened.** `AGENTS.md` says how the repository works now. "Fixed the ALB module's access logs" is an event and belongs in the pull request; "A module never configures a provider; it inherits the caller's" is how the place works and belongs here. An aphorism with no handle on it ("X is not always Y") is not a fact either — keep the concrete instance.
- **A false line costs more than a missing one.** Durable memory is trusted, so a wrong entry sends people down a path that does not exist. Read what the section already claims before appending, and prune a line when it stops being true — not when it gets old. Length is not the failure.

## Where the draft goes

Add a dated entry at the top of `.claude/claude-md-review.md` in the target repo — newest first, directly under the file's `#` title — creating the file with that title if it does not exist. Proposals sit in the review file until the user applies them.

Run headlessly at the end of a session, you do not write the file: Claude Code refuses edits under `.claude/` in `-p` mode, and the hook that started you writes instead. Return the entry as your whole reply, preceded by a line `PROPOSAL`, or a line `NOTHING` and one sentence on why. Same heading, same wording rules as below.

The heading format is a contract, not a style: `## YYYY-MM-DD — short title`. A `SessionStart` hook counts headings that do not carry the word `APPLIED` and raises them in the next session in this repository. Write a heading in any other shape and that count silently reads zero — the proposal is then in the file and reminds nobody. When the user applies an entry, append ` — APPLIED` to its heading rather than deleting it.

Fold in the implementer's returned Learnings and the investigator's, plus your own review findings, into the same dated entry. Check the file's existing unreviewed proposals first — merge with a matching one rather than duplicating it, and note when a new proposal supersedes an older pending one.

## How to word it

Examples of bullets that earn their place:

```
A module never configures a provider; it inherits the caller's. Its own provider
block would make count and for_each unusable on the module and would quietly
override the region and default tags the live layer set.

Do not create CHANGELOG.md for every new module — release-please creates and
maintains that file.

Examples and defaults use `dummy` rather than a real client or account name.
```

The first carries a consequence because the rule is not self-evident. The second names what owns the file, so nobody re-litigates it. The third is short because it needs nothing more. None of them record an event.

- English, one line per bullet, never a paragraph. The review file is a staging area for text pasted verbatim into the target file, so it must already read like the target file.
- For each proposed change, write the exact bullet(s) to add, edit, or remove, targeted at the agent-maintained section of `AGENTS.md`: any `## … (agent-maintained)` heading already present, else `## Conventions (agent-maintained)` (creating that section if missing when the user applies it). An existing `## DevOps Conventions (agent-maintained)` section keeps its name.
- Claude Code reads `AGENTS.md` on its own only when no `CLAUDE.md`, `.claude/CLAUDE.md` or `CLAUDE.local.md` sits in the working directory or above it, unless the instruction-files setting is `claude-md-and-agents-md`. Where one of those files exists and does not start with an `@AGENTS.md` import, say that it needs one.
