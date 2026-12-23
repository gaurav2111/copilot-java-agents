---
description: "Integration tests for an endpoint, flow or whole module without containers: real test database by your connection, local Pub/Sub emulator, in-memory or port fakes elsewhere; every substitute is a question you answer; one commit point per flow through the flow checklist"
agent: test-engineer
argument-hint: "module | endpoint, flow in words, or 'all' | optional: systems the flows touch (db, pubsub, gcs, http, kafka)"
---
Write integration tests in module `${input:module}` for `${input:target}`. Systems touched, if known: ${input:systems:detect from the code}.

The rules are in `.github/INTEGRATION-TEST-POLICY.md`; read it once, if not already read. In short: everything runs in the JVM on this machine, nothing is pulled or started by you, connection values come from me, and every substitute is a numbered question I answer.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task integration-tests-${input:module}`.
2. Facts: `scripts/it-env.sh ${input:module}`. It prints test profiles, connection values present or missing, database host and emulator reachability, substitutes on the test classpath, existing base classes.
   - Record its lines in `facts.md`.
   - Read one existing integration or slice test in the module, if there is one, and name it.
3. Flows: for an endpoint or 'all', list the flows from the controller mappings and listeners (one line each: entry point, condition, observable outcome); for a flow in words, restate it in that form. For each flow:
   - The systems it touches.
   - The narrowest slice that proves it: `@WebMvcTest` (HTTP contract, validation, error mapping); `@DataJpaTest` (queries, mappings, constraints, against the test database); `@JsonTest`; `@RestClientTest` or WireMock in the JVM (outbound HTTP).
   - Full `@SpringBootTest` through the module's `AbstractIntegrationTest` only for cross-layer flows.
4. **G1**: one numbered question per external system, in the order the flows need them.
   - Options, in this order: reuse what the module already has; then the options of policy section 1 for that system, in the order given there. A substitute that is not on the test classpath is a proposal, never an edit.
   - For the database also the isolation question (rollback, or register-and-delete) and the migration question (Flyway or Liquibase disabled in the test profile, or allowed).
   - Tell me which connection values are missing (`TEST_DB_URL`, `TEST_DB_USER`, `TEST_DB_PASSWORD`, `PUBSUB_EMULATOR_HOST`) and which hosts do not answer. I set them; you never write them.
   WAIT.
5. **G2**, the plan:
   - The base class `AbstractIntegrationTest` for the module, by policy section 6: from `examples/test-support/`, adapted to the module's package and dialect, with only the helpers the answers need.
   - The test profile entries that are not connection values. Any test dependency to add is a question, not an edit.
   - One `<Flow>IT` per flow with the checklist keys it will cover (policy section 7: `happy validation downstream auth replay cleanup`) and the keys that do not apply, with the reason. Each flow is its own COMMIT POINT.
   WAIT.
6. On go:
   - The base class and the helpers first. Run one existing or trivial test through it to prove the context starts: `scripts/checkpoint.sh ${input:module} --tests <ITClass>`, COMMIT POINT.
   - Then per flow: write `<Flow>IT`, one test method per checklist key, with assertions on the response and on what is left in the database or the subscription. Database isolation as answered (policy section 2); Pub/Sub through `PubSubTestSupport` (policy section 3).
   - `scripts/test-summary.sh ${input:module} <Flow>IT` until the flow passes alone, then the module's whole IT set once: `scripts/checkpoint.sh ${input:module} --tests '*IT'`, COMMIT POINT.
   - A flow that exposes a production bug keeps its test `@Disabled("BUG-...: ...")` and goes into the report.
   - Test-side changes that need no question: policy section 4. Everything in policy section 5 waits for a decision.
7. Report: per flow the checklist keys covered and not applicable, tests added, the substitutes used with their reason, connection values the next developer must set, bugs found, refactors proposed, what runs only in CI with its tag.

Never: a URL, user, password, project id, bucket or topic name of a real environment in any file; a truncate or schema change on the test database; a production code change; a dependency added without my answer; a test that only proves the context starts.
