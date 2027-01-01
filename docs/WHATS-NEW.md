# What is new in version 2

Version 1 was two Copilot agent files, a planner and an implementer. Version 2 is a set of small parts that work together:
agents, commands, scripts, shared rules and checks. This page says what changed and why. To set it up, read
[START-HERE.md](../START-HERE.md).

## In short

- **Specialists instead of generalists.** Seven agents with one job each replace two files that did everything.
- **Facts instead of memory.** Scripts read the build and print facts with their source. The model works from those.
- **Proof instead of claims.** At each commit point a script compiles and tests, and its result is recorded.
- **Less to read.** Copilot loads the parts a task needs, and a summary instead of raw build output.
- **You decide.** Agents show the facts, ask, and wait for your go. You review and commit every change.

## Why version 1 was redesigned

The planner and the implementer were 700 to 1,000 lines each. The approach worked, but it did not scale:

- Every chat carried the rules for every kind of task, whatever the task was.
- Rules such as "no git commands" were sentences the model was asked to follow. Nothing checked them.
- The model read raw build output and reported its own results.
- A new kind of task or a lesson learned made the two files longer.
- A long task depended on the history of one chat.

## The design behind it

The structure is modelled on [Everything Claude Code](https://github.com/affaan-m/ECC), an open-source collection of
set-ups for coding agents. Three of its ideas are used here:

1. **Split by role.** Agents, commands, rules and hooks are separate files, each with one job.
2. **Load on demand.** A rule is read when its task or its kind of file comes up, not in every chat.
3. **Check outside the model.** A hook looks at an action before it runs.

The agents, commands and scripts are written for this pack: for GitHub Copilot, for Java, and for Gradle and Maven builds.
What was added for that purpose are the scripts that turn build output into facts, the OpenRewrite recipes, and the gates
with a written record per task.

## The building blocks

| Part | Number | What it does |
|---|---|---|
| Agents | 7 | Planning, upgrades, security, migration, tests, logging, documentation |
| Commands | 17 | One line starts a task, such as `/fix-cves` or `/upgrade-java` |
| Scripts | 22 | Read the build, reports and sources, check the result, and print a few lines |
| Recipe bundles | 8 | Repetitive code changes by OpenRewrite instead of by the model |
| Protocol | 1 | How every agent works: sources of facts, questions, gates, records |
| Team rules and policies | 4 | Your limits, and your standards for logs, unit tests and integration tests |
| Guard | 1 | Checks each command and edit against the forbidden ones before it runs |

## Version 1 and version 2

| | Version 1 | Version 2 |
|---|---|---|
| Structure | 2 files of 700 to 1,000 lines | 7 agents of 57 to 72 lines, one shared protocol |
| Loaded for a task | everything | one agent, one command, the shared rules |
| Facts | the model reads raw output | scripts print facts with file and line |
| Repetitive changes | written by the model, file by file | OpenRewrite first, the model does the rest |
| Rules | requests to the model | requests, and a guard for the most important ones |
| Result | the model says that it works | a script compiles and tests, and the line is recorded |
| Long tasks | tied to one chat | continue in a new chat with `/resume` |
| A new kind of task | make the files longer | add one small file |

What stayed, because it was right: never guess a version, ask multiple-choice questions, record decisions, no git commands
and no downloads by an agent.

## What was measured

On a small test project with three modules. More figures, and how they were taken, are in section 13 of the
[technical guide](TECHNICAL-GUIDE.md).

| What has to be known | Raw | What the model reads | Smaller by |
|---|---|---|---|
| Test coverage of a module | 19,900 bytes | 677 bytes | 29 times |
| A test run that passes | 23 lines | 1 line | 13 times in bytes |
| Scanner findings and dependencies of a module | 254 lines | 21 lines | 3.3 times in bytes |

Copilot is billed by usage, so less reading should cost less. The time and the cost of whole tasks have not been measured.

## What to know before you rely on it

- It was tested on macOS with a small Gradle project. Trials on real projects, on Windows and on Maven are the next step.
- Whether the guard stops an action depends on the version of the Copilot plugin. `bash scripts/hook-verdict.sh start`
  tests yours. Until it says PASS, keep Copilot's own questions before each command switched on.
- The check of a single module does not compile separate integration test sources, nor the modules that use it. Run your
  normal full build before you merge.

## Where to go next

- [START-HERE.md](../START-HERE.md): put it into your repository and try it.
- [PROMPTS.md](../PROMPTS.md): all commands, and what to type.
- [Business brief](BUSINESS-BRIEF.md): the same subject for readers who do not work with code.
