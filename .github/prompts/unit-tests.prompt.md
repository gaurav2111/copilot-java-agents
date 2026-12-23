---
description: "Write complete unit tests for a method, a class, a package or a whole module: every public method against every input case and behaviour case that applies, tracked by the case matrix tool"
agent: test-engineer
argument-hint: "module | target: Class, Class#method, a package (com.x.y) or 'all' | optional: style (parameterized or per-case) | optional: max classes per batch"
---
Write complete unit tests in module `${input:module}` for `${input:target:all}`. Style: ${input:style:parameterized}. Batch size for a package or 'all': ${input:batch:5} classes.

Completeness is defined by the case matrix, not by coverage: every public method, every case key that applies to its parameters and its behaviour, each either tested or listed as not applicable with a reason.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task unit-tests-${input:module}`. Then the dialect: one exemplar test in the module; name it.
2. Matrix: `java scripts/TestMatrix.java ${input:module} ${input:target:all}` (omit the target for 'all'). Record its summary line in `facts.md`.
   - A class or method target prints the method rows and `legend:` lines with the meaning of every case key that appears. The legend is your key reference.
   - A package or 'all' prints one line per class, ranked by missing cases, at most 30. The full matrix goes to `build/test-matrix.csv`, which you do not open.
   - For a package or 'all', if a JaCoCo report exists, also run `java scripts/CoverageGaps.java "**" 100 30` and order the classes by that ranking; otherwise by the missing count.
3. Catalogue: `.github/TEST-CASES.md`, once, if not already read.
   - Read it as a line range, from the heading `## 3. What does not need a test` to the end (line 37 in the shipped file). Never the whole file.
   - Section 3 gives the not-applicable reasons, section 4 how to write the tests.
   - Sections 1 and 2 only for a key the legend leaves unclear.
4. **G1**: show the summary, the ordered class list with the number of missing cases per class, and the classes you will skip under section 3 (accessors, DTOs, configuration, `main`).
   - Ask, as numbered options: the order, anything to exclude, and whether a production bug found on the way is to be reported only or also filed.
   - WAIT.
5. **G2**: the plan: one step per class in the answered order, each with its checkpoint call and its commit point, and where a batch ends. WAIT.
6. Per class, one at a time, by the agent's iteration:
   - Rows: for a package or 'all', `java scripts/TestMatrix.java ${input:module} <Class>` first, with `--no-legend` from the second class on. The rows are the behaviour list: every key becomes a test or a not-applicable line.
   - Write the tests as section 4 says, in the style above. Cases that do not apply go into a comment block at the top of the test class, in the form section 4 gives, with the section 3 reason, so the next run of the matrix and the next reader see the decision.
   - `scripts/checkpoint.sh ${input:module} --tests <TestClass> --matrix <Class>` until it passes. The matrix line is the "after".
   - `COMMIT POINT: test(<module>): <Class> cases <before>/<total> -> <after>/<total>`. No coverage call per class.
7. After each batch of ${input:batch:5} classes, one call:
   - `scripts/checkpoint.sh ${input:module}` for the module's whole test task;
   - when the module has a JaCoCo report, the same with the report and the gaps: `bash -c "scripts/checkpoint.sh ${input:module}; ./gradlew --offline -q :${input:module}:jacocoTestReport; java scripts/CoverageGaps.java '**' 100 30"` (Maven: without the `./gradlew` part; the test run wrote the report).
   - Coverage is reported here, once per batch. Then the next batch after my go.
8. Report: per class the cases covered before and after and the tests added; per batch the line coverage and the missed branches of its classes, when a report exists; then the agent's lists (production bugs with the test kept and `@Disabled("BUG-...: ...")`, refactors proposed, classes skipped and why).
