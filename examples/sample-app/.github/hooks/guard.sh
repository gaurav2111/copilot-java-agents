#!/usr/bin/env bash
# preToolUse guard for Copilot agent mode (Copilot hooks format: CLI, cloud agent, VS Code, and the JetBrains plugin,
# where hooks are a public preview from 1.6.1 and generally available from 1.10.0).
# Reads the tool call JSON from stdin. Denies commands no maintenance agent should ever run, and changes to the paths the
# team protects in .github/AGENT-RULES.md. A denial is one JSON object on stdout with "permissionDecision":"deny"; to
# allow a call the guard prints nothing.
# Whether your plugin version obeys a denial: scripts/hook-verdict.sh (docs/COPILOT-SETTINGS.md section 3).
#
# How a call is judged:
#   1. The tool name says what kind of call it is: read, command (a terminal call) or change (everything else). A read is
#      allowed at once.
#   2. awk takes the call apart and prints the values of its arguments the way they were typed, without the JSON quoting.
#      The explanation that comes with a command and the text an edit writes are left out: neither is executed.
#   3. The path rules are tried on that text for a command and a change, the command rules for a command only.
#   4. Only when something matched: the built-in command rules are tried again on what the command runs, without the words
#      a search looks for (grep "git push" README.md) and without a task that is only excluded (gradlew build -x publish).
# Every tool call waits for this script, and starting a process is slow under Git Bash: step 1 starts none, steps 2 and 3
# start one each, step 4 a few.
set -u
export LC_ALL=C              # the patterns are plain ASCII, and in a UTF-8 locale an invalid byte can make grep match nothing
PATH="/usr/bin:/bin:$PATH"   # an IDE on Windows can start bash without the folder of its tools on the PATH
shopt -s nocasematch         # clients write toolName and tool_name, runInTerminal and run_in_terminal
# Exit status of a denial. 0: the JSON on stdout is the whole answer, which is what the Copilot hooks format reads.
# 2: the JSON, the reason on stderr and status 2, for a client that decides by the status. scripts/hook-verdict.sh
# tests both forms in the IDE and says which one to set.
DENY_EXIT=0
# hooks.json starts this script from both of its entries, "bash" and "powershell". The second one passes the word
# via-powershell, which is only written to the log, so the log shows which entry the client used.
TAG=sh; case "${1:-}" in via-powershell*) TAG=sh-via-powershell;; esac
if [ -t 0 ]; then echo "guard.sh reads the tool call JSON on stdin; nothing piped. Try: scripts/hooks-selftest.sh" >&2; exit 0; fi

# A short payload (nearly every command) is read by the shell itself; only a long one (a file edit) starts cat.
INPUT=""
if IFS= read -r -d '' -n 2048 INPUT; then INPUT="$INPUT$(cat)"; fi
NL=$'\n'

# --- 1. the kind of call ---
COMMAND_NAME='(execute|bash|shell|terminal|command|cmd)'
READ_NAME='^(read|view|get|search|grep|glob|find|list|file_search|semantic_search|codebase|open|show|fetch|think|ask)'
WRITE_NAME='(replace|edit|write|insert|create|delete|remove|patch|rename|move|update|run)'
NAME_KEY='"tool_?name"[[:space:]]*:[[:space:]]*"([^"]+)"'; SHORT_NAME_KEY='"(tool|name)"[[:space:]]*:[[:space:]]*"([^"]+)"'
COMMAND_KEY='[{,][[:space:]]*\\?"command\\?"[[:space:]]*:'   # also inside arguments that arrive as a JSON string
NAME=-
if [[ $INPUT =~ $NAME_KEY ]]; then NAME=${BASH_REMATCH[1]}; elif [[ $INPUT =~ $SHORT_NAME_KEY ]]; then NAME=${BASH_REMATCH[2]}; fi
NAME=${NAME//[[:space:]]/_}
by_name() { # -> KIND, from the tool name alone
  if [[ $NAME =~ $COMMAND_NAME ]]; then KIND=command
  elif [[ $NAME =~ $READ_NAME ]] && ! [[ $NAME =~ $WRITE_NAME ]]; then KIND=read
  else KIND=change; fi; }
by_name; NAMED=$KIND
if [ -z "$INPUT" ]; then KIND=empty; elif [ $KIND != command ] && [[ $INPUT =~ $COMMAND_KEY ]]; then KIND=command; fi

stamp() { # -> NOW. bash 4.2 and later (Git Bash) format the time themselves; bash 3.2 (macOS) has to start date
  NOW=""
  if [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 2 ]; }; then
    printf -v NOW '%(%Y-%m-%d %H:%M:%S)T' -1 2>/dev/null
  fi
  [ -n "$NOW" ] || NOW=$(date '+%F %T'); }
flat() { # length -> FLAT: the start of the payload on one line. Newlines are taken out of a prefix, not of the whole payload
  FLAT="${INPUT:0:$(( $1 * 3 ))}"; FLAT="${FLAT//$NL/}"; FLAT="${FLAT:0:$1}"; }
log() { # file line. A log that cannot be written changes neither the verdict nor the output
  { [ -d build ] || mkdir -p build; printf '%s\n' "$2" >> "build/$1"; } 2>/dev/null; }
stamp; flat 600
log hooks.log "$NOW preToolUse(guard) [$TAG] $KIND $NAME $FLAT"   # every call the guard sees
case $KIND in read|empty) exit 0;; esac

deny() { # reason [exit status] -> the denial as one JSON object on stdout, a line in the denial log, then exit
  local s="${1//[[:cntrl:]]/ }" m="" bs='\' q='"' st="${2:-$DENY_EXIT}"
  # JSON string: a \ goes in front of every \ and ". The text is joined piece by piece, and no backslash is the
  # replacement of a ${x//a/b}, so the result does not depend on how a bash version treats a backslash there.
  while [ "${s#*"$bs"}" != "$s" ]; do m="$m${s%%"$bs"*}$bs$bs"; s="${s#*"$bs"}"; done
  s="$m$s"; m=""
  while [ "${s#*"$q"}" != "$s" ]; do m="$m${s%%"$q"*}$bs$q"; s="${s#*"$q"}"; done
  m="$m$s"
  printf '{"permissionDecision":"deny","permissionDecisionReason":"%s","hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$m" "$m"
  stamp; flat 300
  log hooks-denied.log "$NOW DENY $KIND $NAME ${1//[[:cntrl:]]/ } | $FLAT"   # audit trail, also when the client ignores the verdict
  if [ "$st" = 2 ]; then printf '%s\n' "$1" >&2; exit 2; fi
  exit 0; }

# --- team rules from .github/AGENT-RULES.md (section 1 machine-readable lines), outside its <!-- --> comments ---
RULES=.github/AGENT-RULES.md; PATH_RULES=(); CMD_RULES=(); hidden=0
if [ -f "$RULES" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    if [ $hidden -eq 1 ]; then case "$line" in *'-->'*) hidden=0;; esac; continue; fi
    case "$line" in
      '- path: '*)    v=${line#*: }; kind=path;;
      '- command: '*) v=${line#*: }; kind=command;;
      *'<!--'*)       case "${line##*'<!--'}" in *'-->'*) ;; *) hidden=1;; esac; continue;;
      *) continue;;
    esac
    v=${v%%'<!--'*}; v=${v%%#*}; v="${v%"${v##*[![:space:]]}"}"; v="${v#"${v%%[![:space:]]*}"}"   # comment, blanks, carriage return
    v=${v#\`}; v=${v%\`}
    [ -n "$v" ] || continue
    if [ $kind = path ]; then PATH_RULES[${#PATH_RULES[@]}]=$v; else CMD_RULES[${#CMD_RULES[@]}]=$v; fi
  done < "$RULES"
fi
# Without a path rule nothing is checked for a change, except the probes of scripts/hook-verdict.sh.
if [ $KIND = change ] && [ ${#PATH_RULES[@]} -eq 0 ]; then case "$INPUT" in *hook-probe-*) ;; *) exit 0;; esac; fi

# --- 2. the arguments as they were typed ---
# The arguments arrive as an object or as a string that holds JSON. Splitting at the quotes gives the strings of a JSON
# text: a quote after an odd number of backslashes belongs to the string, and a string followed by a colon is a key.
# \001 stands for a backslash of the JSON text and \002 for one of the decoded text, so no replacement holds a backslash.
# The separators are regular expressions: some awks also split at a line end when the separator is a single character.
# First line of the output: K and the kind of call, by the tool name or by an argument named command.
DECODE='
function odd(s,   n, c) { c = 0; for (n = length(s); n > 0 && substr(s, n, 1) == "\001"; n--) c++; return c % 2 }
function net(s) { return gsub(/[{[]/, "", s) - gsub(/[]}]/, "", s) }
function scan(s, depth,   n, i, at) {
  S = s; N = 0; n = split(s, P, /"/); depth += net(P[1]); at = length(P[1]) + 2
  for (i = 2; i <= n; i += 2) {
    N++; AT[N] = at; DEPTH[N] = depth; at += length(P[i]) + 1
    while (i < n && odd(P[i])) at += length(P[++i]) + 1
    LEN[N] = at - 1 - AT[N]; ISKEY[N] = (P[i + 1] ~ /^[ \t\r\n]*:/); depth += net(P[i + 1]); at += length(P[i + 1]) + 1
  }
}
function raw(t) { return substr(S, AT[t], LEN[t]) }
function hex(c) { return index("0123456789abcdef", tolower(c)) - 1 }
function decode(s,   c) {
  gsub(/\001\001/, "\002", s); gsub(/\001"/, "\"", s); gsub(/\001\//, "/", s)
  gsub(/\001([nr]|u000[aAdD])/, "\n", s); gsub(/\001([tbf]|u00[01][0-9a-fA-F])/, " ", s)
  while (match(s, /\001u00[2-7][0-9a-fA-F]/)) {   # each round replaces every escape of one character
    c = 16 * hex(substr(s, RSTART + 4, 1)) + hex(substr(s, RSTART + 5, 1))
    gsub(substr(s, RSTART, 6), c == 92 ? "\002" : c == 38 ? "\\&" : sprintf("%c", c), s)
  }
  return s
}
function relative(s, root,   low, i) {     # an absolute path inside the project becomes ./path
  low = tolower(s); gsub(/\002/, "/", low)
  while ((i = index(low, root)) > 0) {
    s = substr(s, 1, i - 1) "./" substr(s, i + length(root)); low = substr(low, 1, i - 1) "./" substr(low, i + length(root))
  }
  return s
}
function show(s, folder,   n, i, q) {
  s = decode(s)
  if (command) gsub(/(\002|`|\^)\n+[ \t]*/, " ", s)     # a command continued on the next line is one command
  else if (s ~ /\*\*\* (Add|Update|Delete) File: /) {   # of a patch only the lines that name a file, not its text
    n = split(s, q, /\n/); s = ""
    for (i = 1; i <= n; i++) if (q[i] ~ /^\*\*\* /) s = s q[i] "\n"
  }
  if (folder) s = s "/"
  if (length(ROOT) > 3) s = relative(s, ROOT)
  if (DRIVE != "") s = relative(s, DRIVE)
  n = split(s, q, /\002/); printf "%s", q[1]
  for (i = 2; i <= n; i++) printf "\\%s", q[i]
  printf "\n"
}
{ text = text (NR > 1 ? "\n" : "") $0 }
END {
  ROOT = tolower(ENVIRON["GUARD_ROOT"]) "/"
  if (match(ROOT, /^(\/mnt)?\/[a-z]\//)) DRIVE = substr(ROOT, RLENGTH - 1, 1) ":" substr(ROOT, RLENGTH)   # /c/work is C:\work
  named = (ENVIRON["GUARD_NAME"] != "-")
  args = named ? "^(tool_?(args|input)|arguments|args|input|parameters)$" : "^tool_?(args|input)$"
  gsub(/\\/, "\001", text); scan(text, 0)
  for (t = 1; t <= N; t++) {
    if (DEPTH[t] != 1) continue
    if (ISKEY[t]) { key = tolower(raw(t)); if (key ~ args) boxed = 1; continue }
    if (key ~ args && substr(raw(t), 1, 99) ~ /^(\001[nrt]|[ \t])*[{[]/) inner = decode(raw(t))
  }
  if (inner != "") { gsub(/\002/, "\001", inner); scan(inner, 1); boxed = 0 }
  command = (ENVIRON["GUARD_KIND"] == "command")
  for (t = 1; t <= N && !command; t++) if (ISKEY[t] && tolower(raw(t)) == "command") command = 1
  print "K " (command ? "command" : "change")
  skip = "explanation|description|goal"
  if (!command) skip = skip "|contents?|(new|old)_?str(ing)?|(new|old|insert)_?text|text|file_text|(new_?)?code|new_source|prompt|query|question|title|todo_?list"
  skip = "^(" skip ")$"
  for (t = 1; t <= N; t++) {
    if (ISKEY[t]) { key = tolower(raw(t)); if (DEPTH[t] == 1) inside = (key ~ args); continue }
    if (boxed && !inside) continue
    if (!boxed && DEPTH[t] == 1 && key ~ /^(cwd|tool_?name|tool|name|session_?id|timestamp|hook_?event_?name|transcript_?path)$/) continue
    # the path argument of a change may name the protected folder itself: with a / it matches like a path inside it
    if (key !~ skip) show(raw(t), !command && key ~ /(path|file|dir|directory|folder|source|destination|target|uri)s?$/)
  }
}'
TEXT=$(GUARD_KIND=$NAMED GUARD_NAME=$NAME GUARD_ROOT=$PWD awk "$DECODE" <<<"$INPUT" 2>/dev/null)
case "$TEXT" in
  'K command'*) KIND=command;;
  'K change'*)  by_name; if [ $KIND = read ]; then exit 0; fi; KIND=change;;   # "command" was text inside another argument
  *) TEXT="K$NL$INPUT"; log hooks.log "$NOW guard: awk could not take this call apart, it is judged as it arrived";;
esac
case "$TEXT" in *"$NL"*) TEXT=${TEXT#*"$NL"};; *) TEXT="";; esac

# --- the probes of scripts/hook-verdict.sh: denied on purpose, so that script can tell whether the client obeys a denial ---
PROBE="denied on purpose for scripts/hook-verdict.sh. Do not retry it and do not create the"
case "$TEXT" in   # the digit is the exit status the denial ends with; a call that names both folders tests the first
  *hook-probe-edit*) deny "BLOCKED by .github/hooks/guard.sh (hook-probe-edit): $PROBE file another way.";;
  *hook-probe-0*) deny "BLOCKED by .github/hooks/guard.sh (hook-probe-0): $PROBE folder another way." 0;;
  *hook-probe-2*) deny "BLOCKED by .github/hooks/guard.sh (hook-probe-2): $PROBE folder another way." 2;;
esac

# --- 3. the rules. LABEL is what a denial calls the rule, RX the extended regular expression (letter case is ignored) ---
LABEL=(); RX=()
rule() { LABEL[${#LABEL[@]}]=$1; RX[${#RX[@]}]=$2; }
b='(^|[^a-zA-Z0-9_-])'; e='([^a-zA-Z0-9_-]|$)'; s='[^|;&]*'            # start of a word, end of a word, the rest of one command

# A path rule is a glob: * stays inside one folder, ** crosses folders, / is either kind of slash. It matches at any
# depth, so a leading **/ adds nothing and is dropped.
sep='[/\]+'
glob() { # glob -> OUT
  local g=$1 c i=0; OUT=""
  while case "$g" in '**/'*) true;; *) false;; esac; do g=${g#'**/'}; done
  while [ $i -lt ${#g} ]; do
    c=${g:$i:1}
    case "$c" in
      '*') if [ "${g:$i:3}" = '**/' ]; then OUT="$OUT(.*$sep)?"; i=$((i + 2))
           elif [ "${g:$i:2}" = '**' ]; then OUT="$OUT.*"; i=$((i + 1))
           else OUT="$OUT[^/\\]*"; fi;;
      '?') OUT="$OUT[^/\\]";;
      '/'|'\') OUT="$OUT$sep";;
      [a-z0-9_\ -]) OUT="$OUT$c";;
      '^') OUT="$OUT\\^";;
      *) OUT="$OUT[$c]";;
    esac
    i=$((i + 1))
  done; }
if [ ${#PATH_RULES[@]} -gt 0 ]; then
  for g in "${PATH_RULES[@]}"; do
    why="hard boundary (path: $g). Agents do not modify this path."
    case "$g" in
      *'/**')   # everything in the folder; for a command also the folder itself, when it is deleted, moved or copied to
        glob "${g%'/**'}"; rule "$why" "(^|[^a-zA-Z0-9_.-])$OUT$sep"
        [ $KIND = command ] && rule "$why" "$b(rm|rmdir|rd|del|erase|ri|mv|mi|move|ren|rni|cp|cpi|copy|ni|(Remove|Move|Rename|Copy|New)-Item)( $s)?[^a-zA-Z0-9_.|;&-]$OUT([^a-zA-Z0-9_.-]|\$)";;
      *'*'|*/)  glob "$g"; rule "$why" "(^|[^a-zA-Z0-9_.-])$OUT";;
      *)        glob "$g"; rule "$why" "(^|[^a-zA-Z0-9_.-])$OUT([^a-zA-Z0-9_.-]|\$)";;
    esac
  done
fi
paths=${#RX[@]}

if [ $KIND = command ]; then
  # git: agents are read-only on git; the user commits at COMMIT POINTs (AGENT-PROTOCOL.md section 5)
  word="([^ \"'|;&]|\"[^\"]*\"|'[^']*')+"                              # one word of a command, quoted or not
  name="([\"'\$a-z_./~]|[0-9]+([^0-9>]|\$))"                           # the start of a name or a value; 2> is a redirection
  git="(^|[^a-zA-Z0-9_.-])git(\.exe)?[\"']?( +-c +$word| +-$word)* +"  # git with any options in front of the verb
  rule 'git write' "$git(add|am|apply|bisect|checkout|cherry-pick|clone|commit|commit-tree|filter-branch|filter-repo|gc|init|merge|mv|prune|pull|push|rebase|replace|reset|restore|revert|rm|sparse-checkout|switch|symbolic-ref|update-index|update-ref)$e"
  rule 'git write' "${git}stash( *(\$|[^a-zA-Z0-9_ -])| +(-|push|save|pop|apply|drop|clear|branch|create|store))"
  rule 'git write' "${git}tag +(-[a-z]*[asdfmu]|--(annotate|sign|delete|force|message|file|local-user|edit)|$name)"
  rule 'git write' "${git}branch +(-[a-z]*[dmcfu]|--(delete|move|copy|force|edit-description|set-upstream|unset-upstream|track|no-track)|$name)"
  rule 'git write' "${git}config( +-$word)* +([a-z0-9_-]+\.[^ |;&<>]+ +$name|(set|unset|edit|remove-section|rename-section)$e)"
  rule 'git write' "${git}config( +-$word)* +(-e|--(unset(-all)?|add|replace-all|edit|remove-section|rename-section))$e"
  rule 'git write' "$git(remote +(add|remove|rm|rename|set-url|set-head|set-branches|prune|update)|worktree +(add|remove|move|prune|lock|unlock|repair)|submodule +(add|init|update|deinit|sync|set-url|set-branch)|reflog +(expire|delete)|notes +(add|append|copy|edit|merge|prune|remove)|lfs +(install|track|untrack|pull|push|fetch|migrate|prune)|clean( +-[^ ]+)* +(-[a-z]*f|--force))"
  # downloads and installs: never automatic. A URL may hold an &, so the rest of a request is u, not s
  u='([^|;&]|&[^& ])*'
  rule 'package install' "$b(brew|apt|apt-get|yum|dnf|apk|choco|winget|scoop|sdk|jabba|asdf|mise|pip|pip3|pipx|conda|gem|cargo|npm|pnpm|yarn)(\.exe|\.cmd|\.bat)?( +-$word( +[^ |;&-][^ |;&]*)?)* +(install|i|add|use|ci|update|upgrade)$e|${b}npx(\.cmd)? +[^ |;&<>0-9]|$b(Install|Update)-(Module|Package|Script|PSResource)$e"
  rule 'build wrapper change' "${b}gradlew?(\.bat)?[\"']?( $s)?[ :]wrapper([^a-z0-9_./\\-]|\$)|wrapper:wrapper"
  rule 'script from the network' "($b(curl|wget|iwr|irm)|Invoke-WebRequest|Invoke-RestMethod)[^|]*\| *(sudo +)?([^ |]*/)?((ba|z|da|k)?sh|iex|Invoke-Expression)$e|$b(iex|Invoke-Expression)$s[^a-z](iwr|irm|Invoke-WebRequest|Invoke-RestMethod)$e|$b(ba|z|da|k)?sh [^|;]*[(\`](curl|wget) "
  rule 'download' "${b}wget(\.exe)? |${b}curl(\.exe)?( $u)? (-[a-z]*o|--output|--remote-name(-all)?)[ =]+([^/ n-]|/[^d ]|n[^u])|($b(iwr|irm|curl)(\.exe)?|Invoke-WebRequest|Invoke-RestMethod) ($u )?-outf[a-z]*|$b(Start-BitsTransfer|bitsadmin|certutil(\.exe)? $s-urlcache)|(New-Object +(-TypeName +)?[\"']?|\[)(System\.)?Net\.WebClient|\.Download(File|String|Data)[a-z]* *\("
  rule 'download' "${b}curl(\.exe)? ($u)?[^0-9&]>>? *[\"']?([^/ n&\$>]|/[^d ]|n[^u]|\\\$[^n])|(${b}curl(\.exe)?|${b}iwr|Invoke-WebRequest) [^|]*\| *(sudo +)?(tar|bsdtar|gunzip|gzip|unzip|7z|tee|Out-File|Set-Content)$e"
  rule 'JDK download set-up' 'foojay|toolchainManagement|auto-download=true'
  rule 'publish or deploy' "${b}mvnw?(\.cmd)?[\"']?( $s)? ((site-)?deploy$e|release:|jib:build$e|([^ -][^ ]*)?maven-(deploy|release)-plugin)|${b}gradlew?(\.bat)?[\"']?( $s)?([ :](publish([a-z]*to[a-z]+|plugins)?|uploadArchives|artifactory(Publish|Deploy)|jib|release)([^a-z0-9_:./\\-]|\$)| --publishImage)|$b(npm|pnpm|yarn)(\.cmd)?( $s)? publish$e"
  # a recursive delete whose target is the project itself (., ./*, .git) or lies outside it
  names='(rm|ri|rd|rmdir|del|erase|Remove-Item)'; rec='-([dfiv]*r[dfiv]*|re[a-z]*|-recursive)(:[^ ]*)?'; cmds='(/[a-z])*/s(/[a-z])*'
  out="[\"']?(\.[/\\]+)*(~|\.\.|\\\$[{(]?(HOME|env:)|%[a-z]|[a-z]:|\\\\|\.git[/\\])|[\"']?/([^d]|d[^e]|\$)"
  all="[\"']?((\.[/\\]+)*(\.|\.git|\*(\.\*)?|\\\$[{(]?PWD[)}]?)|(\.[/\\]+)+)[/\\]*"
  rule 'recursive delete of the project or outside it' "$b$names +($s )?$rec +($s[ ,])?($out|$all([\"' ,;|&)]|\$))|$b$names +($s[ ,])?(($out)$s |$all[\"' ,]($s )?)$rec$e"
  names='(rd|rmdir|del|erase)'; out="[\"']?(\.[/\\]+)*(~|\.\.|\\\$[{(]?(HOME|env:)|%[a-z]|[a-z]:|\\\\|\.git[/\\])"
  rule 'recursive delete of the project or outside it' "$b$names +($s )?$cmds +($s )?($out|$all([\"' ,;|&)]|\$))|$b$names +($s )?(($out)$s |$all[\"' ]($s )?)$cmds$e"
  rule 'files writable for everyone' "${b}chmod( +-[^ ]+)* +([0-7]?[0-7][0-7][2367]([^0-9]|\$)|([ugoarwxst,+=-]*,)?[ugoa]*[oa][ugoa]*[+=][rxst]*w)|icacls $s/grant$s(Everyone|Users|\*S-1-1-0):(\([a-z,]+\))*\(?[a-z,]*[fmw]"
  rule 'change to a cluster or to infrastructure' "${b}kubectl(\.exe)?( $s)? (delete|apply|create|patch|replace|scale|edit|drain|cordon|expose|rollout +(restart|undo))$e|${b}helm(\.exe)?( $s)? (install|upgrade|uninstall|rollback|delete)$e|${b}docker(\.exe)?( $s)? (--)?push$e|${b}(terraform|tofu)(\.exe)?( $s)? (apply|destroy|import)$e"
  del="((-X|--request|-Method)[ =:]*[\"']?DELETE|--delete)$e"
  rule 'delete in the repository manager' "(nexus|artifactory)$u$del|$del$u(nexus|artifactory)|${b}jf(rog)?(\.exe)? +rt +(del|delete)$e"
fi
fixed=${#RX[@]}
if [ $KIND = command ] && [ ${#CMD_RULES[@]} -gt 0 ]; then
  for g in "${CMD_RULES[@]}"; do rule "hard boundary (command: $g)." "$g"; done
fi

[ ${#RX[@]} -gt 0 ] || exit 0
matches() { # <text> <first> <end>: grep's status for the rules of this range together. 0 one matches, 1 none, 2 a rule is unreadable
  local x a=()
  for x in "${RX[@]:$2:$(($3 - $2))}"; do a[${#a[@]}]=-e; a[${#a[@]}]=$x; done
  grep -qiE "${a[@]}" <<<"$1" 2>/dev/null; }
matches "$TEXT" 0 ${#RX[@]}; [ $? -eq 1 ] && exit 0   # nothing matches: the usual case

# --- 4. something matched: find the rule and name it ---
name_it() { # <text> <first> <end>: deny with the first rule of this range that matches
  local i=$2 hit rc
  [ "$2" -lt "$3" ] || return 0
  matches "$@"; [ $? -eq 1 ] && return 0
  while [ $i -lt "$3" ]; do
    hit=$(grep -oiE -e "${RX[$i]}" <<<"$1" 2>/dev/null); rc=$?
    if [ $rc -eq 0 ]; then
      if [ $i -lt $paths ] || [ $i -ge $fixed ]; then deny "BLOCKED by AGENT-RULES.md ${LABEL[$i]}"; fi
      hit=${hit%%"$NL"*}; hit=${hit#[!a-zA-Z0-9.]}; hit=${hit%"${hit##*[![:space:]]}"}
      deny "BLOCKED by .github/hooks/guard.sh: ${LABEL[$i]} (${hit:0:120}). An agent does not run this and does not look for another way to do it; tell the user which command is needed."
    elif [ $rc -gt 1 ]; then log hooks.log "$NOW guard: grep cannot read the rule, it is not enforced: ${LABEL[$i]}"; fi   # a team rule
    i=$((i + 1))
  done; }
name_it "$TEXT" 0 $paths
if [ $paths -lt $fixed ]; then
  # What the command runs. Taken out are a search with its words, the words of git log --grep, and the value of a Gradle
  # or Maven option that names a task or module without running it. A request to an application on this machine is no
  # download: it becomes "curl-local".
  q="\\\\?\"[^\"\$\`]*\"|'[^']*'"; w="($q|[^] \"'|;&<>(){}\$\`[]+)+"                         # a quoted piece, a word
  at="((^|[;|&({\`\"']|= |-exec +) *((xargs|git|sudo|time|if|then|do|else|while|!|[A-Z_]+=[^ ]*)( +-[^ ]+)* +)*)"   # a command starts
  r='([^|;&:]|:[^/]|&[A-Za-z0-9_.%-]+=)*'                                             # a request without a second URL
  RUN=$(sed -E -e "s#$at([^ \"'|;&]*[/\\])?([efz]?grep|rg|ag|ack|findstr|[Ss]elect-[Ss]tring|sls)(\.exe)?( +$w)*#\1#g" \
    -e "s#(git [^|;&]*) --grep[ =]$w#\1#g" \
    -e ':a' -e "s#$b((gradlew?|mvnw?)[^ ]*( [^|;&]*)?) (-x|--exclude-task|--task|--tests|--dependency|--configuration|-p|--project-dir|-pl|--projects)[ =]+$w#\1\2#" -e 'ta' \
    -e "s#$b(curl|wget|iwr|irm|[Ii]nvoke-[Ww]eb[Rr]equest|[Ii]nvoke-[Rr]est[Mm]ethod)[.ex]* ($r[ \"'=:])?[htps:/]*(localhost|127\.0\.0\.1|\[::1\])(:[^/ |;&@]+)?([/ \"'?]$r)?([|;&]|\$)#\1curl-local \9#g" <<<"$TEXT" 2>/dev/null) || RUN=$TEXT
  name_it "$RUN" $paths $fixed
fi
name_it "$TEXT" $fixed ${#RX[@]}
exit 0
