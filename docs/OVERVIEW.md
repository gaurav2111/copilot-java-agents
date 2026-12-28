# Java maintenance agents for GitHub Copilot: what the pack is, how it works, and why it beats the two-file approach

This page is written to be pasted into a wiki. The diagrams are in `docs/diagrams/*.svg`; attach them to the page and
insert each where its name appears. Everything here describes the repository at `github.com/gaurav2111/copilot-java-agents`.

---

## 1. In one paragraph

The pack is a set of small files under `.github/` plus a folder of scripts. Copilot Chat in IntelliJ loads the files;
the agents run the scripts. Together they turn Java maintenance tasks (Java and Spring Boot upgrades, CVE fixes, test
writing, logging cleanup, migrations, documentation) into a repeatable procedure: the agent reads the real build files,
runs tools that produce facts, asks you the questions the repository cannot answer, applies mechanical changes with
OpenRewrite recipes, fixes by hand only what the recipe left behind, verifies with a command after every step, and
stops at every commit point so that you commit. A hook denies the things an agent must never do; where the Copilot
client obeys the denial, the most important rules are checked by a program instead of being requested in a prompt
(`scripts/hook-verdict.sh` shows whether yours does).

*Diagram: pack-anatomy.svg*

---

## 2. The pieces, and what each one is for

### 2.1 Agents (`.github/agents/*.agent.md`)

An agent file is the persona Copilot runs when you pick it in the agent dropdown or when a prompt selects it. It holds
the phases and the strategy of one kind of job and nothing else: the planner reads and plans, the upgrader does Java
and Spring Boot upgrades, the security-fixer triages and fixes CVEs and SAST findings, the migrator does framework
migrations, the test-engineer writes unit and integration tests, the docs-writer produces documentation and diagrams,
the log-engineer adds and cleans up logging. Each is around 60 to 70 lines, because everything the agents share lives in
the protocol file, and everything task-specific lives in a prompt.

### 2.2 Prompts (`.github/prompts/*.prompt.md`)

A prompt is what you type: `/fix-cves xray-report.json | order-service | HIGH`. It names the agent, defines the
arguments, lists the steps in order and says where the agent must stop and wait. Seventeen prompts cover setup, planning,
upgrades, migrations, CVEs, SAST, unit tests, complete unit test matrices, integration tests, coverage, logging, docs,
review and resume. The full list with the exact line to type and the commands each one runs is in `PROMPTS.md`.

### 2.3 Instructions (`.github/copilot-instructions.md` and `.github/instructions/*.instructions.md`)

`copilot-instructions.md` is always loaded: about thirty lines with the stack facts, the script commands and a pointer to the
protocol. The five instruction files are loaded only when the agent touches a matching file (`applyTo`): Java
conventions for `src/main/java`, test conventions for `src/test`, build conventions for Gradle and Maven files,
documentation conventions, logging conventions. That is how a rule about tests costs nothing while the agent edits a
build file.

### 2.4 The protocol (`.github/AGENT-PROTOCOL.md`)

Read by every agent at the start of every run. It says where facts may come from (the repository, the scripts, you;
never memory), defines the gates (G0 read, G1 facts and questions, G2 plan, G3 commit points, G4 report), fixes the
question format (numbered options, one keystroke to answer), lists what an agent never does, states that verification
is a command and not a sentence, and describes how a task resumes in a new chat or on another model. Said once, in one
file, instead of three times in two.

### 2.5 Team rules and policies (`AGENT-RULES.md`, `LOGGING-POLICY.md`, `TEST-CASES.md`, `INTEGRATION-TEST-POLICY.md`)

Files the team owns and the agents only read. `AGENT-RULES.md` holds hard boundaries (paths and commands the hook
denies), standing instructions, and the upgrade-delta policy for CVE fixes (`patch=apply, minor=ask,
major=separate-task`). The logging policy defines what each level means and what must never be logged. The test case
catalogue defines what "complete" means for a unit test. The integration test policy defines, per external system, the
options the agent may offer and the connection values you provide. Changing a team rule never means editing an agent.

### 2.6 Hooks (`.github/hooks/hooks.json` and `guard.sh`)

A hook is a script the platform runs around the agent's tool calls. Ours runs before every call and denies anything
that matches: git commands that change the repository (add, commit, push, rebase, and the rest; reading commands and
`git fetch` pass), downloads and installs, publish and deploy commands, recursive deletes of the project or outside it, and
every path or command rule from `AGENT-RULES.md`. A denial is one JSON object on
standard output with `permissionDecision` set to `deny` and the reason; an allowed call gets no output. Where the client
obeys the denial, the agent is told the reason and reports it, and "please never commit" becomes "cannot commit".
`scripts/hook-verdict.sh` tests that in the IDE, for a terminal command and for a file edit.

### 2.7 Scripts (`scripts/`) and recipes (`rewrite.yml`)

Twenty-two tools, bash and single-file Java, nothing to install. Two of them bundle the others into one call:
`preflight.sh` at the start of a run (setup verdict, unfinished tasks, team rules, build facts, working folder) and
`checkpoint.sh` at every commit point (compile, tests and the checks the task asks for). The tools do three jobs. **Facts**: compile errors only,
test counts only, the dependency tree to a file, who pulls an artifact and which BOM manages it, which CVE is already
fixed in the build, which tests exist and which cases they cover, how many log lines at which level and what they cost,
whether the test database and the emulator answer. **Mechanical change**: `rewrite.sh` runs OpenRewrite recipe
bundles (Java 21, Spring Boot 3, test stack, security hygiene, dependency bump, cleanup, logging hygiene) as a dry run
first, then applies them inside one module. **Verification**: the same tools again after each step, compared with the
baseline. The model reads only their summary lines.

### 2.8 The working folder (`.agent-work/<date>-<task>/`)

Four files per task: `facts.md` (every value with its source), `decisions.md` (the options offered, the answer, who
decided), `plan.md` (steps, status, verification result, commit points), `issues.md` (found but out of scope). This is
the task's memory. It travels with the branch so the reviewer sees the reasoning, and `/resume` reads it in a new chat
or after a model change and continues from the last unticked step.

*Diagram: task-flow.svg*

---

## 3. Why scripts, and not just a better prompt

Three reasons, in the order they matter.

1. **A script cannot guess.** Which version the build resolves, which BOM manages an artifact, whether a CVE is already
   fixed, how many tests ran: these are facts the repository holds, and a model asked to recall them will sometimes
   invent them. The scripts print them with their source, and the protocol forbids writing "assume" about anything a
   script could have read.
2. **A summary is far smaller than the raw output.** On the sample project the summaries are 2 to 29 times smaller
   than what they replace: a coverage report 29 times, a passing test run 13 times, a scanner report 3 times. The gap
   grows with the input, because the flow table has one row per artifact however long the scanner report is. A short
   table is also harder to misread.
3. **A recipe makes the same change every time.** Renaming a package, replacing an API, converting string concatenation
   to placeholders: a recipe does it identically in every file and every repository. The model is reserved for the
   residue the recipe could not handle, one compile error at a time, with a compile check after each.

*Diagram: tokens.svg* and *recipe-model-human.svg*

---

## 4. Compared with the previous approach

The previous setup was two agent files, a planner and an implementer, each seven hundred to a thousand lines. They
worked, and the ideas in them survive here: never guess a version, ask the user, keep a decisions file, no git commands,
no downloads. What changed is where each idea lives.

| | Two files | The pack |
|---|---|---|
| Rules such as "no git commits", "no hard coding" | Written three times across both files, as requests | Written once in the protocol; git writes and downloads denied by the hook |
| Shared knowledge (build, Java, Spring, report format) | Copied into both files, kept in sync by hand | One protocol, one set of instruction files, read by all seven agents |
| What is loaded per turn | The whole file, whatever the task | The selected agent, the protocol, the instructions for the files being touched, the prompt you typed |
| Memory of past problems and exceptions | Inside the prompt, so the file only grew | In `.agent-work` per task and in the team policies; the agents stay the same size |
| Facts | The model read raw build output and remembered versions | Scripts print facts with sources; the model never reads raw output |
| Mechanical changes | Typed by the model, file by file | OpenRewrite recipes, dry run first, the model fixes only the residue |
| Verification | "I ran the tests and they pass" | `scripts/test-summary.sh` output recorded in `plan.md`; not worse than baseline, or the step is not done |
| Continuing in a new chat | Paste the history | `/resume .agent-work/<folder>` |
| Adding a new kind of task | Grow one of the two files | One prompt file, sometimes one agent, never a change to the others |
| Testing the pack itself | Not possible | A sample project with planted flaws, `TESTING.md` with expected results per prompt |

*Diagram: old-vs-new.svg*

---

## 5. What we gain, with numbers

Measured on the repository itself and on the sample project; the sample numbers are small by nature and scale with the
real repository.

- **Instruction size per run.** The always-on file is 462 words, and the protocol, read once at the start of a run,
  1,531. One agent is 785 to 1,329 words and one prompt 73 to 875, which makes 2,851 to 4,008 words for a run. A policy
  file (294 to 973 words) and the instruction files for the touched path (168 to 310 each) come on top when the task
  needs them. A thousand-line agent file is an estimated 7,000 to 8,000 words; that figure is not measured, because
  those files are not in this repository. A modest saving on its own, and the guidance is now the relevant part only.
- **Facts instead of data.** On the sample project the summaries are 77 bytes to 3 KB where the raw output is 1 KB to
  20 KB (`docs/TECHNICAL-GUIDE.md`, section 13). On a real project the raw side grows and the summary hardly does: a
  scanner report of 3,000 lines still ends as one table row per artifact, and a dependency tree is read by the scripts
  and never by the agent. The same facts are not read again on every turn, because they are in `facts.md`. No token
  count has been taken.
- **Fewer turns.** One command, `scripts/cve-flow.sh`, replaces the sequence convert, dependency tree, triage, BOM
  lookup per artifact. On the sample the logging cleanup ran six themes with a compile, lint and test run after each
  and no re-reading of files between them.
- **Measured outcomes rather than claims.** Logging cleanup on the sample: nine statements to six, projected sink cost
  from $2.32 to $0.03 a day, with the before and after counts from the audit tool in the plan. A controller test run:
  zero to twenty-nine of twenty-nine applicable cases, four production bugs found and kept as disabled tests with the
  reason.
- **Rules checked outside the model.** A commit, a download, a push, an edit under a protected path is denied by the
  hook whatever the prompt says, and the denial takes effect on every client that obeys it. Every version comes from the
  catalog or the BOM, every answer from a numbered question, every change behind a commit point you review.
- **Repeatability.** The same prompt on the same repository produces the same facts, the same recipe diff and the same
  plan. The sample project with planted flaws and `TESTING.md` make that checkable before a change to the pack ships.

---

## 6. Limits worth knowing

- Hooks are a public preview in the IntelliJ plugin from 1.6.1 and generally available from 1.10.0, which needs
  IntelliJ 2025.1.1 or later. While they are a preview, a managed Copilot account needs the "Editor preview features"
  policy. Whether the plugin obeys a denial on a given version is a short test (`docs/COPILOT-SETTINGS.md`, section 3).
  Where a denial is not obeyed, the plugin's approval settings are the gate and the hook is the audit log.
- The plugin's own agent fires four hook events (prompt submitted, before a tool, after a tool, error). There is no
  "session start" or "agent stopped" hook there, so the setup gate and the finish check are prompt-driven. The Copilot
  CLI agent of the agent picker is another harness with more events; what it does with them inside the plugin has to
  be tested before the pack relies on it.
- Two things the pack's prompts use are not documented for the IntelliJ plugin: the `${input:...}` variables and the
  `agent:` line of a prompt file. `scripts/plugin-probe.sh` shows in four chat replies what a plugin version does
  with them; where the agent line has no effect, pick the agent in the picker before typing the command.
- The analysers for logs and test cases are regular expressions, not a compiler. They are hints the agent confirms by
  reading, which the prompts say explicitly.
- Integration tests run against services you already have (your test database, the local Pub/Sub emulator). Nothing is
  pulled or started by the agent, so the environment is yours to prepare.
- A model-written change is still a model-written change. The gates, the scripts and the commit points reduce the
  risk; review does the rest.

---

## 7. What to add next

In order of value, from the platform comparison kept in `docs/CLAUDE-CODE-PARITY.md`:

1. A self-test harness for the pack: every tool run against the sample with expected output, so a change to a script
   is checked in a minute.
2. The plugin's ask question tool for gates (from 1.9.0, also in custom agents): one click instead of typing a number.
3. A test guard hook on edits: a deleted test, a disabled test, a dropped assertion is reported before the commit point.
4. A CVE accepted-risk file with expiry that the triage reads, so an accepted finding stays accepted until its date.
5. Breaking-change prediction before a dependency bump: the API diff between the two versions, intersected with the
   classes the module uses, so the plan says "low risk" or "touches three classes" before anything changes.
6. Java ports of the shell scripts, so the pack runs on Windows without `bash` on the PATH. Today every script is
   started as `bash scripts/<name>.sh`, which works from PowerShell and cmd once the `bin` folder of Git for Windows is on the PATH.

---

## 8. Glossary

- **Agent**: a Copilot persona defined in a Markdown file; selected per chat; runs the phases of one kind of task.
- **Prompt**: a Markdown file invoked by typing `/name`; gives the arguments and the steps; names the agent.
- **Instruction**: conventions loaded always (`copilot-instructions.md`) or by file path (`applyTo`).
- **Protocol**: the one file every agent reads first; gates, questions, never-do, verification, resume.
- **Hook**: a script the platform runs around tool calls; ours denies forbidden commands and paths, and a client that obeys the denial does not run them.
- **Recipe**: an OpenRewrite transformation applied by `rewrite.sh`; deterministic; dry run before apply.
- **Gate**: a point where the agent stops for you: facts and questions, plan, each commit point, report.
- **Commit point**: the agent names the commit message and stops; you review and commit.
- **Working folder**: `.agent-work/<date>-<task>/` with facts, decisions, plan, issues.

---

## 9. Where to go from this page

- `PROMPTS.md`: every prompt, the line to type, the commands it runs.
- `TESTING.md`: what to expect from each prompt on the sample project, and what counts as a breach.
- `README.md`: setup per repository, OpenRewrite supply and licensing, client support.
- `docs/BUSINESS-BRIEF.md`: the pack for readers who decide on it and do not read code.
- `docs/TECHNICAL-GUIDE.md`: how every piece works, what is measured, and how to change the pack.
- `docs/WINDOWS-CHECKLIST.md`: the steps to check the pack on a Windows laptop, with the line to look for at each step.
- `docs/MCP-SETUP.md`: connecting the scanner for live data.
- `ROADMAP.md`: the longer plan and the evidence behind it.
