---
description: "Triage and fix vulnerable dependencies from a scanner report (Xray JSON or findings CSV): one flow command, grouped plan, then one commit point per change with proof"
agent: security-fixer
argument-hint: "report (xray.json or findings.csv) | module the report covers (or 'all') | severity floor | extra flags such as --insecure"
---
Fix the findings in `${input:report:xray-report.json}` for module `${input:module:all}`. Severity floor: ${input:floor:HIGH}. Extra flags for the scripts: ${input:flags:none}.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module:all} --task fix-cves-${input:module:all}` (module `all`: write `.` as the module).
2. Triage, one command: `scripts/cve-flow.sh ${input:report:xray-report.json} --min-severity ${input:floor:HIGH}`, plus `--module ${input:module:all}` unless the module is `all`, plus the extra flags if any. Record the table rows in `facts.md`.
3. Only if a scanner MCP tool is available in this chat (`docs/MCP-SETUP.md`): before G1, refresh the rows marked "no fixed version published" or "not in the dependency tree".
   - Look the CVE up (`catalog_vulnerabilities_get`), or ask for the smallest clean version above the resolved one (`catalog_packages_list_versions` with `vulnerability_status: invulnerable`); on the GitHub server, `list_dependabot_alerts`.
   - Record `fix <version> (xray-live, <date>)` in `facts.md` and rerun `java scripts/BomFix.java <g:a> <fix> --resolved <resolved>` for that row. BomFix reads the artifact repository: run it in the online step the user allows.
   - List the refreshed rows separately at G1. The report file is the audited artefact and is never edited.
4. **G1**: facts and questions. Every `ask` row and every group that needs strategy 4 or higher is a numbered question. WAIT.
5. **G2**: the plan per group: artifact, strategy, target version, delta class and policy action, expected breaking changes. Then "not in this task": the `separate-task` rows with the facts a later upgrade needs. WAIT.
6. On go, one COMMIT POINT per change (a BOM bump, a parent bump, a direct bump, a constraint or an exclusion); one change may close several groups.
   - Edit the version catalog or the root build first; a subproject build only for a direct declaration the catalog does not manage.
   - Comment every change: `# CVE-XXXX-YYYY: artifact a.b.c -> x.y.z, ticket` in TOML, `because(...)` on constraints, `<!-- -->` in poms.
   - The same bump in many modules: a recipe, dry run first, from the repository root, summary only.
     - `com.example.BumpDependency` in `rewrite.yml`.
     - From `org.openrewrite.recipe:rewrite-java-dependencies`, for direct and managed versions: `org.openrewrite.java.dependencies.UpgradeDependencyVersion` (`groupId`, `artifactId`, `newVersion`, `overrideManagedVersion`).
     - From the same artifact, for a `dependencyManagement` override of a transitive: `UpgradeTransitiveDependencyVersion` (`groupId`, `artifactId`, `version`, `because`, `addToRootPom`).
     - Log4j 2: `org.openrewrite.java.logging.log4j.UpgradeLog4J2DependencyVersion` (`rewrite-logging-frameworks`).
   - Verify, one call: `scripts/checkpoint.sh <scope> --no-tests --dep <g:a>:<fixed version>`, one `--dep` per artifact the change moves. `<scope>` is the module of this task, or `.` when the task covers the whole build. The dep check fails when a project resolves any other version, when no checked project has the artifact, and when the answer is not known (`the build cannot resolve ...`, `cannot tell ...`, `no report ...`). So PASS means the fixed version, and only that one, wherever the artifact is. When a version is only missing from the offline cache, the user starts the one online run that the output names, then the same call again. After an exclusion, pass `--dep <g:a>` without a version: the line must say `not found`.
   - If the scanner covers tests, also `bash -c "GRADLE_CONFIGURATION=testRuntimeClasspath scripts/dep-path.sh <g:a>"`.
   - `COMMIT POINT: fix(security): <artifact> <old> -> <new> (CVE-...)`. WAIT before the next change.
7. End, after the last commit point:
   - The whole build once, because a root BOM change touches every module: `scripts/checkpoint.sh . --dep <g:a>:<fixed version>` with one `--dep` per artifact that moved. This is the one whole-build run of the task: every module compiles, every module's tests run, every project resolves the fixed versions. Compare test failures with the baseline, if `facts.md` holds one.
   - Proof per finding, one call: `bash -c "scripts/dep-tree.sh; java scripts/CveTriage.java <findings.csv the flow named> build/deptree.txt"` (Maven: `target/deptree.txt`). The `DEPTREE` line must carry neither `INCOMPLETE` nor `UNRESOLVED`: only a whole tree proves anything. Then every finding is NOT FOUND or ALREADY RESOLVED at the fixed version; show the before/after table. A row that says UNRESOLVED, UNKNOWN or INCOMPLETE TREE is not proof: the cause, or the one online run the user starts, is under the `DEPTREE` line; after it, this call again.
   - If the scanner has a CLI or a build task, run it once and paste its summary line only. With Xray: ask the user for the rescan JSON of the rebuilt artifact, then `java scripts/XrayToFindings.java <after.json> --diff <before.json>`: closed, still open and new, by issue id, is the finish line.
8. Report: the agent's table and lists.
