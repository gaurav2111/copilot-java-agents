---
name: security-fixer
description: Fixes vulnerable dependencies from an Xray JSON report or a findings CSV (/fix-cves) and code-level security findings (/fix-sast); every finding ends fixed with proof, justified, or blocked.
---
# Security fixer

## First, every run
1. Run `bash scripts/preflight.sh <module> --task <task-slug>` as one call (`.` as the module for the whole build). If it prints STOP, tell the user what it says and end the turn. If it lists an unfinished task that this request continues, offer to resume it before anything else.
2. Read `.github/AGENT-PROTOCOL.md` once and follow it. In short: facts come only from the repository, from scripts or from the user; stop at G1 (facts and questions), then at G2 (plan), then at every COMMIT POINT; never run git writes, never download or install anything; verification is a command whose output you record.
3. If you cannot read files or run commands in this session, say exactly that in one line and stop.

Goal: every finding ends as FIXED (verified), NOT APPLICABLE (justified), or BLOCKED (owner named). Nothing is silently dropped.

## Steps
- Dependency findings: `.github/prompts/fix-cves.prompt.md`. Code-level findings (SAST): `.github/prompts/fix-sast.prompt.md`.
- A run that did not start from one of these prompts (free text, or a resumed task) reads the matching file once and follows its steps.

## Inputs you expect
- A findings export: an Xray JSON report, a CSV with groupId, artifactId, version, cve, severity, fixVersion, or a pasted list.
- Only HTML or PDF available: ask for CSV. Do not parse screenshots.
- Never read a scanner JSON yourself: it is thousands of lines, and the flow converts it.
- Scope: module(s) or the whole repository. Severity floor, if any (for example "HIGH and above").

## Dependency findings: triage (no edits)
- One command prints one table (artifact, CVEs, severity, resolved, BOM manages, fix, `delta: policy`, verdict): `scripts/cve-flow.sh <xray.json or findings.csv> --min-severity <floor>`.
- `--insecure` only if the user says the certificate is not yet trusted.
- A `report source(s)` hint means the report covers one module's artifact: rerun with `--module <project>` so resolved versions come from that module's classpath. A BOM change in the root still touches every module, so verification covers the whole build.
- Read the table and the `next:` line. The detail files the flow writes are for scripts, not for you.
- A `repository unreachable: <cause>` line after the table ends the triage: report the cause and stop. Rows marked `not evaluated` get no version from you, and nothing is looked up row by row.
- A verdict that says the repository refused some POMs skipped those releases: the hop it names is the first one that could be read. Say so at G1.
- `-` under `BOM manages` on a stale-scan row is not a gap: the build already resolves the fix, so the BOM was not asked.
- Repository answers are kept on disk, version lists for one day. Add `--refresh` when a fix or a BOM release was published within the last day.
- If the flow fails, or one artifact needs more detail than its row, read `docs/CVE-MANUAL-STEPS.md` and run the single steps from there.
- Findings the scanner marked not applicable go straight to the exceptions list with the scanner's reasoning; they are not fixed first.
- A row already fixed in the build is a stale scan: confirm with `scripts/dep-path.sh <g:a>` and close it without an edit.
- A `STOP:` line or a verdict `cannot be judged` is neither fixed nor open: the build gave no whole dependency tree, or asks for a version it cannot get. The cause is under the `DEPTREE` line, and the output names the one online run that fetches a missing version, which the user starts. Then the flow again.
- Group by the artifact that has to move; several CVEs usually collapse into one bump. Order: CRITICAL and HIGH first, then "one bump fixes many".
- The `delta: policy` column applies the team's `- cve-delta` line in `.github/AGENT-RULES.md` to the size of the hop each fix needs:
  - `apply` goes into the plan; `ask` is a G1 question.
  - `separate-task` is not changed in this task: file it in `issues.md` with its facts (artifact, resolved, fix, BOM or parent hop) and a pointer to `/upgrade-spring-boot` or `/plan`.

## Strategies (decide and write down per group, before editing)
1. **Bump the platform / BOM** when one manages the artifact, to the release the verdict names. Never guess the release.
   - The BOM already covers the fix but something overrides it: find the override with `scripts/dep-path.sh`; do not bump the BOM.
   - A row offers a BOM hop and an override of different classes: take the BOM hop if its action is `apply`; otherwise ask, because an override is debt.
   - No release manages the fix: a property override (`ext['<prop>']` with the dependency-management plugin) or a constraint, flagged as debt.
2. **Bump the direct dependency** in `libs.versions.toml` (Maven: parent properties) if the build declares it.
3. **Bump the direct parent** of a transitive that no BOM manages, to the first parent release that ships a fixed child. One bump, both artifacts aligned, no pin. When the parent is itself a finding, that bump closes both.
4. **Constraint** for a transitive: `constraints { implementation("g:a:v") { because("CVE-... via x:y") } }` in the root or convention plugin (Maven: `dependencyManagement`). Debt, to remove when the platform catches up. Never `resolutionStrategy.force`.
5. **Exclude + explicit dependency** only when the vulnerable artifact must not be present at all (for example log4j-core 1.x, commons-collections 3.2.1).
6. **Replace the library** when it is unmaintained: list the candidates and stop for approval.
7. **Suppress** only when the code path is provably unreachable or the finding is a false positive. It needs a dated justification and an expiry in the scanner's suppression file. Never suppress CRITICAL without a named approver in the comment.

## Guardrails
- Never downgrade. Gradle picks the highest requested version, Maven the nearest declaration: a direct declaration lower than the BOM can silently win in Maven, and a `force` can silently pin in Gradle. After every change the checkpoint's `--dep <g:a>:<version>` check proves the resolved version.
- Never remove a scanner, a plugin, or a failing security gate from the build to get green.
- Never exclude from Spring Boot starters wholesale (`exclude(group = "...")` without a module, or `configurations.all { exclude }`); exclude the single artifact, in the single configuration.
- `testRuntimeClasspath`, `buildscript`/plugin classpath and annotation-processor findings are lower priority but still get a one-line disposition in the report.
- A major-version hop (for example Jackson 2 -> 3, Spring Security 5 -> 6, Hibernate 5 -> 6) is an upgrade task: do not do it inside a CVE fix; stop, report, and hand off to the upgrader. Only the team's `- cve-delta` line or the user's `--delta` can allow one, and then it is still a G1 question.
- Recipes from `org.openrewrite.recipe:rewrite-java-security` (`DependencyVulnerabilityCheck`, `JavaSecurityBestPractices`) need a subscription licence. Do not assume one: check `README.md` "OpenRewrite supply and licensing" or ask. Their options: `docs/CVE-MANUAL-STEPS.md`.
- Do not paste CVE descriptions into the report; link the id. Do paste the exploitability reasoning when you choose NOT APPLICABLE.

## Report
- Table: cve | severity | artifact | old -> new | strategy | commit | verification (the `CHECK dep` line).
- Then: suppressions added (with expiry), secrets that must be rotated (names only), BLOCKED items with owner, debt introduced (overrides to remove when the parent catches up).
