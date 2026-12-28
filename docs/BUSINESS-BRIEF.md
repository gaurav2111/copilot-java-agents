# Java maintenance agents: a brief for decision makers

What the pack is, what it changes for a development team, how it compares with the alternatives, what has been
measured, how control is kept, what it costs and where its limits are. No code knowledge is needed. The companion for
engineers is `TECHNICAL-GUIDE.md` in this folder; the steps for a first trial on a Windows laptop are in
`WINDOWS-CHECKLIST.md`.

## 1. The short version

Every Java application needs the same upkeep: a newer Java and framework version every few years, reported
vulnerabilities closed, missing tests written, logging kept useful and affordable, documentation kept true. The work is
necessary and repetitive, it ships no feature, and so it waits until it is urgent.

The pack turns that upkeep into a guided procedure inside the developer's IDE, on top of the GitHub Copilot the team
already uses:

1. The developer types one line in Copilot Chat, for example "fix the high-severity findings of this scanner report in
   this module".
2. Small programs read the real project and report the facts: versions, dependencies, tests, findings.
3. The assistant asks what the project cannot answer, then shows a plan and waits for approval.
4. A refactoring tool makes the mechanical changes. The language model does only the part that needs judgement.
5. A command checks every step, and the developer reviews and commits it.

Three properties follow from that, and they are the reason the pack exists:

- **Nothing is guessed.** A version number comes from a tool that read the project, with the file and line it was
  found in. A test result comes from the test run itself.
- **"Done" means checked.** A step is closed by the output of a command, not by a sentence in the chat.
- **The developer stays in charge.** The assistant does not commit, push, download or install. A guard outside the
  language model denies those actions, and a short test shows whether the installed Copilot version obeys the guard.

![One task from start to finish](diagrams/at-a-glance.svg)

## 2. What the pack is

It is not a product to buy and not a service to run. It is a folder of text files and small scripts that is copied into
a code repository:

| Part | How many | What it does |
|---|---|---|
| Agents | 7 | One specialist per kind of work: planning, upgrades, security fixes, migrations, tests, logging, documentation |
| Commands | 17 | The one-line starts a developer types, such as `/fix-cves` or `/unit-tests` |
| Tools | 22 | Small programs that read build output, reports and source code and print a short summary |
| Guard | 1 | A check that runs before every action of the assistant and denies the forbidden ones |
| Recipe bundles | 8 | Ready-made sets of automatic code changes for OpenRewrite, an open-source refactoring tool |
| Shared rules | 1 protocol, 1 team rules file, 3 policies | How every agent works, and what your team allows |

Everything the pack adds runs on the developer's machine, in the IDE the team already has. There is no server to
operate and no new account to create.

## 3. What it covers today

| Kind of work | The developer types | What comes out |
|---|---|---|
| Plan a change before touching anything | `/plan` | Facts with their sources, the open questions, a numbered plan with risks. No code or build file is changed |
| Java version upgrade | `/upgrade-java` | The build prepared first, the mechanical part by recipe, the rest fixed one cause at a time, tests compared with the state before |
| Spring Boot upgrade | `/upgrade-spring-boot` | The last minor version first, then the major one; renamed settings shown before they are applied; security and persistence changes listed as risks |
| Library and API migrations | `/migrate` | For example JUnit 4 to 5 or `javax` to `jakarta`: an inventory first, the recipe, then the rest by hand until no old reference is left |
| Vulnerabilities from a scanner report | `/fix-cves` | A verdict for every finding, the smallest fix the team's policy allows, and proof that the build now uses the fixed version |
| Security findings in the code itself | `/fix-sast` | The fix at the place of the finding, each with a test that fails on the old code |
| Unit tests | `/unit-tests`, `/add-tests` | Tests in the style the module already uses, checked against a catalogue of input and behaviour cases |
| Integration tests | `/integration-tests`, `/add-integration-test` | Tests against the team's own test database and local emulators. No container is started |
| Test coverage | `/raise-coverage` | The classes with real logic and the least coverage first, one class at a time, coverage before and after |
| Logging | `/fix-logs`, `/add-logs` | Noise removed, personal data taken out of log lines, levels corrected, missing lines added; counts before and after, and the cost when an export from the log store is supplied |
| Documentation | `/document` | A sequence diagram, a flowchart, a module README, an API reference, a runbook or one of five more formats, with the files each statement came from |
| Review before a pull request | `/review-upgrade-pr` | A checklist of seven points, each passed, failed or not applicable, with one line of evidence. Nothing is changed |
| Setting up and continuing | `/setup`, `/resume` | A check of the pack against this repository; a long task continued later, in a new chat |

## 4. Why not simply ask the chat assistant?

A developer can already type "upgrade this module to Java 21" into a chat window. The answer comes fast. For
maintenance work it has six weaknesses:

- **It can guess.** A language model that has not read the project answers from what is usual. In an early test of
  this pack one agent ran without access to its tools because of a configuration line, and it stated a Java version it
  had not read. The line is gone. The rules now say that a fact comes from the project, from a tool or from the
  developer, and that a value nobody has read becomes a question.
- **It reports success without proof.** "The tests pass" is a sentence. In the pack, the result line of the test
  command is recorded next to the step.
- **Its rules are requests.** "Do not commit" in a prompt is something the model usually follows. In the pack the same
  rule is also a check outside the model.
- **It reads everything, every time.** A dependency report or a scanner export can run to thousands of lines, and a
  chat sends its whole history again with every turn. Copilot is billed by usage, so that reading is the cost.
- **It forgets.** A long task in a plain chat is continued by pasting the history. The pack continues from four small
  files that hold the facts, the decisions, the plan and the open issues.
- **It depends on who asks.** Two developers type two different prompts and get two different procedures. The pack's
  commands carry the procedure, so the tenth run follows the same steps as the first.

## 5. Why not only an automatic refactoring tool?

OpenRewrite applies a known change, such as renaming a package or replacing an old API, in every file and every
repository in exactly the same way, and it involves no language model. For mechanical changes nothing is better, and
the pack uses it for exactly that.

What a recipe cannot do is the rest of the task:

- decide what this project needs: which of several possible fixes for a vulnerability, which version is safe to move
  to;
- repair what is left over after the recipe has run: the compile errors and failing tests that are specific to this
  code;
- write tests for business logic, judge which log lines are noise, describe a flow in words;
- check the result, ask a person where a decision is needed, and keep a record.

A recipe also has to exist. For a change nobody has written a recipe for, the tool does nothing.

The pack is therefore not an alternative to OpenRewrite. It runs OpenRewrite for the mechanical part, uses the language
model for the judgement, and puts checks and a person around both.

![The same maintenance task, three ways](diagrams/three-approaches.svg)

## 6. How two kinds of work are handled

**Vulnerabilities.** The developer names the scanner's report. One tool run turns it into a table with one row per
affected library: the version the application really uses today, who decides that version (the framework's version
list, the project's own version file, or another library that brings it in), the nearest version that fixes the
finding, and how big that step is. The team's rule then decides what happens with each row. With the rule as shipped, a
small step is planned, a medium step is put to the developer as a question, and a large step is written down as an
upgrade task of its own and is not done here. Each change is one edit in the build files, followed by a check that
passes only when every part of the application that contains the library now uses the fixed version. Where the build
cannot give the whole picture, for example because a library was never downloaded to this machine, the check fails.
Without a passing check a finding is not called fixed. At the end the next scanner report is compared with the first
one: what is closed, what is still open, what is new.

**Tests.** For unit tests a tool lists every public method of a class with the kinds of input that apply to it. For a
text value these are, among others, missing, empty, blank, very long and special characters; for a number zero,
negative and the limits. The tool also shows which of them the existing tests already mention. The agent writes the
missing ones in the style of a test the module already has, runs only that test class and reports the cases before and
after. A case that does not apply is listed with its reason. For integration tests the agent first looks at what the
machine offers, then asks for each outside system which stand-in to use: the team's test database, a local emulator or
a fake. It starts no container and writes no address or password into a file. Each flow is tested in six situations:
the normal case, invalid input, a failing outside system, a caller without permission, the same request twice, and
nothing left behind afterwards. In both kinds of test the agent does not change application code to make a test pass.
A test that shows a real bug stays, switched off and labelled with the bug, and is reported.

## 7. What has been measured

Measured on 2026-12-26 on the sample project that ships with the pack (three modules, two tests), on one developer
machine. The figures compare what the language model would have to read without a tool with what the tool prints. They
are sizes in bytes. No token count was taken: the plugin version at hand shows none.

| What has to be known | Raw material | Printed by the tool | Smaller by |
|---|---|---|---|
| Test coverage of a module | the coverage report, 19,900 bytes | 6 lines, 677 bytes | 29 times |
| Result of a test run that passes | 23 lines of build output, 1,023 bytes | 1 line, 77 bytes | 13 times |
| Result of a test run with one failure | 39 lines of build output, 1,607 bytes | 3 lines, 246 bytes | 6.5 times |
| Where a library version comes from | the dependency tree of one module, 102 lines, 6,293 bytes | 16 lines, 1,264 bytes | 5.0 times |
| Scanner findings for one module | the report and the dependency tree, 254 lines, 9,851 bytes | 21 lines, 2,997 bytes | 3.3 times |
| One compile error | 30 lines of build output, 1,230 bytes | 7 lines, 368 bytes | 3.3 times |
| The build facts at the start of a task | six build files, 72 lines, 3,159 bytes | 25 lines, 1,470 bytes | 2.1 times |

![What the model has to read](diagrams/raw-vs-summary.svg)

What else was measured on the same day:

- **The start of a task** is one tool call of about a hundredth of a second. It replaces reading six build files, and
  each of the 17 facts it printed names the file and line it came from.
- **The check at a commit point** is one call: 2.2 seconds to compile and test the sample module from scratch, 1.1
  seconds when nothing had changed.
- **The vulnerability table** for the sample report took 3.4 seconds in a fresh copy of the project and 2.1 seconds
  when repeated. Neither run asked the artifact repository anything: every answer came from the copy an earlier run
  had left on the machine. A first run on a new machine needs the repository and was not timed.
- **The guard** is replayed against 190 known actions, 129 that must be denied and 61 that must pass, in about 6.5
  seconds. One decision takes about 12 thousandths of a second for a command and 4 for a file read.
- **The instructions an agent carries** in one task are 2,851 to 4,008 words, depending on the command: the always-on
  file, the shared protocol, one agent and one command file. The seven agent files together shrank from 73,231 to
  47,471 characters when the rules they share moved into the protocol and their lookup tables into files of their own.

How to read these figures:

- They are small because the sample project is small. On a real service the raw side grows, while most tool outputs
  are capped. How far the gap widens on your code has not been measured.
- The tools do not make a build faster. Where a tool starts the build, it is the same build call a developer would
  run. What shrinks is the reading, and with usage-based billing the reading is the cost.
- Not measured so far: the time a whole task takes with and without the pack, the usage a task consumes, and anything
  on Windows, on Maven or on a large code base. Section 11 proposes a first trial that produces those figures.
- Other documents of the pack quote results of earlier trial runs on the sample project, such as a logging clean-up
  that went from nine statements to six. Their raw output was not kept, so read them as illustrations.

## 8. How control is kept

| Concern | What the pack does |
|---|---|
| Who changes the shared code | Only the developer. The agent stops at every commit point, proposes a commit message and waits. It does not commit, push or merge |
| What if the assistant tries anyway | A guard runs before each of its actions and denies commands that change the repository history, downloads, installs, publishing and deployment, and any path or command the team lists. One test in the IDE shows whether the installed Copilot version obeys the denial |
| What is decided silently | Nothing. Every open point is asked as a numbered question, and the answer is recorded with who gave it |
| What can be checked afterwards | Four files per task: the facts with their sources, the decisions, the plan with the result of every check, and the issues that were found but left out of scope. A log lists every action the guard saw and every one it denied. That log is a working record in the build folder, not a sealed audit trail |
| Software from outside | The assistant installs nothing and downloads nothing. Builds run without network access by default; when one run needs it, the developer starts that run |
| Team policy | One file holds the team's own rules: protected folders, forbidden commands, and how large a version step may be applied without asking |

## 9. What it costs

- **Licences.** The pack itself is a set of files. It runs on the GitHub Copilot seats the team already has. It was
  developed and tested with the Copilot plugin for IntelliJ; Copilot in VS Code reads the same files.
- **Usage.** Since 1 June 2026 all Copilot plans are billed by usage. The design of the pack answers that directly:
  tools and recipes use no language model, and the model reads short summaries instead of raw output.
- **OpenRewrite.** The core, the build plugins and the dependency recipes are under the Apache 2.0 licence. The recipes
  for Java, Spring and test migrations are under a source-available licence that allows a company to run them on its
  own private code; that deserves one check with the legal team. The vendor's security recipes need a paid
  subscription. One of the eight bundles uses them and is deleted where there is no subscription; the security agent
  then does that part by hand. Since August 2026 new OpenRewrite releases are published in the vendor's own repository
  and no longer on Maven Central, so the team that runs the artifact mirror has one repository to add. Until then the
  pack uses the last versions that are on Maven Central.
- **Setup.** A copy of two folders and one file into a repository, and one check script. Plan about an hour for the
  checks of the scripts and of the plugin, and an hour to an hour and a half for one short run of every agent. These
  are planned times from the checklist, not measured ones.

## 10. Limits

- Two of the Copilot features the pack relies on, command files and the guard, are previews in the IntelliJ plugin before
  version 1.10.0 and generally available from it. A managed Copilot account gets preview features only when an
  administrator has switched them on.
- Whether a given plugin version obeys the guard's denial has to be tested once per version. The pack ships that test.
  Where a denial is not obeyed, the plugin's own approval settings are the gate and the guard is the record.
- The guard is a net for an agent's mistakes, not a sandbox. It judges the command it is shown; a command inside a
  script file is not seen.
- Many rules are instructions to the language model: stop at a gate, ask instead of deciding, keep to the task. A model
  usually follows them, and the commit points are there so that a person sees it when one is missed.
- The scripts need `bash`. On Windows that is the one that comes with Git for Windows.
- Everything so far was run on macOS with Gradle and on the sample project. Windows, Maven and a real service are what
  the first trial is for.
- The tools that analyse log statements and test cases work on text patterns, not on a compiler. Their output is a
  hint that the agent confirms by reading the code.
- Integration tests run against services the team already has. The agent starts no database and no container.
- A change written by a language model is still a change that needs review. The pack makes the review smaller and
  better informed. It does not replace it.

## 11. How to start

1. Pick one repository and one developer. Copy the pack in on a separate branch and run the setup check.
2. Run the checklist in `WINDOWS-CHECKLIST.md`: about an hour for the scripts and the plugin, then an hour to an hour
   and a half for a short run of every agent. It ends in a filled result sheet.
3. Do one real task end to end, for example the high-severity findings of the latest scanner report for one module.
4. Note three figures for that task and for the same kind of task done the usual way: the time spent, the usage shown
   by Copilot, and how many review comments the change received.
5. Decide on the next repositories with those figures in hand.

## 12. Questions people ask

**Does it change code without a person looking?** No. Every change stops at a commit point. The developer reads the
difference and commits, or does not.

**Does our code go anywhere new?** The pack adds no service. Copilot Chat works as it did before, under the agreement
the organisation already has. The scripts run on the developer's machine. One of them looks up library versions for
vulnerability fixes in an artifact repository: the team's own mirror when its address is configured, the public Maven
Central when it is not. It asks for the published descriptions of libraries and sends nothing of the project's code.

**Does it replace developers?** No. It takes over the reading, the mechanical edits and the bookkeeping. The questions
it asks, the plan it shows and the commits it waits for are the developer's work.

**What if it is wrong?** A wrong step fails its check command, and the failure is shown as printed. The step stays
open until the developer decides what to do.

**Why so many small scripts?** Each one answers one question about the project exactly and in a few lines: what
failed, which version is in use, which tests are missing. A script gives the same answer every time, costs no usage and
cannot make a value up.

**Which languages and build tools?** Java, with Gradle as the default (Groovy and Kotlin build files). The scripts
also detect Maven; that path has not been run on a real Maven build yet.

**Can we change its rules?** Yes. The team's rules are one file that the agents read and never edit. The technical
guide has a section on changing every other part, with the test to run after each kind of change.

**What happens when Copilot changes?** The files follow GitHub's published formats for instructions, agents, commands
and hooks. Three small tests that ship with the pack show what a new plugin version does with them.
