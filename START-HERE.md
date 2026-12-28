# Start here

For anyone who opens this repository for the first time. It answers four questions: what is this, what does it look like
when it runs, how do I put it into my own project, and which document do I read next.

## What this is

A set of files that you copy into a Java repository. They make GitHub Copilot Chat do maintenance work by a fixed
procedure: Java and Spring Boot upgrades, vulnerability fixes, tests, logging, migrations and documentation.

You type one line in the chat, for example `/fix-cves report.json | order-service | HIGH`. Then:

1. Scripts read your build and print the facts, each with the file and line it came from.
2. The agent shows them, asks what the project cannot answer, and waits.
3. It shows a plan and waits again. Nothing in your project changes before your go.
4. It works in small steps. After each one a command checks the result, and you review and commit.

Agents do not commit, push, download or install. That is a rule in their instructions, and a guard script checks it too.

![One task from start to finish](docs/diagrams/at-a-glance.svg)

## Where to begin

| You want to | Begin with |
|---|---|
| see it in ten minutes | [Try it on the sample project](#try-it-on-the-sample-project), no Copilot needed |
| use it in your own project | The same try-out, then [Put it into your own repository](#put-it-into-your-own-repository) |
| use it on Windows | The same steps, with the [Windows checklist](docs/WINDOWS-CHECKLIST.md) beside them |
| decide whether a team should use it | The [business brief](docs/BUSINESS-BRIEF.md): no code knowledge needed |
| understand or change the pack | The [technical guide](docs/TECHNICAL-GUIDE.md); its sections 1 to 4 are enough to follow a run |
| read a real result and run nothing | The [record of a finished task](examples/sample-app/.agent-work/2026-10-17-upgrade-order-service-java21/), an upgrade from Java 17 to 21. Open `report.md` first, then `decisions.md` for the questions and answers. The sample itself was left on Java 17, so that you can try the same task |
| look something up | [If you get stuck](#if-you-get-stuck), [What is where](#what-is-where), [Words you will meet](#words-you-will-meet) |

## What you need

- Git, and a JDK from version 17 to 24 with its `bin` folder on the PATH. `JAVA_HOME` alone is enough for the build, but
  not for the scripts. The sample project uses Gradle 8.14, which does not start on a newer JDK.
- `bash`. macOS and Linux have it. On Windows it comes with Git for Windows: add `C:\Program Files\Git\bin` to the PATH,
  open a new PowerShell and type `(Get-Command bash).Source`. If the answer is a path under `System32` or `WindowsApps`,
  that is the `bash` of WSL, a separate Linux without your JDK. Git's folder then has to come first in the PATH.
- For the chat part, GitHub Copilot: in IntelliJ 2025.1 or later with plugin 1.9 or later, or in VS Code.

Every command below starts with `git`, `cd`, `bash` or `java` and is the same on macOS, Linux and Windows.

## Try it on the sample project

`examples/sample-app` is a small Gradle project with a planted flaw for every kind of task. The pack is already in it.
This part takes about ten minutes and needs no Copilot. The outputs below are shortened.

**1. Get it and build it once.** This build uses the network, because it downloads Gradle and the libraries. The scripts
work offline afterwards.

```
git clone https://github.com/gaurav2111/copilot-java-agents.git
cd copilot-java-agents/examples/sample-app
bash gradlew build
```

**2. Check the machine and the pack.** Without this check every agent refuses to start.

```
bash scripts/setup-check.sh --quick
```

The last line has to say `fail 0`. Warnings are fine here.

**3. See what an agent reads first.** Each line is a fact, its value, and where it was found.

```
bash scripts/preflight.sh order-service
```

```
java level | release 17 | build.gradle.kts:16
spring boot | 2.7.18 | gradle/libs.versions.toml:3
```

**4. Turn a scanner report into a decision table.** The first run looks up library versions on Maven Central. Where only
a mirror can be reached, add `--repo <address of the mirror>` to the command.

```
bash scripts/cve-flow.sh xray-sample.json --module order-service --min-severity High
```

```
org.bouncycastle:bcpkix-jdk18on | CVE-2024-30172 | High | 1.77 | not managed | 1.78 | direct minor: ask | ...
policy outcome: apply 0, ask 2, separate-task 2
```

One row per library: the finding, the version in use, the version with the fix, and what the team's rule says about a
step of that size. `direct minor: ask` means that the project itself sets this version, that the fix is a minor step,
and that the agent has to ask you.

**5. See which test cases are missing.**

```
java scripts/TestMatrix.java order-service
```

```
TEST MATRIX order-service: classes=4 methods=12 applicable cases=90 covered=5 (5%)
PricingEngine | methods 1 | missing 8 | test NONE
```

**6. Run the check that follows every change.** An agent has to show these lines before you commit.

```
bash scripts/checkpoint.sh order-service
```

```
CHECK compile: COMPILE OK (order-service) [gradle]
CHECK tests: TESTS order-service [gradle]: total=2 failures=0 errors=0 skipped=0 (exit 0)
CHECKPOINT: PASS
```

## Watch an agent work

Ten more minutes, with Copilot. Do the steps above first.

1. Open the folder `examples/sample-app` in the IDE as a project of its own. Copilot finds the agents only when the
   opened folder itself contains `.github`.
2. Open Copilot Chat, switch to Agent mode and select the agent `planner`.
3. Type `/plan upgrade order-service to Java 21`. Allow the commands Copilot asks about.
4. The agent runs `scripts/preflight.sh`, shows the facts and asks numbered questions. Answer in the form `1: 2, 2: 1`:
   question 1, option 2, and so on. If it has no question, it still waits: answer `ok`.
5. It shows a plan and stops. The planner changes nothing in the project. Its notes are in `.agent-work/`.

To watch one that writes code, open a new chat, select `test-engineer` and type
`/unit-tests order-service | PricingEngine`. That is one method with eight missing cases. The agent stops twice before it
writes anything: with the facts and its questions, then with the plan, which you accept with `go`. It stops a third time
when the tests are written and checked. The commit is yours.

All seventeen commands, with what to type and what runs underneath, are in [PROMPTS.md](PROMPTS.md).

## Put it into your own repository

1. Make a branch, so that you can throw the attempt away: `git switch -c try/agent-pack`.
2. The copy in the next step replaces files of the same name. If you have a `.github/copilot-instructions.md` or a
   `rewrite.yml` of your own, copy them to another folder first. Afterwards add your instructions below those of the
   pack, and your recipes at the end of the new `rewrite.yml`, after a line `---`.
3. Copy `.github/`, `scripts/` and `rewrite.yml` into the root folder of your repository. `<pack>` is the folder of your
   clone, written with forward slashes, on Windows for example `C:/work/copilot-java-agents`:

   ```
   bash -c "cp -R '<pack>/.github' '<pack>/scripts' '<pack>/rewrite.yml' ."
   ```

4. Write your team's limits into `.github/AGENT-RULES.md`: folders and commands that are off limits, and how big a
   version step may be without a question.
5. Run `bash scripts/setup-check.sh`. Fix every line that says `FAIL`; a warning can wait. The check also writes
   `SETUP-REPORT.md`, which proposes a description of your project. Paste it into `.github/copilot-instructions.md` in
   place of the block marked `FILL IN`. Run the check again whenever a build file or one of your rules has changed.
6. Commit `.github/`, `scripts/` and `rewrite.yml`. Put `SETUP-REPORT.md` into `.gitignore`: it describes one machine,
   and everybody runs the check once on their own.
7. Restart the IDE and begin with `/plan` or `/unit-tests` on a small module.

The [README](README.md#setup-per-repository) has the details, among them the placeholder `com.example`, the licences of
the OpenRewrite recipes and what each Copilot version supports.

## If you get stuck

| You see | Do this |
|---|---|
| `SETUP: MISSING`, `STALE` or `FAIL`, and a line with `STOP:` | The check was never run here, a build file has changed since, or something is wrong. Run `bash scripts/setup-check.sh --quick` in that project and fix the lines that say `FAIL` |
| `this build ran offline`, `not in the offline cache` or `No cached version` | Something was never downloaded. The message names the command that fetches it, such as `bash -c "BUILD_OFFLINE= scripts/compile-errors.sh"`. A project that was never built on this machine needs its normal build first |
| `repository unreachable` | The look-up of versions cannot reach Maven Central. Add `--repo <address of the mirror>` to the command |
| `java`, `javac` or `jdeps` is not found | Add the `bin` folder of the JDK to the PATH and restart the terminal and the IDE |
| On Windows, `bash` is not recognised, or it finds no `java` | Git's `bin` folder is not on the PATH, or the `bash` of WSL answers: see [What you need](#what-you-need). Restart the terminal and the IDE afterwards |
| No agent of the pack in the list | Open the folder that contains `.github` itself as the project, and restart the IDE. Still none on plugin 1.9.1: create one agent by hand under Settings > Tools > GitHub Copilot > Customizations > Chat Agents > Workspace; the others were reported to appear after that |
| Nothing after you type `/` | Commands are a preview before plugin 1.10.0. For a managed Copilot account, the administrator has to switch on the policy "Editor preview features" |
| The agent asks what the task is, or shows `${input:` | What you typed after the command did not arrive. Repeat it as a plain sentence |

More of these are at the end of the [Windows checklist](docs/WINDOWS-CHECKLIST.md#if-something-goes-wrong).

## What is where

Only the first three go into your project.

| Path | What it is |
|---|---|
| `.github/` | What Copilot reads: 7 agents, 17 commands, a skill on trial, conventions, your team's rules, the guard |
| `scripts/` | 22 small tools that the agents run, and you can too |
| `rewrite.yml` | Bundles of automatic code changes for OpenRewrite |
| `examples/` | The sample project, and Java templates for integration tests |
| [README.md](README.md) | The reference: every file, set-up, licences, supported versions |
| [PROMPTS.md](PROMPTS.md) | Every command: what to type and what runs |
| [TESTING.md](TESTING.md) | Every command on the sample project with the expected result |
| [docs/COPILOT-SETTINGS.md](docs/COPILOT-SETTINGS.md) | Copilot settings that go with the pack, and the test of the guard |
| [docs/CVE-MANUAL-STEPS.md](docs/CVE-MANUAL-STEPS.md) | Vulnerability triage by hand, step by step |
| `docs/`, the other files | The three documents named under [Where to begin](#where-to-begin), the diagrams, and notes on single topics |
| [ROADMAP.md](ROADMAP.md), [OPENREWRITE-ADOPTION.md](OPENREWRITE-ADOPTION.md), [ANNOUNCEMENT.md](ANNOUNCEMENT.md) | Drafts: ideas for later, a plan for the use of OpenRewrite, an announcement |

## Words you will meet

| Word | Meaning here |
|---|---|
| The pack | What you copy from here into your own repository: `.github/`, `scripts/` and `rewrite.yml` |
| Agent | A file that describes how one kind of task is done. You select it in the chat |
| Prompt, or command | A line that starts with `/` and begins a task, such as `/fix-cves` |
| G1 and G2 | The two stops before anything changes: first the facts and questions, then the plan |
| Commit point | The stop after each change: one check, then you review and commit |
| Guard, or hook | A script that Copilot starts before each action of an agent, and that denies the forbidden ones |
| CVE | The public number of a known vulnerability, such as `CVE-2024-30172`. Scanner reports list them |
| Recipe | An automatic code change by OpenRewrite, an open-source refactoring tool |
| BOM | A published list of library versions that belong together. In a Spring project it decides most versions |

## Before you rely on it

- So far the pack was tested on macOS, with Gradle and the sample project. The Windows checklist is there to test the
  rest. Maven is detected, but no real Maven build has been tried.
- Whether your Copilot version obeys the guard has to be tested once: `bash scripts/hook-verdict.sh start` prints what to
  do. Until then, keep Copilot's own questions before each command switched on.
- Two results about library versions need a second look. In the table of step 4, two versions in one field, such as
  `3.20.0/3.12.0`, mean that a module still has the old one, even if the row says "already fixed". And after you change
  the version of a BOM, check the library once with the network before you trust a `PASS`:
  `bash -c "BUILD_OFFLINE= scripts/checkpoint.sh . --no-tests --dep <group:artifact>:<version>"`.
- A change made by an agent is a change like any other: read it before you commit it.
