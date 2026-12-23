---
description: "Document an application, module, flow, endpoint or class in the format you want (sequence/flowchart/ER/C4 diagram, README, API reference, runbook, Javadoc, ADR, plain-language summary)"
agent: docs-writer
argument-hint: "subject | format | audience - e.g. 'order placement flow | sequence | new backend dev' or ':billing | readme' or 'InvoiceCalculator | javadoc'"
---
Document: ${input:subject}
Format: ${input:format:ask me, with your recommendation}
Audience: ${input:audience:a developer new to this module}

Start: `scripts/preflight.sh <module of the subject> --task "docs-${input:subject}"` (no single module: leave that argument out). Then run Phase 0 discovery and show me the candidate file list with the read budget you intend to use. After my OK, trace and write.
