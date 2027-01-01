# Why use these agents

Upgrades, vulnerability fixes, missing tests and noisy logs are work that every Java team has and nobody has time for.
This pack lets GitHub Copilot do that work by a fixed procedure. It reads the facts from your build, asks you what it
cannot know, changes the code in small steps, and proves each step with a compile and a test run. You review and
commit.

Trying it takes about fifteen minutes, on a branch you can throw away.

## The problem with plain Copilot chat

Copilot can already write a test or raise a version. On maintenance work in a real project it runs into five limits:

| Limit | What you see |
|---|---|
| It guesses | A Java or Spring Boot version that is not the one in your build |
| It reads everything | Whole build logs and dependency trees go into the chat, and usage is what you pay for |
| It reports its own success | "The tests pass", without a test run you can see |
| It forgets | A long task falls apart when the chat gets long or is closed |
| It may act on its own | A commit, a download or an install that nobody asked for |

The pack answers each of them.

## Six reasons to use it

### 1. It works from facts, not from memory

The first call of every task is a script that reads your build files and prints what it found, with file and line:

```
java level | release 17 | build.gradle.kts:16
spring boot | 2.7.18 | gradle/libs.versions.toml:3
```

An agent may use only what the repository, a script or you told it. What it cannot find becomes a numbered question
with options, never an assumption.

### 2. You decide, and a guard enforces it

- The agent stops twice before it changes anything: once with the facts and its questions, once with the plan.
- It stops again after each step. You read the change, and you commit it.
- Agents are told never to commit, push, download, install or deploy. A guard script also checks every command and every
  file edit before it runs, and denies the forbidden ones.
- This was tested in IntelliJ on Windows with plugin 1.9.1: the guard stopped the commands and the file edits. The same
  test for your version takes ten minutes: `bash scripts/hook-verdict.sh start`.
- A folder or a command that is off limits for your team is one line in `.github/AGENT-RULES.md`.

### 3. "Done" comes with proof

After each step one script compiles the code and runs the tests, and the agent has to show its lines:

```
CHECK compile: COMPILE OK (order-service) [gradle]
CHECK tests: TESTS order-service [gradle]: total=2 failures=0 errors=0 skipped=0 (exit 0)
CHECKPOINT: PASS
```

A failing check is shown as printed, and the step stays open until you decide. An agent may not switch off a test,
weaken an assertion or change application code to make a test pass.

### 4. Copilot reads less, so a task costs less

Scripts turn large outputs into a few lines before the model sees them. Measured on a small test project:

| What has to be known | Raw | What the model reads |
|---|---|---|
| Test coverage of a module | 19,900 bytes | 677 bytes |
| A test run that passes | 23 lines | 1 line |
| A test run with one failure | 39 lines | 3 lines |
| Where a library version comes from | 102 lines | 16 lines |
| Scanner findings and dependencies of a module | 254 lines | 21 lines |

Two more things keep a chat small. Repetitive edits, such as the move from JUnit 4 to 5 or from `javax` to `jakarta`,
are made by OpenRewrite recipes and not typed by the model. And only the agent for the task at hand is loaded, a file
of 57 to 72 lines.

### 5. A long task survives a closed chat

Each task keeps four small files: the facts, your decisions, the plan with the result of every step, and what was found
but is out of scope. `/resume` continues from them in a new chat, on another day or by a colleague. The same files are
the record for the pull request: what changed, why, and the proof.

### 6. It follows your team's rules

What a log level means, which test cases a method needs, how big a version step may be without a question, which
folders are off limits: these are short files that your team edits. The agents read them and never change them.

## What it takes on

| Work | Command | What you get |
|---|---|---|
| Java upgrade | `/upgrade-java` | The recipe first, then the rest by hand, with a check after each step |
| Spring Boot upgrade | `/upgrade-spring-boot` | One major version at a time |
| Vulnerable libraries | `/fix-cves` | A row per finding: the version in use, the version with the fix, what decides the version, the smallest step that fixes it |
| Code findings of a scanner | `/fix-sast` | Each fix with a test that fails on the old code |
| Unit tests | `/unit-tests`, `/add-tests`, `/raise-coverage` | Every public method against the cases that apply: null, empty, boundaries, special characters and more |
| Integration tests | `/integration-tests` | Without containers: your test database, a local emulator or a fake |
| Logging | `/add-logs`, `/fix-logs` | Missing logs added; noise, wrong levels and personal data removed |
| API migrations | `/migrate` | JUnit 4 to 5, `javax` to `jakarta`, Log4j to SLF4J and others |
| Documentation | `/document` | Diagrams, READMEs and runbooks, each statement traced to a file |
| A plan and nothing else | `/plan` | Facts, questions and a numbered plan; no file of the project changes |

## What is in the pack

Every folder and file, with what it is for:

![The folders and files of the pack](diagrams/pack-overview.svg)

The same picture as an image file, for mails and slides: [pack-overview.png](diagrams/pack-overview.png).

## How OpenRewrite is used

OpenRewrite is an open-source refactoring tool. A recipe makes one known change in every file where it applies: a new
API in place of a removed one, `jakarta` in place of `javax`, a new version in a build file. It works on a model of the
code that knows the types, so it finds uses that a text search misses, and it keeps the formatting of each file.

The rule of the pack: what a recipe can change, the recipe changes. The model does the part that needs judgement.

| Who | Does what |
|---|---|
| OpenRewrite | The change that is the same everywhere, in one run over the whole build |
| The agent | Finds the recipe, reads the result, and fixes what the recipe left behind |
| The scripts | Start the recipe, then compile and test |
| You | Say go before the recipe is applied, and commit its change on its own |

### The four parts that connect it

- **`scripts/rewrite.sh`** runs a recipe without a change to your build files. On Gradle it adds the OpenRewrite plugin
  from outside, through an init script; on Maven it calls the plugin by its coordinates. It is a dry run unless
  `--apply` is given.
- **`.github/RECIPES.md`** is a table from task to recipe: keywords, recipe id, artifact, licence. The agent finds its
  row with one search. A recipe id never comes from the model's memory.
- **`rewrite.yml`** holds eight bundles, so that an agent runs one name and does not reason about ten recipes: the Java
  21 upgrade in a full and a minimal form, the Spring Boot 3 upgrade, the test stack (JUnit 4 to 5, Mockito, AssertJ),
  one dependency version in every module, clean-up after a migration, logging hygiene, and security fixes that need a
  subscription licence.
- **`scripts/checkpoint.sh`** compiles and tests after the recipe, as after every other step.

### A recipe run, step by step

1. **Look up.** The agent searches `RECIPES.md` for the task, for example `java 21`. No row, or more than one, becomes a
   question to you.
2. **Dry run.** For example:

   ```
   scripts/rewrite.sh com.example.Java21UpgradeMinimal org.openrewrite.recipe:rewrite-migrate-java
   ```

   Nothing is changed. The patch goes to a file, and the agent reads the counts per module, not the patch.
3. **Your go, then apply.** The same command with `--apply`. When nothing changed since the dry run, the patch is
   applied without parsing the build a second time.
4. **A commit for the recipe alone.** No manual edit goes into it, so a reviewer can tell the mechanical change from
   the judged one.
5. **The rest.** What no longer compiles is grouped by cause. The agent fixes one cause across all files, and each
   cause gets its own check and its own commit.

### Which commands use it

| Command | Recipe step |
|---|---|
| `/upgrade-java`, `/upgrade-spring-boot` | The upgrade recipe for the target version, before any manual fix |
| `/migrate` | The migration recipe, such as JUnit 4 to 5 or `javax` to `jakarta` |
| `/fix-logs` | One pass of the logging bundle: placeholders instead of concatenation, causes attached, `System.out` to a logger |
| `/fix-cves` | Only when the same version has to change in many modules |
| `/fix-sast` | Only where a subscription licence for the security recipes exists |

### Why it is done this way

- A recipe gives the same result every time and costs no Copilot usage, however many files it changes.
- The model does not type the same edit two hundred times, where a slip in one file is easy to miss.
- The recipe commit is one mechanical change, so the review can go to the few manual fixes.

### Settle three things before the first run

- **Licences.** The core and the dependency recipes are Apache 2.0. The recipes for Java, Spring, testing and logging
  are under the Moderne Source Available License, which allows running them on your own private code. The security
  recipes need a subscription. Confirm this once with your legal contact.
- **Supply.** New releases have not been published to Maven Central since August 2026. `rewrite.sh` uses the last
  versions that are there; newer ones need the vendor's repository behind your mirror.
- **The whole build.** OpenRewrite parses the whole build and needs every dependency to resolve. One that does not
  resolve reduces what the recipes find, without an error. The run asks for at least 4 GB of memory.

The details are in the [technical guide](TECHNICAL-GUIDE.md#7-where-openrewrite-fits), section 7, and in the
[README](../README.md) under "OpenRewrite supply and licensing".

## Questions you may have

**Why not just ask Copilot directly?** For a small question, do. For maintenance work the difference is the procedure:
facts with sources, questions instead of guesses, a check after every step and a record at the end. The model is the
same. What changes is what it is given and what it has to show.

**Why not OpenRewrite alone?** OpenRewrite applies a known change everywhere, and the pack uses it for exactly that. It
does not tell you which change your project needs, fix what a recipe leaves behind, or show that the result still
compiles and passes its tests. The agents do that part.

**Will it change my code without asking?** No. Nothing changes before you accept the plan, and every step ends at a
commit that you make.

**Does our code go anywhere new?** No. The pack adds no service, and the scripts run on your machine. One script looks
up published library versions in your artifact repository, or on Maven Central when none is configured. It sends nothing
of your code.

**What does it add to my project?** Files under `.github/`, a `scripts/` folder and `rewrite.yml`. Your build files
stay as they are: OpenRewrite is started from outside the build. To remove the pack, delete what you copied and the
`.agent-work` folder.

**Do I have to learn seventeen commands?** No. Start with `/plan` or `/unit-tests`. Type `/` in the chat to see the
others when you need one.

## What it does not do

- It does not replace review. A change written by a language model is read before it is committed, like any other.
- It does not make a build faster. It makes Copilot read less.
- The figures above come from a small test project. The time and the cost of whole tasks on real projects have not been
  measured yet.
- The scripts were tested on macOS with Gradle, and the guard in IntelliJ on Windows. Maven builds are detected, but no
  real Maven build has been tried.
- The check of a single module does not compile separate integration test sources or the modules that use it. Run your
  normal full build before you merge.
- Integration tests need a test database or an emulator that you provide. The pack starts nothing for you.

## Try it in fifteen minutes

1. Make a branch: `git switch -c try/agent-pack`.
2. Copy `.github/`, `scripts/` and `rewrite.yml` into the root folder of your repository.
3. Run `bash scripts/setup-check.sh --quick`. It says what is missing on your machine.
4. In Copilot Chat, Agent mode, select `planner` and type `/plan` with a task of your own, for example
   `/plan upgrade order-service to Java 21`. Nothing in your project changes: you get the facts, the questions and a
   plan.
5. If the plan is one you would have written yourself, select `test-engineer` in a new chat and let it write the tests
   for one small class: `/unit-tests <module> | <Class>`.

Every step in full is in [START-HERE.md](../START-HERE.md). What changed since the two-file version is in
[WHATS-NEW.md](WHATS-NEW.md), and the case for decision makers in the [business brief](BUSINESS-BRIEF.md).
