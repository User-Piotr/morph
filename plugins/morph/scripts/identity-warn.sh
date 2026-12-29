#!/usr/bin/env bash
# SessionStart hook: warns when this directory is bound to an agent identity
# but the session runs without one, as after a plain `claude` or in a background
# session started before the binding. It only warns.
#
# MORPH_IDENTITY comes from the settings `morph` passes to the session.
[ -z "${MORPH_IDENTITY-}" ] || exit 0
[ -f "$HOME/.config/morph/identities.json" ] || exit 0
command -v jq >/dev/null 2>&1 && command -v morph >/dev/null 2>&1 || exit 0

cwd="$(jq -r '.cwd // empty' 2>/dev/null)"
cd "${cwd:-.}" 2>/dev/null || exit 0
name="$(morph identity current 2>/dev/null)" || exit 0
case "$name" in ''|none) exit 0 ;; esac

jq -cn --arg n "$name" '{
  systemMessage: "This directory uses the agent identity \"\($n)\", but this session runs without it. Leave the session and start it with: morph --resume (a background session needs `claude stop <id>` first).",
  hookSpecificOutput: {
    hookEventName: "SessionStart",
    additionalContext: "This session runs without the agent identity \"\($n)\" bound to this directory, so AWS and Kubernetes commands may fail or use the user'"'"'s own credentials. Tell the user before running one."
  }
}'
