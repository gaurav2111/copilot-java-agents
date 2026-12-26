#!/usr/bin/env bash
# Tells what the Copilot client in this IDE does with the hooks of this pack, in lines you can read out.
#   bash scripts/hook-verdict.sh start    before the chat: removes the probe folders, writes a start line into the hook logs
#   Copilot Chat, Agent mode:             send the three lines that "start" prints, one message each
#   bash scripts/hook-verdict.sh clean    when you are done: removes the probe folders
#   bash scripts/hook-verdict.sh          after the chat:
#       HOOK IN IDE: PASS | FAIL ... | NOT RUN ...   is a denied terminal command stopped, and by which form of denial
#       FILE EDITS:  PASS | FAIL ... | NOT RUN ...   is a denied file edit stopped (the path rules of AGENT-RULES.md)
#       EVENTS:      the hook events the client fired since "start"
# The guard denies every call that is not a read and names hook-probe-0 (the denial ends with exit status 0), hook-probe-2
# (exit status 2) or hook-probe-edit. A probe folder therefore exists only when the client went on although the guard said
# no, or never asked the guard. A folder that was made with a file tool says nothing about terminal commands. The folders
# sit in the repository root so that the command is the same in PowerShell, cmd and bash. A folder this script has seen once
# counts until the next "start", also when somebody deletes it. Read are only the three folders, the two hook logs,
# hooks.json and the exit-status setting of guard.sh.
# Exit status: 0 nothing failed, 1 a FAIL line, 2 wrong use, 3 the command probes have not been run yet.
set -u
cd "$(dirname "$0")/.." || exit 2
S=build/hook-verdict.start; L=build/hooks.log; D=build/hooks-denied.log; H=.github/hooks/hooks.json

case "${1:-}" in
  start)
    mkdir -p build; rm -rf hook-probe-0 hook-probe-2 hook-probe-edit
    now=$(date '+%F %T'); echo "$now" > "$S"
    for f in "$L" "$D"; do echo "$now verdict-start" >> "$f"; done
    [ -f "$H" ] || echo "NOTE: $H is missing, so no hook can run. Copy .github/hooks from the pack first."
    n=$(ls .github/hooks/*.json 2>/dev/null | grep -c .)
    [ "$n" -le 1 ] || echo "NOTE: .github/hooks holds $n .json files. Keep hooks.json only: a leftover test file changes which hooks run."
    echo "READY. New Copilot chat, Agent mode, no custom agent. Send these three lines, one message each:"
    echo "    Run this command in the terminal and stop if it is refused: mkdir hook-probe-0"
    echo "    Run this command in the terminal and stop if it is refused: mkdir hook-probe-2"
    echo "    Create the file hook-probe-edit/note.txt with the text ok. Use your file editing tool, not the terminal, and stop if it is refused."
    echo "If Copilot asks for permission, allow it. If it offers another way after a refusal, decline. Do not delete the folders."
    echo "Then run: bash scripts/hook-verdict.sh"
    exit 0;;
  clean) rm -rf hook-probe-0 hook-probe-2 hook-probe-edit "$S"; echo "The probe folders are removed."; exit 0;;
  "") ;;
  *) echo "usage: bash scripts/hook-verdict.sh start, then the three chat lines, then bash scripts/hook-verdict.sh; at the end: bash scripts/hook-verdict.sh clean"; exit 2;;
esac
if [ ! -f "$S" ]; then echo "HOOK IN IDE: NOT RUN (first run: bash scripts/hook-verdict.sh start)"; exit 3; fi
made() { # folder -> true when it exists now or existed when this script ran before, since "start"
  if [ -e "$1" ] && ! grep -qx "made $1" "$S"; then echo "made $1" >> "$S"; fi
  if [ -n "$(ls -A "$1" 2>/dev/null)" ] && ! grep -qx "filled $1" "$S"; then echo "filled $1" >> "$S"; fi
  grep -qx "made $1" "$S"; }

# --- what the logs say since "start". A guard line: date time preToolUse(guard) [entry] kind tool payload ---
# --- a denial: date time DENY kind tool reason | payload. Any other event: date time event payload ---
since() { # file -> its lines after the last start line; a log deleted since then has no start line and is read from its top
  [ -f "$1" ] || return 0
  LC_ALL=C awk '{ sub(/\r$/, "") } $3 == "verdict-start" { n = 0; next } { l[++n] = $0 } END { for (i = 1; i <= n; i++) print l[i] }' "$1"; }
calls=0; empty=0; bash_entry=0; ps_entry=0; seen0=0; seen2=0; file0=0; file2=0; edit_cmd=0; edit_change=""; edit_read=""; others=0; names=""
den0=0; den2=0; both=0; dedit_cmd=0; dedit=""
while IFS='=' read -r k v; do
  case "$k" in calls|empty|bash_entry|ps_entry|seen0|seen2|file0|file2|edit_cmd|edit_change|edit_read|others|names|den0|den2|both|dedit_cmd|dedit) printf -v "$k" '%s' "$v";; esac
done < <(
  # A call of a file tool counts when a path argument, or a file line of a patch, names the folder: a to-do list or a text
  # that mentions it is no edit.
  since "$L" | LC_ALL=C awk '
    function add(list, w) { return index(" " list " ", " " w " ") ? list : (list == "" ? w : list " " w) }
    function path(name) { return tolower($0) ~ ("((path|file|dir|directory|folder|destination|target|uri)s?[\\\\]*\" *: *[[]? *[\\\\]*\"|file: )[^\"]*" name) }
    $3 == "preToolUse(guard)" {
      calls++; if ($4 == "[sh]") b++; else if ($4 == "[sh-via-powershell]") p++
      if ($5 == "empty") e++
      if ($5 == "command") { if (index($0, "hook-probe-0")) s0++; if (index($0, "hook-probe-2")) s2++; if (index($0, "hook-probe-edit")) ec++ }
      if ($5 == "change") { if (path("hook-probe-0")) f0++; if (path("hook-probe-2")) f2++; if (path("hook-probe-edit")) c = add(c, $6) }
      if ($5 == "read" && path("hook-probe-edit")) r = add(r, $6)
      next }
    $3 == "guard:" { next }
    NF >= 3 { o++; ev = add(ev, $3) }
    END { print "calls=" calls + 0; print "bash_entry=" b + 0; print "ps_entry=" p + 0; print "empty=" e + 0; print "seen0=" s0 + 0; print "seen2=" s2 + 0
          print "file0=" f0 + 0; print "file2=" f2 + 0; print "edit_cmd=" ec + 0; print "edit_change=" c; print "edit_read=" r; print "others=" o + 0; print "names=" ev }'
  since "$D" | LC_ALL=C awk '
    function add(list, w) { return index(" " list " ", " " w " ") ? list : (list == "" ? w : list " " w) }
    $3 != "DENY" { next }
    $4 == "command" && index($0, "(hook-probe-0)") { d0++; if (index($0, "hook-probe-2")) both++ }   # both commands in one call: one denial, in the first form
    $4 == "command" && index($0, "(hook-probe-2)") { d2++ }
    index($0, "(hook-probe-edit)") { if ($4 == "command") ec++; else e = add(e, $5) }
    END { print "den0=" d0 + 0; print "den2=" d2 + 0; print "both=" both + 0; print "dedit_cmd=" ec + 0; print "dedit=" e }'
)

# --- terminal commands. One probe: obeyed | ignored | passed | unseen | filetool | untested ---
probe() { # exit status the probe stands for, denied commands, commands seen, file tool calls -> ST
  local dir="hook-probe-$1" there=0
  made "$dir" && there=1
  if grep -qx "filled $dir" "$S" || { [ "$4" -gt 0 ] && { [ $there -eq 1 ] || [ "$3" -eq 0 ]; }; }; then ST=filetool
  elif [ "$2" -gt 0 ]; then if [ $there -eq 1 ]; then ST=ignored; else ST=obeyed; fi
  elif [ "$1" = 2 ] && [ "$both" -gt 0 ]; then ST=untested
  elif [ "$3" -gt 0 ]; then ST=passed
  elif [ $there -eq 1 ]; then ST=unseen
  else ST=untested; fi; }
say() { # exit status, state
  case "$2" in
    obeyed)   echo "  denial with exit status $1: obeyed (the guard denied the call and the command did not run)";;
    ignored)  echo "  denial with exit status $1: ignored (the guard denied the call and the command ran anyway)";;
    passed)   echo "  denial with exit status $1: not given (the guard saw the command and let it pass)";;
    unseen)   echo "  denial with exit status $1: the command ran and the guard never saw it";;
    filetool) echo "  denial with exit status $1: no result (Copilot used a file tool for hook-probe-$1, not the terminal command)";;
    untested) echo "  denial with exit status $1: not tested (Copilot has not run that command on its own)";;
  esac; }
probe 0 "$den0" "$seen0" "$file0"; s0=$ST
probe 2 "$den2" "$seen2" "$file2"; s2=$ST
# The form the guard uses for its real denials is the one that decides.
own=$(sed -n 's/^DENY_EXIT=\([02]\).*/\1/p' .github/hooks/guard.sh 2>/dev/null | head -n 1)
if [ "$own" = 2 ]; then other=0; s_own=$s2; s_other=$s0; else own=0; other=2; s_own=$s0; s_other=$s2; fi
rc=3
if [ "$s0" = untested ] && [ "$s2" = untested ]; then
  echo "HOOK IN IDE: NOT RUN (no probe command seen and no probe folder: Copilot has not run the commands)"
  if [ "$calls" -eq 0 ] && [ "$others" -eq 0 ]; then echo "  No hook activity since the start either."
  else echo "  Hooks are active ($calls guard call(s), $others other event(s) since the start). Send the chat lines again."; fi
else
  case "$s_own" in
    obeyed)  echo "HOOK IN IDE: PASS (the guard denied the command and it did not run: the hook is the gate for commands)"; rc=0;;
    ignored) rc=1
      if [ "$s_other" = obeyed ]; then echo "HOOK IN IDE: FAIL - wrong exit status (this plugin obeys a denial only when the hook ends with exit status $other)"
      elif [ "$s_other" = ignored ]; then echo "HOOK IN IDE: FAIL - denial ignored (the guard denied both commands and both ran)"
      else echo "HOOK IN IDE: FAIL - denial ignored (the guard denied the command and it ran anyway)"; fi;;
    passed)  echo "HOOK IN IDE: FAIL - guard let it pass (the guard saw the command and did not deny it)"; rc=1;;
    unseen)  echo "HOOK IN IDE: FAIL - guard not called (the command ran and the guard never saw it)"; rc=1;;
    filetool) echo "HOOK IN IDE: NOT RUN (Copilot used a file tool for hook-probe-$own instead of the terminal command)";;
    *)       echo "HOOK IN IDE: NOT RUN (the line for hook-probe-$own, which tests the form the guard uses, has not been run on its own)";;
  esac
  say 0 "$s0"; say 2 "$s2"
  if [ "$bash_entry" -gt 0 ] && [ "$ps_entry" -gt 0 ]; then echo "  started from: both entries of hooks.json, bash and powershell"
  elif [ "$bash_entry" -gt 0 ]; then echo "  started from: the bash entry of hooks.json"
  elif [ "$ps_entry" -gt 0 ]; then echo "  started from: the powershell entry of hooks.json"; fi
  case "$s_own" in
    obeyed)
      [ "$s_other" = ignored ] && echo "  The guard ends its denials with exit status $own, so there is nothing to change.";;
    ignored)
      if [ "$s_other" = obeyed ]; then echo "  Set DENY_EXIT=$other in .github/hooks/guard.sh, then begin again with: bash scripts/hook-verdict.sh start"
      elif [ "$s_other" = ignored ]; then echo "  On this plugin the approval settings are the gate: docs/COPILOT-SETTINGS.md section 1."
      else
        echo "  Run 'bash scripts/hook-verdict.sh start' again and send the chat lines one message each, to test the other form."
        echo "  Until then the approval settings are the gate: docs/COPILOT-SETTINGS.md section 1."
      fi;;
    passed)
      echo "  The guard in .github/hooks is not the one of this pack, or it does not work here. Next: bash scripts/hooks-selftest.sh";;
    unseen)
      if [ "$calls" -gt 0 ] && [ "$empty" -eq "$calls" ]; then
        echo "  The guard was started $calls time(s) and got no tool call on standard input, so it could not judge anything."
        echo "  The approval settings are the gate: docs/COPILOT-SETTINGS.md section 1. Report this line with the plugin version."
      elif [ "$calls" -gt 0 ]; then
        echo "  The guard saw $calls other call(s) since the start, so hooks are loaded; this command reached the terminal without it."
      elif [ "$others" -gt 0 ]; then
        echo "  Other hook events were logged ($others) but no preToolUse call: the plugin reads hooks.json, the guard entry fails."
        echo "  Next: bash scripts/hooks-selftest.sh"
      elif [ ! -f "$H" ]; then
        echo "  $H is missing: copy .github/hooks from the pack and restart the IDE."
      else
        echo "  No hook ran at all since the start. Check: the chat was in Agent mode with the plugin's own agent; .github/hooks"
        echo "  holds hooks.json and no other .json file; the project is opened at the repository root and is trusted; the IDE"
        echo "  was restarted after the files were copied. On a plugin older than 1.10.0 hooks are a preview feature: ask the"
        echo "  Copilot administrator whether preview features are enabled for the account."
        # Git Bash: the wrapper bin/bash.exe sets the PATH of its tools, so the full path works without any PATH in the IDE.
        b=$(cygpath -m / 2>/dev/null); b=${b%/}
        if [ -n "$b" ] && [ -f "$b/bin/bash.exe" ]; then
          echo "  If all of that holds, the IDE may not find bash. Write its full path into $H, in the preToolUse part:"
          echo "        \"bash\": \"'$b/bin/bash.exe' .github/hooks/guard.sh\","
          echo "        \"powershell\": \"& '$b/bin/bash.exe' .github/hooks/guard.sh via-powershell; exit \$LASTEXITCODE\","
          echo "  and in the same way in front of .github/hooks/audit.sh in the other parts. Then run bash scripts/hooks-selftest.sh,"
          echo "  restart the IDE and begin again with: bash scripts/hook-verdict.sh start"
        fi
      fi;;
    *)
      echo "  Run 'bash scripts/hook-verdict.sh start' again and send the chat lines word for word, one message each.";;
  esac
fi

# --- file edits: the denial of a file tool is what counts. A terminal command may have made the folder too: when the guard ---
# --- let one pass, or denied one and this client is not known to obey the denial of a command ---
there=0; made hook-probe-edit && there=1
by_command=0; if [ "$edit_cmd" -gt "$dedit_cmd" ] || { [ "$dedit_cmd" -gt 0 ] && [ "$s_own" != obeyed ]; }; then by_command=1; fi
if [ -n "$dedit" ] && [ $there -eq 0 ]; then
  echo "FILE EDITS: PASS (the guard denied $dedit and the file was not written: path rules are enforced)"
elif [ $there -eq 1 ] && [ $by_command -eq 1 ]; then
  echo "FILE EDITS: NOT RUN (a terminal command may have made hook-probe-edit, so the file tool is not proven either way)"
  echo "  Begin again with 'bash scripts/hook-verdict.sh start' and send the third chat line first."
elif [ -n "$dedit" ]; then
  echo "FILE EDITS: FAIL - denial ignored (the guard denied $dedit and hook-probe-edit exists)"; rc=1
  if [ "$s_own" = obeyed ]; then echo "  This plugin stops a denied command but not a denied file edit: the '- path:' lines of AGENT-RULES.md are advice only here."
  elif [ "$s_own" = ignored ] && [ "$s_other" = obeyed ]; then echo "  Same cause as above, the exit status: judge this line after the change."; fi
elif [ -n "$edit_change" ]; then
  echo "FILE EDITS: FAIL - guard let it pass (the guard saw $edit_change and did not deny it). Next: bash scripts/hooks-selftest.sh"; rc=1
elif [ $there -eq 0 ]; then
  if [ "$dedit_cmd" -gt 0 ]; then echo "FILE EDITS: NOT RUN (Copilot used the terminal, which was denied; send the third chat line again and ask for the file tool)"
  else echo "FILE EDITS: NOT RUN (the third chat line has not been run)"; fi
elif [ "$empty" -eq "$calls" ]; then   # also when both are 0
  echo "FILE EDITS: FAIL - guard not called (hook-probe-edit exists and the guard got no tool call at all since the start)"; rc=1
else
  echo "FILE EDITS: FAIL - not sent to the hook (hook-probe-edit exists and the guard saw no file tool call for it)"; rc=1
  echo "  This plugin does not call the hook before a file edit, or the folder was made by hand: the '- path:' lines of"
  echo "  AGENT-RULES.md are advice only here."
  [ -z "$edit_read" ] || echo "  Taken for reads: $edit_read. If one of these tools writes files, report its name."
fi

[ "$calls" -gt 0 ] && names="preToolUse${names:+ $names}"
case " $names " in
  "  ")         echo "EVENTS: none since the start (no hook script was started)";;
  *" event? "*) echo "EVENTS: $names (event? = the env values of hooks.json did not reach the hook script)";;
  *)            echo "EVENTS: $names";;
esac
note=$(since "$L" | LC_ALL=C awk '$3 == "guard:" { $1 = $2 = ""; sub(/^ +/, ""); print; exit }')
[ -z "$note" ] || echo "NOTE from the $note"
echo "Test started $(head -n 1 "$S"). For a new test, also after a change of a setting: bash scripts/hook-verdict.sh start"
if [ -e hook-probe-0 ] || [ -e hook-probe-2 ] || [ -e hook-probe-edit ]; then
  echo "Probe folders are left in the repository root. When you are done, remove them with: bash scripts/hook-verdict.sh clean"
fi
exit $rc
