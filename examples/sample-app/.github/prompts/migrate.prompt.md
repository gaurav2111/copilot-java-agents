---
description: "Run a framework/library migration (JUnit4->5, javax->jakarta, Log4j->SLF4J, ...) phased and recipe-first"
agent: migrator
argument-hint: "module from -> to - e.g. 'legacy-core junit4 -> junit5'"
---
Migrate `${input:module}` from ${input:from} to ${input:to}.

Start: `scripts/preflight.sh ${input:module} --task "migrate-${input:module}-${input:from}-to-${input:to}"`. In Phase 0 the recipe keyword is `${input:from}`, and `scripts/dep-path.sh <group:artifact of the old library> ${input:module}` shows where the old library comes from.

Phase 0 inventory and coverage check first; tell me whether characterisation tests are needed before anything else. Dry-run the recipe and show me the file list before applying.
