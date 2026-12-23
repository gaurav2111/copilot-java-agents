# Plugin settings that enforce what the hook cannot (JetBrains plugin 1.9.1)

Status of the hook on 1.9.1-251: still being established. The first tests ran with a second hooks file (the canary)
next to `hooks.json`, and the plugin appears to load only one file, so the guard was not wired while those tests ran.
The pack now has a single `hooks.json` (guard on `preToolUse`, audit on the other events) and the guard writes one line
to `build/hooks.log` for every call it sees, allowed or denied, so a silent run is distinguishable from a hook that
never ran. Denied calls also go to `build/hooks-denied.log`. Section 3 is the test that decides whether the verdict is
honoured on your plugin.

Whatever that test says, the settings below are worth setting: they are enforced by the plugin itself, per machine, and
the Copilot CLI agent honours hook denials in any case.

## 1. Approval settings (Settings > GitHub Copilot > Chat > Auto Approve)

- **Global Auto Approve: off.** It overrides every other rule, including file edits and terminal commands.
- **Auto-approve commands not covered by rules: off.** Every terminal command without an allow rule then asks you.
- **Auto-approve file edits not covered by rules: on** is acceptable for maintenance work; the agents edit many files and
  every edit is reviewed at the commit point anyway. Set it off for a first week if you want to watch.
- **Command rules, allow** (so the routine commands do not prompt): `scripts/*.sh`, `java scripts/*.java`,
  `./gradlew --offline`, `./gradlew -q`, `git status`, `git diff`, `git log`, `git show`, `git branch`, `git rev-parse`.
- **Command rules, deny or ask** (the hook's list, now as plugin rules): `git add`, `git commit`, `git push`, `git stash`,
  `git rebase`, `git merge`, `git checkout -b`, `git reset --hard`, `gradlew wrapper`, `curl -O`, `wget`,
  `Invoke-WebRequest`, `npm install`, `pip install`, `choco`, `winget`, `scoop`, `kubectl`, `helm`, `docker push`,
  `terraform`, `gradle publish`, `mvn deploy`.
- **MCP Server and Tool Auto-approve Configuration**: read-only tools only (the JFrog catalog and Xray summary tools,
  `list_dependabot_alerts`); nothing that writes.

The exact rule syntax is the plugin's own (a command prefix or a regular expression, depending on the version); the
dialog shows which. Rules live in the IDE settings, so each developer sets them once; the hook file in the repository
stays as the shared definition and the audit log.

## 2. Copilot CLI agent from the agent picker

The CLI agent runs the full hook set and honours `preToolUse` denials, with the same `hooks.json` and guard. It needs
the Editor preview features policy and shows an isolation choice (Worktree or Workspace). Use it for the long runs
(`/upgrade-java`, `/upgrade-spring-boot`, `/migrate`, `/fix-cves`) where a denied git write matters most.

## 3. How to tell which you have

First the guard on its own, no IDE: `bash scripts/hooks-selftest.sh` or
`powershell -NoProfile -ExecutionPolicy Bypass -File scripts/hooks-selftest.ps1`. Every line must say PASS; a FAIL line
with an error is a script problem on that machine and is what to report. Then make sure `.github/hooks/` holds only
`hooks.json`, `guard.sh`, `guard.ps1`, `audit.sh`, `audit.ps1` (no leftover test
files: a second `.json` can shadow the real one). Restart the IDE, Agent mode, default agent, ask it to run `git status`.
`build/hooks.log` must show a `preToolUse(guard)` line for that call; if it shows only `userPromptSubmitted` and
`postToolUse`, the guard is not wired and the log tells you which file ran. Then ask it to run `git stash`: if the agent
reports it was blocked, the hook is the gate; if the command runs while `build/hooks-denied.log` has the DENY line, the
plugin ignored the verdict and the settings above are the gate.

## Notes for maintainers of the agent files

Every line of an agent file is sent to the model with each tool call, so notes for maintainers live here and not as
comments in `.github/agents/*.agent.md`.

- **No `tools:` line in any agent file, on purpose.** The lines `tools: ['read', 'edit', 'search', 'execute']` (planner:
  `['read', 'search', 'execute']`) were removed because the Copilot JetBrains plugin does not reliably map the tool names
  in that list (microsoft/copilot-intellij-feedback#1573); when the mapping fails, the agent gets no tools and starts
  guessing. Restore a line only after verifying on your plugin version that the agent still reads files. Until then the
  planner and the docs-writer are restricted by their instructions, not by the platform.
- **Recipe ids, verified 2026-10-16.** The rows of `.github/RECIPES.md` (they were tables in the upgrader and migrator
  files) were checked on that date against the recipe catalog at
  docs.moderne.io/user-documentation/recipes/recipe-catalog. Check them again when the recipe versions are bumped.
- **Frontmatter**: `name` and a one-sentence `description` only. The description names the task types the agent takes.
