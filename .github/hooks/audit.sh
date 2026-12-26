#!/usr/bin/env bash
# Audit hook: one line per event in build/hooks.log (time, event, first 600 characters of the payload). Never blocks.
# Wired for userPromptSubmitted, postToolUse and errorOccurred in hooks.json; preToolUse is logged by the guard itself.
# Runs after every tool call, so it avoids starting processes: see the notes in guard.sh.
set -u
export LC_ALL=C; PATH="/usr/bin:/bin:$PATH"
[ -t 0 ] && exit 0
INPUT=""
if IFS= read -r -d '' -n 2048 INPUT; then INPUT="$INPUT$(cat)"; fi
NL=$'\n'
FLAT="${INPUT:0:1800}"; FLAT="${FLAT//$NL/}"; FLAT="${FLAT:0:600}"
NOW=""
if [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 2 ]; }; then
  printf -v NOW '%(%Y-%m-%d %H:%M:%S)T' -1 2>/dev/null
fi
[ -n "$NOW" ] || NOW=$(date '+%F %T')
{ [ -d build ] || mkdir -p build; printf '%s %s %s\n' "$NOW" "${HOOK_EVENT:-event?}" "$FLAT" >> build/hooks.log; } 2>/dev/null
exit 0
