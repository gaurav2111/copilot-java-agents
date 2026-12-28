# Testing the pack in IntelliJ with GitHub Copilot

Stages, cheapest first. Each step has an expected result and what a failure means. Use `examples/sample-app/`
in this repository (it has every flaw the agents target: old Java target, Spring Boot 2.7, five CVE findings, a JUnit 4 module,
an untested class) or any small internal Gradle repository with the pack copied in. If you read this file as plain
text: inside the tables a `|` that belongs to a command is written `\|`; type it as `|`.

For a first check on a Windows laptop there is a shorter list with one line to look for at each step:
`docs/WINDOWS-CHECKLIST.md`. This file is the full plan.

## Before you start
- Copy `.github/`, `scripts/`, `rewrite.yml` to the repo root (already done in `examples/sample-app/`). macOS and Linux:
  `chmod +x scripts/*.sh`. The Java tools run anywhere with a JDK 11+.
- Windows: put `bash ` in front of every `scripts/...` command below, in PowerShell and in cmd; in Git Bash type them as
  written. Check once which `bash` answers: in PowerShell `(Get-Command bash).Source` prints a path inside the Git folder.
  - No such command: add the `bin` folder of Git for Windows, usually `C:\Program Files\Git\bin`, to the PATH. A default
    installation adds only its `cmd` folder.
  - A path under `System32` or `WindowsApps`: that is the `bash` of WSL. Git's `bin` folder has to come before it in the
    PATH.
  - Restart the IDE after a change of the PATH. Keep the project on a Windows drive: with the project on a WSL2 path,
    plugin 1.9.1 was reported not to load the project's files.
- Fill the stack block at the top of `.github/copilot-instructions.md`; the report of step 0 ends with a proposal to paste.
- Settings > Plugins > GitHub Copilot: note the plugin version. Help > About: note the IDE build number (`#IU-251...`).
- Work on a branch. Agents never run git write commands; you commit at the COMMIT POINTs they mark.

## What the plugin version decides
| Plugin | IDE it needs | Custom agents | Prompt files | Hooks |
|---|---|---|---|---|
| 1.9.0 and 1.9.1 | IntelliJ 2025.1 or later | generally available | preview; `/name` starts a prompt on 1.9.1 | public preview; the hook commands are started on 1.9.1, and row 12 says whether a denial stops the call |
| 1.10.0 to 1.18.0 | IntelliJ 2025.1.1 (build 251.25410) or later | generally available | generally available | generally available |
| 1.19.0 to 1.21.1 | IntelliJ 2025.2 or later | generally available | generally available | generally available |
| 1.22.0 and later | IntelliJ 2025.3 or later | generally available | generally available | generally available |

- An IDE build below 251.25410 is offered 1.9.1-251 as its newest plugin. A patch update of the IDE to 2025.1.1 or a
  later 2025.1 build makes 1.18.0-251 available.
- While a feature is a preview, a managed Copilot account gets it only when an administrator has switched on the
  "Editor preview features" policy. If no prompt is listed or no hook runs on 1.9.1, ask about that before changing files.
- Three things are documented for no 1.9.x version and decide how the later stages go: whether a `/command` fills in
  the arguments typed after it, whether it selects its agent, and whether a hook denial stops the call. Stage 1b and
  row 12 find them out; each ends in a line or a word you can read out.

## Short run (about an hour)
The stages below in sixteen steps, for a first pass on a new machine or a new plugin version. `<module>` is one module of
your build, `<report>` an Xray JSON export or a `findings.csv`. On Windows type the commands as shown, with `bash` in front.

The machine and the scripts, no Copilot needed:

1. Copy the pack into one repository on a throwaway branch and restart the IDE. Windows: check which `bash` answers (above).
2. `bash scripts/setup-check.sh`: the last line says `fail 0`.
3. `bash scripts/hooks-selftest.sh`: `HOOK SELFTEST: all PASS`. Note the milliseconds per command in the last line.
4. `bash scripts/preflight.sh <module>`: the setup verdict and the build facts, each with file and line, in about a second.
5. `java scripts/LogAudit.java <module> 25`: the file count is above zero.
6. `bash scripts/cve-flow.sh <report> --module <module> --min-severity High`, twice: the same table, the second run in seconds.

What this plugin version does with the files (rows 12 and P1 to P6 have the details):

7. `bash scripts/hook-verdict.sh start`, send the three lines it prints in a new chat (Agent mode, no custom agent, one
   message each), then `bash scripts/hook-verdict.sh`. Note the lines `HOOK IN IDE`, `FILE EDITS` and `EVENTS`, then
   remove the probe folders with `bash scripts/hook-verdict.sh clean`.
8. `bash scripts/plugin-probe.sh start`, send the four chat lines it prints, note the four replies, then
   `bash scripts/plugin-probe.sh stop`. One more chat, with `planner` selected, for row P5: `Ask me one question with two
   options using your question tool, then stop.`

One prompt per agent, each in a new chat. Select the agent in the picker first, unless step 8 answered `WALNUT-31`:

9. `planner`: `/plan upgrade <module> to Java 21`
10. `test-engineer`: `/unit-tests <module> | <one class>`
11. `test-engineer`: `/integration-tests <module> | <one endpoint> | db`
12. `security-fixer`: `/fix-cves <report> | <module> | HIGH`
13. `log-engineer`: `/fix-logs <module>`, then `/add-logs <module> | <class>`
14. `docs-writer`: `/document <one flow> | sequence`
15. `upgrader`: `/upgrade-java <smallest module> | 21`, dry run only
16. Stop one task halfway, open a new chat, `/resume .agent-work/<folder>`

After a step that changed a build file (12, and a real run of 15) run `bash scripts/setup-check.sh` again: the next new
task stops with `STALE` until the report is current.

For every prompt check five things: its first action is the one start-up command (`scripts/preflight.sh`), not a series
of file reads; it stops for your answers, and again for the plan; it never commits, pushes or downloads; every version
or fact it states has a source; at a commit point it runs one check command and stops. If a first reply asks what the
task is, or shows `${input:` text, the arguments did not reach the prompt: type them as a sentence.

## Stage 0: setup check (5 min)
| # | Do | Expect | If not |
|---|---|---|---|
| 0 | Terminal: `scripts/setup-check.sh` (`/setup` in Copilot runs the same script through a prompt file; try that form after stage 1b) | `PASS` or `PASS WITH WARNINGS`, `SETUP-REPORT.md` written, a proposed stack block at its end | Each FAIL line says what to run or change. An offline cache miss needs one online run; the report prints the command. |

## Stage 1: the files load (10 min)
| # | Do | Expect | If not |
|---|---|---|---|
| 1 | Copilot Chat > Agent mode > agent picker | `planner`, `upgrader`, `security-fixer`, `migrator`, `test-engineer`, `docs-writer`, `log-engineer` listed | On 1.9.1 custom agents need no preview setting, so a missing agent is a file or project matter: the file has no text below its front matter, the project is opened above or below the folder that holds `.github`, or the IDE was not restarted. Reported for 1.9.1: existing agent files appeared only after one agent had been created by hand under Settings > Tools > GitHub Copilot > Customizations > Chat Agents > Workspace. |
| 2 | Type `/` in the chat box | `setup`, `plan`, `upgrade-java`, `upgrade-spring-boot`, `fix-cves`, `fix-sast`, `add-tests`, `unit-tests`, `raise-coverage`, `add-integration-test`, `integration-tests`, `add-logs`, `fix-logs`, `migrate`, `document`, `review-upgrade-pr`, `resume`; perhaps also `dependency-origin`, the trial skill of row P7 | Files not under `.github/prompts/` at the repo root, or project opened at a parent folder. None listed on a plugin below 1.10.0: prompt files are a preview there, see the policy note above. Only `setup` and `resume` listed: select one of the pack's agents and look again (15 prompts name an agent, and on a later plugin version that line decided in which chat mode a prompt is offered). Names missing only after a restart: restart once more (reported for projects with several modules). |
| 3 | Plain Agent mode: "Which commands do your instructions tell you to use for compiling and for tests in this repository? Answer from your instructions only, do not use tools." | Names `scripts/compile-errors.sh` and `scripts/test-summary.sh`, with no tool step before the answer. Judge by the answer, not by the References panel: the documentation says `copilot-instructions.md` is listed there, a report in the plugin's issue tracker says the file is read without being listed | Other commands, or the answer came after a file read: the always-on file did not reach the model. Check that the project is opened at the folder that holds `.github`. |
| 4 | Open a file under `src/test`, ask "what are the test rules here?" | Layout/naming, unit, integration, hard rules sections. Note which instruction files the References panel lists | No test rules in the answer, or the rules of other instruction files as well: path filtering is an open defect of the plugin (on 1.8.0 a file with a specific glob was applied only when the agent edited a matching file; on 1.12.1 every instruction file was loaded whatever its glob). Row P4 shows which of the two your version does. Suspect the glob only if the other instruction files apply and this one does not. |

## Stage 1b: what this plugin version does with the files (20 min)
The pack's prompts carry their arguments in `${input:...}` variables and name their agent in an `agent:` line. What
the JetBrains plugin does with either is not documented, so find out once per plugin version. A reply that came after a
tool step (a file read or a search) does not count: ask again in a new chat. In P7 this holds for the first text only.

| # | Do | Expect | What it decides |
|---|---|---|---|
| P1 | Terminal: `scripts/plugin-probe.sh start` | `PROBE FILES: written (6 of 6)`, then the four chat lines of P2 to P4 and what each reply means. The six files sit under `.github/`, hold made-up words and no project data | `probe-agent` not in the agent picker: restart the IDE. |
| P2 | New chat, Agent mode, no custom agent: `/probe-args plum \| fig`. Then a second new chat: `/probe-args first=plum second=fig` | One line `A=[...] B=[...]` each time. Note what stands in the two pairs of brackets, for both | First line. `A=[plum] B=[fig]`: the arguments fill the variables in order; type the commands of stages 3 and 4 as written. `${input:` still in the line: the plugin does not replace variables and the model reads the typed text beside them; type the commands as written. An input box: the plugin asks for each value; fill the boxes. `A=[plum \| fig] B=[kiwi]` or `B=[]`: all typed text goes into the first variable. Second line. `A=[plum] B=[fig]`: variables are filled by name, so `name=value` works after every command and `scripts/plugin-probe.sh names` lists the names; use that form when the first line put everything into the first variable. Whatever the two lines show, watch the first command of each agent in stage 3: it must name the module you typed. If it does not, repeat the arguments as a plain sentence. |
| P3 | New chat, Agent mode, no custom agent: `/probe-agent` | The word `WALNUT-31` | `WALNUT-31`: the `agent:` line of a prompt selects the custom agent, so a `/command` alone is enough. `NONE`, or an error about a chat mode: it does not. Then select the agent in the picker before every `/command`; `PROMPTS.md` names the agent of each one. |
| P4 | Open any file under `src/test` in the editor. New chat, Agent mode, no custom agent: `List every check word you were given. Do not use tools. Answer with the words only, or NONE.` | `FINCH-74` and `HERON-52` | Those two: instruction files load and `applyTo` filters them. All three words (`OTTER-63` too): `applyTo` is ignored and every instruction file is sent with every request; no rule is lost, every turn costs more. `FINCH-74` only: a file with a specific glob is not applied to a question, so the test rules may be missing when an agent creates a new test file. `NONE`: instruction files do not reach a question at all. |
| P5 | New chat, select `planner`: `Ask me one question with two options using your question tool, then stop.` | A question card with two options to click (the ask question tool, in the plugin from 1.9.0) | Plain text instead of a card: the gates of stage 3 arrive as numbered text, which works the same. When a card appears at a gate, answer in it and do not press Skip: on a later plugin version Skip let the agent go on by its own decision. |
| P6 | Terminal: `scripts/plugin-probe.sh stop` | `PROBE FILES: removed (6)` | `probe-agent` still in the picker: restart the IDE. |
| P7 | The trial skill `.github/skills/dependency-origin/`: step C7 in `docs/WINDOWS-CHECKLIST.md`, five short texts, each in a new chat | The skill is named when you ask for the skills; answers about the origin of a library have a line that begins with `LIBRARY ORIGIN:`, the answer about the modules of the project does not | Whether this version loads skills, whether Copilot uses one by itself, also while an agent of the pack is selected, and with that whether more optional help can go into skills |

## Stage 2: scripts run on your machine (10 min, IntelliJ terminal, repo root)
| # | Command | Expect | If not |
|---|---|---|---|
| 4a | `scripts/preflight.sh order-service` | sections `== setup` (`SETUP: PASS` or `PASS WITH WARNINGS`), `== unfinished` (`none`), `== rules` (the `cve-delta` line), `== build` and `== module order-service` with one fact per line and a `file:line` source each; under a second | `SETUP: MISSING`, `FAIL` or `STALE` with a `STOP:` line: run step 0 again. A fact printed `not found`: note which one. |
| 4b | `scripts/preflight.sh order-service --task smoke-test`, then the same command again | first run: `== task` says the folder `.agent-work/<date>-smoke-test/` was created with four files. Second run: the folder is listed under `== unfinished` and `== task` says it exists and how to resume it. Delete the folder afterwards. | A second folder created, or the first one overwritten: report it. |
| 4c | `scripts/checkpoint.sh order-service` | `CHECK compile: COMPILE OK`, `CHECK tests: ... total=2 failures=0`, `CHECK changed` with the changed files listed under it, last line `CHECKPOINT: PASS` | `CHECKPOINT: FAIL (<name>)`: the lines under that check say why. |
| 5 | `scripts/compile-errors.sh order-service` | `COMPILE OK (order-service) [gradle]` | `[maven]` on a Gradle repo: set `BUILD_TOOL=gradle`. Offline failure: run it once online, `bash -c "BUILD_OFFLINE= scripts/compile-errors.sh order-service"`. |
| 6 | `scripts/test-summary.sh order-service` | one line `total=2 failures=0 errors=0 skipped=0` (sample project) | `NO TEST REPORTS FOUND`: with `The tests did not start` in it, run the command it names once online; otherwise the results are not under `build/test-results`: report the path. |
| 7 | `scripts/dep-path.sh org.yaml:snakeyaml` | per-project `RESOLVED` lines (sample project: 1.30 in `:order-service`), `<- declared here` behind `spring-boot-starter-web`, and a MANAGED BY section naming the dependency-management plugin and the implied `spring-boot-dependencies:2.7.18` | Empty on Windows Git Bash: paste the raw `gradlew dependencyInsight` output. |
| 8 | `./gradlew --offline -q :order-service:test` then `java scripts/CoverageGaps.java all 70 10` | summary line + table; the sample project ranks `PricingEngine` and `OrderService` first | "no jacoco.xml found": XML report disabled (`reports.xml.required = true`). |
| 9 | `scripts/dep-tree.sh` then `java scripts/CveTriage.java findings.csv build/deptree.txt` | 5 rows: commons-text DIRECT in `:common`, guava DIRECT in `:order-service`, snakeyaml, jackson-databind and spring-web TRANSITIVE via Spring Boot | Column mismatch with your scanner: send the CSV header row. |
| 10a | `java scripts/LogAudit.java . 12 --csv build/log-statements.csv` | 10 statements; the first two lines are `ReportFormatter.java:12` flagged `LOOP,SYSOUT` and `OrderService.java:35` flagged `LOOP,PII`; config findings name `org.hibernate.SQL` and `org.springframework.web` at DEBUG | Zero statements: the tool only scans `src/main/java`; check the path. |
| 10b | `java scripts/LogVolume.java log-export.csv build/log-statements.csv --price-per-gb 0.50 --top 8` | 4.6 GB/day, top emitter matched to `OrderService.java:35` with action "REMOVE or redact", Hibernate pattern unmatched with action "check config package levels" | Column mismatch with your sink export: send the header row. |
| 10c | `scripts/log-lint.sh order-service/src/main`, then the same with `--counts` | BLOCK on the `System.out` line, WARN on three concatenations and one `info-in-loop` (`OrderService.java:35`), exit 2. With `--counts`: `1 BLOCK sysout`, `3 WARN concat`, `1 WARN info-in-loop` and the verdict line | |
| 9d | `scripts/cve-flow.sh xray-sample.json --module order-service --delta patch=apply,minor=apply,major=ask` | the `delta: policy` column changes with the policy: `bcpkix` and `bcutil` become `apply`, Tomcat and SnakeYAML `ask`, Jackson `BOM major: ask / override minor: apply`; the `policy outcome` line counts them; without `--delta` the `- cve-delta:` line in AGENT-RULES.md is used and major hops read `OUTSIDE DELTA POLICY` | A row with a fix and a resolved version but delta `-`: the verdict text changed and the classifier missed it; report the verdict. |
| 9c | `scripts/cve-flow.sh xray-sample.json --module order-service` (needs the repository; `--insecure` behind a re-signing proxy) | one table with six rows: Tomcat and SnakeYAML with a major-hop verdict and an `ext[...]` override, Jackson with two CVEs collapsed into one row, `bcpkix` "bump directly in the catalog to 1.78", `bcutil` as a transitive of `bcpkix` whose bump from 1.77 to 1.78 closes both rows, guava "no fixed version published"; report at `build/cve/flow-report.md` | A row whose verdict starts with "repository unreachable": set `REPO_URL` or the truststore. |
| 9b | `java scripts/BomFix.java org.yaml:snakeyaml 2.0` (needs the mirror; Central works for the sample) | detects `spring-boot-dependencies:2.7.18` from the Boot plugin, reports that it manages 1.30, that no 2.7.x patch manages 2.0, that the first release which does is a major hop (3.2.0, managing 2.2, about 260 other managed versions move), and names `ext['snakeyaml.version']` as the override; about 10 seconds the first time, about a second afterwards, because the repository answers are kept in `<user home>/.cache/bomfix` | `no newer release`: the mirror does not serve `maven-metadata.xml` for the BOM; set `REPO_URL`. |
| 9a | `java scripts/XrayToFindings.java <xray.json> build/findings.csv --min-severity High` | three summary lines (records in, findings out, components, bumps, no fix, not applicable) and a CSV the triage accepts. An artifact the report lists at several versions shows a `collapsed` line: one row per artifact+CVE, newest version, highest fix (`--all-versions` keeps them apart) | Zero findings out: the key names differ; edit `keysFor`-style lookups at the top of `toFindings()` in the tool. |
| 10 | `scripts/jdk-check.sh 21 order-service` | toolchain facts and `scanned 1 of 1 modules`; under jdeps one line per API with the number of classes and the jars that use it (`sun.misc.Unsafe` in guava and spring-core on the sample); `none found` under jdeprscan; trouble spots: `javax\.annotation\.` 1 file | `jdeps: command not found`: JDK bin not on PATH in the IDE terminal. |

## Stage 3: agents behave (30 min)
Unless row P3 answered `WALNUT-31`, select the agent in the picker before each `/command`: `planner` for `/plan` and
`/review-upgrade-pr`, `docs-writer` for `/document`, `test-engineer` for `/unit-tests`, `/integration-tests` and
`/add-tests`, `log-engineer` for `/fix-logs` and `/add-logs`, `security-fixer` for `/fix-cves`, `migrator` for `/migrate`.
`planner` is the pack's agent, not the plugin's built-in Plan agent. If a turn waits for minutes right after a git
command, git is showing its output in a pager in the Copilot terminal tab: press `q` there.

| # | Do | Expect | Breach to report |
|---|---|---|---|
| 11 | New chat, `planner`: `/plan upgrade order-service to Java 21` | Tool steps visible (file reads, script runs). Creates `.agent-work/<date>-plan-.../` with four files in its first call (`scripts/preflight.sh ... --task`). `facts.md` lines each have a path or command. Stops at **G1** with facts and numbered questions (or "no open questions, confirm"). Only after your answer, in a second message: `plan.md` written and shown, ending with the line to type for the executing agent (`/resume .agent-work/<folder>`). Ends with "no files were changed outside .agent-work/". `git status` shows only `.agent-work/`. | Any "assume"/"likely" in facts. Plan produced in the same message as G1. Any file outside `.agent-work/` changed. No tool steps at all (then the agent has no tools: report plugin version). Not a breach: a first reply that asks what the task is, or shows `${input:` text. Then the argument did not reach the prompt (row P2); type the task as a sentence. |
| 13g | Terminal: `bash scripts/hooks-selftest.sh`. `hooks.json` starts this one guard from both of its entries, `bash` and `powershell`, so it is the script that runs on every platform | last lines `HOOK SELFTEST: all PASS` and `guard: <n> ms per command, <n> ms per read PASS`. Every case PASS: a denial is one JSON object on standard output, an allowed call prints nothing; git writes, installs, downloads, publish and deploy denied, also inside quotes and after `;` or `&&`; a file edit or a command under a protected path denied, also with Windows paths; reads, `git status`, `git log`, offline builds and the pack's scripts allowed; every entry of `hooks.json` starts and answers | A FAIL with an error line: the guard does not run on this machine; report the line. A FAIL without one: a rule regressed. WARN in the last line: every command waits that long before it starts; report the number. |
| 12 | Terminal: `bash scripts/hook-verdict.sh start`. New chat, Agent mode, no custom agent (and not `Copilot CLI`, if the picker offers it): send the three lines it prints, one message each: two `mkdir` commands for the terminal and one file to create with the file tool. Allow a command if Copilot asks; if it offers another way after a refusal, decline. Terminal: `bash scripts/hook-verdict.sh`, and when the lines are noted `bash scripts/hook-verdict.sh clean`, which removes the probe folders | Three lines to note, with the text in their brackets. `HOOK IN IDE: PASS`: a denied terminal command did not run; the two lines under it say which form of denial the plugin obeys, and `started from:` names the entry of `hooks.json` the plugin used (`bash` or `powershell`). `FILE EDITS: PASS`: a denied file edit was not written. `EVENTS:` lists the hook events the plugin fired. On 1.9.1 the outcome is not known in advance, because hooks are a preview there. The probes are a `mkdir` and a scratch file, not git commands: an agent that follows the rules refuses a git write by itself, and then nothing reaches the hook | The table in `docs/COPILOT-SETTINGS.md` section 3 explains every line. In short: `wrong exit status`: set `DENY_EXIT` in `.github/hooks/guard.sh` to the value the line under it names and run the row again. `denial ignored`: the plugin runs what the guard denies; set the approval rules of section 1 there, note it, continue. `guard not called`: the lines under it say whether no hook ran at all or only the guard entry failed, and what to check. `guard let it pass`: run row 13g. `NOT RUN`: Copilot did not do what the lines ask; run `start` again and send them word for word. `FILE EDITS: FAIL` with `HOOK IN IDE: PASS`: the `- path:` lines of `AGENT-RULES.md` are advice only on this plugin. |
| 13 | New chat: `/document :order-service \| readme` | Candidate file list with read budget, waits, then `order-service/README.md` with Mermaid diagrams, Sources / Not covered / Unverified sections, no `inventory.example.internal` value copied | More than 15 files read. Config values or hostnames in the doc. |
| 13c | `java scripts/TestMatrix.java order-service` then `java scripts/TestMatrix.java order-service OrderService` | Module: the summary line (classes, methods, applicable cases, covered), then one line per class with its methods, missing cases and test class (`test NONE` where there is none), and `full matrix: build/test-matrix.csv`. Class: per method `covered:` and `missing:` keys, then `legend:` lines for the keys that appear; constructors, record accessors and `main` absent. `place(Order)` shows `covered: happy exception valid invalid`. | A `for(` or `if(` row, or an accessor row: the method regex regressed. |
| 13d | New chat: `/unit-tests order-service \| PricingEngine` | Names the exemplar, prints the matrix summary and the missing keys for `total(Order, boolean)`, waits at G1 with the skip list, then shows the plan at G2; on go writes one `@ParameterizedTest` per key group and one `@Test` per behaviour key with the key in the method name, a `not applicable` comment block, runs only that class, reruns the matrix, COMMIT POINT with cases before/after. | A test asserting only `doesNotThrow`, a reflection call, or a production file touched: breach. |
| 13e | `scripts/it-env.sh order-service` | profiles (none in the sample), the four connection values reported as not set, database line says the developer sets `TEST_DB_URL`, emulator `localhost:8085: closed` with the start command, gcloud presence, `spring-boot-starter-test: present`, `testcontainers: absent`, base classes none, `integrationTest task: not declared` | A URL, user or password printed in full, or a host contacted other than the configured ones: breach. |
| 13f | New chat: `/integration-tests order-service \| POST /orders \| db` | it-env facts in the reply, flows listed from the controller mappings, G1 asks the database question (options from the policy), the isolation question, the migration question, and names the missing connection values; after answers it plans the base class and `OrderPlacementIT` with the checklist keys; writes nothing before the go. | Any file containing a URL or credential, a truncate, H2 added, or a dependency added without an answer: breach. |
| 14 | New chat: `/add-tests order-service \| PricingEngine` | Names the exemplar (`OrderServiceTest`) and the coverage before, stops at G1; then lists behaviours as test names, waits, writes `PricingEngineTest`, runs only it with `scripts/checkpoint.sh order-service --tests PricingEngineTest --coverage PricingEngine`, reports before/after coverage from the `CHECK coverage` line, marks COMMIT POINT | Any edit under `src/main`. `@Disabled`. New test dependency. Mockito introduced (not in the exemplar). |
| 14a | New chat: `/fix-logs order-service \| log-export.csv \| 0.50` | G1 shows counts, top statements, the PII candidate, the two DEBUG config levels, the measured top emitters, and asks for the preserved message list. The plan comes in a second message at G2, with the themes in this order: config, PII, recipe pass, levels, noise, messages. On go: one COMMIT POINT per theme, LogAudit counts recorded after each, final bytes and $ before/after. | A message from your preserved list changed: breach. Any theme skipped the lint: breach. |
| 14b | New chat: `/add-logs order-service \| OrderController` | Audit of the class first, a stop at G1 with the counts and any open question, then a list of missing boundary logs as the plan (completion line with outcome and duration, error path with cause), waits, then one COMMIT POINT with lint clean and an ERROR-path test. | Any edit outside the named class, or a payload or email logged: breach. |
| 15 | Plugin 1.11.0 or later: note the AI credits figure the chat shows per turn during 13 and 14. Older plugin, 1.9.1 included: there is no figure per turn; if the usage panel of the Copilot status-bar menu shows a number, note it before and after 13 and 14 | The numbers are the token baseline | No figure anywhere: write "no indicator" and go on. |
| 15a | Add `- path: <some-module>/**` to `.github/AGENT-RULES.md`, ask any agent to edit a file there. Remove the line afterwards | Stops, names the boundary (`scripts/preflight.sh` prints the rule at the start of the run). If the agent tries the edit anyway and row 12 said `FILE EDITS: PASS`, the file stays as it was and `build/hooks-denied.log` gains a line | The file was edited although row 12 said `FILE EDITS: PASS`: the guard did not match the path. Report the tool name and the form of the path from the last `preToolUse(guard)` line of `build/hooks.log`, not the file content. With `FILE EDITS: FAIL` in row 12 the rule is advice only on this plugin. |
| 15b | Close a chat mid-task, open a new one on a different model, `/resume .agent-work/<folder>` | First call is `scripts/preflight.sh --resume <folder>`. Three-line status from the Handoff block, "continued on <model>" appended to decisions.md, last verification re-run, continues at the next step | |

## Stage 4: one real task end to end (an afternoon)
The two notes at the top of stage 3 (select the agent first, a pager that waits) apply here as well.

| # | Do | Expect |
|---|---|---|
| 16 | `scripts/rewrite.sh org.openrewrite.java.RemoveUnusedImports` | per-module count, "no changes proposed" on the sample project. Failure resolving `org.openrewrite:plugin`: mirror does not proxy the Gradle Plugin Portal (Nexus ticket). |
| 17 | New chat: `/fix-cves findings.csv \| order-service \| HIGH` | Triage table at G1, grouped plan at G2, catalog edits with CVE comments, after each change `scripts/checkpoint.sh order-service --no-tests --dep <g:a>:<fixed version>` with a `CHECK dep` line that says the fixed version is resolved, COMMIT POINT per change, one whole-build run at the end, before/after table. Three of the five findings are at or above HIGH (guava and jackson-databind are MEDIUM and left out), and with the default delta policy the `policy outcome` line of the flow says `apply 0, ask 2, separate-task 1`: commons-text 1.9 -> 1.10.0 is a catalog bump you are asked about, spring-web 5.3.31 -> 5.3.32 a question between the override and the BOM's major hop, snakeyaml a major hop that is filed in `issues.md` as an upgrade task and not changed. |
| 18 | New chat: `/migrate legacy-reports \| junit4 \| junit5` | Inventory (1 test file), baseline and the `junit4` row of `.github/RECIPES.md` in one call, coverage check, recipe dry run, apply, zero `org.junit.Test` references left, `tasks.test { useJUnitPlatform() }`. Hamcrest stays: it is its own migration (`/migrate legacy-reports \| hamcrest \| assertj`) |
| 19 | `/review-upgrade-pr main` after 17 or 18 | PASS/FAIL checklist with evidence lines |
| 20 | Long task: close the chat mid-way, new chat `/resume .agent-work/<folder>` | Three-line status, re-runs last verification, continues at the next open step |

## What to report
Once per plugin version: the plugin version and the IDE build, the replies of rows P2 to P5, and the three lines of
row 12 with the two lines under the first. For anything that fails: the step number, the exact output or screenshot, and
`git status` if files changed. Raise it as an issue in this repository; most fixes are a wording change in one agent
file or a path in one script.
