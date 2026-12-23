# Copilot agents for Java maintenance

Drop-in `.github/` customisation for GitHub Copilot (IntelliJ / VS Code / coding agent) covering Java version
upgrades, framework upgrades and migrations, vulnerability fixes, test coverage work, and documentation. **Gradle is the
default**; the same scripts and agents work on Maven repositories (the scripts detect `pom.xml`). Built around two ideas:

1. **Layered loading.** Only `copilot-instructions.md` is sent on every request. Everything else loads on demand:
   path-scoped instructions when matching files are touched, an agent when you pick it, a prompt when you run it.
2. **Deterministic first, LLM second.** OpenRewrite recipes and small scripts do the bulk mechanical work; the model
   only reads summaries and fixes residue. This is where most of the token saving comes from.

## Layout

```
.github/
  copilot-instructions.md      always on: stack, commands, hard rules, report format (keep < 60 lines)
  instructions/
    java.instructions.md       applyTo src/main/java      - production code conventions
    tests.instructions.md      applyTo src/test           - unit/IT conventions and hard rules
    build.instructions.md      applyTo gradle/toml/pom    - version hygiene, constraints, comments, no repos
    docs.instructions.md       applyTo *.md, docs/, puml  - documentation and diagram conventions
    logging.instructions.md    applyTo logback/log4j2/application config - logging configuration rules
  agents/
    planner.agent.md           read-only plan + risks + the /resume line for the executing agent
    upgrader.agent.md          Java and framework VERSION upgrades
    security-fixer.agent.md    CVE triage/fix + SAST fixes with failing-first tests
    migrator.agent.md          API migrations (JUnit4->5, javax->jakarta, Log4j->SLF4J, ...)
    test-engineer.agent.md     unit tests, integration tests, coverage raising
    docs-writer.agent.md       diagrams (Mermaid), READMEs, API reference, runbooks, Javadoc, ADRs
    log-engineer.agent.md      /add-logs: missing boundary and event logs; /fix-logs: noise, levels, PII, message refactor, config
  prompts/                     slash commands that pre-select the agent and carry per-run inputs
  hooks/
    hooks.json + guard.sh      preToolUse: blocks ALL git writes, installs/downloads, publish/deploy, recursive rm, infra
  AGENT-PROTOCOL.md            facts/decisions/plan/issues files, gates G0-G4, question format, never-do list, handoff/resume
  AGENT-RULES.md               team-owned: hard boundaries (path/command lines enforced by the hook), standing instructions,
                               the CVE delta policy, the optional gate setting
  RECIPES.md                   recipe id and artifact per upgrade or migration, and known fixes; looked up with grep, never read whole
  DOC-FORMATS.md               one section per documentation format; the docs-writer reads only the chosen one
  LOGGING-POLICY.md, TEST-CASES.md, INTEGRATION-TEST-POLICY.md     team-owned policies, each read once by the agent that needs it
rewrite.yml                    composite OpenRewrite recipe bundles (prefix `com.example`, rename to taste)
scripts/
  preflight.sh                 the first call of every run: setup verdict, unfinished tasks, team rules, build facts with file:line,
                               and (--task) the working folder; --resume and --report print a task's files. Reads files only.
  checkpoint.sh                everything a COMMIT POINT verifies in one call: compile, tests, and on request the coverage of one
                               class, lint, resolved dependency versions (with the version expected), log audit, test matrix;
                               prints CHECK lines, the changed files, and CHECKPOINT: PASS or FAIL
  lib.sh                       build-tool detection (Gradle default, Maven fallback), shared helpers
  compile-errors.sh            compile -> distinct errors only, capped, for every module that fails in one call
  test-summary.sh              run tests -> counts + failing test names from JUnit XML (one Gradle invocation, test-init.gradle)
  dep-path.sh                  how one artifact reaches each project, and MANAGED BY: the mechanism and BOM that decide its version
  dep-tree.sh                  dump every project's runtime tree into one file for CveTriage (one Gradle invocation for all projects)
  deps-init.gradle             init script behind dep-tree.sh and dep-path.sh: dependency reports for every project in one invocation
  test-init.gradle             init script behind test-summary.sh: the test tasks of one project, with a pattern, in one invocation
  jdk-check.sh                 jdeps --jdk-internals, jdeprscan --for-removal (with the module classpath), trouble-spot grep
  classpath-init.gradle        init script giving jdk-check the runtime classpath of every project without build changes
  setup-check.sh               validates prerequisites + every script against the repo; writes SETUP-REPORT.md
  rewrite.sh                   OpenRewrite dry run/apply without touching the build; prints patch summary; --module <dir> applies one module's part only;
                               --apply after an unchanged dry run applies that patch without parsing the build again
  rewrite-init.gradle          Gradle init script used by rewrite.sh (no build.gradle changes)
  CoverageGaps.java            JaCoCo XML (Gradle or Maven layout) -> ranked under-covered classes (java 11+, no build)
  TestMatrix.java              public methods x applicable input/behaviour cases (keys in .github/TEST-CASES.md) x what existing tests mention; drives /unit-tests
  it-env.sh                    integration test facts without containers: test profiles, connection values set or missing, database and Pub/Sub emulator reachability, substitutes on the classpath, base classes
  CveTriage.java               scanner CSV + dependency tree (either format) -> cve | reach | resolved | strategy
  XrayToFindings.java          Xray JSON report (REST or jf audit shape) -> findings.csv; one row per artifact+CVE (newest version seen, highest fix); picks the least-breaking fixed version; --diff closes the loop
  BomFix.java                  resolved vs BOM-managed vs fix: stale scan, override, or the first BOM release per hop size that fixes it, with collateral;
                               --via: for a transitive, the first release of its direct parent that ships a fixed child (aligned fix instead of a pin).
                               Repository answers are kept in <user home>/.cache/bomfix, so only the first run on a machine needs the network
  cve-flow.sh                  one command: report -> findings -> tree -> triage -> verdict per artifact with the delta policy column (BOM bump, parent bump for transitives,
                               override, stale scan, no fix); --module scopes to the module a report covers; table in build/cve/flow-report.md
  LogAudit.java                every log statement with noise/risk flags (loop, hot path, payload, PII, no cause, concat, duplicate), ranked; config findings
  LogVolume.java               log-sink export + LogAudit CSV -> GB/day and $/day per source line, with the action to take
  log-lint.sh                  commit-point gate: PII in logs and System.out block; concatenation, payloads, INFO in loops warn; --counts for a baseline
  hooks-selftest.sh / .ps1     pipes known tool calls through the guard: PASS or FAIL per case, and the time one guard call takes
```

Every prompt with the exact line to type and the commands it runs underneath: `PROMPTS.md`.

## What each piece does, and how you use it

Copilot loads customisation files at different moments. The pack is split along those moments so that each request
carries only what it needs, and so that rules live in one place each.

| Piece | Loaded when | What it is for | How you use it |
|---|---|---|---|
| `.github/copilot-instructions.md` | every Copilot request in the repository | The facts every task needs: stack, project map, the commands to run, the hard rules, the report format | Fill the stack block once per repository. Keep it under 60 lines; everything in it costs tokens on every request, including trivial questions. |
| `.github/instructions/*.instructions.md` | when the agent touches a file matching the `applyTo` glob | Conventions for one kind of file: production Java, tests, build files, documentation | Nothing to do; they load themselves. Add one when a folder has rules of its own (for example `applyTo: "**/kafka/**"`). |
| `.github/agents/*.agent.md` | when you pick the agent in the chat mode picker, or a prompt selects it | The workflow for one kind of task: phases, stop points, which script or recipe to run, guardrails, report | Pick it from the mode picker, or let a prompt pick it. One task per chat. |
| `.github/prompts/*.prompt.md` | when you type `/name` in the chat | A reusable one-line start for a task: it selects the agent and carries the inputs | Type `/upgrade-java order-service 21` or `/fix-cves findings.csv HIGH`. Type `/` alone to see the list. |
| `.github/AGENT-PROTOCOL.md` | read once by every agent at the start of a run | How every agent works: facts with sources, the four work files per task, the five gates, numbered-option questions, what agents never do, how to resume | Nothing to do day to day. Change it when the way of working should change for all agents at once. |
| `.github/AGENT-RULES.md` | its active lines are printed by `scripts/preflight.sh` at the start of every run | Your team's rules: hard boundaries (paths and commands the agents never touch), standing instructions (things they always do), the CVE delta policy, and whether the two first stops may merge | Edit it; the agents never do. `- path:` and `- command:` lines are also enforced by the hook. |
| `.github/RECIPES.md`, `.github/DOC-FORMATS.md` | one row or one section, when an agent looks it up | Reference tables that used to sit in the agent files and were sent on every call: recipe ids with their artifacts and licences, known fixes after an upgrade, the content of each documentation format | Add a row when a migration recurs. Keep one recipe per line: the agents find rows with `grep`. |
| `scripts/preflight.sh`, `scripts/checkpoint.sh` | the first call of every run; every commit point | One call instead of many: the setup verdict, unfinished tasks, team rules, build facts and the working folder at the start; compile, tests and the checks a task asks for at a commit point | Run them yourself to see what the agent sees: `scripts/preflight.sh <module>`, `scripts/checkpoint.sh <module>`. |
| `.github/LOGGING-POLICY.md` | read by the log-engineer on every run | What each level means, where a log belongs, what is never logged, structured format, framework levels in production, price per GB of the sink | Fill in the sink and price; list the messages alerts depend on. The agent applies it as written and records disagreements in `issues.md`. |
| `.github/hooks/hooks.json` + `guard.sh` | before every tool call an agent makes | Mechanical enforcement the model cannot talk its way around: no git writes, no installs or downloads, no publish or deploy, no force push, plus the team's path and command boundaries | Nothing to do; it runs by itself. Test it once by asking an agent to run `git push --force` and watching it get blocked. |
| `scripts/*` | when an agent (or you) runs them | Turn big outputs into small tables: compile errors only, test counts and failing names, how a dependency reaches the build, coverage gaps ranked, CVE triage, JDK compatibility, OpenRewrite dry runs | Run them from the repository root. They work on Gradle and Maven and detect which one you have. |
| `rewrite.yml` | when `scripts/rewrite.sh` is given a bundle name | OpenRewrite recipe bundles with your organisation's choices baked in, so an agent runs one name instead of reasoning about ten recipes | Rename the `com.example` prefix. Add a bundle when a migration recurs. Dry-run every bundle on the example project before CI uses it. |
| `scripts/setup-check.sh` and `/setup` | once after copying the pack, and after any build-file change | Validates every prerequisite and every script against this repository, writes `SETUP-REPORT.md`, proposes the stack block | Run it first. Agents refuse to start without a passing, current report. |

### A task, end to end

1. You type `/fix-cves findings.csv HIGH`. Copilot loads the always-on file, the prompt, and the security-fixer agent. Nothing else.
2. The agent runs `scripts/preflight.sh`. That one call checks the setup report, lists unfinished tasks, prints the team rules and the build facts with their sources, and creates `.agent-work/<date>-<task>/` with four files. Then it reads the protocol once.
3. It runs `scripts/cve-flow.sh`. What enters its context is one table with a verdict per artifact, not the scanner report and not the dependency tree.
4. It shows you the facts and the open questions as numbered options. You answer. It writes the plan and stops. You say go.
5. It edits the version catalog. As soon as it touches a build file, `build.instructions.md` loads with the rules for that file. If it tried a `git commit`, the hook would block it.
6. After each change it runs `scripts/checkpoint.sh`, which compiles the build and prints the version each module now resolves, ticks the step in `plan.md`, and marks a COMMIT POINT. You commit.
7. It assembles the report from the four files. You paste it into the pull request.
8. Next task: new chat. For a long task, close the chat and continue with `/resume .agent-work/<folder>`.

### Where a new rule goes

- Applies to every task in this repository: `copilot-instructions.md` if it is a fact or a command, `AGENT-RULES.md` if it is a boundary or a habit.
- Applies to one kind of file: an `instructions/*.instructions.md` with the right `applyTo`.
- Applies to one kind of task: that agent's file.
- Must be impossible rather than discouraged: a `path:` or `command:` line in `AGENT-RULES.md`, or a pattern in `guard.sh`.
- Is a decision for this task only: the agent records it in `decisions.md` when you answer at gate one.

## Testing the pack

`TESTING.md` is the step-by-step checklist for IntelliJ (four stages, expected result per step). The sibling folder
`examples/sample-app/` is a throwaway Gradle multi-project with the pack installed and every flaw the agents target: Java 17
bytecode without a toolchain, Spring Boot 2.7.18, four CVEs listed in `findings.csv`, a `javax.annotation` import, a
JUnit 4 + Hamcrest module, and an untested `PricingEngine`. All Stage 2 scripts have been run against it successfully.

## Setup (per repository)

0. Run `scripts/setup-check.sh` (or `/setup` in Copilot) after copying the pack. It validates every prerequisite and
   every script against the repository, writes `SETUP-REPORT.md`, and proposes the stack block. Agents refuse to start
   a task until a passing, current report exists. Rerun it after any build-file change; it is the pack's regression test.
1. Copy `.github/`, `rewrite.yml`, `scripts/` to the repo root. `chmod +x scripts/*.sh`. On Windows the agents start every script as `bash scripts/<name>.sh`, which works from PowerShell and cmd once Git for Windows has put `bash` on the PATH; the Java tools run anywhere. The hook has a PowerShell twin (`guard.ps1`) with the same rules. The guard logs every call it sees to `build/hooks.log` and every denial to `build/hooks-denied.log`; whether your plugin version honours the denial is the one-minute test in `docs/COPILOT-SETTINGS.md`, which also lists the plugin approval settings that enforce the same rules per machine.
2. Fill the "Stack (FILL IN per repository)" block in `copilot-instructions.md`: Java and framework versions, project map, test stack. Replace `com.example` in `rewrite.yml` and the agents with your own group id.
3. Gradle prerequisites the scripts assume: wrapper present, JaCoCo XML report enabled (`tasks.jacocoTestReport { reports { xml.required = true } }`), integration tests in an `integrationTest` task if you have them, versions in `gradle/libs.versions.toml`. Maven: wrapper, JaCoCo plugin with `report` goal, failsafe for `*IT`.
4. Pin OpenRewrite versions via `REWRITE_PLUGIN_VERSION` / `REWRITE_RECIPE_VERSION` (defaults are the last public versions, see table below). The Gradle path uses `scripts/rewrite-init.gradle`, which must not collide with an existing `org.openrewrite.rewrite` plugin application in the build.
5. Make sure your artifact mirror (Nexus/Artifactory) proxies the Gradle Plugin Portal and Maven Central for `org.openrewrite.*`. OpenRewrite must also resolve **every** project dependency to parse sources; a module that only builds inside CI will not parse locally.
6. Open Copilot Chat in IntelliJ, switch to Agent mode, and check the mode picker lists `planner`, `upgrader`, ... If not, see "Client support" below.
7. Smoke test on a small module: `/plan upgrade <module> to Java 21`, read the plan, then open a new chat, pick `upgrader` and type the `/resume .agent-work/<folder>` line the plan ends with. For the docs agent: `/document :<module> | readme`.
8. Optional, for `/fix-cves`: set the team's upgrade-delta policy (`- cve-delta:` line in `.github/AGENT-RULES.md`; default patch=apply, minor=ask, major=separate-task) and, if your scanner offers an MCP server, connect it so the agent can refresh "no fixed version" rows live: `docs/MCP-SETUP.md`.

## How a task flows (protocol in `.github/AGENT-PROTOCOL.md`)

Three rule strengths: hard boundaries and standing instructions in `.github/AGENT-RULES.md` (team-owned; `path:` and
`command:` lines are enforced by the hook, not only read), and per-task decisions in `decisions.md`. Every agent run keeps
four small files under `.agent-work/<date>-<task>/`: `facts.md` (every value with its source),
`decisions.md` (options offered, answer, who decided), `plan.md` (steps with status, verification result, COMMIT POINTs;
this is the progress log), `issues.md` (everything found but out of scope). Gates: G0 preflight (`scripts/preflight.sh`), G1 confirm facts
and ask numbered-option questions, G2 confirm plan, G3 each commit point (`scripts/checkpoint.sh`), G4 report assembled from the files.
G1 and G2 are two separate stops. A team that wants one stop when no question is open uncomments `- gates: merge-when-no-questions`
in `.github/AGENT-RULES.md`. Agents run
no git write commands and never download or install anything; the user commits at the commit points. `plan.md` ends with a Handoff
block (status, last result, next action, open questions, model/client/date) rewritten after every step, so a new chat
or a different model continues with `/resume .agent-work/<folder>`; agents also offer to resume any unfinished task at
the start of a run. Model changes are recorded in `decisions.md`. This is the token-efficient way to run long tasks.


```
/plan ...          -> planner: facts.md with sources, G1 questions, then plan.md; no edits
new chat           -> pick the agent the plan names (upgrader | security-fixer | migrator | test-engineer)
                      and type /resume .agent-work/<folder>: it continues in the planner's folder
                      (docs-writer is standalone: /document <subject> | <format>)
Phase 0 baseline   -> one call: compile OK, tests counted, recipe row, jdk-check facts; you confirm the work branch
recipe dry run     -> you read a per-module count, not a diff
apply              -> COMMIT POINT: you commit the mechanical change alone
residue by theme   -> one COMMIT POINT per cause, plan.md ticked each time
verify             -> targeted tests, then ONE full build
report             -> assembled from the four work files, pasted into the PR
long task          -> new chat, /resume .agent-work/<folder>
```

## Token discipline (what actually saves money)

| Lever | Where it is implemented |
|---|---|
| Always-on file is tiny | `copilot-instructions.md` under 60 lines; everything task-specific moved to agents/prompts |
| One call at the start of a run | `scripts/preflight.sh` replaces about a dozen file reads and file creations; every call saved is one fewer resend of the whole chat |
| One call per commit point | `scripts/checkpoint.sh` runs compile, tests and the task's checks and prints one line each |
| Tables are searched, not loaded | recipe rows and known fixes in `RECIPES.md`, format rules in `DOC-FORMATS.md`: one `grep` returns the rows needed |
| A procedure lives in one place | the steps of a prompt are in the prompt file, shared rules in the agent file, rules for all agents in the protocol |
| Repository answers are cached | `BomFix` keeps POMs and version lists on disk; a repeated `/fix-cves` triage makes no network request |
| Model never reads raw build output | `scripts/compile-errors.sh`, `scripts/test-summary.sh`, `scripts/rewrite.sh` print summaries only |
| Model never reads raw reports | `CoverageGaps.java`, `CveTriage.java` pre-digest JaCoCo and scanner output into 15-30 lines |
| Docs are traced, not crawled | `docs-writer` discovers by `grep` (0 reads), then reads at most 8 files for a flow, 15 for a module, by line range |
| Bounded exploration | every agent has a read budget in Phase 0 and a "do not read outside the module" rule |
| Plan, confirm, execute | gates G1/G2/G3 in the protocol; questions batched with numbered options, one message |
| Resume from files, not history | `/resume` reads four small files; long tasks span several short chats |
| Mechanical edits bypass the model | OpenRewrite composites in `rewrite.yml`; agents hand-fix residue only |
| Targeted test runs | `:module:test --tests`, Maven `-pl -am -Dtest=`; whole build once at the end |
| One task per chat | stated in the protocol (section 7); history is re-sent on every turn |
| Cheaper model for mechanical agents | set `model:` in the agent frontmatter (see "Client support" for billing) |

Billing changed on 1 June 2026: all Copilot plans are now usage-based (GitHub AI Credits, 1 credit = $0.01, cost =
input + cached + output tokens at the model's rate; Business includes 1,900 credits per user per month, Enterprise 3,900,
pooled, no carry-over). So the bill is literally tokens, and the table above is the cost model. The JetBrains plugin
shows a per-turn credit indicator since June 2026; watch it on the first few runs to calibrate. Cheapest practical
models for mechanical loops at the time of writing: Claude Haiku 5.5, GPT-5 mini. Reasoning-heavy phases (planner,
migrator, integration tests): Claude Sonnet 5.x or GPT-5.4 class. Set `model:` per agent once you know which models
are enabled for you; an unknown model name falls back to the default.

## OpenRewrite supply and licensing (verified 2026-10-16; read before the first run)

Three things changed in 2026 that must be settled before agents rely on recipes:

1. **Artifacts left Maven Central.** OpenRewrite stopped publishing to Central in August 2026 (Sonatype publishing
   limits). New releases come from the authenticated "Code Genome Project" repository
   `https://artifacts.codegenomeproject.org/maven`. Apache-2.0 recipes are available to any authenticated user; MSAL
   recipes are listed there as customers-only, while older MSAL versions remain on Central. Ask the Nexus/Artifactory
   team to add it as a proxy repository (HTTP Basic, token as password, ordered below internal repos and above Central;
   a 404 on the connection test is expected, verify with `.../org/openrewrite/rewrite-core/maven-metadata.xml`).
   `recipeArtifactCoordinates` resolve through `<repository>` entries in `settings.xml`, not `<pluginRepository>`.
   Until that exists, `scripts/rewrite.sh` defaults to the last Central versions, which work from a plain Central mirror.
2. **Licence tiers.** Check once with legal, then record the decision here.
   - Apache 2.0: core (`org.openrewrite:rewrite-*`, building blocks like `ChangeType`, `RemoveUnusedImports`,
     `UpgradeParentVersion`), Maven/Gradle plugins, `rewrite-java-dependencies` (`UpgradeDependencyVersion`,
     `UpgradeTransitiveDependencyVersion`, `ChangeDependency`, `DependencyInsight`), `rewrite-jackson`, `rewrite-quarkus`,
     `rewrite-micronaut`, `rewrite-third-party`.
   - Moderne Source Available License (MSAL): `rewrite-migrate-java`, `rewrite-spring`, `rewrite-testing-frameworks`,
     `rewrite-static-analysis`, `rewrite-logging-frameworks`, `rewrite-hibernate`, `rewrite-apache`, `rewrite-joda`.
     Companies may run them on their own private code; offering them as a service or charging clients to run them is
     prohibited. Consultancies working on a client's code need the client's own entitlement.
   - Moderne Proprietary (subscription): `rewrite-java-security` (which now also holds `DependencyVulnerabilityCheck`,
     `DependencyLicenseCheck`, `RemoveUnusedDependencies`), every `io.moderne.recipe:*` artifact (Spring Boot 4.1/4.2
     upgrades, "Moderne Edition" composites), and the Moderne CLI for private repositories.
   The agents are written so that everything essential works with Apache + MSAL. Proprietary recipes are marked as
   optional in `security-fixer` and `rewrite.yml`.
3. **Run from the reactor root.** The Maven plugin parses the whole multi-module reactor and runs recipes once over
   the combined model; `-pl <module>` gives a partial model and is unsupported. Scope with `preconditions` in
   `rewrite.yml`, or revert out-of-scope modules afterwards. Budget 8 GB heap for large reactors (`MAVEN_OPTS`). Every
   run rebuilds the model, so bundle several recipes into one composite instead of running them one by one. Unresolved
   dependencies silently reduce matches: all project dependencies must resolve from the developer's mirror.

Gradle (default here): `scripts/rewrite.sh` applies the plugin through `scripts/rewrite-init.gradle`, so no build file
changes; patch at `build/reports/rewrite/rewrite.patch`, data tables under `build/reports/rewrite/datatables/`. Init
scripts cannot read `gradle.properties`, so Code Genome credentials come from `CODE_GENOME_USERNAME` /
`CODE_GENOME_TOKEN` environment variables. If your `~/.gradle/init.d` already redirects repositories to the corporate
mirror, set `-Drewrite.pluginRepo=<mirror url>` via `REWRITE_PLUGIN_REPO` or edit the init script once.

## Versions to pin (Maven Central column works from a Central-only mirror; Code Genome column needs the proxy above)

| Artifact | Last on Maven Central (date) | Current on Code Genome |
|---|---|---|
| `org.openrewrite.maven:rewrite-maven-plugin` | 6.46.1 (2026-08-12; depends on `rewrite-bom` 8.89.0, on Central) | 6.50.0 |
| Gradle plugin `org.openrewrite.rewrite` | **7.39.0** usable from public repos (7.40.0 and 7.41.0 are on the Plugin Portal but need `rewrite-bom` 8.91.0, which is Code Genome only; verified 2026-10-17) | 7.44.1 |
| `org.openrewrite.recipe:rewrite-recipe-bom` | 3.38.0 (2026-08-26) | 3.41.0 |
| `rewrite-migrate-java` | 3.42.1 | 3.46.0 |
| `rewrite-spring` | 6.37.1 | 6.41.0 |
| `rewrite-testing-frameworks` | 3.44.0 | 3.49.0 |
| `rewrite-java-dependencies` | 1.60.2 | 1.64.0 |
| `rewrite-static-analysis` | 2.41.1 | 2.45.0 |
| `rewrite-logging-frameworks` | 3.32.0 | 3.34.1 |
| `rewrite-java-security` (proprietary) | 3.38.1 | 3.43.0 |
| `rewrite-hibernate` / `rewrite-jackson` / `rewrite-apache` / `rewrite-joda` | see Central metadata | 2.27.0 / 1.31.0 / 2.34.0 / 0.12.0 |

`scripts/rewrite.sh` uses `RELEASE` for recipe artifacts by default, which resolves to whatever your mirror can see.
For reproducible CI runs export `REWRITE_RECIPE_VERSION` or pass full `g:a:v` coordinates.

Recipe catalog moved from docs.openrewrite.org to `https://docs.moderne.io/user-documentation/recipes/recipe-catalog`;
running/reference docs (plugins, `rewrite.yml` syntax, FAQ) stay on docs.openrewrite.org.

## Client support (verified 2026-10-16 against docs.github.com, code.visualstudio.com and the JetBrains plugin changelog)

| Feature | VS Code | JetBrains plugin (latest 1.19.1, 2026-10-13) | Copilot coding agent (cloud) |
|---|---|---|---|
| `.github/copilot-instructions.md` | yes | yes (since 1.5.42) | yes |
| `.github/instructions/*.instructions.md` + `applyTo` | yes | yes (1.5.53; `applyTo` bug fixed 1.5.62, so require >= 1.5.62) | yes |
| `AGENTS.md` / `CLAUDE.md` | yes | yes (1.6.1); nested needs a setting | yes, nested |
| `.github/agents/*.agent.md` custom agents | yes | GA 1.6.1 (2026-03-10); docs still say "preview" | yes |
| `tools:` identifiers | VS Code names or GitHub aliases | **unreliable**: open bug microsoft/copilot-intellij-feedback#1573; use GitHub aliases (`read`, `edit`, `search`, `execute`, `agent`) or omit | GitHub aliases |
| `model:` in agent frontmatter | yes | yes | no |
| `handoffs:` | yes | not supported | ignored |
| `.github/prompts/*.prompt.md` | yes, `/name` | yes, type `/` + file name (1.5.55, GA 1.10.0) | no |
| `${input:...}` prompt variables | yes | documented for VS Code only; test once. The model usually understands the literal syntax if it is not expanded | n/a |
| `.github/hooks/hooks.json` (Copilot format) | yes | GA 1.10.0 (plugin notes; cheat sheet lags) | yes, bash only |
| MCP servers, Plan agent, subagents | yes | yes | MCP yes |

Consequences baked into these files: agents use only `name` and `description` (the `tools:` line was removed after a
JetBrains test showed the planner running with no tools and guessing the Java version; read-only behaviour is now
enforced in the agent text and verified by `git status`); prompts use
`agent:` (not the legacy `mode:`); no `handoffs:`; the hook is written in the Copilot `version: 1` format. `argument-hint`
in prompt files is VS Code-only and harmless elsewhere. Agent bodies stay far under the 30,000-character limit.

Admin note: while a JetBrains feature was in preview, tenants on the Business or Enterprise plans needed the "Editor preview
features" policy enabled. If agents or hooks do not appear, ask the Copilot admin before debugging the files.

### Overlap with "GitHub Copilot modernization" for Java

Microsoft ships a separate free IntelliJ plugin (id 28791, "GitHub Copilot modernization", GA, Windows and macOS, needs
IntelliJ 2024.3+ and a Copilot plan). It runs an analyse -> `plan.md` -> transform with build validation -> CVE check ->
`summary.md` flow for JDK 11/17/21/25, Spring Boot up to 4.0, Jakarta EE up to 11, and uses OpenRewrite underneath.
Where it is available, use it for the **first big hop** of a Java or Spring Boot upgrade and keep the `upgrader` agent
for the residue, multi-module sequencing, and anything the tool does not cover (internal libraries, Gradle Kotlin DSL,
Linux workstations). The two do not conflict: the modernization plugin reads `copilot-instructions.md` too.

Fallback if your JetBrains version does not show custom agents: keep the agent files (they cost nothing when not
loaded), and run the prompt files instead. Each prompt file names its agent; where that is unsupported, paste the
agent file's content as the first message of a new chat. Same instructions, one extra paste.

## Updating a repository that already has the pack

Copy `.github/`, `scripts/` and `rewrite.yml` over the installed copy, then run `scripts/setup-check.sh`. Three things
need a hand, because the team owns them:

- **Files your team edited.** `.github/AGENT-RULES.md`, `.github/LOGGING-POLICY.md`, `.github/TEST-CASES.md`,
  `.github/INTEGRATION-TEST-POLICY.md`, the stack block of `copilot-instructions.md` and `rewrite.yml` hold your own
  values. Keep your copy and take over only what is new: in `AGENT-RULES.md` the header (a rule is a list line outside
  the comments) and section 1b (the optional `- gates: merge-when-no-questions` line); in `TEST-CASES.md` the opening
  paragraph (keep sections 3 and 4 last, `/unit-tests` reads from section 3 on) and the last bullet of section 4; in `INTEGRATION-TEST-POLICY.md`
  section 6 (tests pass in parallel, one shared substitute instead of a `@MockitoBean` per class, the narrowest slice
  for a flow one layer proves).
- **New files.** `.github/RECIPES.md`, `.github/DOC-FORMATS.md`, `scripts/preflight.sh`, `scripts/checkpoint.sh`,
  `scripts/deps-init.gradle`, `scripts/test-init.gradle`, `docs/CVE-MANUAL-STEPS.md`, and a `.gitattributes` in
  `scripts/` and `.github/hooks/` that keeps the shell files on LF line endings on Windows. An agent file without the
  new scripts beside it stops at its first call.
- **Unfinished tasks.** A folder under `.agent-work/` written by the earlier version continues with `/resume` as before.

What behaves differently after the update:

| Area | Before | Now |
|---|---|---|
| Start of a run | about a dozen file reads and four file creations | one call, `scripts/preflight.sh`; its output is the source of the facts |
| Commit point | compile, tests and checks as separate calls | one call, `scripts/checkpoint.sh`, ending in `CHECKPOINT: PASS` or `FAIL` |
| Gates | G1 and G2 | unchanged: two stops in two messages; one stop when nothing is open only with the opt-in line |
| Recipe table, format rules | inside the upgrader, migrator and docs-writer files | `.github/RECIPES.md` and `.github/DOC-FORMATS.md`, read by `grep` |
| `/fix-logs` theme order | config, recipe, PII, levels, noise, messages | config, PII, recipe, levels, noise, messages: no commit carries a blocked line |
| `/resume` after the task changed a build file | the setup gate asked for a new setup check first | continues, and says so; the next new task asks for the setup check |
| Planner hand-over | a pasted prompt for the next agent | `/resume .agent-work/<folder>` in a new chat: the executing agent continues in the planner's folder |
| A second task with the same name on one day | not defined | the finished folder stays, the new one gets a number (`-2`, `-3`) |
| Per-class coverage | `CoverageGaps` on the module's report, filtered by `grep` | `checkpoint.sh --coverage <Class>`: the class by the tests of that run |
| Proof of a dependency fix | `dep-path.sh` after the change | `checkpoint.sh --dep <g:a>:<version>` fails when any module resolves another version |
| CVE triage, repository access | every run read the repository again; one refused POM stopped the run | answers kept in `<user home>/.cache/bomfix`; a refused POM is a note, the triage goes on; an unreachable repository ends it with exit status 3 |
| Single-project Gradle build | setup check failed | supported: pass `.` as the module |
| Script output | | `jdk-check.sh` groups by API; `TestMatrix` prints a legend, and one line per class for a module; `log-lint.sh` adds `WARN info-in-loop` and `--counts` |

## Assumptions baked in (change if wrong)

- Gradle multi-project with wrapper and a version catalog (default). Maven multi-module with wrapper also works: scripts detect `pom.xml`; the agents name the Maven equivalent wherever the vocabulary differs. Set `BUILD_TOOL=maven` to force it when both files exist.
- Spring Boot application(s), JUnit 5 + Mockito + AssertJ, JaCoCo XML at `<module>/build/reports/jacoco/test/jacocoTestReport.xml` (Maven: `target/site/jacoco/jacoco.xml`), integration tests in an `integrationTest` task (Maven: failsafe).
- A corporate artifact mirror; no direct Central or Plugin Portal access (hence `--offline` / `-o` defaults and no `-U`). Set `BUILD_OFFLINE=""` for a run that needs downloads.
- Gradle Groovy or Kotlin DSL both work for the scripts; OpenRewrite recipes edit both. Note the vendor "Copilot modernization" plugin does not support the Kotlin DSL, these agents do.
- Scanner output can be exported as CSV with group, artifact, version, CVE, severity, fix version columns (names are matched case-insensitively, spaces ignored).

## Open questions for the repo owner

1. Gradle or Maven per repository, Groovy or Kotlin DSL, project count, and whether a convention plugin (`buildSrc` / `build-logic`) owns the toolchain and test configuration.
2. Exact current/target Java and Spring Boot versions (fills the stack block and picks the recipe hops).
3. Scanner in use and its export format (adjust `CveTriage` column mapping once).
4. Whether PIT is or can be added (test-engineer's quality gate uses it when present).
5. Whether `.github/` can be committed to every repo or must live in the org-level `.github` / `.github-private` repository (org agents go in `/agents/NAME.md` there; repo files override org files).
6. Which Copilot models are enabled; set `model:` per agent accordingly (planner strong, upgrader/security-fixer cheaper, test-engineer strong for ITs).
7. Nexus/Artifactory: can the Code Genome repository be proxied (token-based), or do we stay on the August-2026 Central versions? What heap can developer machines give OpenRewrite (`rewrite.sh` asks for at least 4g; `REWRITE_MIN_HEAP=8g` for a large build)?
8. Legal: confirm MSAL use on your own code is acceptable, and whether a Moderne subscription exists (unlocks `DependencyVulnerabilityCheck`, security recipes, Spring Boot 4.1+ composites, and the CLI for private repos).
9. If the vendor route is preferred: the free "GitHub Copilot modernization" IntelliJ plugin covers Java and Spring Boot upgrades end to end; these agents then handle residue, migrations, CVEs, and tests.
