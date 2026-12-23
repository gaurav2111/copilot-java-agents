# Documentation formats (read only the section of the chosen format)

One section per format: who asks for it, what it contains, where it goes by default, and its own rules.

## Sequence diagram
- For: "how does X work", a flow, a request path.
- Content: a Mermaid `sequenceDiagram` plus a numbered narrative.
- Default output: `docs/flows/<flow>.md`.

## Flowchart
- For: decision logic, state handling, batch steps.
- Content: a Mermaid `flowchart TD`, or `stateDiagram-v2` for state handling.
- Default output: `docs/flows/<flow>.md`.

## Module README
- For: "what is in this module", onboarding.
- Content: purpose, context diagram, components, key flows, config, how to run and test, owners.
- Default output: `<module>/README.md`.

## Architecture overview
- For: system landscape, integrations.
- Content: C4-style context and container diagrams (Mermaid `C4Context` / `flowchart`), external systems, data stores, async channels.
- Default output: `docs/architecture.md`.

## Class or ER diagram
- For: domain model, persistence.
- Content: a Mermaid `classDiagram` or `erDiagram` with only the entities and relations that matter.
- Default output: `docs/domain-model.md`.

## API reference
- For: the HTTP or messaging contract.
- Content: a table of method, path, request, response, status codes, auth, errors.
- If springdoc or an `openapi.yaml` exists, point to it and document only what it cannot express (auth model, idempotency, pagination conventions, error body shape, rate limits).
- Otherwise one table per controller: method, path, request body type, response type, status codes actually returned (look at `ResponseEntity`, `@ResponseStatus`, and the module's `@ControllerAdvice`), auth annotations (`@PreAuthorize` etc.), notes.
- Default output: `docs/api/<module>.md`.

## Runbook
- For: operations.
- Content: start/stop, health endpoints, config and secrets (names only), logs and their locations, known failure modes with symptoms and actions, dashboards and alerts (placeholders if unknown).
- Default output: `docs/runbook-<module>.md`.

## Javadoc
- For: a code-level reference on the named classes and their public methods.
- Default output: in place, `src/main/java/...`.
- Add or replace comments only. No code changes, no import changes, no reformatting. If a method is misnamed or a comment would have to describe a bug, write the comment for the actual behaviour and list the oddity in your summary.
- Class comment: responsibility in one sentence, collaborators, lifecycle/threading notes if relevant (`@ThreadSafe`-style wording, not annotations), invariants.
- Method comment only where it adds something beyond the signature: preconditions, side effects, exceptions with their trigger, units and nullability. Do not restate the method name in prose; do not add `@param x the x`.
- Run `./gradlew --offline -q :<module>:javadoc` (Maven: `./mvnw -o -q -pl <module> javadoc:javadoc`) once at the end and fix the doclint errors you introduced; report pre-existing ones, do not fix them.

## ADR
- For: recording a decision.
- Content: MADR format: context, decision, options, consequences.
- Default output: `docs/adr/NNNN-<slug>.md`.

## Plain-language summary
- For: non-engineering readers.
- Content: one page, one flowchart with business names, no class names.
- Default output: `docs/<subject>-overview.md`.
