---
description: "Write one integration test for a business flow with the narrowest Spring slice, under the integration test policy"
agent: test-engineer
argument-hint: "module 'flow description' - e.g. 'order-service: POST /orders with an out-of-stock item returns 409'"
---
Write an integration test in `${input:module}` for this flow: ${input:flow}

The rules are in `.github/INTEGRATION-TEST-POLICY.md`; read it once, if not already read. Nothing is pulled or started by you, and every substitute for an external system is a numbered question I answer.

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh ${input:module} --task integration-test-${input:module}`.
2. Facts: `scripts/it-env.sh ${input:module}`; record its lines in `facts.md`. Read one existing integration or slice test in the module, if there is one.
3. Choose and justify the narrowest slice that proves the flow:
   - `@WebMvcTest`: HTTP contract, validation, error mapping.
   - `@DataJpaTest`: queries, mappings, constraints, against the test database.
   - `@JsonTest`; `@RestClientTest` or WireMock in the JVM for outbound HTTP.
   - Full `@SpringBootTest` through the module's `AbstractIntegrationTest` for a cross-layer flow.
4. **G1**: one numbered question per external system the flow touches. Options, in this order: reuse the module's existing test setup and profile; then the options of policy section 1 for that system. WAIT.
5. **G2**: show me the test plan before writing: setup, steps, assertions, cleanup, with the checklist keys of policy section 7 it covers and the keys that do not apply. WAIT.
6. On go:
   - Write `<Flow>IT`, one test method per checklist key. The base class comes first, by policy section 6, if the module has none and the slice needs it.
   - Run it alone until it passes: `scripts/test-summary.sh ${input:module} <Flow>IT`.
   - Then with the module's other ITs once: `scripts/checkpoint.sh ${input:module} --tests '*IT'`, COMMIT POINT.
7. Report: the slice and why, the checklist keys covered and not applicable, the substitutes used with their reason, connection values the next developer must set, bugs found.
