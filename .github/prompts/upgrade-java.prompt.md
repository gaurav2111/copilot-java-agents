---
description: "Upgrade a module to a target Java version (recipe first, residue second)"
agent: upgrader
argument-hint: "module | target Java version - e.g. order-service | 21"
---
Upgrade module `${input:module}` from its current Java version to Java ${input:target:21}.

Start: `scripts/preflight.sh ${input:module} --task upgrade-${input:module}-java${input:target}`. In Phase 0 the recipe keyword is `java ${input:target}` and the JDK check is `scripts/jdk-check.sh ${input:target} ${input:module}`.

Follow Phase 0 to 4. Stop after Phase 1 and after the Phase 2 dry run to show me the summary before applying. No syntax modernisation.
