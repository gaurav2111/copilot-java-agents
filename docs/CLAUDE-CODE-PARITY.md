# What Claude Code has, what the Copilot JetBrains plugin 1.9.1-251 can do, and what the pack should add

Date: 2026-11-04, version facts corrected 2026-12-25. Plugin 1.9.1-251 was released on 15 May 2026 and installs on
IntelliJ 2025.1 and later. From 1.10.0-251 (29 May 2026) the plugin needs IntelliJ 2025.1.1 (build 251.25410) or later;
1.18.0-251 (18 September 2026) is the last build for the 2025.1 platform, and from 1.19.0 (9 October 2026) the plugin
needs IntelliJ 2025.2, from 1.22.0 (30 November 2026) IntelliJ 2025.3. In 1.9.1, from the release notes: custom agents, sub-agents and the plan agent (generally
available since 1.6.1, March 2026), agent hooks (public preview since 1.6.1), MCP auto-approve and AGENTS.md and
CLAUDE.md loading (1.6.1), global auto-approve with separate controls for terminal commands and file edits (1.8.0,
April), and from 1.9.0 (May) the ask question tool and, as a public preview, the Copilot CLI agent with worktree or
workspace isolation. Not in it: general availability of hooks, prompt files and skills and the customizations editor
(1.10.0), the fix for Plan mode changing files (1.10.1), the AI credits figure per turn (1.11.0), Copilot memory
(August 2026), assisted approvals (public preview, September), local sandboxes GA (October).

Two things from that list change what the pack can do: the **ask question tool** (native multiple-choice questions
instead of numbered options in text) and the **Copilot CLI agent** (a second harness inside the IDE; which hook
events and denials it obeys inside the plugin has to be tested before the pack relies on it). A managed Copilot account
needs the "Editor preview features" policy for hooks and for the CLI agent while they are previews.

## 1. Concept by concept

| Claude Code | Copilot in JetBrains 1.9.1 | Pack today | Add or change |
|---|---|---|---|
| `CLAUDE.md` at root and per directory, `@file` imports, `.claude/rules/*.md` with `paths` | `.github/copilot-instructions.md`, `.github/instructions/*.instructions.md` with `applyTo`, plus `AGENTS.md` and `CLAUDE.md` loaded from the workspace (nested files switchable in Settings > Tools > GitHub Copilot > Customizations) | copilot-instructions.md, five instruction files | **A1.** Add a root `AGENTS.md` (pointer to the protocol and the scripts) and a root `CLAUDE.md` (same pointer) so the pack behaves the same under Copilot CLI, Codex and Claude Code. **A2.** Per-module `AGENTS.md` for module facts (the directory-level CLAUDE.md idea). |
| Hooks: 30+ events, JSON output (`permissionDecision`, `additionalContext`, `updatedInput`, `decision: block`), `Stop` as a finish gate, `SessionStart` context injection | The plugin's own agent: `userPromptSubmitted`, `preToolUse`, `postToolUse`, `errorOccurred` (preview; the first three have been seen running on 1.9.1; whether a `preToolUse` denial is obeyed is the test of `docs/COPILOT-SETTINGS.md` section 3). Event names in camelCase: a later build logs PascalCase names as invalid. CLI agent: the CLI's own set, including `sessionStart`, `agentStop`, `subagentStop`, `postToolUseFailure`, `permissionRequest`, `preCompact`; which of them take effect inside the plugin is untested (on 1.22.0 a `sessionStart` hook ran and the context it returned was ignored) | a `preToolUse` guard, and one line in `build/hooks.log` for each of the other three events | **B1.** `postToolUse` on edit tools: test guard (a test file deleted, `@Disabled` added, assertion count dropped) and log-lint on touched files; stderr goes to the user. **B2.** `sessionStart` (CLI agent): print SETUP-REPORT status and the unfinished `.agent-work` Handoff as `additionalContext`, so `/resume` is automatic. **B3.** `agentStop` (CLI agent): the cannot-finish gate; `decision: block` while `plan.md` has an unticked step or the baseline compare is red. **B4.** `errorOccurred` and `userPromptSubmitted`: append one line to `.agent-work/<task>/audit.log` (the per-task record). All in the existing `hooks.json`; the events of B2 and B3 are not listed for the plugin's own agent, so there they are expected to do nothing. |
| Subagents in `.claude/agents/*.md` with `model`, `tools`, `permissionMode`, `skills`; Explore agent for cheap read-only fan-out | Custom agents in `.github/agents/*.agent.md` and `~/.copilot/agents`; sub-agents GA; `user-invocable`, `disable-model-invocation`, `model`, `tools`, `handoffs`, `argument-hint` in frontmatter (`tools` accepts only the names of the plugin's Configure Tools dialog, for example `read_file`, not `read`; `model` takes one model name, not a list; a `handoffs` button fails on 1.9.1 with a "chat mode not found" error, so C3 has to wait; a user-level file under `~/.copilot/agents` was reported as not read on 1.9.1 for Windows) | seven agents, no frontmatter beyond name and description | **C1.** `disable-model-invocation: true` on the six implementing agents so the main agent never picks `upgrader` on its own; planner stays selectable both ways. **C2.** A read-only `facts-collector` sub-agent that runs the fact scripts and returns their summary lines, the Explore pattern: the main agent delegates the Gradle runs and keeps its context small. **C3.** `handoffs` from planner to the implementer (button after the plan). **C4.** Re-test `tools:` and `model:` with a canary agent on 1.9.1 before using them; if `model` works, `facts-collector` and the recipe-residue loop go on the cheaper model. |
| `AskUserQuestion` tool | Ask question tool, in agent mode, custom agents and sub-agents from plugin 1.9.0 (13 May 2026); pressing Skip in its dialog lets the agent go on by its own decision | numbered options in text (protocol section 4) | **D1.** Protocol section 4: use the ask-question tool when it exists, one question per gate, options as the tool's choices; fall back to the text form. Record the answer in `decisions.md` either way. |
| Skills: `.claude/skills/<name>/SKILL.md`, loaded on demand by description | `.github/skills/<name>/SKILL.md`, also `.claude/skills` and `.agents/skills`; for the plugin's own agent a public preview in agent mode since February 2026 and generally available from 1.10.0; CLI agent yes | none; procedures live inside the agent files | **E1.** Move the procedural halves of the agents into skills: `cve-flow`, `logging-cleanup`, `test-matrix`, `openrewrite-run`, `bom-fix`. Agents keep the protocol and the phase order; the skill carries the commands and the reading of their output. Agent files shrink, and the knowledge loads only in the task that needs it. On 1.9.1 they are a preview: check with the canary of section 3 that they load before an agent depends on one. |
| Plan mode: read-only exploration, plan approval, then edits | Built-in plan agent (GA; a defect by which Plan mode could change files was fixed in 1.10.1, after 1.9.1) and our planner | planner agent, read-only by protocol | **F1.** Keep ours (it reads the build files and runs the scripts; the built-in one does not know them). Once `tools:` is confirmed, give the planner a read-only tool list so read-only becomes enforced, not promised. |
| `.claude/settings.json`: `permissions.allow/deny/ask`, sandbox, `env` | Settings > Tools > GitHub Copilot > Chat > Auto Approve: global, per-category defaults, command and file-edit rules, MCP server and tool auto-approve; settings managed by an administrator; `cwd`, `env`, `timeoutSec` per hook entry (how the plugin treats them is untested; on 1.22.0 for Windows a hook was started in the Windows system folder) | AGENT-RULES `- path:` and `- command:` lines checked by the guard; the recommended auto-approve rules in `docs/COPILOT-SETTINGS.md` (this was **G1**) | **G2.** `env` block in `hooks.json` for `BUILD_OFFLINE`, `REPO_URL`, so hook commands and agent commands see the same settings. |
| Auto memory per project, `MEMORY.md` index | Copilot memory arrived in August 2026, not in 1.9.1 | `.agent-work/<task>/` files and `/resume` | **H1.** `scripts/agent-work-index.sh`: one table of tasks with status and last Handoff, so `/resume` and B2 find the right folder without listing directories. |
| Worktrees (`isolation: worktree`) | CLI agent isolation mode Worktree or Workspace | none | **I1.** PROMPTS.md: run `/upgrade-java`, `/upgrade-spring-boot`, `/migrate` and `/fix-cves` under the CLI agent in Worktree mode; the branch is untouched until you review. |
| Slash commands `.claude/commands/*.md` with `$ARGUMENTS` | Prompt files (a preview on 1.9.1, where `/name` works; generally available from 1.10.0). `${input:...}` and the `agent:` line are not documented for the plugin: `scripts/plugin-probe.sh` | 17 prompts | nothing to add |
| `PreCompact`, context-window pressure | Context window usage indicator in the chat panel; `preCompact` under the CLI agent | token discipline section, Handoff block | **J1.** `preCompact` hook (CLI agent): write the current Handoff block to `plan.md` before compaction, so nothing is lost when the context is summarised. |
| Status line, output styles, notifications | none | none | nothing |

## 2. What to do in which order

1. **D1, C1, A1** (one afternoon, no new tooling): native questions, no accidental agent selection, cross-tool instruction files.
2. **B1 and B4** (one day): the test guard and the audit log on events the local harness already fires. Hooks are a preview on 1.9.1 and need the preview policy on a managed account; prompt files are a preview there too, so with the policy off expect the prompts to be missing as well. Custom agents do not depend on it.
3. **I1, H1** (half a day): worktree advice, task index. The settings guide, G1, is done.
4. **B2, B3, J1** (one day, activates only under the CLI agent): session start context, the cannot-finish gate, pre-compaction handoff. Test with the CLI agent on your own machine first; B3 is the one feature from the roadmap's Phase 1 that a hook can deliver today.
5. **C2, C4, E1, F1** (two to three days, each gated on a canary test): the facts sub-agent, `tools` and `model` in frontmatter, skills, enforced read-only planner.

## 3. What a canary test looks like (for C4, E1, F1)

A throwaway agent `canary.agent.md` with `tools: ['read', 'search']` and `model: <a cheap model>`, and a prompt that
asks it to read `settings.gradle.kts` and then to edit a file. Expected on a plugin that honours the fields: it reads,
reports the edit is not allowed, and the model name in the chat header is the cheap one. If it cannot read at all, the
plugin still breaks on `tools:` and the line stays out of the real agents, as today. A second canary for skills: a
`.github/skills/canary/SKILL.md` whose description says "use when asked for the canary word"; ask for the canary word
in agent mode and see whether the skill's content appears in the answer.

## 4. Sources

- GitHub changelog, major agentic capabilities in JetBrains (custom agents, sub-agents, plan agent GA; hooks preview; AGENTS.md and CLAUDE.md loading; MCP auto-approve), 11 March 2026: https://github.blog/changelog/2026-03-11-major-agentic-capabilities-improvements-in-github-copilot-for-jetbrains-ides/
- GitHub changelog, inline agent mode and auto-approve settings, 24 April 2026: https://github.blog/changelog/2026-04-24-inline-agent-mode-in-preview-and-more-in-github-copilot-for-jetbrains-ides
- GitHub changelog, Copilot CLI agent and unified sessions in JetBrains (worktree isolation, ask-question tool, global agents), 13 May 2026: https://github.blog/changelog/2026-05-13-introducing-copilot-cli-agent-and-unified-sessions-view-in-github-copilot-for-jetbrains-ides/
- JetBrains Marketplace, plugin 1.9.1-251 (15 May 2026): https://plugins.jetbrains.com/plugin/17718-github-copilot--your-ai-pair-programmer/versions/stable/1048241
- JetBrains Marketplace, all versions with their release notes and IDE build ranges: https://plugins.jetbrains.com/plugin/17718-github-copilot--your-ai-pair-programmer/versions
- GitHub changelog, hooks, prompt files and skills generally available in JetBrains, 2 June 2026: https://github.blog/changelog/2026-06-02-introducing-copilot-cli-and-agentic-capabilities-enhancements-in-jetbrains-ides/
- Issue tracker of the plugin (defects quoted above): https://github.com/microsoft/copilot-intellij-feedback/issues
- GitHub changelog, end of support for IDE 2025.1, 10 October 2026: https://github.blog/changelog/2026-10-10-new-controls-and-chat-improvements-in-copilot-for-jetbrains/
- GitHub docs, hooks concepts and reference (events, JSON fields, exit codes): https://docs.github.com/en/copilot/concepts/agents/hooks and https://docs.github.com/en/copilot/reference/hooks-reference
- GitHub docs, custom agents configuration (frontmatter properties): https://docs.github.com/en/copilot/reference/custom-agents-configuration
- GitHub docs, agent skills: https://docs.github.com/en/copilot/how-tos/use-copilot-agents/cloud-agent/create-skills
- Claude Code hooks reference: https://code.claude.com/docs/en/hooks
