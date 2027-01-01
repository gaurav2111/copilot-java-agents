# Prompt reference: what to type, what runs underneath

One entry per prompt. "Type" is the line you enter in Copilot Chat in Agent mode. Each prompt names its agent in an
`agent:` line; the table below lists them. Whether the JetBrains plugin switches to that agent by itself is not
documented and depends on the plugin version, so select the agent in the picker first until `scripts/plugin-probe.sh`
has shown that your version does it. "Runs" lists the commands the agent executes for that prompt, so you can run them
yourself first, from the repository root, and compare. Every prompt stops at G1 (facts and questions), then at G2 (plan), then at each
COMMIT POINT, where you commit. Nothing below changes the repository through git or installs anything; git is only read
(status, log, diff). `/fix-cves` reads version data, and `scripts/rewrite.sh` its recipes, from your artifact repository.

Arguments after the prompt name are separated by `|` where the prompt has more than one; the order is the one in the
prompt's `argument-hint` line. What the plugin does with them (fill the variables, ask for each value, or pass the text
on as typed) also depends on the plugin version; `scripts/plugin-probe.sh` shows it. If an agent's first reply asks what
you meant or shows `${input:` text, repeat the arguments as a plain sentence. On a plugin that fills the variables by
name, type `name=value` pairs instead; `scripts/plugin-probe.sh names` lists the names of every prompt.

| Agent to select | Prompts |
|---|---|
| `planner` | `/plan`, `/review-upgrade-pr` |
| `upgrader` | `/upgrade-java`, `/upgrade-spring-boot` |
| `migrator` | `/migrate` |
| `security-fixer` | `/fix-cves`, `/fix-sast` |
| `test-engineer` | `/add-tests`, `/unit-tests`, `/raise-coverage`, `/add-integration-test`, `/integration-tests` |
| `log-engineer` | `/add-logs`, `/fix-logs` |
| `docs-writer` | `/document` |
| any (no agent line) | `/setup`; `/resume` (select the agent the plan names) |

In PowerShell or cmd, put `bash ` in front of every command that starts with `scripts/` (`bash scripts/setup-check.sh`).
Commands that start with `java`, `./gradlew` or `bash -c` run as they are written here.

Before the first prompt in a repository:

```
scripts/setup-check.sh
```

Every run starts and ends the same way, whatever the prompt:

```
scripts/preflight.sh order-service --task <task>        # first call: setup verdict, unfinished tasks, team rules, build facts with file:line, working folder
scripts/checkpoint.sh order-service [flags]             # every commit point: compile, tests and the checks of the task, one CHECK line each, then CHECKPOINT: PASS or FAIL
scripts/preflight.sh --report .agent-work/<folder>      # last call: the four work files, for the report
```

The "Runs" blocks below list what each prompt adds to these. `order-service`, `OrderService` and `PricingEngine` stand for
a module and classes of your own project.

---

## /setup
Validates the pack against this repository and writes `SETUP-REPORT.md`. Agents refuse to start without a passing, current report.

Type: `/setup` or `/setup --quick`

Runs:
```
scripts/setup-check.sh
scripts/setup-check.sh --quick
```

## /plan
Read-only plan for an upgrade, migration, CVE fix or coverage task. Nothing is edited. The plan ends with the line to
type for the executing agent: `/resume .agent-work/<folder>`, so that agent continues in the planner's folder.

Type: `/plan upgrade order-service to Java 21` or `/plan fix the CVEs in xray-report.json for billing`

Runs (which ones depends on the task):
```
bash -c "scripts/compile-errors.sh <module>; scripts/dep-tree.sh"                                 # upgrade
bash -c "scripts/dep-tree.sh; java scripts/CveTriage.java <findings.csv> build/deptree.txt"       # security
java scripts/CoverageGaps.java all <threshold> 15                                                # tests
```

## /upgrade-java
Upgrades a module to a target Java version: wrapper and toolchain facts, recipe first, residue second, tests and startup last.

Type: `/upgrade-java order-service | 21`

Runs:
```
bash -c "scripts/checkpoint.sh order-service; grep -i '^[^|]*java 21' .github/RECIPES.md; scripts/jdk-check.sh 21 order-service"   # baseline, recipe row, JDK facts
scripts/rewrite.sh org.openrewrite.java.migrate.UpgradeToJava21 org.openrewrite.recipe:rewrite-migrate-java           # dry run
scripts/rewrite.sh org.openrewrite.java.migrate.UpgradeToJava21 org.openrewrite.recipe:rewrite-migrate-java --apply   # after your go
scripts/checkpoint.sh order-service --no-tests                                    # commit points: build plumbing, recipe, each residue theme
bash -c "scripts/compile-errors.sh order-service; grep '^fix' .github/RECIPES.md"   # residue, with the known fixes
scripts/test-summary.sh order-service
scripts/test-summary.sh order-service '*IT'
./gradlew --offline -q build -x integrationTest        # whole build at the end (Maven: ./mvnw -o -q -DskipITs verify)
```
The recipe and its artifact come from the matched row of `.github/RECIPES.md`; the pattern searches the first column of that file. Two rows match `java 21` (the full
composite and the bundle without syntax changes, `com.example.Java21UpgradeMinimal`): the agent asks which one at G1.
`--apply` right after an unchanged dry run applies that patch without parsing the build a second time.
Cleanup afterwards: `com.example.PostMigrationCleanup`.

## /upgrade-spring-boot
Upgrades Spring Boot for a module or the whole reactor; properties, Jakarta and test-slice changes by recipe, residue by hand.

Type: `/upgrade-spring-boot all | 3.5` or `/upgrade-spring-boot billing | 4.0`

Runs:
```
bash -c "scripts/checkpoint.sh <module>; grep -i '^[^|]*boot 3.5' .github/RECIPES.md"
scripts/dep-path.sh org.springframework.boot:spring-boot
scripts/rewrite.sh org.openrewrite.java.spring.boot3.UpgradeSpringBoot_3_5 org.openrewrite.recipe:rewrite-spring
scripts/rewrite.sh org.openrewrite.java.spring.boot3.UpgradeSpringBoot_3_5 org.openrewrite.recipe:rewrite-spring --apply
scripts/checkpoint.sh <module> --no-tests
scripts/test-summary.sh <module>
./gradlew :<module>:bootRun                            # startup check, stopped after the context is up
```
Boot 4 targets use the rows of `.github/RECIPES.md` (`UpgradeSpringBoot_4_0`, Jackson 3); 4.1 and 4.2 composites need a Moderne subscription.
The repository's own bundle with the internal parent bump is `com.example.SpringBoot3Upgrade` in `rewrite.yml`.

## /migrate
A framework or library migration, phased and recipe-first: JUnit 4 to 5, javax to jakarta, Log4j to SLF4J, Mockito, AssertJ.

Type: `/migrate legacy-core | junit4 | junit5`

Runs:
```
bash -c "grep -rl 'org.junit.Test' --include=*.java legacy-core/src/test | wc -l"         # inventory, as counts (the agent's call also covers src/main and the top sub-packages)
bash -c "scripts/checkpoint.sh legacy-core; grep -i '^[^|]*junit4' .github/RECIPES.md"    # baseline and recipe row
bash -c "./gradlew --offline -q :legacy-core:test :legacy-core:jacocoTestReport; java scripts/CoverageGaps.java all 60 20"   # coverage must not drop
scripts/dep-path.sh junit:junit legacy-core            # where the old library comes from
scripts/rewrite.sh org.openrewrite.java.testing.junit5.JUnit4to5Migration org.openrewrite.recipe:rewrite-testing-frameworks
scripts/rewrite.sh org.openrewrite.java.testing.junit5.JUnit4to5Migration org.openrewrite.recipe:rewrite-testing-frameworks --apply
scripts/checkpoint.sh legacy-core --no-tests
scripts/test-summary.sh legacy-core
```
The repository's own bundle for the whole test stack is `com.example.TestStackModernise` in `rewrite.yml`.

## /fix-cves
Scanner report in, grouped plan out, then one commit point per BOM bump, parent bump or direct bump, with proof.

Type: `/fix-cves xray-report.json | order-service | HIGH` or `/fix-cves findings.csv | all | CRITICAL | --insecure`

Runs:
```
scripts/cve-flow.sh xray-report.json --module order-service --min-severity HIGH
scripts/cve-flow.sh xray-report.json --module order-service --min-severity HIGH --delta patch=apply,minor=apply,major=ask   # policy override for one run
scripts/cve-flow.sh xray-report.json --module order-service --min-severity HIGH --refresh     # read the repository again, not the cache
scripts/checkpoint.sh order-service --no-tests --dep <group:artifact>:<fixed version>         # after each change: compiles, and fails when another version is resolved or the new one cannot be fetched
scripts/checkpoint.sh . --dep <group:artifact>:<fixed version>                                # once at the end: the whole build with its tests
bash -c "scripts/dep-tree.sh; java scripts/CveTriage.java findings.csv build/deptree.txt"     # proof per finding
java scripts/XrayToFindings.java after.json --diff before.json     # closes the loop on the next export
```
The triage reads the artifact repository once and keeps the answers in `<user home>/.cache/bomfix`: release POMs for
good, version lists for one day. A second triage on the same machine makes no request. The single steps of the flow,
for one artifact, and how to read a BomFix result: `docs/CVE-MANUAL-STEPS.md`.
The delta policy comes from the `- cve-delta:` line in `.github/AGENT-RULES.md`. Live scanner lookups need an MCP server: `docs/MCP-SETUP.md`.

## /fix-sast
Code-level security findings in named classes, each with a failing-first test.

Type: `/fix-sast SQL injection in ReportRepository, OrderQuery` or `/fix-sast sast-export.json`

Runs:
```
scripts/rewrite.sh org.openrewrite.java.security.JavaSecurityBestPractices org.openrewrite.recipe:rewrite-java-security   # mechanical fixes first; needs the subscription licence
scripts/checkpoint.sh <module> --tests <TestClass>
```
Without that licence the recipe step is skipped and every fix is manual. `com.example.SecurityHygiene` in `rewrite.yml`
is the place for the repository's own choice of security recipes.

## /add-tests
Unit tests for named classes, in the module's existing test style.

Type: `/add-tests order-service | PricingEngine,OrderService`

Runs:
```
java scripts/CoverageGaps.java all --class PricingEngine                                    # coverage before, from the report as it stands
scripts/checkpoint.sh order-service --tests PricingEngineTest --coverage PricingEngine      # the test class alone, and the class's coverage by it
```

## /unit-tests
Complete unit tests: every public method against every applicable input and behaviour case, tracked by the case matrix.

Type: `/unit-tests order-service | OrderController` or `/unit-tests order-service | OrderService#cancel` or `/unit-tests billing | com.example.billing.tax` or `/unit-tests billing | all | parameterized | 5`

Runs:
```
java scripts/TestMatrix.java order-service OrderController          # before: method rows, and the legend of the case keys that appear
java scripts/CoverageGaps.java all 100 30                          # ordering for a package or 'all', when a JaCoCo report exists
scripts/checkpoint.sh order-service --tests OrderControllerTest --matrix OrderController     # per class: the test class alone, and the matrix after
scripts/checkpoint.sh order-service                                 # after each batch: the module's whole test task
```
A package or `all` prints one line per class and writes the full matrix to `build/test-matrix.csv`. Case keys: `.github/TEST-CASES.md`.

## /raise-coverage
Raises a module's line coverage to a target, riskiest under-covered classes first.

Type: `/raise-coverage billing | 75 | 6`

Runs:
```
bash -c "./gradlew --offline -q :billing:test :billing:jacocoTestReport; java scripts/CoverageGaps.java all 75 15"   # gap list; the same call again at the end
scripts/checkpoint.sh billing --tests <TestClass> --coverage <Class>                         # per class
./gradlew --offline -q :billing:pitest "-Ppitest.targetClasses=<fqcn>" "-Ppitest.targetTests=<fqcn>Test"   # only if PIT is configured; PowerShell needs the quotes
```
Maven: `./mvnw -o -q -pl billing -am verify -DskipITs` in place of the `./gradlew` part.
`--coverage` reports the class by the tests of that one run, so the module's coverage report holds only that run until the whole-module call at the end.

## /add-integration-test
One integration test for a business flow, on the narrowest Spring slice, under the integration test policy.

Type: `/add-integration-test order-service | POST /orders with an out-of-stock item returns 409`

Runs:
```
scripts/it-env.sh order-service
scripts/test-summary.sh order-service 'OrderPlacementIT'
scripts/checkpoint.sh order-service --tests '*IT'
```
Same policy and helpers as `/integration-tests`, for one flow.

## /integration-tests
Integration tests for an endpoint, a flow or a module without containers: your test database, the local Pub/Sub emulator, in-memory or port fakes elsewhere; every substitute is a question; one commit point per flow.

Type: `/integration-tests order-service | POST /orders` or `/integration-tests order-service | all | db, pubsub` or `/integration-tests billing | 'invoice issued publishes an event and stores the pdf'`

Runs:
```
scripts/it-env.sh order-service                                  # facts: profiles, TEST_DB_URL and friends, hosts reachable, substitutes
scripts/test-summary.sh order-service OrderPlacementIT          # the flow alone
scripts/checkpoint.sh order-service --tests '*IT'                # the module's IT set once
```
Before it can run anything you set `TEST_DB_URL`, `TEST_DB_USER`, `TEST_DB_PASSWORD` and start the emulator
(`gcloud beta emulators pubsub start --host-port=localhost:8085`). Policy and options: `.github/INTEGRATION-TEST-POLICY.md`;
helper templates the agent adapts: `.github/test-support/`.

## /add-logs
Adds the logs a class, package or flow is missing under the logging policy. Never changes behaviour.

Type: `/add-logs order-service | OrderController, OrderService.cancel` or `/add-logs order-service | order cancellation flow | ecs`

Runs:
```
java scripts/LogAudit.java order-service 15
scripts/checkpoint.sh order-service --lint --tests <TestClass>     # compile, tests, and the lint on the files that changed
```

## /fix-logs
Cleans up existing logging: config levels, PII, recipe pass, levels, noise, messages; one commit point per theme.

Type: `/fix-logs order-service | log-export.csv | 0.50` or `/fix-logs . | | | 30 percent`

Runs:
```
java scripts/LogAudit.java order-service 25 --csv build/log-statements.csv
java scripts/LogVolume.java log-export.csv build/log-statements.csv --price-per-gb 0.50
bash -c "scripts/checkpoint.sh order-service; scripts/log-lint.sh order-service --counts"     # baseline: compile, tests, BLOCK and WARN counts per kind
scripts/rewrite.sh com.example.LoggingHygiene org.openrewrite.recipe:rewrite-logging-frameworks --module order-service
scripts/rewrite.sh com.example.LoggingHygiene org.openrewrite.recipe:rewrite-logging-frameworks --module order-service --apply
scripts/checkpoint.sh order-service --lint --audit --tests <pattern>                          # after each theme: lint on the changed files, new audit counts
bash -c "scripts/checkpoint.sh order-service --audit; scripts/log-lint.sh order-service --counts"   # end: nothing blocked is left in the scope
```
PII and secrets come before the recipe pass, so that no commit carries a blocked line. Policy and prices: `.github/LOGGING-POLICY.md`.

## /document
Documentation in the format you name: sequence, flowchart, ER or C4 diagram, README, API reference, runbook, Javadoc, ADR, plain-language summary.

Type: `/document order placement flow | sequence | new backend dev` or `/document :billing | readme` or `/document InvoiceCalculator | javadoc`

Runs:
```
bash -c "sed -n '/^## Sequence diagram/,/^## /p' .github/DOC-FORMATS.md"    # the rules of the chosen format, nothing else of that file
./gradlew --offline -q :<module>:javadoc                # Javadoc format only (Maven: ./mvnw -o -q -pl <module> javadoc:javadoc)
```
Other formats read code and write files; no build command.

## /review-upgrade-pr
Read-only review of an upgrade, migration or security branch against the repository's rules, before the PR.

Type: `/review-upgrade-pr main`

Runs:
```
bash -c "scripts/preflight.sh; git diff --stat main...HEAD; git log --oneline main..HEAD"
```
A review writes no file and creates no working folder.

## /resume
Continues a task from its `.agent-work` folder in a new chat or on another model.

Type: `/resume .agent-work/2026-10-28-fix-logs`

Runs:
```
scripts/preflight.sh --resume .agent-work/2026-10-28-fix-logs      # setup verdict, team rules, Handoff block, open steps, facts, decisions, issues, the command to re-run
```
Then the verification command of the last finished step, and whatever the plan's next open step names.
A build file newer than the setup report does not stop a resume: the task itself may have changed it.

---

## Scripts on their own

| Script | What it prints | Typical call |
|---|---|---|
| `scripts/setup-check.sh` | SETUP-REPORT.md: prerequisites, the core scripts against this repo | `scripts/setup-check.sh` |
| `scripts/preflight.sh` | start of a run in one call: setup verdict, unfinished tasks, team rules, build facts; `--task` creates the working folder, `--resume` and `--report` print a task's files | `scripts/preflight.sh order-service --task fix-logs-order-service` |
| `scripts/checkpoint.sh` | a commit point in one call: `CHECK` lines for compile, tests, and on request coverage, lint, resolved versions, log audit, test matrix, then the changed files and `CHECKPOINT: PASS` or `FAIL` | `scripts/checkpoint.sh order-service --tests OrderServiceTest` |
| `scripts/compile-errors.sh` | distinct compiler errors only | `scripts/compile-errors.sh order-service` |
| `scripts/test-summary.sh` | counts and failing test names from JUnit XML | `scripts/test-summary.sh order-service OrderServiceTest` |
| `scripts/dep-tree.sh` | runtime classpath tree to a file | `scripts/dep-tree.sh build/deptree.txt --module order-service` |
| `scripts/dep-path.sh` | who pulls an artifact, what manages it, the BomFix command; a part of the name will do | `scripts/dep-path.sh org.apache.tomcat.embed:tomcat-embed-core` |
| `scripts/jdk-check.sh` | jdeps and jdeprscan findings for a target JDK, grouped by API | `scripts/jdk-check.sh 21 order-service` |
| `scripts/rewrite.sh` | OpenRewrite dry run or apply, per-module patch summary | `scripts/rewrite.sh <recipe> <artifact> [--apply] [--module <dir>]` |
| `scripts/log-lint.sh` | BLOCK and WARN lines for log statements; `--counts` prints one line per kind | `scripts/log-lint.sh order-service --counts` |
| `scripts/it-env.sh` | integration test facts: profiles, connection values, reachability, substitutes, base classes | `scripts/it-env.sh order-service` |
| `scripts/hooks-selftest.sh` | pipes known tool calls through the guard and starts every entry of `hooks.json`: PASS/FAIL per case, first error line on a script problem, time per guard call | `scripts/hooks-selftest.sh` |
| `scripts/hook-verdict.sh` | what the Copilot client in this IDE does with a denial from the hook: `start`, three probe lines in the chat, then `HOOK IN IDE` (terminal commands, and which form of denial is obeyed), `FILE EDITS` (path rules) and `EVENTS`, each `PASS`, `FAIL` with the reason or `NOT RUN`; `clean` removes the probe folders | `scripts/hook-verdict.sh start`, then `scripts/hook-verdict.sh` |
| `scripts/plugin-probe.sh` | how the plugin treats prompt arguments, the `agent:` line of a prompt and `applyTo`: `start` writes six probe files and prints four chat lines and what each reply means, `stop` removes the files, `names` lists the variable names of every prompt | `scripts/plugin-probe.sh start`, then `scripts/plugin-probe.sh stop` |
| `scripts/cve-flow.sh` | report to verdict table with the delta policy column | `scripts/cve-flow.sh xray.json --module order-service --min-severity HIGH` |
| `java scripts/XrayToFindings.java` | Xray JSON to findings.csv, one row per artifact and CVE | `java scripts/XrayToFindings.java xray.json findings.csv --min-severity HIGH` |
| `java scripts/CveTriage.java` | direct or transitive, resolved version, strategy per CVE; `--min-severity HIGH` leaves out what is below | `java scripts/CveTriage.java findings.csv build/deptree.txt` |
| `java scripts/BomFix.java` | resolved vs BOM-managed vs fix, hop size, override property | `java scripts/BomFix.java <g:a> <fix> --module order-service` |
| `java scripts/CoverageGaps.java` | ranked under-covered classes from JaCoCo XML; `--class` prints one class | `java scripts/CoverageGaps.java all 70 15` |
| `java scripts/TestMatrix.java` | methods x cases x what tests mention; one line per class for a module | `java scripts/TestMatrix.java order-service OrderService` |
| `java scripts/LogAudit.java` | log statements by level and flag, config findings; `--summary` prints the three count lines | `java scripts/LogAudit.java order-service 25 --csv build/log-statements.csv` |
| `java scripts/LogVolume.java` | GB and $ per day per statement from a sink export | `java scripts/LogVolume.java export.csv build/log-statements.csv --price-per-gb 0.50` |

A single-project build has no module name: pass `.` wherever a script takes a module.

Environment switches:

| Variable | Effect |
|---|---|
| `BUILD_OFFLINE=` (empty) | one online run when a version is not cached, for example `bash -c "BUILD_OFFLINE= scripts/dep-tree.sh"`, a form that works in PowerShell, cmd and bash; a script that fails for that reason prints its own online call |
| `BUILD_TOOL=maven` | force Maven when both build files exist |
| `AGENT_GRADLE_FLAGS` | extra Gradle flags for the compile and test invocations, for example `--configuration-cache --parallel`; empty by default |
| `REPO_URL`, `REPO_USER`, `REPO_TOKEN` | the artifact repository BomFix reads, behind a mirror |
| `BOMFIX_CACHE_DIR` | where BomFix keeps repository answers (default `<user home>/.cache/bomfix`) |
| `BOMFIX_CACHE=off` | no cache and no lookup in the local Gradle or Maven cache |
| `BOMFIX_TRACE=1` | print the number of repository requests and cache hits |
| `REWRITE_PLUGIN_VERSION`, `REWRITE_RECIPE_VERSION`, `REWRITE_PLUGIN_REPO` | OpenRewrite versions and plugin repository |
| `REWRITE_MIN_HEAP` | heap OpenRewrite gets when the project's own Gradle setting is lower (default `4g`; `8g` for a large build) |
| `REWRITE_REUSE=0` | `--apply` always runs the recipe again instead of applying the dry run's patch |
| `GRADLE_CONFIGURATION` | the configuration the dependency scripts read (default `runtimeClasspath`) |
