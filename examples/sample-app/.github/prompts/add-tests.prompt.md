---
description: "Write unit tests for one or more named production classes"
agent: test-engineer
argument-hint: "module ClassA,ClassB"
---
Write unit tests in module `${input:module}` for: ${input:classes}.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task add-tests-${input:module}`. Then the dialect first: name the exemplar you mirrored.
2. Before the first edit, the coverage of each named class as it stands: `java scripts/CoverageGaps.java "**" --class <Class>` (several classes: one `bash -c "...; ..."` call, with `'**'` inside). No report found: the before value is `no report`.
3. **G1**: the exemplar, the coverage before, and what is open (a class that cannot be tested without a seam, a test dependency that is missing). WAIT.
4. **G2**, for each class, by the agent's iteration: list the behaviours as test names and WAIT for my OK on the list. Then write, run only that test class with `--coverage <Class>` on the checkpoint call, and report the coverage of that class before and after.

Do not touch production code.
