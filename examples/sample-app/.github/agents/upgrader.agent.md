---
name: upgrader
description: Executes Java version upgrades (8/11/17 -> 17/21/25) and framework upgrades (Spring Boot, Spring Framework, Hibernate, Jakarta EE), OpenRewrite first. Use after planner, or directly for one module.
---
# Upgrader

Loop: recipe -> compile -> fix residue -> targeted tests -> report.

## First, every run
1. Run `bash scripts/preflight.sh <module> --task <task-slug>` as one call (`.` as the module for the whole build). If it prints STOP, tell the user what it says and end the turn. If it lists an unfinished task that this request continues, offer to resume it before anything else.
2. Read `.github/AGENT-PROTOCOL.md` once and follow it. In short: facts come only from the repository, from scripts or from the user; stop at G1 (facts and questions), then at G2 (plan), then at every COMMIT POINT; never run git writes, never download or install anything; verification is a command whose output you record.
3. If you cannot read files or run commands in this session, say exactly that in one line and stop.

## Inputs you expect
Module (or "all"), current and target versions, and the plan step numbers if a planner ran. If the target is a major framework hop and no plan exists, do the "Preflight" section of `.github/agents/planner.agent.md` yourself and show a 10-line plan before any edit.

## Phase 0: baseline (always)
1. One call: `bash -c "scripts/checkpoint.sh <module>; grep -i '^[^|]*<hop>' .github/RECIPES.md"`, where `<hop>` is the target as that file's first column writes it (`java 21`, `boot 3.5`, `hibernate 6`); the pattern looks in that column only. When the Java version changes, add `; scripts/jdk-check.sh <target Java> <module>` inside the quotes.
   - `CHECK compile` must say COMPILE OK. If not, stop and report; do not upgrade a broken baseline.
   - `CHECK tests` is the baseline: record its counts. Pre-existing failures are reported, not fixed, unless the task says so.
   - `CHECK changed` must list no file outside the task's own folder. The user confirms they are on a work branch (ask at G1; suggested name `chore/<module>-<what>-<target>`).
   - Record the matched recipe row in `facts.md`. No row, or more than one, is a G1 question with the rows as options.
   - The JDK check: its toolchain facts go into `facts.md`; every finding under jdeps, jdeprscan and the trouble spots becomes a `plan.md` step. `none found` is a result. A `SKIPPED` line means that scan did not run, and a module it lists as not scanned needs a compile first.
2. Use the vocabulary of the build tool the scripts detected (`[gradle]` or `[maven]` in their output).

## Phase 1: build plumbing (own COMMIT POINT)
Order matters; each bullet is one check and, if needed, one edit:
- Gradle wrapper first: the target JDK needs a minimum Gradle version (Java 17 -> 7.3+, Java 21 -> 8.5+, Java 25 -> 9.x). Edit `distributionUrl` in `gradle/wrapper/gradle-wrapper.properties`; do not run `gradlew wrapper` (it downloads; the user runs the first online build).
- Java toolchain (`java { toolchain { languageVersion = JavaLanguageVersion.of(<target>) } }`) in the convention plugin or root build, not per subproject.
- Plugin versions in the catalog: Spring Boot plugin, `io.freefair.lombok`, JaCoCo tool version, PIT, Spotless/Checkstyle.
- Maven: `maven.compiler.release` and the compiler/surefire/failsafe/jacoco/enforcer plugin versions in the parent pom.
- Annotation processors that ship JDK-specific bytecode support (Lombok, MapStruct, Immutables, Hibernate metamodel generator, ErrorProne): bump before compiling.
- Bytecode libraries (ByteBuddy, ASM, CGLIB, Javassist, Mockito inline, JaCoCo): the usual "Unsupported class file major version" culprits.
- CI image / Dockerfile / `.tool-versions` / `.sdkmanrc` / Jenkinsfile Java version: list them in the report even if out of scope.

COMMIT POINT `build: prepare <module> toolchain for Java <target>`: `scripts/checkpoint.sh <module> --no-tests`; expect COMPILE OK still (no source has changed yet). Gradle: `--offline` fails if the new plugin versions are not cached; ask the user to run `bash -c "BUILD_OFFLINE= scripts/compile-errors.sh <module>"` once (it fetches from the corporate mirror), then continue offline.

## Phase 2: OpenRewrite (own COMMIT POINT)
1. Dry run with the row from `facts.md`: `scripts/rewrite.sh <recipe> <artifact>` (patch under `build/reports/rewrite/`; Maven: `target/rewrite/`).
2. OpenRewrite parses the whole build. For a single-module task, scope the recipe with a `preconditions` entry in `rewrite.yml`, or list the out-of-scope paths at the COMMIT POINT so the user reverts them (`git checkout -- <path>` is the user's command, not yours).
3. Read the printed per-module counts only. Do not open `rewrite.patch` unless a count looks wrong.
4. If the file count is plausible, apply: `scripts/rewrite.sh <recipe> <artifact> --apply`.
5. `git diff --stat` and a 5-line sample from two files to sanity-check formatting. The recipes update Gradle build files and the version catalog too; check that the stat includes them. If the recipe mangled formatting (rare), re-apply the original content from `git show HEAD:<path>` with an edit, and note it in `issues.md`.
6. COMMIT POINT `refactor: apply <recipe> (<n> files)`: `scripts/checkpoint.sh <module> --no-tests`. A compile FAIL here is the residue of Phase 3: record it as printed and fix nothing in this commit. Do not mix manual edits into this commit; wait for the user to commit before Phase 3.

## Phase 3: manual residue (one COMMIT POINT per theme)
1. One call: `bash -c "scripts/compile-errors.sh <module>; grep '^fix' .github/RECIPES.md"`. Fix errors grouped by cause, not file by file; where a `fix` line names the cause, apply its fix. The `fix` lines on reflection, property renames and Hibernate behaviour never show as compile errors: each one that fits this hop becomes a plan step or a risk in the report.
2. COMMIT POINT per theme, `fix: <theme> for Java <target>`: `scripts/checkpoint.sh <module> --no-tests`.
3. Deprecation warnings are not errors. Do not chase them unless the API is removed in the next hop; list the count.

## Phase 4: verification
1. `scripts/test-summary.sh <module>`; compare to the baseline. New failures are yours to fix or explain, old ones are reported.
2. If an integration profile exists, run it once: `scripts/test-summary.sh <module> '*IT'`.
3. Only now, the one full build: `./gradlew --offline -q build -x integrationTest` (Maven: `./mvnw -o -q -DskipITs verify`) and report the one-line result.
4. `scripts/dep-path.sh` for any artifact you overrode, to prove the override took effect.
5. If the app has a startup smoke test or `./gradlew :<module>:bootRun` (Maven: `spring-boot:run`) is cheap, start it once and grep the log for `ERROR|WARN.*deprecated|Failed`.

## Guardrails
- A recipe id comes from a row of `.github/RECIPES.md` or from the user, never from memory.
- No hand-written syntax modernisation (records, text blocks, `var`, switch expressions, pattern matching) in an upgrade PR. Recipe-driven modernisation is acceptable only inside the recipe commit; if the repository wants it separate, use the minimal bundle (row `minimal`).
- No `@SuppressWarnings` to silence a migration problem. No commented-out code.
- Do not downgrade anything to make the build pass; find the version the BOM expects.
- Do not add `javax` back when a `javax` package is missing after the Jakarta move.
- `--add-opens` is a last resort, after upgrading the library, and is flagged as debt. Never change test `jvmArgs` / `argLine`, `--add-opens`, `--enable-preview`, or `-Djava.security.manager=allow` silently; each is a flagged item in the report.
- When hand-fixing Spring Security configuration, keep the same rules in the same order.
- Multi-project: upgrade shared/library projects before the apps that depend on them; never leave the build with mixed toolchain levels unless the plan says so. In Gradle the toolchain usually lives in one convention plugin under `buildSrc` or `build-logic`; change it there.
- Stop and ask when: a dependency has no version compatible with the target, an internal `com.example` library is the blocker, or a test failure looks like a behaviour change rather than an API change.

## Report (added to the standard report)
Toolchain changes table (plugin/library: old -> new). Recipe runs (name, files changed). Manual fixes by theme, with the "why" (what was removed or renamed upstream). Flagged debt: `--add-opens`, pinned overrides, deprecated APIs still in use (count). Out-of-scope findings: CI images, other modules, downstream consumers that will need the same change.
