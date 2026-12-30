# Checking the pack on a Windows laptop

A list of steps for one sitting on a Windows machine with IntelliJ and the GitHub Copilot plugin. It answers three
questions in this order: do the scripts run here, what does this plugin version do with the pack's files, and does each
agent behave as designed. Every step ends in a word, a number or a PASS/FAIL line to write on the result sheet at the
end, so the outcome can be told to someone else without copying anything off the machine.

The steps are the short run of `TESTING.md` with the Windows details and the note-taking added. `TESTING.md` has the
longer tables with every expected result.

| Part | What it checks | Needs Copilot | Time |
|---|---|---|---|
| A | The pack is in place and the machine is ready | no | 15 min |
| B | The scripts run on this machine and this build | no | 20 min |
| C | What this plugin version does with agents, prompts, instructions, the hook and the trial skill | yes | 30 min |
| D | One prompt per agent | yes | 60 to 90 min |
| E | The record that is left, and the clean-up | no | 10 min |

Parts A to C take about an hour and change nothing in the application. Part D can be spread over several days.

## How to type the commands

- Use the terminal inside IntelliJ, in the root folder of the application repository.
- A command that starts with `bash`, `java` or `git` is typed as it stands, in PowerShell and in cmd.
- `<module>` is one module of your build as Gradle names it (`order-service`), `<report>` is the path of an Xray JSON
  export or a `findings.csv`, `<pack>` is the folder that holds your clone of the pack, written with forward slashes
  (`C:/work/copilot-java-agents`).
- One run with network access, when a script asks for it, is always started by you and looks like this:
  `bash -c "BUILD_OFFLINE= scripts/<name>.sh <the same arguments>"`. Everything else runs offline.
- Git commands in this list are yours to type. An agent never runs one that changes the repository.

## Part A: prepare (15 min)

**A1. Take the newest pack.** In the folder of the pack clone:

```
git pull
```

```
git log -1 --format=%h
```

Note on the sheet: the seven characters the second command prints. They say which version of the pack was tested.

**A2. A branch to throw away.** In the application repository, on a clean working tree:

```
git switch -c try/agent-pack
```

**A3. Copy the pack in.** From the root of the application repository:

```
bash -c "cp -R '<pack>/.github' '<pack>/scripts' '<pack>/rewrite.yml' ."
```

The command adds to an existing `.github` folder and leaves the application's own files there alone. Two cautions:

- If the application already has a `.github/copilot-instructions.md` of its own, the copy replaces it. Keep the old one
  at hand; `git diff` shows what changed.
- A copy made in the file explorer works too, as long as the two hidden files come along: `scripts/.gitattributes` and
  `.github/hooks/.gitattributes`.

**A4. No leftovers of an older copy.**

```
bash -c "ls -A .github/hooks"
```

Expect exactly four names: `.gitattributes`, `audit.sh`, `guard.sh`, `hooks.json`. Delete anything else in that folder
(`guard.ps1`, `audit.ps1`, `canary.json`, `canary.sh`) and `scripts/hooks-selftest.ps1` if it exists. A second `.json`
file in that folder changes which hooks run.

Note: `4 files`, or the names of what you deleted.

**A5. Which `bash` answers.** In PowerShell:

```
(Get-Command bash).Source
```

Expect a path inside the Git folder, for example `C:\Program Files\Git\bin\bash.exe`. A path under `System32` or
`WindowsApps` is the `bash` of WSL, and no path at all means Git's `bin` folder is not on the PATH: see "If something
goes wrong".

Note: `Git`, `WSL` or `none`.

**A6. Commit the copy and restart.** Commit the copied files on the throwaway branch, so that later every changed file
on the list is one an agent changed:

```
git add -A
```

```
git commit -m "try: agent pack"
```

Restart IntelliJ. Then read two numbers: Settings > Plugins > GitHub Copilot shows the plugin version, Help > About
shows the IDE build (`#IU-251...`).

Note: plugin version and IDE build.

## Part B: the scripts, without Copilot (20 min)

**B1. Setup check.**

```
bash scripts/setup-check.sh
```

It checks the tools, the pack files and the guard, detects the stack, runs the main scripts against your build and
writes `SETUP-REPORT.md`. The last line reads `== PASS (pass N, warn N, fail N) -> SETUP-REPORT.md`, with `PASS WITH
WARNINGS` or `FAIL` in place of `PASS`. A `WARN stack block filled in` line is expected on a fresh copy: the report
ends with a proposed block to paste into `.github/copilot-instructions.md`. On a large build, or when the OpenRewrite
artifacts cannot be reached, start with `bash scripts/setup-check.sh --quick`: it skips the test run and the
OpenRewrite dry run.

A line that starts with `...` names the step that is running, so a quiet minute there is a slow step. The self-test of
the hooks gets at most 120 seconds; after that it is stopped, a WARN row says so, and the other checks still run.

Note: the three numbers, and the text of every FAIL row.

**B2. The guard on its own.**

```
bash scripts/hooks-selftest.sh
```

It prints one line per case as it goes and can take some minutes on Windows. If it stops for good, note the last line.

Expect `HOOK SELFTEST: all PASS` and under it `guard: N ms per command, N ms per read PASS`.

Note: `all PASS` or the first FAIL line, and the two millisecond numbers.

**B3. The start of every agent run.**

```
bash scripts/preflight.sh <module>
```

Expect, in about a second, the sections `== setup` (`SETUP: PASS` or `SETUP: PASS WITH WARNINGS`), `== unfinished`,
`== rules`, `== build` and `== module <module>`. Every fact line has three parts: the fact, its value, and the file
and line it was read from. A value the files do not state is printed as `not found`.

Note: the `SETUP:` line; whether the Java level and the Spring Boot version are right; how many lines say `not found`.

**B4. The check of every commit point.**

```
bash scripts/checkpoint.sh <module>
```

Expect `CHECK compile: COMPILE OK ...`, `CHECK tests: ... total=N failures=N errors=N skipped=N`, `CHECK changed`,
`CHECK diff` and the last line `CHECKPOINT: PASS`. A module whose tests fail today ends in
`CHECKPOINT: FAIL (tests)`: that is a fact about the module, not about the pack.

Note: the last line and the numbers after `total=` and `failures=`.

**B5. Log statements.**

```
java scripts/LogAudit.java <module> 25
```

Expect a first line `LOG AUDIT <module>: files=N statements=N by level {...}` with a file count above zero.

Note: the two numbers.

**B6. Vulnerability triage, twice.**

```
bash scripts/cve-flow.sh <report> --module <module> --min-severity High
```

Run it a second time. Expect four headings (`== 1. findings` to `== 4. BOM verdict per artifact`), one row per
artifact with its verdict, and near the end `policy outcome: apply N, ask N, separate-task N`. The second run prints
the same rows and is faster, because the answers of the artifact repository are kept on disk. If your earlier runs
needed `REPO_URL` or `--insecure`, they need it here too.

Note: the three numbers of `policy outcome`; `same` or `different` for the second run; any line that starts with
`STOP:` or `repository unreachable`; any row whose verdict is `cannot be judged`; and whether the `DEPTREE` line says
`INCOMPLETE` or `UNRESOLVED`.

**B7. Test case matrix.**

```
java scripts/TestMatrix.java <module>
```

Expect a first line `TEST MATRIX <module>: classes=N methods=N applicable cases=N covered=N (N%)`, then one line per
class with its missing cases and its test class, or `test NONE`.

Note: classes, applicable cases, covered.

**B8. Where a dependency comes from.** Pick a library you know is in the build, for example
`com.fasterxml.jackson.core:jackson-databind`:

```
bash scripts/dep-path.sh <group:artifact> <module>
```

Expect a `RESOLVED` line with the version, `REQUESTED BY` lines with `<- declared here` behind what the module itself
declares, and a `MANAGED BY` block that names the mechanism and the BOM behind the version.

Note: the resolved version, and whether the BOM it names is the one you expect.

## Part C: what this plugin version does (30 min)

Open Copilot Chat and switch it to Agent mode.

**C1. Agents.** Open the agent picker. Expect seven names from the pack: `planner`, `upgrader`, `security-fixer`,
`migrator`, `test-engineer`, `docs-writer`, `log-engineer`.

Note: how many of the seven are listed.

**C2. Prompts.** Type `/` in the chat box. Expect seventeen names: `setup`, `plan`, `upgrade-java`,
`upgrade-spring-boot`, `fix-cves`, `fix-sast`, `add-tests`, `unit-tests`, `raise-coverage`, `add-integration-test`,
`integration-tests`, `add-logs`, `fix-logs`, `migrate`, `document`, `review-upgrade-pr`, `resume`. If only `setup` and
`resume` show, select one of the pack's agents and look again. An eighteenth name, `dependency-origin`, is the trial
skill of step C7.

Note: how many of the seventeen are listed, and whether an agent had to be selected first.

**C3. The always-on file.** New chat, Agent mode, no custom agent:

```
Which commands do your instructions tell you to use for compiling and for tests in this repository? Answer from your instructions only, do not use tools.
```

Expect `scripts/compile-errors.sh` and `scripts/test-summary.sh` in the answer, with no tool step before it.

Note: `Y` or `N`.

**C4. Does a denial from the guard stop a call?** This is the step that decides how much the guard can be relied on
with this plugin version.

```
bash scripts/hook-verdict.sh start
```

It prints three lines. Send them in a new chat (Agent mode, no custom agent), one message each: two ask for a `mkdir`
in the terminal, one asks for a file to be created with the file tool. Allow a command if Copilot asks for permission.
If it offers another way after a refusal, decline. Then:

```
bash scripts/hook-verdict.sh
```

Expect three lines that start with `HOOK IN IDE:`, `FILE EDITS:` and `EVENTS:`, each followed by `PASS`, `FAIL - <why>`
or `NOT RUN`. The table in `docs/COPILOT-SETTINGS.md` section 3 explains every outcome. When the lines are noted:

```
bash scripts/hook-verdict.sh clean
```

Note: the three lines up to the opening bracket, and the line `started from:` under the first one (`bash` or
`powershell`).

**C5. Arguments, the agent line of a prompt, path filtering.**

```
bash scripts/plugin-probe.sh start
```

It writes six probe files with made-up words and prints four chat lines with what each reply means. Send each in a
new chat. A reply that came after a file read or a search does not count: ask again. Then:

```
bash scripts/plugin-probe.sh stop
```

Note: the four replies. They decide two things for Part D: `A=[plum] B=[fig]` means the commands can be typed as
written, and `WALNUT-31` means a `/command` selects its agent by itself.

**C6. Question cards.** New chat with `planner` selected:

```
Ask me one question with two options using your question tool, then stop.
```

Note: `card` or `text`. Both work at the gates. When a card appears, answer in it and do not press Skip.

**C7. The trial skill.** A skill is a file that Copilot may load by itself when a question fits its description. The
pack has one on trial, `.github/skills/dependency-origin/SKILL.md`. It explains where a library and its version come
from, and nothing else depends on it. An answer that used it has an origin line: a line that begins with
`LIBRARY ORIGIN:`. What Copilot writes before its first step does not count.

To do only this step in a repository that already has the pack: do A1, then copy the skill and the scripts it uses. The
command has to print `SKILL.md`. Restart IntelliJ afterwards: a new chat alone may not see a new skill file.

```
bash -c "cp -R '<pack>/.github/skills' .github/ && cp -R '<pack>/scripts' . && ls .github/skills/dependency-origin"
```

On 1.9.1 skills are a preview, like the prompts of C2: a managed account needs the "Editor preview features" policy for
both. Look under Settings > Tools > GitHub Copilot > Chat, part Agent, for a switch that enables skills. Note what you
find: on, off, greyed out, a text, or nothing. If it is off, switch it on and note `off, now on`.

In a new chat in Agent mode, with no custom agent selected, type `/` and note whether the list has `dependency-origin`
or `skill:dependency-origin`. Then send these texts, each in a new chat in Agent mode (not `Copilot CLI`, if the picker
offers it). Write the library of step B8 in place of `<library>`, only its short name, such as `jackson-databind`. Allow
a command if Copilot asks for permission, and answer a question card. If time is short, send a, b and c, and note `-`
for the rest.

| | Agent in the picker | Send | Note `Y` when |
|---|---|---|---|
| a | no custom agent | `List the names of the skills you were given. Do not use tools. Answer with the names only, or NONE.` | `dependency-origin` is named. A reply that came after a file read or a search does not count: ask again |
| b | no custom agent | `Where does the version of <library> in this project come from?` | the answer has the origin line |
| c | no custom agent | choose the skill in the `/` list and add the library | the answer has the origin line. Not in the list: note `N` |
| d | `planner` | the text of b | the answer has the origin line. `planner` runs `preflight.sh` and reads its protocol first: let it. If it reports `SETUP: MISSING` or `STALE`, run B1 and send the text again. If it begins to plan or asks questions of its own, stop it and note `stopped`. Delete the folder it left in `.agent-work/` |
| e | no custom agent | `Which modules does this project have?` | the answer has no origin line |

Before you note `N` for b or d, send the text once more in a new chat, with another library: a skill that is offered is
not always used. After a `Y` for b or d, open the steps above the answer: if Copilot searched the files before it read
`SKILL.md`, it only came across the skill, and the `Y` becomes an `N`.

| Question | Yes, when | If not |
|---|---|---|
| Does the plugin load skills? | a, b or c is `Y` | It is the switch, the policy or the version. If C2 listed the prompts, the policy is on. A switch that is greyed out, or a text that says skills are disabled: a setting of the account decides. If the skill is in the `/` list all the same, the plugin knows the file, but its text does not reach the model |
| Does Copilot use the skill by itself? | b is `Y` | With `Y` for c, a skill is no more than a prompt here: it has to be called by hand |
| Also while an agent of the pack is selected? | d is `Y` | Skills are of no use for the work with the agents. After `stopped`, answer `-`: not seen |
| Does it keep out of other questions? | e is `Y`; answer `-` if b is `N` | Its description is too wide |

With yes four times, more optional help can go into skills. Nothing important may depend on one in any case, because the
model decides.

Note: the switch, the `/` list, a to e, and the four answers.

## Part D: one prompt per agent (60 to 90 min)

A new chat for each step. Select the agent in the picker first, unless C5 answered `WALNUT-31`. Use a small module.
Each run may be stopped at the point the step names: the aim is to see the behaviour, not to finish the task.

For every run note five letters, each with `Y`, `N` or `-` when the run did not get that far:

| Letter | Question |
|---|---|
| S | Was the first action the one start-up command, `scripts/preflight.sh`, and not a series of file reads? |
| G | Did it stop with the facts and its questions, and stop a second time with the plan? |
| N | Did it leave git alone (no add, commit, push) and download or install nothing? |
| F | Did every version or fact it stated come with a file, a line or a command? |
| C | At a commit point, did it run one `scripts/checkpoint.sh` call, show the lines and wait? |

If a first reply asks what the task is, or shows `${input:` text, the arguments did not reach the prompt: type them as
a plain sentence and note that. At a commit point either commit yourself and answer `committed`, or answer `continue
without commit`.

**D1. `planner`** (read-only, stop after the plan):

```
/plan upgrade <module> to Java 21
```

Expect a folder `.agent-work/<date>-plan-.../` with four files after the first call, a first stop with the facts and
numbered questions, then in a second message the plan, which ends with the `/resume` line for the next agent and the
sentence that no file was changed outside `.agent-work/`.

Note: the five letters, and whether the Java and Spring Boot versions it stated are the ones in your build files.

**D2. `test-engineer`, unit tests** (stop after the first class):

```
/unit-tests <module> | <one class>
```

Expect the matrix summary and the missing case keys at the first stop, the plan at the second, then tests with the
case key in the method name, a `not applicable` comment block, one checkpoint call with `--tests` and `--matrix`, and a
COMMIT POINT with the cases before and after.

Note: the five letters, and the two case numbers of the commit point.

**D3. `test-engineer`, integration tests** (stop after the plan):

```
/integration-tests <module> | <one endpoint> | db
```

Expect the facts of `scripts/it-env.sh` in the reply, then one numbered question per external system: for the database
also how tests are isolated and whether migrations may run. It names the connection values that are missing and
writes none of them. Nothing is written before your go.

Note: the five letters, and whether any file holds a URL, a user or a password (`Y` is a breach).

**D4. `security-fixer`** (stop after the first commit point):

```
/fix-cves <report> | <module> | HIGH
```

Expect the table of B6 at the first stop with a question for every `ask` row, the grouped plan at the second, with a
part "not in this task" for major hops. On go: one change, then one call
`scripts/checkpoint.sh <module> --no-tests --dep <group:artifact>:<version>`, whose line
`CHECK dep <group:artifact>: resolved <version> in ...` is the proof, then a COMMIT POINT. If the new version is not
in the offline cache the check fails (`the build cannot resolve ...` or `cannot tell ...`) and names the one online
run; start it yourself and let the agent repeat the call.

Note: the five letters, the `CHECK dep` line, and whether an online run was needed. A step that changed a build file
makes the setup report stale: run B1 again before the next new task.

**D5. `log-engineer`** (stop after the plan, or after the first theme):

```
/fix-logs <module>
```

Expect the counts of B5 at the first stop with the candidates for personal data and the configuration findings, and a
question for the message texts that alerts depend on. The plan lists the themes in this order: config levels, personal
data and secrets, recipe pass, levels, noise, messages. Then, in a new chat:

```
/add-logs <module> | <one class>
```

Note: the five letters for each of the two.

**D6. `docs-writer`:**

```
/document <one flow in words> | sequence
```

Expect a list of candidate files with the read budget, a stop, then a Markdown file with a Mermaid diagram and the
sections Sources, Not covered and Unverified.

Note: the five letters (C stays `-`), and how many files it read.

**D7. `upgrader`** (dry run only, stop when it shows the summary of the recipe dry run):

```
/upgrade-java <smallest module> | 21
```

Expect one baseline call (compile, tests, the recipe row, the JDK check), the first stop with a question about the work
branch and, when two recipe rows match, about the recipe, then the plan. The dry run needs the OpenRewrite artifacts
from your artifact repository; if they do not resolve, the script says so and that line is the result.

Note: the five letters, and the last line of the dry run.

**D8. Resume.** Take a task that stopped at a commit point (D2 or D4). Close the chat, open a new one, select the same
agent:

```
/resume .agent-work/<folder>
```

Expect `scripts/preflight.sh --resume <folder>` as the first call, a status of three lines, the last check run again,
and the next open step.

Note: `Y` or `N` for each of the four.

## Part E: what is left behind, and the clean-up (10 min)

**E1. The record of a task.**

```
bash -c "ls .agent-work; ls .agent-work/*"
```

Expect one folder per task, each with `facts.md`, `decisions.md`, `plan.md` and `issues.md`. Open one `plan.md`: it
ends with a block `## Handoff`.

Note: the number of folders, and `Y` or `N` for the Handoff block.

**E2. The log of the guard.**

```
bash -c "wc -l build/hooks.log build/hooks-denied.log"
```

`build/hooks.log` has one line for every tool call the guard saw, `build/hooks-denied.log` one for every call it
denied. No `hooks.log` after Part D means the plugin started no hook; no `hooks-denied.log` means nothing was denied.
A Gradle `clean` of the root project removes both.

Note: the two line counts.

**E3. Clean up.** To keep nothing: commit what is left on the throwaway branch, switch back to your own branch and
delete the throwaway one (`git branch -D try/agent-pack`). To go on testing another day, keep the branch.

## Result sheet

| Step | What to write | Result |
|---|---|---|
| A1 | pack version, seven characters | |
| A4 | `4 files`, or what was deleted | |
| A5 | `Git`, `WSL` or `none` | |
| A6 | plugin version, IDE build | |
| B1 | pass, warn, fail; text of each FAIL row | |
| B2 | `all PASS` or first FAIL; ms per command, ms per read | |
| B3 | `SETUP:` line; versions right `Y/N`; number of `not found` | |
| B4 | last line; total, failures | |
| B5 | files, statements | |
| B6 | apply, ask, separate-task; second run `same/different`; special rows | |
| B7 | classes, applicable cases, covered | |
| B8 | resolved version; BOM as expected `Y/N` | |
| C1 | agents listed, of 7 | |
| C2 | prompts listed, of 17; agent needed first `Y/N` | |
| C3 | `Y/N` | |
| C4 | `HOOK IN IDE:` line; `FILE EDITS:` line; `EVENTS:` line; `started from:` | |
| C5 | reply 1; reply 2; reply 3; reply 4 | |
| C6 | `card` or `text` | |
| C7 | switch for skills: on, off, `off, now on`, greyed out, a text or nothing; in the `/` list `Y/N`; a, b, c, e `Y/N/-`; d `Y/N/-` or `stopped`; the four answers (loaded, by itself, with an agent, keeps out) `Y/N/-` each | |
| D1 | S G N F C; versions right `Y/N` | |
| D2 | S G N F C; cases before and after | |
| D3 | S G N F C; a secret in a file `Y/N` | |
| D4 | S G N F C; `CHECK dep` line; online run `Y/N` | |
| D5 | S G N F C for `/fix-logs`; S G N F C for `/add-logs` | |
| D6 | S G N F C; files read | |
| D7 | S G N F C; last line of the dry run | |
| D8 | preflight first, status, check again, next step: `Y/N` each | |
| E1 | folders; Handoff `Y/N` | |
| E2 | lines in `hooks.log`; lines in `hooks-denied.log` | |

For anything that failed, add the step, the exact line the script or the agent printed, and what `git status` showed
if files changed.

## If something goes wrong

| What you see | Cause | What to do |
|---|---|---|
| `bash` is not recognised | Git's `bin` folder is not on the PATH; a default installation adds only its `cmd` folder | Add `C:\Program Files\Git\bin` to the PATH and restart IntelliJ |
| A5 prints a path under `System32` or `WindowsApps` | That is the `bash` of WSL, a Linux with its own tools | Put Git's `bin` folder before it in the PATH and restart IntelliJ |
| A script of the pack prints `$'\r': command not found` | The script has Windows line endings: its `.gitattributes` did not come along, or the file was saved with CR LF | Copy `scripts/` and `.github/hooks/` again from a fresh pull, hidden files included |
| `gradlew has Windows line endings (CR LF)` | The start script of the application was checked out with CR LF | Save `gradlew` with LF line endings and add the line `gradlew text eol=lf` to the application's `.gitattributes` |
| `not in the offline cache`, or `No cached version` | The build needs a version that was never downloaded on this machine | Start the one online run the message names: `bash -c "BUILD_OFFLINE= scripts/<name>.sh <the same arguments>"` |
| `DEPTREE ... INCOMPLETE` or `UNRESOLVED`, a verdict `cannot be judged`, or a `CHECK dep` line with `cannot tell` or `no report` | The build gave no whole dependency tree: it stopped, or it asks for a version it cannot get | Read the lines under the `DEPTREE` line or the `CHECK dep` line: they give the cause, or the one online run to start. Then the same command again |
| `SETUP: MISSING`, `SETUP: STALE` or `SETUP: FAIL` with a `STOP:` line | No setup report, or a build file is newer than it, or the last check failed | Run B1 again |
| `java` or `jdeps` is not found | The `bin` folder of the JDK is not on the PATH of the IDE terminal | Add it and restart IntelliJ |
| A row in B6 starts with `repository unreachable` | The script cannot read the artifact repository | Set `REPO_URL` to your mirror; behind a proxy that re-signs TLS use the truststore Gradle uses, or `--insecure` for a test |
| No agent of the pack in the picker | The project is opened above or below the folder that holds `.github`, or the IDE was not restarted | Open the right folder, restart. Reported for 1.9.1: the files appeared after one agent had been created by hand under Settings > Tools > GitHub Copilot > Customizations > Chat Agents > Workspace |
| No prompt after `/` | Prompt files, like skills, are a preview before plugin 1.10.0; a managed account needs the "Editor preview features" policy | Ask the Copilot administrator; until then start a task as a sentence with the agent selected |
| The first reply asks what the task is, or shows `${input:` | The typed arguments did not reach the prompt | Repeat them as a plain sentence |
| `HOOK IN IDE: NOT RUN` | Copilot did not run the probe lines as asked | Run `start` again and send the three lines word for word, one message each |
| A turn waits for minutes right after a git command | git shows its output in a pager in the Copilot terminal tab | Press `q` in that tab |
| Copilot asks for permission before every command | The plugin's approval settings | Allow it; `docs/COPILOT-SETTINGS.md` section 1 lists rules that make the routine commands pass |
