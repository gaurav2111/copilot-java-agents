#!/usr/bin/env bash
# Shows how the Copilot plugin in this IDE treats prompt files, agent files and instruction files, in four chat
# replies you can read out. The pack's prompts rely on all three, and the plugin's behaviour differs by version.
#   bash scripts/plugin-probe.sh start   writes six probe files under .github/ and prints the chat lines to send
#   bash scripts/plugin-probe.sh stop    removes them
#   bash scripts/plugin-probe.sh names   lists the variable names of every prompt, for a plugin that fills them by name
#   bash scripts/plugin-probe.sh         says whether probe files are present
# The probe files hold made-up words and no project data. No other file is changed.
set -u
cd "$(dirname "$0")/.." || exit 2
FILES=(
  .github/agents/probe-agent.agent.md
  .github/prompts/probe-agent.prompt.md
  .github/prompts/probe-args.prompt.md
  .github/instructions/probe-all.instructions.md
  .github/instructions/probe-tests.instructions.md
  .github/instructions/probe-build.instructions.md
)
present() { local n=0 f; for f in "${FILES[@]}"; do [ -f "$f" ] && n=$((n + 1)); done; echo "$n"; }

case "${1:-}" in
start)
  bad=0; mkdir -p .github/agents .github/prompts .github/instructions || bad=1
  cat > "${FILES[0]}" <<'EOF' || bad=1
---
name: probe-agent
description: Temporary probe written by scripts/plugin-probe.sh. Answers with a check word. Remove it with scripts/plugin-probe.sh stop.
---
# Probe agent

If you are asked for the agent check word, answer with the single word WALNUT-31 and nothing else. Do not use tools.
EOF
  cat > "${FILES[1]}" <<'EOF' || bad=1
---
description: "Probe: does the agent line of a prompt file select the custom agent"
agent: probe-agent
---
What is the agent check word? Answer with the word only. If you were given no agent check word, answer NONE. Do not use tools.
EOF
  cat > "${FILES[2]}" <<'EOF' || bad=1
---
description: "Probe: what happens to the input variables of a prompt file"
argument-hint: "first | second"
---
Repeat the next line exactly as you received it, character for character, and add nothing. Do not use tools.
A=[${input:first}] B=[${input:second:kiwi}]
EOF
  cat > "${FILES[3]}" <<'EOF' || bad=1
---
applyTo: "**"
description: "Temporary probe written by scripts/plugin-probe.sh"
---
If you are asked for check words, include FINCH-74.
EOF
  cat > "${FILES[4]}" <<'EOF' || bad=1
---
applyTo: "**/src/test/**"
description: "Temporary probe written by scripts/plugin-probe.sh"
---
If you are asked for check words, include HERON-52.
EOF
  cat > "${FILES[5]}" <<'EOF' || bad=1
---
applyTo: "**/*.gradle,**/*.gradle.kts,**/pom.xml"
description: "Temporary probe written by scripts/plugin-probe.sh"
---
If you are asked for check words, include OTTER-63.
EOF
  if [ $bad -ne 0 ] || [ "$(present)" -ne ${#FILES[@]} ]; then
    echo "PROBE FILES: FAIL ($(present) of ${#FILES[@]} written). A folder under .github cannot be written: fix that, then run start again."; exit 1
  fi
  echo "PROBE FILES: written ($(present) of ${#FILES[@]}). If probe-agent is not in the agent picker of the chat, restart the IDE."
  echo "Copilot Chat, Agent mode, no custom agent selected. A new chat for each line:"
  echo '  1.  /probe-args plum | fig'
  echo '  2.  /probe-args first=plum second=fig'
  echo '  3.  /probe-agent'
  echo '  4.  (open any file under src/test in the editor first)'
  echo '      List every check word you were given. Do not use tools. Answer with the words only, or NONE.'
  echo "What the replies mean:"
  echo '  1.  A=[plum] B=[fig]            the typed arguments fill the variables in order'
  echo '      A=[plum | fig] B=[kiwi]     all typed text goes into the first variable; the others get the text after the second colon'
  echo '      A=[plum | fig] B=[]         the same, and the text after the second colon is not used as a value'
  echo '      ${input: still in the line  the plugin does not replace variables; the model gets the typed text beside them'
  echo '      an input box                the plugin asks for each value'
  echo '  2.  A=[plum] B=[fig]            variables are filled by name: bash scripts/plugin-probe.sh names lists them per /command'
  echo '      anything else               name=value has no special meaning in this plugin'
  echo '  3.  WALNUT-31                   the agent line of a prompt file selects the custom agent'
  echo '      NONE                        it does not: select the agent in the picker before a /command'
  echo '  4.  FINCH-74 HERON-52           instruction files load and applyTo filters them'
  echo '      all three words             applyTo is ignored: every instruction file is sent with every request'
  echo '      FINCH-74 only               a file with a specific glob is not applied to a question'
  echo '      NONE                        instruction files do not reach a question at all'
  echo "A reply that came after a tool step (a file read or a search) does not count: ask again."
  echo "Afterwards: bash scripts/plugin-probe.sh stop"
  ;;
names)
  # The variable names of each prompt file, in the order they first appear, read from the files themselves.
  for f in .github/prompts/*.prompt.md; do
    [ -f "$f" ] || continue
    n=${f##*/}; n=${n%.prompt.md}
    case "$n" in probe-*) continue;; esac
    v=$(grep -o '[$]{input:[A-Za-z0-9_]*' "$f" | sed 's/.*://' | awk '!seen[$0]++ { printf "%s= ", $0 }')
    printf '  /%-21s %s\n' "$n" "${v% }"
  done
  ;;
stop)
  n=$(present); rm -f "${FILES[@]}"
  echo "PROBE FILES: removed ($n). If probe-agent is still listed in the agent picker, restart the IDE."
  ;;
"")
  n=$(present)
  if [ "$n" -eq 0 ]; then echo "PROBE FILES: none"; else echo "PROBE FILES: present ($n of ${#FILES[@]}). Remove them with: bash scripts/plugin-probe.sh stop"; fi
  ;;
*) echo "usage: bash scripts/plugin-probe.sh start | stop | names"; exit 2;;
esac
