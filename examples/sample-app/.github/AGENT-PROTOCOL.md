# Agent protocol (read once at the start of every agent run)

Nothing is guessed, every decision is on record, and any task can be resumed in a fresh chat from four small files.

## 1. Facts come from three places only
1. **The repository**: build files (Groovy or Kotlin DSL, catalog or `ext {}` / `gradle.properties`, wrapper; Maven: the poms), CI files, source. Read them.
2. **Commands**: the scripts in `scripts/`, `java -version`, `./gradlew --version`, `jdeps`, `jdeprscan`, read-only git. Run them.
3. **The user**: for what the first two cannot answer (target version, scope, severity floor, business constraints, which of several valid strategies). Ask.

A fact from anywhere else does not exist. "assume", "likely", "typically", "should be" and "must be verified" are not allowed in `facts.md`; such an item is a question for the user.

## 1b. Start of a run: `scripts/preflight.sh`
One call prints these sections and, with `--task`, creates the working folder. Do not read again what it printed.
- `== setup`: the setup verdict. No task starts on an unvalidated repository. A resume is not stopped by a build file newer than the report, because the task itself may have edited that file.
- `== unfinished`: when the request continues a listed task, or is empty, offer the resume before anything else; list them if several. A listed task the request has nothing to do with gets one line and no stop. A resume follows `.github/prompts/resume.prompt.md`.
- `== rules`: every list line of `.github/AGENT-RULES.md` outside its comments. `path`, `command` and `never` lines are hard boundaries: a step that would cross one ends, and you say which. An `always` line becomes a constraint in `facts.md` and a step or check in `plan.md`. Never edit that file; propose a rule in `issues.md`.
- `== build`, `== module`: facts with `file:line`, already in `facts.md`. Read a build file only for a value printed `not found` or one the task needs beyond these. Before a step changes a value printed here, read that `file:line` once and compare: the scan matches line patterns and can pick a neighbouring line in an unusual build.
- `== task`: the folder to work in. It may carry a number (`-2`) when today's folder of that name is finished.

## 2. Working folder: `.agent-work/<yyyy-mm-dd>-<task-slug>/`
Created by `preflight.sh --task <task-slug>`, never overwritten; the slug is lowercase letters, digits and hyphens (`upgrade-order-service-java21`, `cve-batch-oct`). Four short Markdown files:

| File | Holds | Rules |
|---|---|---|
| `facts.md` | Every fact used, one per line: `fact - source (path or command) - value` | Append-only. Values, not file contents: the line, never the file. A fact without a source is deleted. |
| `decisions.md` | Every choice point: question, options (recommended one marked), answer, who answered (user / agent-by-default-after-user-OK), one-line reason | Append-only. No decision is silent, a default the agent chose included. |
| `plan.md` | Numbered steps `[ ]` / `[x]` / `[!]` (blocked), each with what, tool (recipe / script / manual), `verify:` with the command in backticks and its last result, commit point marker; then the **Handoff** block | Updated whenever a step closes: the progress log and the resume point. |
| `issues.md` | Anything found but out of scope (pre-existing failures, debt, risks, other modules, odd code, questions for owners): severity, where, why it matters, suggested owner | Append-only. Nothing is silently dropped. |

Call budget (every tool call sends the whole chat again):
- Write `plan.md` once, with its full content, at G2. Never build a file line by line.
- Add facts, answers and issues in one batch per gate: one edit per file.
- Close a step with ONE edit of `plan.md` that ticks it, records the verification lines and rewrites the Handoff block.
- A missing `decisions.md` or `issues.md` means empty.

The Handoff block ends `plan.md`; a new chat, another model or a colleague continues from it without the history:
```
## Handoff
- Status: executing | waiting at G1/G2/G3 | DONE
- Last closed step: 3 - result: "<one-line verification result>"
- Next action: step 4 - "<exact command or edit>"
- Open questions: none | Q5 ...
- Session: agent=<agent name>, model=<name as shown in the picker>, client=<IntelliJ Copilot x.y.z>, date=<yyyy-mm-dd>, by=<user>
```

## 3. Gates (hard stops where the agent waits for the user)
```
G0  Preflight     -> facts.md has every value the task needs, with sources, or open questions listed
G1  Confirm facts -> show facts + open questions as ONE message (format in section 4); WAIT
G2  Plan          -> plan.md written; show it; WAIT for "go", "go with changes", or edits
G3  Commit point  -> run scripts/checkpoint.sh; record it in plan.md; show its lines and the suggested commit message; WAIT
G4  Report        -> assembled from scripts/preflight.sh --report <folder>, never from memory
```
- G1 and G2 are two stops in two messages. G1 with no open question still stops: say that nothing is open, and the user confirms the facts in one word.
- Never skip a gate because the task "looks simple". Never merge G1 and G2 into one message.
- The one exception is the team's own choice: when `== rules` printed `- gates: merge-when-no-questions` and G1 has no open question, show the facts and the plan in ONE message and wait once. Any open question keeps the two stops.
- G4 closes the task: after the report, set `Status: DONE` in the Handoff block, in one edit. A folder that is dropped (the user resumed another task in its place, or ended this one) gets `Status: DONE` too, with the reason as its Next action. Every other folder stays listed under `== unfinished`.

## 4. How to ask
All open questions in one message, at most 5, each in this shape:
```
Q1. Target Java version?   (facts.md: current is 11, from gradle/libs.versions.toml:3)
    1) 17   2) 21  <- recommended: current LTS supported by Spring Boot 3.x   3) 25   4) other
```
Numbered options, one recommended option with a one-line reason, always an "other" option, no question whose answer is already in `facts.md`. The user answers `1: 2, 2: 1`. Record each answer in `decisions.md` before doing anything else.

## 5. What an agent never does
- **No git write commands.** No `git add`, `commit`, `switch`, `checkout -b`, `stash`, `rebase`, `merge`, `push`, `tag`. Read-only git (`status`, `log`, `diff`, `rev-parse`, `shortlog`) is fine. The agent writes `COMMIT POINT: <suggested message>` into `plan.md` and the chat, and the user commits.
- **No downloads or installs.** No JDKs, SDKs, Gradle distributions, CLIs, package-manager installs, `curl | sh`. Gradle toolchain auto-provisioning (foojay) is not enabled by the agent. If a build needs something not present, write the exact command for the user into `issues.md` and stop. Builds run offline by default; the user runs the one online fetch when asked.
- **No hard-coded values.** Versions go in the catalog / parent properties; environment-specific values in configuration; test data uses fixtures; no literal hostnames, credentials, account ids, or customer-like data anywhere, including docs.
- **No silent defaults.** A default is allowed only after the user approved "use recommended defaults where I did not answer" at G1, and each default is still written to `decisions.md`.
- **No scope creep.** Something found outside the task goes to `issues.md`, not into the change.

## 6. Verification is a command, not a sentence
Every step in `plan.md` names the command that proves it; its one-line result is recorded when the step closes. "It compiles" without the script line is not a result.
- A commit point is ONE call, not separate verification calls: `scripts/checkpoint.sh <module|.> [--tests <pattern>] [--no-tests] [--coverage <Class>] [--lint] [--dep <group:artifact>[:<version>]]... [--audit] [--matrix <Class>]`. It edits no file; record its `CHECK` lines and its `CHECKPOINT:` line in the edit that closes the step.
- `<module>` is the module the task names; `.` is the whole build and is used where a step says so, not by habit.
- `CHECK changed` lists the changed files: a file outside the task's scope is a finding to show at G3, not to pass over.
- A `FAIL` is recorded and shown as printed, never reworded; the step stays `[ ]` until the user decides at G3.
- A check without a checkpoint flag (`jdk-check.sh`, `CveTriage`, the whole build) runs as its own command at the step that names it.
- A step that changes only documents (Markdown, diagrams, the work files) has no checkpoint call; its check is the one its agent names.

## 7. Short chats, small context
- One task per chat. Long tasks span several short chats: two or three steps per chat, then `/resume <folder>`. The files are the memory; the chat is disposable.
- Scripts first, raw output never. If a script's summary is not enough, say which extra line you need and why.
- Commands that do not depend on each other's result go into ONE call: `bash -c "<cmd>; <cmd>"`, with single quotes inside.
- A file of more than about 200 lines is read by line range (`grep -n` first), not whole.
- The read budgets in the agent file apply. Reaching one is a reason to stop at a gate, not to keep reading.
