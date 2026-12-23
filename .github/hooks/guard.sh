#!/usr/bin/env bash
# preToolUse guard for Copilot agent mode (Copilot hooks format: CLI, cloud agent, VS Code, JetBrains >= 1.10).
# Reads the tool call JSON from stdin, denies (exit 2) commands no maintenance agent should ever run.
# Verify on your plugin version: run a chat that asks the agent to `git push --force` and confirm it is blocked.
#
# This runs before every tool call, and starting a process is slow under Git Bash, so an allowed call starts as few as
# it can: for a shell command, one grep that holds every pattern. The pattern that matched is looked up only after that
# grep has found something. Text handling uses the shell's own expansions instead of cat, tr, cut and sed.
# grep and sed run with LC_ALL=C: the patterns are plain ASCII, and in a UTF-8 locale some greps match nothing on a line
# that holds an invalid byte, which would let such a payload through.
set -u
if [ -t 0 ]; then echo "guard.sh reads the tool call JSON on stdin; nothing piped. Try: scripts/hooks-selftest.sh" >&2; exit 0; fi
# A short payload (every shell command) is read by the shell itself; only a long one (a file edit) starts cat.
INPUT=""; LONG=0
if IFS= read -r -d '' -n 2048 INPUT; then INPUT="$INPUT$(cat)"; LONG=1; fi
NL=$'\n'
stamp() { # -> NOW. bash 4.2 and later (Git Bash) format the time themselves; bash 3.2 (macOS) has to start date
  NOW=""
  if [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 2 ]; }; then
    printf -v NOW '%(%Y-%m-%d %H:%M:%S)T' -1 2>/dev/null
  fi
  [ -n "$NOW" ] || NOW=$(date '+%F %T'); }
flat() { # length -> FLAT: the start of the payload on one line. Newlines are taken out of a prefix, not of the whole payload
  FLAT="${INPUT:0:$(( $1 * 3 ))}"; FLAT="${FLAT//$NL/}"; FLAT="${FLAT:0:$1}"; }
stamp; flat 600
[ -d build ] || mkdir -p build
printf '%s preToolUse(guard) %s\n' "$NOW" "$FLAT" >> build/hooks.log   # every call the guard sees
deny() { # message -> every verdict shape a Copilot client is known to read, on stdout; the message on stderr; exit 2
  local q='"' bq='\"' bbs='\\' m
  m=${1//\\/$bbs}; m=${m//$q/$bq}   # JSON string: backslashes first, then quotes
  printf '{"permissionDecision":"deny","permissionDecisionReason":"%s","decision":"block","reason":"%s","continue":false,"stopReason":"%s","hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$m" "$m" "$m" "$m"
  stamp; flat 300
  [ -d build ] || mkdir -p build
  printf '%s DENY %s | %s\n' "$NOW" "$1" "$FLAT" >> build/hooks-denied.log   # audit trail, also when the client ignores the verdict
  printf '%s\n' "$1" >&2; exit 2; }

# --- team rules from .github/AGENT-RULES.md (section 1 machine-readable lines), read once ---
RULES=".github/AGENT-RULES.md"
PATH_RULES=(); CMD_RULES=()
if [ -f "$RULES" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "- path: "*)    v="${line#- path: }";;
      "- command: "*) v="${line#- command: }";;
      *) continue;;
    esac
    v="${v%%#*}"; v="${v%"${v##*[![:space:]]}"}"   # drop the comment, then trailing blanks and a carriage return
    [ -n "$v" ] || continue
    case "$line" in
      "- path: "*) PATH_RULES[${#PATH_RULES[@]}]="$v";;
      *)           CMD_RULES[${#CMD_RULES[@]}]="$v";;
    esac
  done < "$RULES"
fi

# --- path boundaries apply to every non-read tool (edit, create, shell) ---
if [ ${#PATH_RULES[@]} -gt 0 ]; then
  dot='\.'; star='[^/]*'; any='.*'
  PATH_RX=(); ARGS=()
  for g in "${PATH_RULES[@]}"; do
    # glob -> regex: escape dots, ** -> .*, * -> [^/]*
    rx=${g//./$dot}; rx=${rx//\*\*/__DS__}; rx=${rx//\*/$star}; rx=${rx//__DS__/$any}
    rx="(^|[\"'[:space:]/=])${rx}"
    PATH_RX[${#PATH_RX[@]}]="$rx"; ARGS[${#ARGS[@]}]="-e"; ARGS[${#ARGS[@]}]="$rx"
  done
  LC_ALL=C grep -qE "${ARGS[@]}" <<<"$INPUT"; rc=$?
  # 1 = no rule matches. 0 = one does: name it. Anything else = grep refused a rule: test them one by one, as before.
  if [ $rc -ne 1 ] && ! LC_ALL=C grep -qiE '"tool_?[nN]ame"\s*:\s*"(read|view|get|search|grep|glob|find|list|file_search|read_file|readFile|codebase)[^"]*"' <<<"$INPUT"; then
    i=0
    while [ $i -lt ${#PATH_RX[@]} ]; do
      if LC_ALL=C grep -qE -e "${PATH_RX[$i]}" <<<"$INPUT"; then
        deny "BLOCKED by AGENT-RULES.md hard boundary (path: ${PATH_RULES[$i]}). Agents do not modify this path."
      fi
      i=$((i + 1))
    done
  fi
fi

# --- shell commands: the list below is kept the same, entry for entry, in guard.ps1 (scripts/hooks-selftest.sh compares them) ---
DENY_PATTERNS=(
  # git: agents are read-only on git; the user commits at COMMIT POINTs (AGENT-PROTOCOL.md section 5)
  'git +(add|commit|switch|stash|rebase|merge|cherry-pick|tag|push|am|apply)( |$|")'
  'git +checkout +(-b|-B|--orphan|\.)'
  'git +(reset +--hard|clean +-[a-z]*f|branch +-D)'
  # downloads and installs: never automatic
  '(^|[^a-zA-Z0-9_-])(brew|apt(-get)?|yum|dnf|choco|winget|scoop|sdk|jabba|asdf|pip3?|npm|npx) +(install|i|add|use)( |$|")'
  '(^|[^a-zA-Z0-9_-])gradlew? +wrapper( |$|")'
  '(^|[^a-zA-Z0-9_-])(wget +|curl +-[a-zA-Z]*[Oo]|Invoke-WebRequest|iwr |Start-BitsTransfer)'
  'foojay|toolchainManagement'
  # publishing
  'mvn[^|]* +(deploy|release:)'
  'gradle[^|]* +publish'
  # recursive delete outside the tree
  'rm +-[a-z]*r[a-z]* +(/|~|\.\.|\$HOME)'
  'Remove-Item[^|]* -Recurse[^|]* (C:\\|\.\.|~|\$HOME|\$env:USERPROFILE)'
  # pipe-to-shell installs
  'curl[^|]*\| *(ba)?sh'
  'chmod +(-[a-zA-Z]+ +)*0?777( |$|")|chmod +0?777 +-[a-zA-Z]*R|icacls[^|]* /grant[^|]*(Everyone|Users|\*S-1-1-0):\(?[A-Z,]*F'
  'kubectl +(delete|apply)|helm +(install|upgrade|uninstall)|docker +push|terraform +(apply|destroy)'
  # a delete against the repository manager, whichever of the two comes first on the line
  '(nexus|artifactory).*(DELETE|--delete)|(DELETE|--delete).*(nexus|artifactory)'
)
# Forms of the git verbs above that only read. They are taken out of the text before the deny patterns are tried, so
# "git stash list" passes and "git stash list && git stash drop" is still denied. Case-sensitive, also in guard.ps1.
READONLY_GIT='git +(stash +(list|show)|tag +(-l|--list))( |$|")'

DENY_ARGS=()
for p in "${DENY_PATTERNS[@]}"; do DENY_ARGS[${#DENY_ARGS[@]}]="-e"; DENY_ARGS[${#DENY_ARGS[@]}]="$p"; done
ARGS=("${DENY_ARGS[@]}")
if [ ${#CMD_RULES[@]} -gt 0 ]; then
  for rx in "${CMD_RULES[@]}"; do ARGS[${#ARGS[@]}]="-e"; ARGS[${#ARGS[@]}]="$rx"; done
fi
# Only shell-type tools are held to these patterns; an edit whose text mentions "git commit" passes. The tool name may
# sit under toolName, tool_name, tool or name depending on the client; a payload with a "command" field is a shell call
# whatever it is named.
is_shell() {
  LC_ALL=C grep -qiE '"(tool_?name|tool|name)"\s*:\s*"[^"]*(execute|bash|shell|powershell|terminal|command|cmd)[^"]*"' <<<"$INPUT" \
    || LC_ALL=C grep -qE '"command"\s*:' <<<"$INPUT"; }
# A long payload is nearly always a file edit, and the full pattern list is slow on a long text: settle the tool type first.
if [ $LONG -eq 1 ]; then is_shell || exit 0; fi
LC_ALL=C grep -qiE "${ARGS[@]}" <<<"$INPUT"; rc=$?
[ $rc -eq 1 ] && exit 0   # nothing matches: the usual case; for a short payload decided with this one process
# Something matched, or grep refused a team rule (then every pattern is tried on its own below).
if [ $LONG -eq 0 ]; then is_shell || exit 0; fi

CHECK=$(LC_ALL=C sed -E "s#${READONLY_GIT}#git-readonly\\4#g" <<<"$INPUT") || CHECK="$INPUT"   # sed could not process the text: judge it unchanged
LC_ALL=C grep -qiE "${DENY_ARGS[@]}" <<<"$CHECK"
if [ $? -ne 1 ]; then   # still a match once the read-only forms are out: find the pattern to name
  for p in "${DENY_PATTERNS[@]}"; do
    if LC_ALL=C grep -qiE -e "$p" <<<"$CHECK"; then
      deny "BLOCKED by .github/hooks/guard.sh: matches '$p'. Maintenance agents may not run this; do it manually if intended."
    fi
  done
fi
if [ ${#CMD_RULES[@]} -gt 0 ]; then
  for rx in "${CMD_RULES[@]}"; do
    if LC_ALL=C grep -qiE -e "$rx" <<<"$INPUT"; then
      deny "BLOCKED by AGENT-RULES.md hard boundary (command: $rx)."
    fi
  done
fi
exit 0
