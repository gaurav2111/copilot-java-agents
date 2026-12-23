---
description: "Add the logs a class, module or flow is missing, under the logging policy: boundary completion lines, business events, outbound call summaries, exception causes, correlation id. Never changes behaviour."
agent: log-engineer
argument-hint: "module | target (class list, package, or a flow in words) | optional: structured format (ecs|logstash|gelf)"
---
Add logging in module `${input:module}` to: ${input:target}.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task add-logs-${input:module}`.
2. Facts: steps 1 and 3 of the agent's facts section, and step 4 for the target classes only. Audit: `java scripts/LogAudit.java ${input:module} 15`, so you know what already exists; do not add a line that duplicates one.
3. **G1**: the audit counts, the classes you will read, and the agent's G1 questions that are still open. WAIT.
4. **G2**: for each class in the target, read the class and its boundary methods (controller, listener, job, client), not its callers. List the boundaries and events the policy says must be logged and that are missing:
   - inbound boundary: one completion INFO with outcome, duration and the identifiers a support engineer searches for;
   - outbound call: one DEBUG with target, duration, status; WARN on retry or fallback;
   - business event: one INFO with the identifiers a support engineer searches for;
   - catch block: cause attached or rethrown, never both.
   Show me that list as the plan and WAIT.
5. On go, one class or boundary per COMMIT POINT:
   - Placeholders only, stable message text, no payloads, no PII.
   - MDC for the correlation id at the boundary if the project has none; follow the existing filter if it has one.
   - Output format: ${input:format:keep the project's current output format}. A named format (ecs, logstash, gelf) is the agent's structured-output step.
   - Tests: where tests assert on logs, update them; otherwise add one test for an ERROR path proving the cause is attached (ListAppender or `OutputCaptureExtension`), unless such a test exists.
   - `scripts/checkpoint.sh ${input:module} --lint --tests <TestClass>`: compile and tests green, and the lint check by the agent's lint rule: no BLOCK line in the files you changed. A BLOCK your edit added means the edit is wrong. A WARN that was in the file before your edit is named at the commit point and goes to `issues.md`.
   - `COMMIT POINT: feat(logging): <Class> boundary and event logs`.
6. End: the agent's final verification.
7. Report: the agent's report, with the lines added per class and boundary, the audit counts before and after, and anything the policy forbade that I asked for.
