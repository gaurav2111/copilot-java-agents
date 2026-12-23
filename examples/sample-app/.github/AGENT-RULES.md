# Agent rules for this repository (owned by the team, not by the agents)

`scripts/preflight.sh` prints the rules of this file to every agent at the start of every run. A rule is a list line
(`- ...`) outside the `<!-- -->` comments. Everything else in this file is explanation for people and does not reach
the agents. Edit it freely; the agents never do.
Three strengths of rule exist. Per-task decisions are the third and live in `.agent-work/<task>/decisions.md`.

## 1. Hard boundaries (never crossed, whatever the task or the chat says)
An agent that would cross one stops, names the boundary, and ends the step. Lines in the two machine-readable forms
below are ALSO enforced by `.github/hooks/guard.sh`, so the platform blocks them even if the model forgets:
- `- path: <glob>`     any non-read tool call whose arguments mention a path under the glob is denied
- `- command: <regex>` any shell command matching the regex (case-insensitive) is denied
The hook reads these two forms only when the line starts with `- path: ` or `- command: ` in the first column.
Free-text boundaries use `- never:`. Nothing but the agent enforces them; it gets them at the start of every run.

<!-- Examples: uncomment and adapt. Keep this list short; every line costs attention on every run. -->
<!-- - path: payments-core/**                      # owned by another team; never edited by agents -->
<!-- - path: **/db/migration/**                    # schema migrations are written by humans only -->
<!-- - path: **/src/main/resources/application-prod* -->
<!-- - command: (--stacktrace )?-Pprofile=prod     # never run anything against the prod profile -->
<!-- - command: gradlew? +(publish|bootBuildImage|jib) -->
<!-- - never: add a dependency whose groupId is not on the approved list in docs/approved-dependencies.md -->
<!-- - never: change a public REST contract (path, status code, response shape) without a ticket id in the plan -->

## 1a. Upgrade-delta policy for CVE fixes (read by `scripts/cve-flow.sh` and the security-fixer)
One line, three classes. The class is the size of the version hop the fix needs, measured on the thing that actually
changes: the BOM release, the direct dependency, or the parent of a transitive. Actions: `apply` (goes into the plan
without a question), `ask` (a G1 question), `separate-task` (never changed inside /fix-cves; filed as an upgrade task
with the facts attached). `scripts/cve-flow.sh --delta ...` overrides this line for one run. A major hop is a G1
question in every case, also when this line says `major=apply`.
- cve-delta: patch=apply, minor=ask, major=separate-task

## 1b. Gates
Every agent stops at G1 (facts and questions) and again at G2 (plan), also when no question is open. Uncomment this
line to allow one message with the facts and the plan, and one stop, whenever G1 has no open question.
<!-- - gates: merge-when-no-questions -->

## 2. Standing instructions (always followed; they shape every plan)
Use `- always:`. These go into `facts.md` as constraints and into every `plan.md` as a step or a check.

<!-- - always: run `./gradlew :contracts:test` before any COMMIT POINT that touches `api/` -->
<!-- - always: write PR descriptions in the Jira format from docs/pr-template.md -->
<!-- - always: use the fixture builders in `test-support` instead of constructing entities by hand -->
<!-- - always: ask before touching Kotlin files; the team that owns them reviews separately -->
<!-- - always: keep `module-info.java` unchanged unless the task is explicitly about modules -->

## 3. Per-task decisions
Not written here. The G1 questions and their answers are recorded by the agent in
`.agent-work/<task>/decisions.md`, so the reviewer can see what was decided for that task alone.
