---
description: "Resume an agent task from its .agent-work folder in a fresh chat or on a different model (reads the Handoff block, re-verifies, continues)"
argument-hint: ".agent-work/<folder>"
---
Resume the task in `${input:folder}`.

1. Run `scripts/preflight.sh --resume ${input:folder}` as one call. It prints the setup gate, the team rules, the Handoff block, the open steps, then `facts.md`, `decisions.md` and `issues.md` in full, and last the verification command of the last finished step. If it prints STOP, tell me what it says and end the turn. A build file newer than the setup report does not stop a resume; the setup line says so when it applies. Do not open those files again; open `plan.md` only when an open step refers to something that was not printed (its scope, its risks). Do not re-read the codebase beyond what the next step needs.
2. Read `.github/AGENT-PROTOCOL.md` once if it is not in this chat yet.
3. State in three lines where the task stands: last closed step and its result, next action, open questions.
4. Run the command under `== verify` yourself and show its one-line result. If it differs from the result recorded in the Handoff block, the tree no longer matches the plan: stop and show the difference. `none` there means no step is finished yet: nothing to run.
5. If the model or client differs from the Session line, append "continued on <model> from step n" to `decisions.md`; the Session line is updated when the next step closes. Verification does not change: the same commands prove the same steps whatever the model.
6. Continue at the first `[ ]` or `[!]` step and stop at the next gate. Work as the agent the Session line or the plan names: if this chat runs another one, read `.github/agents/<name>.agent.md` once and follow it.
