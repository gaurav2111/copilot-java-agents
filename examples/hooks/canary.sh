#!/usr/bin/env bash
# Hook canary: proves that hooks fire and shows the exact JSON the plugin sends. Appends one line per event to
# build/hooks.log and never blocks anything (exit 0). Remove canary.json from .github/hooks/ after the test.
set -u
INPUT=$(cat)
mkdir -p build
printf '%s %s %s\n' "$(date '+%F %T')" "${HOOK_EVENT:-event?}" "$(echo "$INPUT" | tr -d '\n' | cut -c1-600)" >> build/hooks.log
exit 0
