---
description: "Clean up logging in a module or the repository: remove noise, correct levels, sanitise PII and secrets, refactor messages to placeholders and stable text, fix config levels. Measured against the log sink when an export is given."
agent: log-engineer
argument-hint: "module or '.' | optional: sink export CSV | optional: price per GB | optional: target such as '30 percent' or '$40/day'"
---
Fix logging in `${input:scope:.}`${input:export:, using the sink export at ${input:export}}${input:target:. No numeric target; apply the policy}.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:scope:.} --task fix-logs-${input:scope:.}`.
2. Facts, by the agent's facts section, with these commands. Record their summary lines in `facts.md`. The CSVs are for the tools: never read one whole.
   - Audit: `java scripts/LogAudit.java ${input:scope:.} 25 --csv build/log-statements.csv`.
   - If an export is given: `java scripts/LogVolume.java <export> build/log-statements.csv --price-per-gb ${input:price:0.50}`: GB per day, cost per day, top emitters matched to source lines, the share the top 25 carry. Without an export, say that volume is estimated from static weights only.
   - Baseline, one call: `bash -c "scripts/checkpoint.sh ${input:scope:.}; scripts/log-lint.sh ${input:scope:.} --counts"` (compile, tests, and the BLOCK and WARN counts per kind). What fails here is recorded as pre-existing.
3. **G1**: show me counts by level and flag, the top statements, the PII candidates, the config findings, and the measured top emitters if any. Ask the agent's G1 questions that are still open, in any case the list of message texts that alerts or runbooks depend on, and confirm the sink price. WAIT.
4. **G2**: the plan as themes, each its own COMMIT POINT, in this order. A structured format named in the target is one more theme at the end: the agent's structured-output step. WAIT.
   - (a) **Config levels**: a framework package at DEBUG, a root at DEBUG, a profile that leaks DEBUG to production. One line in a config file often removes more volume than fifty code changes.
   - (b) **PII and secrets**: removed or redacted before any other code change, so that no later commit carries one. Any other BLOCK line in the same files goes with them (a `System.out` becomes a logger call). If the audit printed "N more" under its PII candidates, list the rest with `bash -c "grep PII build/log-statements.csv"`.
   - (c) **Recipe pass**, a recipe-only commit: `scripts/rewrite.sh com.example.LoggingHygiene org.openrewrite.recipe:rewrite-logging-frameworks --module ${input:scope:.}`.
     - Dry run first, from the root; read the "in module / outside" counts. After my go, the same command with `--apply`: only the scope's part of the patch is applied, nothing outside it changes.
     - It covers: string concatenation to placeholders, loggers named for the enclosing class and made private, exceptions logged with their cause, `printStackTrace` and `System.out`/`err` to logger calls, `toString()` stripped from arguments, unnecessary `isDebugEnabled` guards removed, catch-block levels.
     - It does not wrap INFO calls in `isInfoEnabled()` guards (clutter at the production level): an expensive argument is removed or moved to DEBUG in theme (d). A `System.out` of a whole object becomes an INFO with a payload: theme (e) deals with it.
     - Message texts the sink groups on do not change, except where concatenation made the text unstable anyway.
     - `COMMIT POINT: refactor(logging): apply LoggingHygiene recipes (<n> files)`.
   - (d) **Levels**:
     - INFO and above inside a loop becomes one line after the loop with a count; hot-path logs go to DEBUG.
     - Entry and exit tracing is removed, or DEBUG if the policy keeps it.
     - A catch block that handles the error logs WARN; one that cannot handle it logs ERROR with the cause, or rethrows.
     - Nothing above INFO for expected business outcomes.
   - (e) **Noise**: of duplicates keep the one with the most context and delete the rest (add a `DuplicateMessageFilter` or the sink's dedupe if the appender lacks one); payload logging becomes identifiers and sizes.
   - (f) **Messages**:
     - Stable text the sink can group on, placeholders for every variable, the identifiers a support engineer searches for (order id, customer id, correlation id).
     - No "Entering", no "called", no exclamation marks, no stack traces at INFO.
     - A reworded message is a new line in the sink: list every rewording in the report.
5. On go, per theme, working down the ranked list (LogVolume if present, else LogAudit):
   - Edit, then `scripts/checkpoint.sh ${input:scope:.} --lint --audit --tests <pattern>`. `<pattern>` names the tests of the code the theme touched and the log-asserting tests from the facts; `--no-tests` only when there are none.
   - Scope `.`: `--tests <pattern>` runs in every module that holds a test class of that name.
   - The lint check follows the agent's lint rule: no BLOCK line in the files the theme changed.
   - After theme (a), rerun the audit command of step 2 once and confirm the config findings are gone. Every other rerun is the `--audit` line.
   - Record the new counts with the step in `plan.md`, COMMIT POINT.
6. End: the agent's final verification, with price `${input:price:0.50}`, and the scope-wide lint in the same call: `bash -c "scripts/checkpoint.sh ${input:scope:.} --audit; scripts/log-lint.sh ${input:scope:.} --counts"`. No BLOCK may be left in the scope; every WARN kind that stays is listed in `issues.md`.
7. Report: the agent's report; top emitters measured from the export, or marked projected; what remains in `issues.md` has an owner.
