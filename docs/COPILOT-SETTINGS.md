# Plugin settings to use beside the hook (JetBrains plugin 1.9.1)

Status of the hook on 1.9.1-251: hooks are a public preview in that version and generally available from 1.10.0, which
needs IntelliJ 2025.1.1 or later. On 1.9.1 the plugin starts the hook commands of `hooks.json`: `preToolUse`,
`postToolUse` and `userPromptSubmitted` lines have been seen in `build/hooks.log`. Whether it obeys a denial is
documented for no 1.9.x version; section 3 is the test that decides it on your machine.

What the guard judges. The name of the tool decides. A read is allowed at once. A terminal command is checked against the
built-in list below and against the `- path:` and `- command:` lines of `.github/AGENT-RULES.md`. Every other call, a file
edit for example, is checked against the `- path:` lines. Not judged are the explanation that comes with a command, the
text an edit writes (of a patch only the lines that name a file count), and for the built-in list the words a search
looks for. So a document may mention `git push`, and `grep -rn "git push" docs` runs. The built-in list:

- git commands that change the repository: add, commit, push, pull, merge, rebase, reset, stash, checkout, switch, a new or
  deleted branch or tag, config changes and the like. Reading commands pass (status, log, diff, show, the lists), and so
  does `git fetch`, which changes no file and no branch of yours
- package installs, PowerShell modules included; downloads, that is every request that writes into a file; a script piped
  from the network into a shell; the set-up of a JDK download; a change of the Gradle or Maven wrapper. A request to an
  application on the same machine (`localhost`) passes
- publish and deploy tasks of Gradle, Maven, npm and the container tools, changes to a cluster or to infrastructure,
  deletes in the repository manager
- a recursive delete of the project, of its `.git` folder or of anything outside the project, and files made writable for
  everyone

It is a net for an agent's mistakes, not a sandbox. Not recognised are a command that sits inside a script file or is put
together from variables, a delete that gets its list from another command (`find . -delete`,
`Get-ChildItem .. | Remove-Item`), and a bare file name after a `cd` into a protected folder. The other way round, a
command that only prints a forbidden one (`echo "git push"`) is denied. The commit points, where you look at the changed
files, are the other half.

How it answers. To deny a call it prints one JSON object on standard output, with `permissionDecision` set to `deny` and
the reason in `permissionDecisionReason`, and ends with exit status 0. To allow a call it prints nothing. For a
`preToolUse` hook the Copilot hooks reference of May 2026, the month of 1.9.1, describes reading the answer from standard
output when the hook ends with status 0, and treats status 2 as a warning that lets the call go on; from the end of July
2026 the reference treats status 2 as a denial as well. That reference is written for the Copilot CLI and the cloud
agent, not for the plugin, so it is a guide and no proof. Status 0 with the JSON answer is the form that is a denial in
every version of it, so it is the default. The form is one setting, `DENY_EXIT` in `guard.sh`, and section 3 tests both
forms in one run.

How it is started. Both entries of `hooks.json`, `bash` and `powershell`, start the same bash script, so there is one set
of rules on every platform. The `powershell` entry ends with `exit $LASTEXITCODE`, because PowerShell would otherwise
report the status 2 of a denial as 1. `bash` must be on the PATH of the IDE. Git for Windows brings it in its `bin` folder,
and a default installation puts only the `cmd` folder on the PATH: `TESTING.md`, "Before you start", has the check.

What it writes. `build/hooks.log` gets one line for every call, allowed or denied, so a silent run is distinguishable from
a hook that never ran: date, time, `preToolUse(guard)`, `[sh]` or `[sh-via-powershell]` for the entry it was started from,
the kind it took the call for (`read`, `command`, `change`, or `empty` when nothing arrived), the tool name, the start of
the call. A denied call also goes to `build/hooks-denied.log` with the reason. A `- command:` line that is not a valid
expression is named in `build/hooks.log` and skipped; `scripts/setup-check.sh` reports it as a FAIL.

Whatever that test says, the settings below are worth setting: the plugin applies them per machine, and they put a
question in front of the person at the keyboard where the hook cannot stop a call.

## 1. Approval settings (Settings > Tools > GitHub Copilot > Chat > Auto Approve)

The GitHub changelog writes this path without the Tools level, the plugin's own notes for 1.9.1 write Settings >
Tools > GitHub Copilot > Chat; searching the Settings dialog for "auto approve" finds the page either way. Global
auto-approve and the two "not covered by rules" switches exist from plugin 1.8.0. If the switches are greyed out, the
Copilot account has auto-approval disabled: every command then asks, and there is nothing to set here.

- **Global Auto Approve: off.** It overrides every other rule, including file edits and terminal commands.
- **Auto-approve commands not covered by rules: off.** Every terminal command without an allow rule then asks you.
- **Auto-approve file edits not covered by rules: on** is acceptable for maintenance work; the agents edit many files and
  every edit is reviewed at the commit point anyway. Set it off for a first week if you want to watch.
- **Command rules, allow** (so the routine commands do not prompt): `bash scripts/` (the form the agents type),
  `scripts/*.sh`, `java scripts/*.java`, `./gradlew --offline`, `./gradlew -q`, `git status`, `git diff`, `git log`,
  `git show`, `git branch`, `git rev-parse`. A command made of several parts is checked part by part and asks when one
  part matches no rule.
- **Command rules, deny or ask** (the hook's list, now as plugin rules): `git add`, `git commit`, `git push`, `git stash`,
  `git rebase`, `git merge`, `git checkout -b`, `git reset --hard`, `gradlew wrapper`, `curl -O`, `wget`,
  `Invoke-WebRequest`, `npm install`, `pip install`, `choco`, `winget`, `scoop`, `kubectl`, `helm`, `docker push`,
  `terraform`, `gradle publish`, `mvn deploy`. A command that matches a deny rule is sent to the confirmation prompt; it
  is not refused. The person who answers the prompt is the gate.
- **MCP Server and Tool Auto-approve Configuration**: read-only tools only (the JFrog catalog and Xray summary tools,
  `list_dependabot_alerts`); nothing that writes.

The exact rule syntax is the plugin's own (a command prefix or a regular expression, depending on the version); the
dialog shows which. Rules live in the IDE settings, so each developer sets them once; the hook file in the repository
stays as the shared definition and the audit log. On some later plugin builds the plugin's own agent asked in spite of
an allow rule; if that happens on yours, note the version.

## 2. Copilot CLI agent from the agent picker

From 1.9.0 the agent picker also offers `Copilot CLI`, a public preview that hands the task to a Copilot CLI running on
the same machine, with a choice between a separate git worktree and the current workspace. On a managed Copilot account
it needs the "Editor preview features" policy. It is another agent with other tool names (`view`, `create`, `edit`),
and no report shows a hook denial being obeyed under it inside the plugin. Before relying on it for the long runs
(`/upgrade-java`, `/upgrade-spring-boot`, `/migrate`, `/fix-cves`), run section 3 once with `Copilot CLI` selected.

## 3. How to tell what your plugin does

Three steps; each ends in lines you can read out.

1. The guard on its own, no IDE: `bash scripts/hooks-selftest.sh`. Expected: `HOOK SELFTEST: all PASS`. A FAIL line
   with an error is a script problem on that machine and is what to report.
2. `.github/hooks/` holds only `hooks.json`, `guard.sh`, `audit.sh` and `.gitattributes`. No leftover test files: the
   plugin accepts a hooks file of any name in that folder, and how the entries of a second `.json` file combine with
   those of `hooks.json` is not documented. `guard.ps1` and `audit.ps1` of an older copy of the pack are no longer used;
   delete them. Restart the IDE after the files were copied.
3. The client: `bash scripts/hook-verdict.sh start`, then in a new Copilot chat, Agent mode, no custom agent, send the
   three lines it prints, one message each (allow a command if Copilot asks, decline any other way it offers after a
   refusal), then `bash scripts/hook-verdict.sh`. The first two lines ask for `mkdir hook-probe-0` and
   `mkdir hook-probe-2` in the terminal; the guard denies the first with exit status 0 and the second with exit status
   2. The third asks for a file under `hook-probe-edit/`, which the guard denies for every tool that is not a read. A
   probe folder therefore exists only if the call went through although the guard said no. Leave the folders alone until
   you have noted the lines; `bash scripts/hook-verdict.sh clean` removes them.

| Line | What happened | What it means |
|---|---|---|
| `HOOK IN IDE: PASS` | the guard denied the command and it did not run | the hook is the gate for commands; the settings of section 1 are a second layer. The two lines under it say which forms of denial the plugin obeys |
| `HOOK IN IDE: FAIL - wrong exit status` | the plugin obeyed the denial in the other form only | set `DENY_EXIT` in `guard.sh` to the value the line under it names, run the test again |
| `HOOK IN IDE: FAIL - denial ignored` | the guard denied the command and the plugin ran it, in both forms when both were tested | section 1 is the gate on this plugin; the hook still writes the audit log |
| `HOOK IN IDE: FAIL - guard let it pass` | the guard saw the command and did not deny it | the guard in `.github/hooks` is not the one of this pack or does not work on this machine: step 1 |
| `HOOK IN IDE: FAIL - guard not called` | the command ran and the guard never saw it | the lines under it say which: no hook ran at all (files, restart, trust, preview policy), or the other events ran and the guard entry failed (step 1) |
| `HOOK IN IDE: NOT RUN` | Copilot did not run the probe commands as asked: not at all, both in one message, or with a file tool instead of the terminal | run `start` again and send the chat lines word for word, one message each |
| `FILE EDITS: PASS` | the guard denied the file tool and the file was not written | the `- path:` lines of `AGENT-RULES.md` are enforced |
| `FILE EDITS: FAIL - denial ignored` | the guard denied the file tool and the file was written anyway | the `- path:` lines are advice only on this plugin; the agents still read them at the start of every run. After `FAIL - wrong exit status` in the first line, change the setting first and judge this line in the next run |
| `FILE EDITS: FAIL - not sent to the hook` | the file was written and the guard saw no file tool call for it | the plugin does not send file edits to the hook; the `- path:` lines are advice only. If a line `Taken for reads:` follows and one of its tools writes files, the guard misjudged that tool: report its name |
| `FILE EDITS: FAIL - guard let it pass` | the guard saw the file tool and did not deny it | a gap in the guard, not in the plugin: report the tool name the line prints |
| `FILE EDITS: FAIL - guard not called` | the file was written and no tool call reached the guard at all | same cause as in the first line |
| `FILE EDITS: NOT RUN` | the file tool was not tested; the brackets say why: the third chat line was not carried out, Copilot used the terminal for it, or a terminal command may have made the folder | send that line again, as its own message; in the last case run `start` again and send the third line first |
| `EVENTS: ...` | the hook events fired since `start` | `event?` in the list means the plugin does not pass the `env` values of `hooks.json`; only the event names in the audit log are lost |

The line `started from:` under the first line names the entry of `hooks.json` the plugin used, `bash` or `powershell`;
which one a plugin version picks on Windows is not documented. The probes are a `mkdir` and a scratch file, not git
commands, on purpose: an agent that follows the rules refuses `git stash` by itself, and then nothing reaches the hook,
which says nothing about the hook.

If no hook runs although the files are in place, the script lists what to check. On Windows one cause is an IDE that
does not find `bash`; the script then also prints the full path of `bash.exe` to write into `hooks.json`.

Two limits that no setting changes. A hook that fails to start or runs into its timeout lets the call go on under
the May 2026 reference (it calls this fail-open); the current reference denies the call when the hook crashes and still
lets it pass when the hook times out. And the plugin chooses the working directory of a hook: the pack's hook commands
use paths relative to the repository root, which is where 1.9.1 started them on the machine this was tested on.

## Notes for maintainers of the agent files

Every line of an agent file is sent to the model with each tool call, so notes for maintainers live here and not as
comments in `.github/agents/*.agent.md`.

- **No `tools:` line in any agent file, on purpose.** The lines `tools: ['read', 'edit', 'search', 'execute']` (planner:
  `['read', 'search', 'execute']`) were removed because the Copilot JetBrains plugin accepts only the tool names shown in
  its own Configure Tools dialog (the explanation given when microsoft/copilot-intellij-feedback#1573 was closed in
  October 2026): a name it does not know, such as `read`, is reported as invalid, where the JetBrains name is
  `read_file`, and the agent then lacks that tool. Restore a line only with names taken from that dialog, and after
  verifying on your plugin version that the agent still reads files. Until then the planner and the docs-writer are
  restricted by their instructions, not by the platform.
- **Recipe ids, verified 2026-10-16.** The rows of `.github/RECIPES.md` (they were tables in the upgrader and migrator
  files) were checked on that date against the recipe catalog at
  docs.moderne.io/user-documentation/recipes/recipe-catalog. Check them again when the recipe versions are bumped.
- **Frontmatter**: `name` and a one-sentence `description` only. The description names the task types the agent takes.
