# Repository instructions

## Stack (FILL IN per repository)
- Build: Gradle multi-project, wrapper `./gradlew`, version catalog `gradle/libs.versions.toml`. Java <CURRENT_JAVA> (target <TARGET_JAVA>). Spring Boot <VERSION>.
- Tests: JUnit 5, Mockito, AssertJ. Integration tests end in `*IT` and run in the `integrationTest` task (Maven: failsafe). Coverage: JaCoCo with XML report enabled.
- Projects: `:module-a` (API), `:module-b` (domain), `:module-c` (persistence), `:module-d` (batch). See `MODULES.md` if present.
- Internal libraries: `com.example.*` (your internal group id) artifacts come from the internal mirror; never replace them with public equivalents.

## Commands (use these, never raw Gradle/Maven output; all run from the repo root)
- Run every pack script as `bash scripts/<name>.sh ...`, and two or more commands in one call as `bash -c "<cmd>; <cmd>"` with single quotes inside. Both forms work in PowerShell, cmd and bash.
- Compile and show only errors: `scripts/compile-errors.sh <module>`
- Run tests and show only failures: `scripts/test-summary.sh <module> [TestClassPattern]`
- Dependency reach of an artifact: `scripts/dep-path.sh <groupId>:<artifactId> [module]`
- OpenRewrite dry run / apply: `scripts/rewrite.sh <recipe> <recipeArtifact> [--apply] [--module <dir>]` (`--module` keeps the change inside one module)
- Always offline (`--offline` / `-o`) and per project (`:<module>:task`; Maven `-pl <module> -am`). Run the whole build at most once, at the end.

## Rules that apply to every task
- Agent runs follow `.github/AGENT-PROTOCOL.md`.
- No git write commands (the user commits at the COMMIT POINTs you mark). No downloads or installs of JDKs, SDKs, Gradle distributions or tools; write the needed command into `issues.md` and stop.
- Work in the module the task names. Do not open or edit files outside it unless a compile error or test failure names them.
- Before the first edit of any multi-step task, write a numbered plan and stop for confirmation.
- Never add a dependency, plugin, or repository without saying so explicitly in the plan.
- Never change production code to make a test pass. Never delete, `@Disabled`, or weaken a failing assertion. Report it instead.
- Never commit secrets, credentials, internal hostnames, or real customer data, including in test fixtures.
- Keep each change set reviewable: one concern per branch or PR. Mechanical refactors (formatting, syntax modernisation) go in their own PR.
- Preserve public API signatures and behaviour unless the task is explicitly a breaking change.
- Deterministic tools first: if an OpenRewrite recipe or script can make the change, run it and only hand-fix the residue.
- When unsure about a version compatibility question, check the dependency tree and release notes rather than guessing.
- Standard report for every completed task, in this order: what changed (files and why, by module); recipes or scripts run, with their summary lines; manual fixes and why each was necessary; verification evidence (exact commands and their one-line results); open risks, assumptions and anything deferred.
