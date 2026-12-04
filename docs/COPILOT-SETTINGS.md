# Plugin settings that enforce what the hook cannot (JetBrains plugin 1.9.1)

Finding from the hook tests on 1.9.1-251: the plugin runs `preToolUse` hooks (the canary logs every call) but it ran
denied commands anyway, with exit code 2 and with every JSON verdict shape. On this version the hook is an audit
trail, not a gate: every call the guard would have denied is appended to `build/hooks-denied.log` with the time, the
rule and the first 300 characters of the call. Read it after a session; nothing in it should be there.

Enforcement on this version comes from the plugin's own approval settings, per machine, and from the Copilot CLI agent.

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

Copy `examples/hooks/canary.json` and `canary.ps1` (or `canary.sh`) into `.github/hooks/`, restart, ask the agent to run
`git status`: `build/hooks.log` fills if hooks fire. Then ask it to run `git stash`: if the command runs,
`build/hooks-denied.log` shows the guard saw it and the plugin ignored the verdict; the settings above are the gate. If
the agent reports it was blocked, the hook is the gate and the settings are a second line.
