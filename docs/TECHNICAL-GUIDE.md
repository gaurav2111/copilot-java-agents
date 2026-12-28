# Java maintenance agents: technical guide

For engineers who use the pack, review what it produces, or change it. The guide explains every piece, what happens
between typing a prompt and the final report, why the work is split between scripts, recipes, the language model and
you, how vulnerability fixes and tests are handled, what has been measured, and how to change the pack and test the
change.

Related documents:

- `BUSINESS-BRIEF.md`: the same subject without code, for decision makers.
- `WINDOWS-CHECKLIST.md`: a first trial on a Windows laptop, step by step, with a result sheet.
- `../README.md`: set-up per repository, OpenRewrite supply and licences, what each Copilot client supports.
- `../PROMPTS.md`: every prompt with the line to type and the commands it runs.
- `../TESTING.md`: what to expect from each prompt on the sample project.

## Contents

1. The idea in three rules
2. The pieces, and when each one is loaded
3. What happens when you type a prompt
4. Gates and the working folder
5. The guard hook
6. Why there are scripts
7. Where OpenRewrite fits
8. How vulnerability fixes are handled
9. How tests are handled
10. The other kinds of task in brief
11. Compared with prompting a model directly
12. Compared with OpenRewrite alone
13. Efficiency: what is measured and what is not
14. How to change the pack
15. Limits and open points
16. Quick reference

## 1. The idea in three rules

> If a script can know it, the model does not guess it.
> If a recipe can change it, the model does not type it.
> If a person must decide it, the model asks.

Everything else follows from these. A maintenance task holds four kinds of work, and each goes to whoever does it most
reliably:

| Kind of work | Who does it | Why |
|---|---|---|
| Finding facts: versions, dependency paths, test results, coverage, findings | Scripts | The same input gives the same output. A script prints the file and line it read, and `not found` where it found nothing |
| Mechanical change: rename a package, replace an API, move a version in many files | OpenRewrite recipes | The same edit in every file, and no model is involved |
| Judgement: what the recipe left behind, which fix fits, which test proves a behaviour, which log line is noise, the plan | The language model | This part cannot be written down as a rule. Each result is checked by a command |
| Decisions: target versions, how big a version step may be, what may be faked in a test, every commit | You | They are yours. The answer is recorded with who gave it |

A fifth party watches the others: the guard hook sees every tool call the agent makes and denies the ones that must
never happen.

![One task from start to finish](diagrams/at-a-glance.svg)

## 2. The pieces, and when each one is loaded

Copilot loads customisation files at different moments. The pack is split along those moments, so that a request
carries only what it needs and each rule lives in one place.

| Piece | Files | As shipped | Loaded when | Job |
|---|---|---|---|---|
| Always-on instructions | `.github/copilot-instructions.md` | 29 lines, 462 words | Every Copilot request in the repository | Stack facts, the script commands, the rules of every task, the report format. Keep it under 60 lines |
| Path instructions | `.github/instructions/*.instructions.md` | 5 files, 12 to 24 lines each | When a file that matches the `applyTo` glob is touched | Conventions for one kind of file: production Java, tests, build files, documentation, logging configuration |
| Agents | `.github/agents/*.agent.md` | 7 files, 57 to 72 lines, 785 to 1,329 words each | When you pick the agent, or a prompt names it | How one kind of task is done: inputs, phases, strategies, guardrails, report |
| Prompts | `.github/prompts/*.prompt.md` | 17 files, 8 to 41 lines each | When you type `/name` | The start of one task: its arguments, the steps in order, where to stop |
| Skill, on trial | `.github/skills/dependency-origin/SKILL.md` | 1 file, 81 lines | When the model finds that a question fits its description, or when you pick it after `/` | Optional help that nothing depends on: where a library and its version come from |
| Protocol | `.github/AGENT-PROTOCOL.md` | 88 lines, 1,531 words | Read once by the agent at the start of a run | What all agents share: where facts come from, the work files, the gates, the question format, what an agent never does |
| Team rules | `.github/AGENT-RULES.md` | 55 lines, one active rule | Its active lines are printed by `scripts/preflight.sh` at the start of a run | Your boundaries and habits. The agents read it and never edit it |
| Policies | `.github/LOGGING-POLICY.md`, `TEST-CASES.md`, `INTEGRATION-TEST-POLICY.md` | 43, 56 and 77 lines | Read by the agent whose task needs it | What "right" means for logs, unit tests and integration tests in your team |
| Lookup tables | `.github/RECIPES.md`, `DOC-FORMATS.md` | 34 recipe rows and 7 known fixes; 10 formats | One row by `grep`, or one section | Reference data that would otherwise sit in an agent file and travel with every call |
| Hook | `.github/hooks/hooks.json`, `guard.sh`, `audit.sh` | 49, 306 and 18 lines | Before every tool call; after a tool, on a prompt, on an error | Denies forbidden calls and logs what it saw |
| Scripts | `scripts/` | 22 tools, one shared helper, 4 Gradle init scripts | When an agent or you run them | Facts, mechanical change, verification, self-tests |
| Recipe bundles | `rewrite.yml` | 8 bundles | When `scripts/rewrite.sh` is given a bundle name | Your choice of OpenRewrite recipes under one name |
| Working folder | `.agent-work/<date>-<task>/` | 4 files per task | Created by the first call of a run | The task's memory: facts, decisions, plan, issues |

Also in this repository, and not copied into an application: `examples/sample-app/` (a small Gradle build with the pack
installed and a planted flaw for each kind of task), `examples/test-support/` (three Java templates for integration
tests) and the documents.

![What is in the pack, and who reads what](diagrams/pack-anatomy.svg)

### The seven agents and their prompts

| Agent | Prompts that name it | What it does | What it holds back from |
|---|---|---|---|
| `planner` | `/plan`, `/review-upgrade-pr` | Reads, asks, writes a plan; reviews a branch against the rules | Edits nothing but its own work files. At most 10 file reads and 5 commands before the plan |
| `upgrader` | `/upgrade-java`, `/upgrade-spring-boot` | Version upgrades in phases: baseline, build plumbing, recipe, residue, verification | No hand-written syntax modernisation, no downgrade to get a green build |
| `migrator` | `/migrate` | Library and API migrations: inventory, tests first where coverage is thin, recipe, then the rest by cause | No bug fix and no second migration inside a migration |
| `security-fixer` | `/fix-cves`, `/fix-sast` | Vulnerable dependencies and security findings in code | No forced version, no downgrade, no scanner removed |
| `test-engineer` | `/unit-tests`, `/add-tests`, `/raise-coverage`, `/integration-tests`, `/add-integration-test` | Tests in the module's own style | No change to production code, no deleted or weakened test |
| `log-engineer` | `/fix-logs`, `/add-logs` | Removes noise and personal data, corrects levels, adds the lines that are missing | No change in behaviour, no reworded message without listing it |
| `docs-writer` | `/document` | Diagrams and documents traced to the code | Reads within a stated budget and lists what it did not cover |

`/setup` and `/resume` name no agent: the first runs the setup check, the second continues a task as the agent that its
plan names.

All seven agent files open with the same three steps: run `bash scripts/preflight.sh <module> --task <task-slug>` as
one call, read the protocol once, and stop with one line if the session cannot read files or run commands. The front
matter of an agent file has `name` and `description` and nothing else. Section 14 says why.

## 3. What happens when you type a prompt

The example is `/fix-cves report.json | order-service | HIGH`. The numbers are those in the diagram.

![What happens when you type a prompt](diagrams/run-sequence.svg)

1. You type the line. Arguments are separated by `|`.
2. Copilot sends the model the always-on file, the prompt file and the agent file the prompt names. No other file of the
   pack is in the context yet.
3. The agent's first call is `scripts/preflight.sh order-service --task fix-cves-order-service`. Like every tool call
   it passes the guard first.
4. The script reads the build files and creates `.agent-work/<date>-fix-cves-order-service/` with the four work files.
   `facts.md` already holds the facts it printed. No build tool is started.
5. Its output comes back: the setup verdict, unfinished tasks, the active team rules, and the build facts, each in the
   form `<fact> | <value> | <file>:<line>`. A line that starts with `STOP:` ends the run here.
6. The agent reads the protocol, once.
7. It runs `scripts/cve-flow.sh report.json --min-severity HIGH --module order-service`. The script converts the
   report, writes the dependency tree to a file, joins the two and looks up fixed versions.
8. What enters the context is one table with a verdict per artifact, not the report and not the tree.
9. Gate G1: the agent shows the facts with their sources and at most five numbered questions, and waits. You answer in
   the form `1: 2, 2: 1`.
10. Gate G2: it writes `plan.md` once, shows it and waits for your go.
11. For each step of the plan it makes one change, here an edit of `gradle/libs.versions.toml`. Touching a build file
    brings in `build.instructions.md`.
12. It runs `scripts/checkpoint.sh order-service --no-tests --dep <group:artifact>:<fixed version>`.
13. The script prints one `CHECK` line per check and ends with `CHECKPOINT: PASS` or `CHECKPOINT: FAIL (<names>)`.
14. Gate G3: the agent closes the step in `plan.md` with those lines, writes `COMMIT POINT: <suggested message>` and
    waits.
15. You review the diff and commit. Had the agent tried `git commit` itself, the guard would have denied the call and
    handed it the reason.
16. Gate G4: after the last step the report is assembled from the four work files, which
    `scripts/preflight.sh --report <folder>` prints, and not from what the chat remembers.

The next task starts in a new chat. A long task is closed after two or three steps and continued with
`/resume .agent-work/<folder>`.

## 4. Gates and the working folder

### Gates

| Gate | What the agent does | What you do |
|---|---|---|
| G0 Preflight | `facts.md` holds every value the task needs, each with its source, or the open questions are listed | Nothing |
| G1 Facts | Facts and open questions in one message | Answer. With nothing open, confirm in one word |
| G2 Plan | `plan.md` written once and shown | "go", "go with changes", or edit the plan |
| G3 Commit point | One call of `scripts/checkpoint.sh`, its lines recorded in `plan.md`, a suggested commit message | Review the diff and commit, or decide what happens with a `FAIL` |
| G4 Report | Assembled from the four files | Paste it into the pull request |

G1 and G2 are two stops in two messages, also when nothing is open and the task looks simple. A team that prefers one
stop when G1 has no open question uncomments `- gates: merge-when-no-questions` in `.github/AGENT-RULES.md`.

A question has a fixed shape:

```
Q1. Target Java version?   (facts.md: current is 11, from gradle/libs.versions.toml:3)
    1) 17   2) 21  <- recommended: current LTS supported by Spring Boot 3.x   3) 25   4) other
```

At most five questions in one message, numbered options, one recommended option with a one-line reason, always an
"other" option, and no question whose answer is already in `facts.md`. A default is applied only after you approved
"use recommended defaults where I did not answer", and it is still recorded.

### The four work files

| File | Holds | Rule |
|---|---|---|
| `facts.md` | Every fact used, one per line: fact, source (a path or a command), value | Append-only. A fact without a source is deleted. "assume", "likely", "typically", "should be" and "must be verified" are not allowed: such an item is a question |
| `decisions.md` | Every choice point: the question, the options with the recommended one marked, the answer, who answered, a one-line reason | Append-only. No decision is silent, a default included |
| `plan.md` | Numbered steps, open, done or blocked, each with its tool (recipe, script or manual), its `verify:` command and that command's last result, and the commit points; then the Handoff block | Updated when a step closes. It is the progress log and the point to resume from |
| `issues.md` | What was found and is out of scope: failures that were there before, debt, risks, other modules | Append-only. Nothing is silently dropped |

`plan.md` ends with the Handoff block:

```
## Handoff
- Status: executing | waiting at G1/G2/G3 | DONE
- Last closed step: 3 - result: "<one-line verification result>"
- Next action: step 4 - "<exact command or edit>"
- Open questions: none | Q5 ...
- Session: agent=<agent name>, model=<name as shown in the picker>, client=<IntelliJ Copilot x.y.z>, date=<yyyy-mm-dd>, by=<user>
```

A new chat, another model or a colleague continues from that block without the history. `/resume <folder>` runs
`scripts/preflight.sh --resume <folder>`, which prints the setup gate, the team rules, the Handoff block, the open
steps, the three other files and the verification command of the last finished step. The agent runs that command
again. If the result differs from the recorded one, the working tree no longer matches the plan, and it stops.

The folder is ordinary files in the repository. Committed with the branch, it shows a reviewer the facts, the questions
and the result of every check.

### What an agent never does

From section 5 of the protocol:

- **No git command that writes**: no `add`, `commit`, `switch`, `stash`, `rebase`, `merge`, `push`, `tag`. Reading
  commands such as `status`, `log` and `diff` are fine. The agent writes `COMMIT POINT: <message>` and you commit.
- **No download and no install**: no JDK, no Gradle distribution, no command-line tool, no package manager. Builds run
  offline by default. When one run needs the network, the agent names the command and you start it.
- **No hard-coded value**: versions go into the version catalog or the parent, environment values into configuration,
  test data into fixtures.
- **No silent default**, and **no change outside the task**: what is found on the way goes to `issues.md`.

### The call budget

Every tool call sends the whole chat again, so the number of calls is a cost of its own. The protocol therefore asks
for `plan.md` to be written once with its full content, for one edit per file at each gate, for a step to be closed
with a single edit, for commands that do not depend on each other to go into one call (`bash -c "<cmd>; <cmd>"`), for
a file of more than about 200 lines to be read by line range, and for one task per chat.

![How one task runs](diagrams/task-flow.svg)

## 5. The guard hook

### How a call is judged

`.github/hooks/hooks.json` registers `guard.sh` for the `preToolUse` event and `audit.sh` for `postToolUse`,
`userPromptSubmitted` and `errorOccurred`. Before each tool call Copilot starts the guard and passes it the call as
JSON on standard input.

1. The tool name says what kind of call it is: a read, a command (a terminal call) or a change (everything else). A
   read is allowed at once.
2. The arguments are taken out of the JSON as they were typed. The explanation that comes with a command and the text
   an edit writes are left out, because neither is executed.
3. The team's path rules are tried on a command and on a change, the team's command rules on a command.
4. The built-in rules are tried on what a command actually runs. The words a search looks for do not count
   (`grep "git push" README.md` passes), and neither does a task that is only excluded (`gradlew build -x publish`
   passes). A forbidden command inside quotes or after `;`, `&&` or `|` is still found.

The built-in rules, by the label a denial carries:

| Label | Denied, for example |
|---|---|
| git write | `git add`, `commit`, `push`, `merge`, `rebase`, `reset`, `checkout`, `switch`, `stash`, and the forms of `tag`, `branch`, `config` and `remote` that change something |
| package install | `brew`, `apt`, `choco`, `winget`, `sdk`, `pip`, `npm` and others with `install`, `add`, `update` |
| download | `wget`, `curl -o`, `Invoke-WebRequest -OutFile`, `certutil`, `bitsadmin` |
| script from the network | `curl ... \| sh`, `iex (iwr ...)` |
| build wrapper change | `gradlew wrapper` |
| JDK download set-up | `foojay`, `toolchainManagement`, `auto-download=true` |
| publish or deploy | `mvn deploy`, `release:`, `gradlew publish`, `jib`, `npm publish` |
| change to a cluster or to infrastructure | `kubectl apply`, `helm install`, `docker push`, `terraform apply` |
| delete in the repository manager | a `DELETE` request to Nexus or Artifactory, `jf rt del` |
| recursive delete of the project or outside it | `rm -rf .`, `rm -rf ~`, `Remove-Item -Recurse` on the project root |
| files writable for everyone | `chmod 777`, `chmod o+w`, `icacls /grant Everyone:F` |

Your own rules are lines in `.github/AGENT-RULES.md` that start in the first column with `- path: <glob>` or
`- command: <regex>`. A path rule denies a file edit, and a terminal command, that names a path under the glob; the
file tools may still read it. A command rule is an extended regular expression that is tried on every line of the
command. Letter case does not matter in either.

### What a denial looks like

A denial is one JSON object on standard output with `permissionDecision` set to `deny` and the reason, and exit status
0. An allowed call gets no output at all. Every call the guard sees is one line in `build/hooks.log`, every denial one
more in `build/hooks-denied.log`. Both sit in the build folder, which is not committed and which a clean-up may
delete, so they are a working record and not an audit trail.

### Two tests, because a hook that is not obeyed protects nothing

- `bash scripts/hooks-selftest.sh` pipes known calls through the guard on your machine: 190 cases as shipped, 129 that
  must be denied and 61 that must pass. Ten more lines check `hooks.json`, and one checks that each of the 11 kinds of
  rule has denied something. It ends with `HOOK SELFTEST: all PASS` and the time one call takes. It shows that the
  guard decides correctly. It does not show what the IDE does with the decision.
- `bash scripts/hook-verdict.sh start`, three lines sent in the chat, then `bash scripts/hook-verdict.sh`. It prints
  `HOOK IN IDE:` for a denied terminal command, `FILE EDITS:` for a denied file edit and `EVENTS:` for the hook events
  the client fired, each as PASS, FAIL or NOT RUN with the reason. Whether a plugin version obeys a denial is not
  documented for every version, so this is the test to repeat after a plugin update.

Where a denial is not obeyed, the plugin's own approval settings are the gate (`COPILOT-SETTINGS.md`, section 1) and
the hook is the record.

![How a rule becomes a check](diagrams/hook-check.svg)

### What a program checks, and what the model is only asked to do

Being exact about this matters more than any other point in this guide. Some rules are checked by a program. Others
are instructions that a model usually follows, and a person notices when it does not.

| Rule | Asked of the model in | Checked by a program | Seen by you at |
|---|---|---|---|
| No git writes, downloads, installs, publish or deploy | Protocol, section 5 | The guard, where the client obeys a denial | The commit history |
| Team paths and commands stay untouched | The rules that `preflight.sh` prints | The guard, for `- path:` and `- command:` lines. A `- never:` line is text only | G3: `CHECK changed` lists the files |
| The build compiles and the tests pass | Protocol, section 6 | `scripts/checkpoint.sh`: `CHECKPOINT: PASS` or `FAIL` | G3 |
| A fixed version is the one in use | `/fix-cves`, step 6 | `scripts/checkpoint.sh --dep <g:a>:<version>` | G3 |
| No personal data and no `System.out` in a log change | The logging policy | `scripts/log-lint.sh`: a `BLOCK` line fails the checkpoint | G3 |
| A fact has a source | Protocol, section 1 | Only for the facts `preflight.sh` printed, which carry file and line | G1 |
| Stop at G1, G2 and every commit point | Protocol, section 3 | Nothing | You see whether it stopped |
| No change to production code for a test, nothing outside the task | The always-on file and the agent | Nothing prevents it. `CHECK changed` lists the files that changed | G3 |

The last rows are the reason the commit points exist: what no program enforces, a person reviews before it is
committed.

### Limits of the guard

It judges the command it is shown. It does not see a command inside a script file, one built from variables at run
time, `find . -delete`, or a bare file name after a `cd` into a protected folder. It is a net for an agent's mistakes,
not a sandbox.

## 6. Why there are scripts

### Four jobs

**Facts.** The model is not asked what version the build resolves, which tests failed or which classes lack coverage. A
script reads it and prints a few lines. That removes guessing, and it removes most of the reading (section 13).

**Mechanical change.** `scripts/rewrite.sh` runs OpenRewrite without changing the build (section 7).

**Verification.** After every change the same scripts run again, bundled in `scripts/checkpoint.sh`, and their result
lines go into `plan.md`.

**Tests of the pack itself.** Four scripts check the pack against the repository and the IDE.

### The 22 tools

| Job | Tool | Prints |
|---|---|---|
| Start of a run | `preflight.sh` | The setup verdict, unfinished tasks, the active team rules, build and module facts with `file:line`; creates the working folder. Reads files only |
| Commit point | `checkpoint.sh` | One `CHECK` line each for compile, tests and the checks asked for (coverage of a class, lint, resolved versions, log audit, test matrix), the changed files, then `CHECKPOINT: PASS` or `FAIL` |
| Build facts | `compile-errors.sh` | `COMPILE OK`, or the distinct compiler errors of every module that fails, capped |
| | `test-summary.sh` | One `TESTS` line with the counts, read from the JUnit XML reports, and the failing tests |
| | `CoverageGaps.java` | The under-covered classes ranked by missed lines and branches, with their uncovered methods; or one class |
| | `jdk-check.sh` | Toolchain facts, use of JDK-internal APIs, APIs deprecated for removal, known trouble spots |
| Dependencies | `dep-tree.sh` | Writes the runtime dependency tree of every project to one file and prints one line. When the tree is not whole, the line says so and the cause follows under it |
| | `dep-path.sh` | How one artifact reaches each module (a part of its name will do), the resolved version, and what manages that version; `CANNOT TELL` or `NO REPORT` where the build cannot say |
| | `BomFix.java` | The first release of a BOM, or of a parent library, that brings a fixed version, and how big that step is |
| Scanner findings | `XrayToFindings.java` | Converts an Xray JSON report to `findings.csv`, one row per artifact and CVE; `--diff` compares two reports |
| | `CveTriage.java` | Per finding: direct, transitive or not found, the resolved version, a strategy |
| | `cve-flow.sh` | The four tools above in one call, ending in one table with a verdict per artifact |
| Tests | `TestMatrix.java` | Public methods against the case keys that apply, and which of them existing tests mention |
| | `it-env.sh` | What the machine offers for integration tests: profiles, connection values, hosts that answer, substitutes |
| Logging | `LogAudit.java` | Every log statement with its flags, ranked by estimated volume; configuration findings |
| | `LogVolume.java` | An export from the log store joined with the audit: volume and cost per source line |
| | `log-lint.sh` | `BLOCK` and `WARN` lines for the files that changed; exit status 2 on a `BLOCK` |
| Mechanical change | `rewrite.sh` | A summary of the patch a recipe proposes; `--apply` writes it |
| Tests of the pack | `setup-check.sh` | A PASS, WARN or FAIL row per check and `SETUP-REPORT.md` |
| | `hooks-selftest.sh` | PASS or FAIL per guard case |
| | `hook-verdict.sh` | What this IDE does with a denial |
| | `plugin-probe.sh` | What this plugin version does with prompt arguments, the agent line of a prompt and `applyTo` |

The seven Java tools are single files that start with `java scripts/<Name>.java`, which needs JDK 11 or later and no
build. `lib.sh` is sourced by the shell scripts for build-tool detection and is not run. The four `*.gradle` files are
init scripts, so that dependency reports, test runs, classpaths and OpenRewrite work without a change to the
application's build files.

### One call at the start, one at each commit point

`preflight.sh` replaces a series of file reads and file creations at the start of a run, and `checkpoint.sh` replaces
separate compile, test and check calls at a commit point. Each call that is saved is one fewer resend of the whole
chat.

What `preflight.sh` prints for the sample project, after `== setup`, `== unfinished` and `== rules`:

```
== build
build tool | gradle (kotlin dsl) | settings.gradle.kts:1
wrapper | gradle 8.14.2 | gradle/wrapper/gradle-wrapper.properties:3
modules | 3: common, order-service, legacy-reports | settings.gradle.kts:2
java level | release 17 | build.gradle.kts:16
spring boot | 2.7.18 | gradle/libs.versions.toml:3
```

And `checkpoint.sh order-service`:

```
CHECK compile: COMPILE OK (order-service) [gradle]
CHECK tests: TESTS order-service [gradle]: total=2 failures=0 errors=0 skipped=0 (exit 0)
CHECK changed: 1 files (0 tracked, 1 new)
  ? SETUP-REPORT.md
CHECK diff: no change in tracked files
CHECKPOINT: PASS
```

### Conventions that make the output safe to read

- A line starts with a fixed word: `CHECK`, `CHECKPOINT:`, `TESTS`, `COMPILE OK`, `SETUP:`, `STOP:`, `NOTE:`. An agent
  and a person look for the same word.
- A value that is not in the files is printed as `not found`. It is never filled in.
- A fact line names its source as `file:line`.
- The exit status says the same as the last line, so the scripts also work in a pipeline.
- A tool that could not do its work says so: `SKIPPED` with the message, `UNRESOLVED`, `UNKNOWN`, `INCOMPLETE`,
  `CANNOT TELL`, `NO REPORT`, `cannot be judged`. None of these reads as "nothing found".

### Offline by default

`scripts/lib.sh` adds `--offline` to every Gradle call and `-o` to every Maven call unless `BUILD_OFFLINE` is set to an
empty value. A version that is not in the local cache therefore fails fast. The scripts that start a build for a
check (`compile-errors.sh`, `test-summary.sh`, `dep-tree.sh`, `cve-flow.sh`, `checkpoint.sh`) then name the one
command to run online, which you start: `bash -c "BUILD_OFFLINE= scripts/<name>.sh <the same arguments>"`, with
`GRADLE_CONFIGURATION` in it when that was set. The model never opens the network on its own.

### Windows

Agents start every script as `bash scripts/<name>.sh`, which works from PowerShell and cmd once the `bin` folder of Git
for Windows is on the PATH. A `.gitattributes` file in `scripts/` and in `.github/hooks/` keeps the shell files on LF
line endings. The shell code keeps to what bash 3.2 and the tools of both macOS and Git Bash understand. The guard
starts as few processes as it can, because starting one is slow under Git Bash.

### What the scripts are not

They do not decide anything, and two of them are deliberately approximate. `TestMatrix.java` and `LogAudit.java` work
with regular expressions and no compiler. Their output is a list of candidates that the agent confirms by reading the
code, and the prompts say so.

## 7. Where OpenRewrite fits

OpenRewrite parses the source into a tree that keeps types and formatting, applies recipes to it and writes the result
back. A recipe makes the same change in every file. The pack uses it for every change that a recipe can make and keeps
the model away from that part.

![Who does what: recipe, model, human](diagrams/recipe-model-human.svg)

How a recipe run goes:

1. The agent looks up the recipe: `grep -i '^[^|]*<keyword>' .github/RECIPES.md`. A row is
   `keywords | recipe id | artifact | licence | notes`. No row, or more than one, is a question at G1. A recipe id never
   comes from the model's memory.
2. Dry run: `scripts/rewrite.sh <recipe> <artifact>`. The script applies the OpenRewrite plugin through an init script,
   so no build file changes. The patch goes to `build/reports/rewrite/rewrite.patch`. The agent reads the printed
   counts per module, not the patch.
3. You see the counts. Then `--apply`. When nothing changed since the dry run, the script applies that patch without
   parsing the build a second time. `--module <dir>` keeps only the part of the patch that lies under one module.
4. A commit point for the recipe alone: `refactor: apply <recipe> (<n> files)`. Manual edits never go into this commit,
   so a reviewer can tell the mechanical change from the judged one.
5. What does not compile afterwards is the residue. The agent groups it by cause, fixes one cause across all files and
   stops at a commit point for each. The `fix` lines of `RECIPES.md` name the known causes.

The eight bundles in `rewrite.yml`:

| Bundle | For |
|---|---|
| `com.example.Java21Upgrade` | The Java 21 migration, with syntax modernisation |
| `com.example.Java21UpgradeMinimal` | Build and removed APIs only, for teams that want syntax changes in a separate pull request |
| `com.example.SpringBoot3Upgrade` | Spring Boot 3, which includes the move from `javax` to `jakarta` |
| `com.example.TestStackModernise` | JUnit 4 to 5, Mockito, Hamcrest to AssertJ |
| `com.example.SecurityHygiene` | Code-level security fixes. Needs a subscription licence; delete it where there is none |
| `com.example.BumpDependency` | One dependency version in every module |
| `com.example.PostMigrationCleanup` | Clean-up after a migration |
| `com.example.LoggingHygiene` | Placeholders instead of concatenation, causes attached, `System.out` to a logger |

`com.example` is a placeholder. Rename it to your own group id.

Three things to settle before the first run, with the details in `../README.md`:

- **Licences.** The core, the build plugins and the dependency recipes are Apache 2.0. The recipes for Java, Spring,
  testing, logging and static analysis are under the Moderne Source Available License, which allows running them on
  your own private code. `rewrite-java-security` needs a subscription.
- **Supply.** New releases have not been published to Maven Central since August 2026. `rewrite.sh` defaults to the
  last versions that are there. Newer ones need the vendor's repository behind your mirror.
- **Parsing.** OpenRewrite has to resolve every dependency of the build to parse it, and it parses the whole build. A
  dependency that does not resolve reduces what the recipes find, without an error. `rewrite.sh` asks for at least 4 GB
  of heap (`REWRITE_MIN_HEAP`).

## 8. How vulnerability fixes are handled

![How a scanner report becomes a proven fix](diagrams/cve-flow.svg)

### One command from the report to a verdict

`scripts/cve-flow.sh <report> --min-severity <floor> --module <module>` runs four stages and prints one table.

1. **Findings.** `XrayToFindings.java` reads the Xray JSON, or a `findings.csv` is used as it is. An artifact that the
   report lists at several versions becomes one row per artifact and CVE. The fixed version chosen is the smallest one
   above the current version, preferring the same major version. Findings below the severity floor are left out.
2. **Dependency tree.** `dep-tree.sh` writes the runtime tree to a file. Nobody reads it but the next tool.
3. **Triage.** `CveTriage.java` joins the two: `DIRECT`, `TRANSITIVE` or `NOT FOUND`, the version the build resolves,
   and `ALREADY RESOLVED` when that version is at or above the fix. Where a part of the tree is missing, neither
   answer is given (see "When the build cannot answer").
4. **Verdict.** `BomFix.java` answers who decides the version. For an artifact a BOM manages: the first BOM release
   per size of step that manages a fixed version, and the property that would override it. For a transitive that no
   BOM manages: the first release of its direct parent that ships a fixed child.

The row format is `artifact | CVEs | severity | resolved | BOM manages | fix | delta: policy | verdict`. Two of the four
rows of `scripts/cve-flow.sh xray-sample.json --module order-service --min-severity High` on the sample project:

```
org.bouncycastle:bcpkix-jdk18on | CVE-2024-30172 | High | 1.77 | not managed | 1.78 | direct minor: ask | not managed by any declared BOM: bump directly in the catalog to 1.78
org.yaml:snakeyaml | CVE-2022-1471 | High | 1.30 | 1.30 | 2.0 | BOM major: separate-task / override major: separate-task | OUTSIDE DELTA POLICY: file as an upgrade task; no patch-level BOM; major hop: 3.2.0 (manages 2.2) (decision) or override ext['snakeyaml.version'] = '2.0'
```

That run ends with `policy outcome: apply 0, ask 2, separate-task 2` and a `next:` line. Run twice, it prints the same
table both times.

### The size of a version step is the team's decision

One line in `.github/AGENT-RULES.md`:

```
- cve-delta: patch=apply, minor=ask, major=separate-task
```

The class is measured on the thing that actually changes: the BOM release, the direct dependency, or the parent of a
transitive. `apply` goes into the plan without a question. `ask` is a question at G1. `separate-task` is not changed
in this task: it is written to `issues.md` with its facts and a pointer to `/upgrade-spring-boot` or `/plan`. A major
step is a question in every case, also when the line says `major=apply`.

### Seven strategies, in this order

1. Bump the platform or BOM that manages the artifact, to the release the verdict names.
2. Bump the direct dependency in the version catalog.
3. Bump the direct parent of a transitive, so parent and child stay aligned and nothing is pinned.
4. A constraint on the transitive, with the reason. This is debt, to be removed when the platform catches up.
5. Exclude the artifact and declare a replacement, only when it must not be present at all.
6. Replace the library when it is unmaintained. The agent lists candidates and stops.
7. Suppress, only for a finding that is provably not reachable, with a dated justification and an expiry.

Never `resolutionStrategy.force`, never a downgrade, never a scanner or a security gate removed from the build.

### Proof

Each change is one commit point, and its check is
`scripts/checkpoint.sh <scope> --no-tests --dep <group:artifact>:<fixed version>`. The line reads
`CHECK dep <group:artifact>: resolved <version> in <modules>` when every module that has the artifact resolves the
expected version and no classpath that was checked has a gap. Every other answer fails the checkpoint:

| The `CHECK dep` line says | Meaning |
|---|---|
| `expected <version> everywhere, resolved ...` | A module resolves another version |
| `expected <version>, but <artifact> is not on ...` | No module that was checked has the artifact. After an exclusion, pass `--dep <group:artifact>` without a version: the line then says `not found`, and that passes |
| `the build cannot resolve <version> in <module>` | The version is not in the offline cache, or not in the repository |
| `the build has no version it can resolve in <module>` | Nothing manages the artifact, or its BOM or platform cannot be read |
| `cannot tell in <module>: ...` | Another entry of that classpath cannot be resolved. The artifact may sit below it; or, when that entry is a BOM, the version listed now may change |
| `no report: ...` | The dependency report did not run. The build's own lines follow |

Under the three lines about a version that cannot be resolved, the script prints the one online run that fetches a
version missing from the offline cache, and you start it. The check reads the runtime classpath. Where the scanner
also covers tests, the prompt adds `bash -c "GRADLE_CONFIGURATION=testRuntimeClasspath scripts/dep-path.sh <g:a>"`.

At the end of the task: the whole build once with the same `--dep` flags, then the dependency tree and the triage
again. The tree line must carry neither `INCOMPLETE` nor `UNRESOLVED`, and every finding must then read `NOT FOUND`
or `ALREADY RESOLVED`. Last, `java scripts/XrayToFindings.java <after.json> --diff <before.json>` on the rescan prints
what is closed, still open and new. Every finding ends as fixed and verified, not applicable with the reasoning, or
blocked with a named owner.

### When the build cannot answer

The flow never reads a missing answer as good news. The case that matters most in practice: a fix moves a parent or a
BOM to a version that is not yet in the offline cache. Gradle then marks that one entry as failed, lists nothing below
it and still ends with exit status 0, so everything the entry would have brought in is absent from the report without
any error.

- `dep-tree.sh` counts such entries, each once. Its line says `UNRESOLVED (<n> entries the build cannot get: ...)`, or
  `INCOMPLETE (build exit <n>; ...)` when the build stopped, and the build's own cause lines follow under it. In both
  cases the tree is not whole.
- In the triage, an artifact the build cannot get is `UNRESOLVED`. An artifact that is missing from a tree that is not
  whole is `UNKNOWN`, not `NOT FOUND`. A fixed version that is listed reads `INCOMPLETE TREE: ...` as long as any part
  is missing: the missing entry can be a BOM, and a BOM that can be read again may set another version.
- In the flow table all of these read `cannot be judged`, and a `NOTE:` line counts them and names the one online run.
- No tree at all ends the flow with a `STOP:` line and exit status 1. The report file then holds the stop and not the
  table of an earlier run.
- `dep-path.sh` says `CANNOT TELL for <project>` where part of a classpath cannot be resolved, also under a version it
  lists there, and `NO REPORT` where the dependency report did not run. Only `NOT FOUND` says that the artifact is
  absent.
- An artifact repository that cannot be read ends the lookups with `repository unreachable: <cause>` and exit status 3.

### Where versions are looked up

`BomFix.java` reads POM files in this order: what the build already downloaded (the Gradle module cache and
`~/.m2/repository`), its own cache under `<user home>/.cache/bomfix`, then the repository. The repository is `--repo`,
else the `REPO_URL` environment variable, else Maven Central; `REPO_USER` and `REPO_TOKEN` carry a login. Release POMs
stay cached, version lists for 24 hours, so a repeated triage makes no request. `--refresh` reads the repository
again. Without the flow, the single steps are in `CVE-MANUAL-STEPS.md`.

## 9. How tests are handled

The test-engineer's own summary of its job: coverage is the by-product, the product is tests that fail when behaviour
breaks.

![How tests are written](diagrams/test-flow.svg)

### Unit tests: complete by case, not by percentage

`java scripts/TestMatrix.java <module> <Class>` lists every public method with the case keys that apply to its
parameters and behaviour, and which of them an existing test already mentions:

```
TEST MATRIX order-service OrderService: classes=1 methods=5 applicable cases=44 covered=5 (11%)
OrderService  test: OrderServiceTest.java (2 tests)
  place(Order)                       covered: happy exception valid invalid missing: null nullfield
  cancel(String)                     covered: -                            missing: happy exception null empty blank single long trim case unicode special numeric newline
legend: blank = spaces only and tab only
```

That is the output for the sample project, shortened to two of the five method lines and one of the sixteen legend
lines.

The keys come from `.github/TEST-CASES.md`: for a `String` they are `null`, `empty`, `blank`, `single`, `long`, `trim`,
`case`, `unicode`, `special`, `numeric` and `newline`; numbers, collections, maps, dates, enums, your own types and
money each have a list of their own. Every method has `happy`, and `exception` when it throws.

`/unit-tests <module> | <Class, package or all>` then works class by class:

1. The dialect first: one existing test of the module is read and its style is copied (extension, mocks, assertions,
   fixtures, naming).
2. G1 shows the matrix summary, the order of the classes and the classes that will be skipped. G2 is the plan.
3. For one class: each missing key becomes a test, or one line in a comment block at the top of the test class in the
   form `// not applicable: <method> <key> [<key>...] - <reason>`, which the tool reads on its next run.
4. `scripts/checkpoint.sh <module> --tests <TestClass> --matrix <Class>` runs that test class only. Its matrix line is
   the "after".
5. `COMMIT POINT: test(<module>): <Class> cases <before>/<total> -> <after>/<total>`.
6. After each batch of five classes the module's whole test task runs once, and coverage is reported there.

`/add-tests` does the same for named classes with coverage before and after (`--coverage <Class>`), and
`/raise-coverage` starts from the ranked gap list of `CoverageGaps.java`.

Rules that hold for all three:

- Production code is not changed. Where a seam is missing, the agent proposes the smallest refactoring and stops.
- A test that shows a production bug stays, marked `@Disabled("BUG-<ticket>: <one line>")`, and is reported. That is
  the only use of `@Disabled`.
- No test that only checks "does not throw". No reflection into private state. No new test dependency without approval.
- Before the report: a mutation run with PIT where the build has it, where a score under about 60 percent means the
  tests assert too little. Without PIT, the manual version on two tests: flip a condition and confirm a test would
  fail.

### Integration tests: by flow, on what the machine already has

`scripts/it-env.sh <module>` prints what is there: test profiles, whether `TEST_DB_URL`, `TEST_DB_USER` and
`TEST_DB_PASSWORD` are set, whether the database host and the Pub/Sub emulator answer, which substitutes are on the
test classpath, existing base classes.

The agent never picks a substitute on its own. For every outside system a flow touches, G1 has one numbered question
with the options of `.github/INTEGRATION-TEST-POLICY.md`:

| System | First option | Otherwise |
|---|---|---|
| Relational database | The test database you point at | Stop. No embedded database: the tests prove the real dialect |
| Pub/Sub | The local emulator, which you start, with the `PubSubTestSupport` helper | A fake at the application's own interface |
| Cloud storage | An in-memory `Storage` | A fake at the application's own interface. Never the real bucket |
| HTTP downstream | WireMock in the JVM | A fake at the client interface |
| Security | `spring-security-test` | Never switched off |

The policy file has rows of the same kind for Kafka, caches and other cloud services.

Then:

- Connection values are yours. The agent reports which are set and writes no URL, user or password into any file.
- A shared database stays clean: every key a test creates carries a run id, a test rolls back or deletes only its own
  rows, and there is no `TRUNCATE`, no `DROP` and no schema change.
- One base class per module, `AbstractIntegrationTest`, written once from the template after your go, so the Spring
  context is built once. A flow that one layer proves uses the narrowest slice instead (`@WebMvcTest`, `@DataJpaTest`,
  `@JsonTest`, `@RestClientTest`).
- One `<Flow>IT` per flow, complete when six keys are tested or listed with a reason: `happy`, `validation`,
  `downstream`, `auth`, `replay`, `cleanup`.
- No container is started. A test that needs something a developer machine cannot have is tagged `ci-only` with the
  reason.

## 10. The other kinds of task in brief

**Upgrades** (`/upgrade-java`, `/upgrade-spring-boot`). Phase 0 is the baseline in one call: the build compiles, the
tests are counted, the recipe row is found, and `scripts/jdk-check.sh` lists what the target JDK removes. Phase 1 is
the build plumbing with a commit point of its own: wrapper, toolchain, plugin versions, annotation processors. Phase 2
is the recipe, dry run first, in a commit that holds nothing else. Phase 3 is the residue, one commit point per cause.
Phase 4 compares the tests with the baseline and runs the one full build of the task. A Spring Boot upgrade that
crosses a major version does the last minor version first.

**Migrations** (`/migrate`). An inventory as counts, a baseline, and the coverage of the affected packages. Packages
with business logic and thin coverage get characterisation tests first. Then the recipe, then the manual part by seam
(entry points, wiring, persistence, serialisation, cross-cutting), and at the end zero remaining references to the old
library.

**Logging** (`/fix-logs`, `/add-logs`). `LogAudit.java` lists every statement with its flags. With an export from the
log store, `LogVolume.java` adds measured volume and cost per source line. `/fix-logs` works in themes, each a commit
point, in this order: configuration levels, personal data and secrets, the recipe pass, levels, noise, message texts.
Each theme ends with `scripts/checkpoint.sh <scope> --lint --audit --tests <pattern>`. A reworded message is a new
line in the log store, so every rewording is listed in the report. `/add-logs` adds what the policy requires and what
is missing: one completion line per inbound boundary, outbound call summaries, business events, causes in catch blocks.

**Documentation** (`/document`). Discovery by search only, then reading within a budget: at most 8 files for a flow,
15 for a module. The chosen format is one section of `DOC-FORMATS.md`. Every document ends with its sources, what it
did not cover and what it could not verify.

**Planning and review** (`/plan`, `/review-upgrade-pr`). The planner changes no project file. Its plan names the agent
that continues, with the `/resume` line to type. The review is a checklist of seven points with PASS, FAIL or N/A and
one line of evidence each.

**Set-up and resume** (`/setup`, `/resume`). `scripts/setup-check.sh` checks the prerequisites, runs the core scripts
against this repository, detects the stack and writes `SETUP-REPORT.md`. An agent run stops while that report is
missing, failed, or older than a build file.

## 11. Compared with prompting a model directly

A plain prompt is the right tool for a question or a small edit. For a maintenance task it differs in eight ways.

| | A prompt in the chat | The pack |
|---|---|---|
| Facts about the build | Recalled, or read from raw build output. A version can be a guess | Printed by a script with file and line. A value nobody has read is a question |
| Mechanical change | Typed by the model, file by file, and it can differ from run to run | A recipe, the same in every file |
| What no recipe covers | Done, with nothing checking it | Done one cause at a time, with a check command after each |
| Proof | A sentence such as "the tests pass" | The result line of a command, recorded with the step |
| Rules such as "no commit" | Requests in the prompt | The same requests, and a guard outside the model |
| Decisions | Taken silently | Numbered questions; the answer is recorded with who gave it |
| A task longer than one chat | Paste the history | `/resume` from four small files, also on another model |
| What the model reads | Everything, and again on every turn | Summaries. Recipes and scripts use no model |

The procedure itself is also fixed. Two developers typing two different prompts get two different procedures. The
steps of a pack prompt are in the prompt file, so every run follows them, and a change to the procedure is a reviewed
change to a file.

What does not change: the model can still be wrong in the part it judges. The pack narrows that part, puts a check
behind it and a person in front of the commit.

## 12. Compared with OpenRewrite alone

![The same maintenance task, three ways](diagrams/three-approaches.svg)

OpenRewrite alone is the right tool when the change is mechanical and a recipe exists: a formatting rule, a renamed
API, a framework migration run across many repositories in a pipeline, with no model in the loop and the same result
everywhere. The pack does not compete with that. It calls the same recipes.

What a recipe run leaves open, and where the pack takes over:

| After or around the recipe | In the pack |
|---|---|
| Which recipe, and whether to run it at all | A row in `RECIPES.md`, the dry-run counts, your go |
| Errors after the recipe that are specific to this code | The residue, grouped by cause, one checked commit point per cause |
| Changes in behaviour that still compile, such as renamed properties or a different default | Listed as risks, from the `fix` lines and the agent's phases |
| A vulnerability whose fix is a decision: which BOM release, a parent bump or a constraint | The verdict table and the delta policy. The vendor's own vulnerability recipe needs a subscription |
| Tests for business logic, log quality, documentation | Not mechanical: the agents of sections 9 and 10 |
| Whether it worked | `checkpoint.sh` after every step |
| Who decided what | `decisions.md` |

A recipe also has to exist. For a change nobody has written a recipe for, OpenRewrite does nothing, and the pack falls
back on the model with the same checks.

For a first big Java or Spring Boot step, Microsoft's "GitHub Copilot modernization" plugin for IntelliJ is another
route: it also uses OpenRewrite underneath. Where it is available, `../README.md` suggests using it for that step and
the `upgrader` for what remains.

## 13. Efficiency: what is measured and what is not

### What the model has to read

Measured on 2026-12-26 on a copy of `examples/sample-app` (three modules, two tests), JDK 21, Gradle 8.14.2, offline,
with a running Gradle daemon. Each pair was run three times with the same sizes.

| What has to be known | Raw material | Script | Lines | Bytes | Smaller by |
|---|---|---|---|---|---|
| Coverage of a module | the JaCoCo XML report | `CoverageGaps.java all 70 10` | one line of 19,900 bytes to 6 | 19,900 to 677 | 29 times |
| A test run that passes | the Gradle output | `test-summary.sh order-service` | 23 to 1 | 1,023 to 77 | 13 times |
| A test run with one failure | the Gradle output | `test-summary.sh order-service` | 39 to 3 | 1,607 to 246 | 6.5 times |
| Where a library version comes from | the dependency tree of one module | `dep-path.sh org.yaml:snakeyaml` | 102 to 16 | 6,293 to 1,264 | 5.0 times |
| Scanner findings for one module | the report and the dependency tree | `cve-flow.sh xray-sample.json --module order-service` | 254 to 21 | 9,851 to 2,997 | 3.3 times |
| One compile error | the Gradle output | `compile-errors.sh order-service` | 30 to 7 | 1,230 to 368 | 3.3 times |
| The build facts at the start | six build files | `preflight.sh order-service` | 72 to 25 | 3,159 to 1,470 | 2.1 times |

![What the model has to read](diagrams/raw-vs-summary.svg)

Read these with their limits:

- The sample is small, so the raw side is small. On a real service the raw side grows and most script outputs are
  capped, but that has not been measured.
- Against Gradle's own targeted report (`dependencyInsight`, 1,478 bytes) `dep-path.sh` is only 1.2 times smaller.
  What it adds there is content: the line of the version catalog and what manages the version.
- A summary can lose something. The compile summary gives file, line and "cannot find symbol" without the symbol's
  name. The failing-test line gives the assertion message without the line number.
- The sizes are bytes. No token count was taken, because plugin 1.9.1 shows none.

### Time

| Command | Seconds | Note |
|---|---|---|
| `preflight.sh order-service` | 0.01 | Reads files only |
| `checkpoint.sh order-service` | 2.2 | After deleting the module's build folder: compile and test |
| the same, nothing changed | 1.1 | Two Gradle calls that find everything up to date |
| `cve-flow.sh xray-sample.json --module order-service` | 3.4, then 2.1 | The first run in a fresh copy compiles the three Java tools. No repository request in either: all answers were on disk |
| `hooks-selftest.sh` | 6.5 | 201 PASS lines |
| `setup-check.sh --quick` | 14 | Includes the hook self-test |
| `LogAudit.java`, `TestMatrix.java` | 0.5 each | No build tool |

No pair in the table above shows a time saving. Where a script starts the build tool it is the same call as the raw
command, within a tenth of a second. The saving is in what is read, not in how long the build takes.

### The instructions a run carries

Counted with `wc -w` on the files as shipped:

| Part | Words |
|---|---|
| Always-on file | 462 |
| Protocol, read once | 1,531 |
| One agent | 785 to 1,329 |
| One prompt | 73 to 875 |
| These four together, per prompt | 2,851 (`/plan`) to 4,008 (`/fix-cves`) |
| A policy, where the task reads one | 617 (logging), 973 (integration tests), or the last two sections of the test catalogue, 294 |
| A path instruction file, when a matching file is touched | 168 to 310 each |

The seven agent files together are 47,471 characters. At commit `5623c55` they were 73,231: the difference is the
rules that moved into the protocol and the tables that moved into `RECIPES.md` and `DOC-FORMATS.md`, where one row is
read instead of the whole table on every call.

### Not measured

- Tokens, or cost, per task. From plugin 1.11.0 the chat shows a usage figure per turn, which is the way to get it.
- The time a whole task takes with and without the pack.
- Anything on Windows, on Maven, or on a build of realistic size.
- A first vulnerability triage on a machine with an empty cache, which needs the artifact repository.
- The figures quoted in `OVERVIEW.md` for a logging clean-up and a controller test run come from trial runs on the
  sample project whose raw output was not kept.

To measure on your own project, compare the two sides directly, for example:

```
bash -c "./gradlew --offline :<module>:dependencies --configuration runtimeClasspath | wc -c; bash scripts/dep-path.sh <group:artifact> <module> | wc -c"
```

## 14. How to change the pack

### Where a change goes

![Changing the pack](diagrams/where-to-change.svg)

| You want to | Change | Then check |
|---|---|---|
| Add a fact or a command every task needs | `.github/copilot-instructions.md`. It is sent with every request, so it stays under 60 lines | Ask the chat which commands it was given (`../TESTING.md`, stage 1) |
| Set a boundary or a habit for your team | A list line in `.github/AGENT-RULES.md`: `- path:`, `- command:`, `- never:`, `- always:`, `- cve-delta:`, `- gates:` | `bash scripts/setup-check.sh` (row "team rules readable"); `bash scripts/preflight.sh` prints the active lines |
| Change how all agents work | `.github/AGENT-PROTOCOL.md` | One prompt per agent on the sample project |
| Change the steps of one task | Its prompt file. Rules that several prompts of an agent share are in the agent file | Run the prompt on `examples/sample-app` |
| Add a command | A new `.github/prompts/<name>.prompt.md`, an entry in `../PROMPTS.md` and in the prompt list of `../TESTING.md` | Type `/` in the chat; `bash scripts/plugin-probe.sh names` lists its arguments |
| Add optional help with a question | First step C7 of `WINDOWS-CHECKLIST.md`: are all four answers yes for your plugin version? Then a folder in `.github/skills/` with a `SKILL.md`: `name` as the folder and `description` in the header, then the steps and a fixed line at the start of the answer. No stop, rule or check: the model decides whether it loads a skill | Ask one question that fits and one that does not, each in a new chat; that line shows whether the skill was used |
| Add a rule for one kind of file | A new `.github/instructions/<name>.instructions.md` with an `applyTo` glob | `bash scripts/plugin-probe.sh start` shows what your plugin version does with `applyTo` |
| Have the guard deny something | For your repository: a `- path:` or `- command:` line. For the pack: a `rule` line in `guard.sh` and a case in `scripts/hooks-selftest.sh` | `bash scripts/hooks-selftest.sh` must end with `HOOK SELFTEST: all PASS` |
| Make a mechanical change repeatable | A bundle in `rewrite.yml` and a row in `.github/RECIPES.md` | `scripts/rewrite.sh <bundle> <artifact>`, dry run, on the sample project |
| Add a documentation format | A `## <Format>` section in `.github/DOC-FORMATS.md` | `/document <subject> \| <format>` |
| Add or change a test case key | `.github/TEST-CASES.md` and `scripts/TestMatrix.java` (see below) | `java scripts/TestMatrix.java <module> <Class>`: the key shows in the rows and in the legend |
| Add a fact or a check | A script in `scripts/`, its line in `../README.md` and in `../PROMPTS.md` | Run it on the sample project, then `bash scripts/setup-check.sh` |

### A prompt file

```
---
description: "One sentence shown in the list after /"
agent: test-engineer
argument-hint: "module | target"
---
Write tests in module `${input:module}` for `${input:target:all}`.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task <slug>-${input:module}`.
2. ...
3. **G1**: ... WAIT.
```

- An argument is `${input:name}` or `${input:name:default}`. Arguments are typed separated by `|`.
- The first step is the preflight call with a task slug, so the run has a working folder.
- Steps name the exact command, and say `WAIT` where the agent stops.
- Keep what is specific to this task in the prompt, and what the agent's prompts share in the agent file.

### An agent file

- The front matter has `name` and `description` only. A `tools:` line was removed after a test in which it left the
  planner without tools and the planner guessed a Java version. The JetBrains plugin accepts one model name in
  `model:` and reports a "chat mode not found" error on `handoffs:` in version 1.9.1.
- Keep the opening section "First, every run" identical in all agents.
- Put tables into a lookup file that is searched with `grep`, not into the agent.
- An agent body has a limit of 30,000 characters. The largest one is 8,636.

### A team rule

`- path:` and `- command:` lines are read by the guard and by the agent. `- never:` and `- always:` lines are read by
the agent only: a `never` is a boundary it is asked to keep, an `always` becomes a constraint in `facts.md` and a step
or a check in every plan. Only list lines outside the `<!-- -->` comments count; the rest of the file is explanation
for people. Keep the list short, because every active line is printed at the start of every run.

### A guard rule

A built-in rule is one line in `guard.sh`: `rule '<label>' "<extended regular expression>"`. Add at least one case
that must be denied and one that must pass to `scripts/hooks-selftest.sh`. The self-test also fails when a rule has
denied nothing, so a rule without a case is noticed. Keep to patterns that work without `grep -P`, which the `grep` of
macOS does not have.

### A test case key

A key for a parameter type needs three things: a row in section 1 of `.github/TEST-CASES.md` with what the test feeds,
the key in `casesFor` of `TestMatrix.java` for that type, and a line in its `mentions` method that says how a test is
recognised as covering it. The legend text comes from the built-in list of the tool; a two-column row
``| `key` | meaning |`` in the catalogue replaces it. The tool computes the parameter keys, `happy`, and `exception`
for a method that throws. The four other behaviour keys of the catalogue (`idempotent`, `state`, `collaborator`,
`concurrency`) are not in the matrix. The agent finds such cases when it lists the behaviours of a class, and they are
not part of the before and after counts.

### A script

- Start with `#!/usr/bin/env bash` and a header comment that gives the usage and the output. The agents are told to
  run it as `bash scripts/<name>.sh`.
- `source scripts/lib.sh` and call `detect_build_tool` for anything that starts the build: it sets `BUILD`, `BW`,
  `OFFLINE` and `BUILD_DIR`, and it is what keeps a script offline by default and working on Maven. The same file has
  the helpers for a build that failed: `build_cause` prints the lines that name the cause, `online_cmd` the one online
  run, and `crlf_advice` recognises a start script with Windows line endings.
- Keep to bash 3.2 and to tools that behave the same on macOS and in Git Bash. Remove carriage returns from lines read
  out of project files.
- Print a fixed first word per line and a one-line result last. Use the exit status for the same result. Say
  `not found`, `SKIPPED` or `UNRESOLVED` instead of printing nothing.
- Cap the output, and write anything long to a file under the build folder for other tools to read.
- A Java tool is one file without dependencies that runs with `java scripts/<Name>.java`.

### Testing a change

1. `bash scripts/hooks-selftest.sh`, when the guard or `hooks.json` changed.
2. Copy the change into the sample project (next heading) and run `bash scripts/setup-check.sh` there. It ends with
   `== PASS ...` or `== PASS WITH WARNINGS ...` and writes `SETUP-REPORT.md`.
3. Run the scripts the change touches on the sample project and compare their output with the lines in
   `../TESTING.md`, stage 2.
4. Run the prompts the change touches in the IDE, on the sample project (`../TESTING.md`, stage 3), and watch five
   things: the first call is the preflight, the agent stops at G1 and at G2, it runs no git write and no download,
   every fact has a source, and each commit point is one checkpoint call.
5. After a plugin update: `bash scripts/hook-verdict.sh` and `bash scripts/plugin-probe.sh`.

### Keeping the sample project in step

`examples/sample-app/` carries its own copy of the pack. After a change, from the repository root:

```
rsync -rcpt --delete .github/ examples/sample-app/.github/
rsync -rcpt --delete scripts/ examples/sample-app/scripts/
cp -p rewrite.yml PROMPTS.md examples/sample-app/
```

`diff -rq .github examples/sample-app/.github` and the same for `scripts` then print nothing.

### Updating an application repository

Copy `.github/`, `scripts/` and `rewrite.yml` over the installed copy and run `scripts/setup-check.sh`. Keep the
files your team edited: `AGENT-RULES.md`, the three policies, the stack block of `copilot-instructions.md` and
`rewrite.yml`. Delete what an older version left behind. `../README.md`, "Updating a repository that already has the
pack", lists both.

## 15. Limits and open points

- **Tested on macOS with Gradle and on the sample project.** Windows with Git Bash, a real service and the IDE are the
  subject of `WINDOWS-CHECKLIST.md`. The scripts detect Maven, but no script has been run on a real Maven build yet. The
  Maven side of the dependency scripts has only been run against a stand-in that prints Maven's output format.
- **Plugin versions.** In the IntelliJ plugin, prompt files, skills and hooks are previews before 1.10.0. What a version does
  with `${input:...}`, with the `agent:` line of a prompt and with `applyTo` is not documented for every version;
  `scripts/plugin-probe.sh` shows it. Where the agent line has no effect, pick the agent before typing the command.
- **The guard depends on the client.** Section 5.
- **Many rules are instructions.** Section 5, the table of what a program checks.
- **Approximate tools.** `TestMatrix.java` and `LogAudit.java` match text. "covered" means that a test which calls the
  method also mentions the case.
- **OpenRewrite needs the whole build to resolve**, and its newer releases need a repository that your mirror has to
  proxy.
- **Integration tests need your environment.** Nothing is started for you.
- **Offline first.** A version that is not in the local cache stops a step until you start the one online run.
- **No session-start hook.** The plugin's own agent fires four hook events. The setup gate and the final report are
  therefore steps of the prompt, not hooks.
- **No cost figure yet.** Section 13.

## 16. Quick reference

### Commands you run yourself

| Purpose | Command |
|---|---|
| Check the pack against this repository | `bash scripts/setup-check.sh` (add `--quick` to skip the test run and the OpenRewrite dry run) |
| See what an agent sees at the start | `bash scripts/preflight.sh <module>` |
| See what a commit point checks | `bash scripts/checkpoint.sh <module>` |
| Test the guard's decisions | `bash scripts/hooks-selftest.sh` |
| Test what the IDE does with a denial | `bash scripts/hook-verdict.sh start`, three chat lines, `bash scripts/hook-verdict.sh` |
| Test prompt arguments, the agent line, `applyTo` | `bash scripts/plugin-probe.sh start`, four chat lines, `bash scripts/plugin-probe.sh stop` |
| One run with network access | `bash -c "BUILD_OFFLINE= scripts/<name>.sh <the same arguments>"` |
| Continue a task | `/resume .agent-work/<folder>` in a new chat |

### Lines to look for

| Line | Meaning |
|---|---|
| `SETUP: PASS`, `PASS WITH WARNINGS`, `MISSING`, `STALE`, `FAIL` | The state of the setup report; the last three stop a new task |
| `STOP: ...` | The run ends here, and the line says what to do |
| `CHECK <name>: ...` | The result of one check at a commit point |
| `CHECKPOINT: PASS` or `CHECKPOINT: FAIL (<names>)` | The verdict of a commit point |
| `COMMIT POINT: <message>` | The agent has stopped. Review and commit |
| `HOOK SELFTEST: all PASS` | The guard decides every known case correctly |
| `HOOK IN IDE: PASS` | This plugin version obeys a denied command |
| `policy outcome: apply N, ask N, separate-task N` | What the delta policy made of a scanner report |
| `DEPTREE ... INCOMPLETE` or `UNRESOLVED` | The dependency tree is not whole. The cause is under the line |
| `cannot be judged`, `UNKNOWN`, `CANNOT TELL`, `NO REPORT` | The build could not answer. This is neither "fixed" nor "not found" |

### Glossary

- **Agent**: a Copilot persona defined in a Markdown file, selected per chat, that does one kind of task.
- **Prompt**: a Markdown file started by typing `/name`. It carries the arguments and the steps.
- **Protocol**: the file every agent reads first: facts, work files, gates, questions, what never happens.
- **Gate**: a point where the agent stops for you: facts and questions, plan, each commit point, report.
- **Commit point**: the agent names a commit message and stops; you review and commit.
- **Working folder**: `.agent-work/<date>-<task>/` with `facts.md`, `decisions.md`, `plan.md`, `issues.md`.
- **Hook**: a script the client runs around tool calls. The guard is the one that runs before a call.
- **Recipe**: an OpenRewrite transformation. A bundle is a named list of recipes in `rewrite.yml`.
- **Residue**: what does not compile or pass after a recipe has run.
- **BOM**: a published list of library versions that belong together. A build that imports one takes its versions
  from it.
- **Delta policy**: the team's rule for how big a version step a vulnerability fix may take without a question.
