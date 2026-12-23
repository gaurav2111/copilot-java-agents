---
description: "Fix code-level security findings (SAST) in named classes with a failing-first test for each"
agent: security-fixer
argument-hint: "finding type + class list, or path to the SAST export"
---
Fix these code-level security findings: ${input:findings}

Do this, in order, and stop where it says:
1. Start: `scripts/preflight.sh <module of the named classes> --task fix-sast-<that module>` (findings in several modules: leave the module argument out and use `--task fix-sast`).
2. Facts: read each reported class. Search the module for an existing security utility (for example its `PathSanitizer` or its parameterised query helper) before proposing anything new.
3. **G1**: the classes read, the existing utility found for each kind of finding, and the open questions. WAIT.
4. **G2**: for each finding, the proposed fix and the exploit-style test. WAIT.
5. Mechanical fixes first, only with the subscription licence the agent's guardrail names; without it skip this step, the rest is manual.
   - Dry run: `scripts/rewrite.sh org.openrewrite.java.security.JavaSecurityBestPractices org.openrewrite.recipe:rewrite-java-security`. Apply only if the diff is confined to the reported classes.
   - It covers XXE-safe XML parsers, `SecureRandom`, secure temp files, Zip Slip, permissive TrustManager/HostnameVerifier, SQL and command injection literals.
   - Report-only helpers: `OwaspTopTen2025` and the `org.openrewrite.java.security.search.Find*` recipes (SQL injection, hard-coded credentials, weak crypto, unsigned JWT, permissive CORS).
6. Every finding the recipe does not cover (SQL injection, path traversal, SSRF, hard-coded secrets, weak crypto, missing authorisation checks, CSRF):
   - Fix at the call site with the module's existing utility. Do not invent a new security utility if one exists.
   - Hard-coded secret: remove the value, read it from the module's existing configuration mechanism, and state that the secret must be rotated. You cannot rotate it; say who must.
   - Each code fix gets a unit test that fails on the old code (a payload that would have exploited it). No test, no fix.
   - `scripts/checkpoint.sh <module> --tests <TestClass>`, then the COMMIT POINT the plan names.
7. Report: the agent's table and lists.
