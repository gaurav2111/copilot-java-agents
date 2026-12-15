#!/usr/bin/env bash
# Audit hook: one line per event in build/hooks.log (time, event, first 600 characters of the payload). Never blocks.
# Wired for userPromptSubmitted, postToolUse and errorOccurred in hooks.json; preToolUse is logged by the guard itself.
set -u
[ -t 0 ] && exit 0
INPUT=$(cat)
mkdir -p build
printf '%s %s %s\n' "$(date '+%F %T')" "${HOOK_EVENT:-event?}" "$(echo "$INPUT" | tr -d '\n' | cut -c1-600)" >> build/hooks.log
exit 0
