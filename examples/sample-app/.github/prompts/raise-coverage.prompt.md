---
description: "Raise a module's coverage to a target by testing the riskiest under-covered classes first"
agent: test-engineer
argument-hint: "module | target percent | max classes - e.g. billing | 75 | 6"
---
Raise line coverage of module `${input:module}` to ${input:target:75}% working through at most ${input:max:6} classes.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task coverage-${input:module}`. Then the dialect, as the agent describes.
2. Gap list, one call: `bash -c "./gradlew --offline -q :${input:module}:test :${input:module}:jacocoTestReport; java scripts/CoverageGaps.java all ${input:target:75} 15"`.
   - Maven: `./mvnw -o -q -pl ${input:module} -am verify -DskipITs` as the first part.
   - Record the summary line and the rows in `facts.md`: they are the "before" of the module and of every class.
   - If no report appears, the JaCoCo XML report is off: ask to enable `reports.xml.required = true` rather than guessing coverage.
3. From that list:
   - Keep classes with real logic: services, domain objects with behaviour, validators, mappers with branching, repositories with custom queries.
   - Skip, and say you skipped: DTOs, configuration, generated code, `main` classes, Lombok-only classes, thin controllers that only delegate (those get an integration slice instead).
4. **G1**: show the ordered target list, at most ${input:max:6} classes, with the uncovered method names. WAIT for my confirmation.
5. **G2**: the plan: one step per class in that order, each with its checkpoint call and its commit point, then the end call of step 7. WAIT.
6. One class per iteration, by the agent's iteration, with `--coverage <Class>` on its checkpoint call: the class's coverage before and after, and a COMMIT POINT each.
   - Stop early when the module target is reached or the list is exhausted. Between classes, estimate the module's figure: the covered lines of the step 2 summary line plus, per class done, the drop in its missed lines.
7. End, one call: the command of step 2 again. It is the one whole-module run after the tests were written and gives the measured numbers.
8. Report: the agent's table per class, and the module's coverage before and after, from the two runs of that command.
