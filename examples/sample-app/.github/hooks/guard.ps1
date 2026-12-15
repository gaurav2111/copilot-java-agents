# preToolUse guard, PowerShell version of guard.sh for Windows machines where the agent runs commands in PowerShell.
# Reads the tool call JSON from stdin; exit 2 denies. Same rules as guard.sh: git history writes, downloads and installs,
# publish and deploy, recursive deletes outside the tree, and the '- path:' / '- command:' lines of .github/AGENT-RULES.md.
$ErrorActionPreference = 'Continue'
if (-not [Console]::IsInputRedirected) { [Console]::Error.WriteLine('guard.ps1 reads the tool call JSON on stdin; nothing piped. Try: scripts/hooks-selftest.ps1'); exit 0 }
$inputText = [Console]::In.ReadToEnd()
if (-not $inputText) { exit 0 }
New-Item -ItemType Directory -Force -Path build | Out-Null
$seen = ($inputText -replace "`r?`n", ' '); if ($seen.Length -gt 600) { $seen = $seen.Substring(0, 600) }
Add-Content -Path build/hooks.log -Value ("{0} preToolUse(guard) {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $seen)   # every call the guard sees

function Deny([string]$msg) {
  $m = $msg -replace '"', '\"'
  $json = '{"permissionDecision":"deny","permissionDecisionReason":"' + $m + '","decision":"block","reason":"' + $m + '","continue":false,"stopReason":"' + $m + '","hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"' + $m + '"}}'
  New-Item -ItemType Directory -Force -Path build | Out-Null
  $short = ($inputText -replace "`r?`n", ' '); if ($short.Length -gt 300) { $short = $short.Substring(0, 300) }
  Add-Content -Path build/hooks-denied.log -Value ("{0} DENY {1} | {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg, $short)   # audit trail, also when the client ignores the verdict
  [Console]::Out.WriteLine($json); [Console]::Error.WriteLine($msg); exit 2 }

$rules = '.github/AGENT-RULES.md'
$readTool = $inputText -imatch '"tool_?name"\s*:\s*"(read|view|get|search|grep|glob|find|list|file_search|read_file|readFile|codebase)[^"]*"'

# --- team path boundaries: every non-read tool ---
if ((Test-Path $rules) -and -not $readTool) {
  foreach ($line in Get-Content $rules) {
    if ($line -notmatch '^- path: ') { continue }
    $g = ($line -replace '^- path: ', '') -replace '#.*$', ''
    $g = $g.Trim()
    if (-not $g) { continue }
    $rx = [regex]::Escape($g) -replace '\\\*\\\*', '__DS__' -replace '\\\*', '[^/\\]*' -replace '__DS__', '.*'
    if ([regex]::IsMatch($inputText, "(^|[`"'\s/=\\])$rx", 'IgnoreCase')) {
      Deny "BLOCKED by AGENT-RULES.md hard boundary (path: $g). Agents do not modify this path."
    }
  }
}

# --- shell-type tools only below ---
$shellTool = ($inputText -imatch '"(tool_?name|tool|name)"\s*:\s*"[^"]*(execute|bash|shell|powershell|terminal|command|cmd)[^"]*"') -or ($inputText -match '"command"\s*:')
if (-not $shellTool) { exit 0 }

$deny = @(
  'git +(add|commit|switch|stash|rebase|merge|cherry-pick|tag|push|am|apply)( |$|")',
  'git +checkout +(-b|-B|--orphan|\.)',
  'git +(reset +--hard|clean +-[a-z]*f|branch +-D)',
  '(^|[^a-zA-Z0-9_-])(brew|apt(-get)?|yum|dnf|choco|winget|scoop|sdk|jabba|asdf|pip3?|npm|npx) +(install|i|add|use)( |$|")',
  '(^|[^a-zA-Z0-9_-])gradlew? +wrapper( |$|")',
  '(^|[^a-zA-Z0-9_-])(wget +|curl +-[a-zA-Z]*[Oo]|Invoke-WebRequest|iwr |Start-BitsTransfer)',
  'foojay|toolchainManagement',
  'mvn[^|]* +(deploy|release:)',
  'gradle[^|]* +publish',
  'rm +-[a-z]*r[a-z]* +(/|~|\.\.|\$HOME)',
  'Remove-Item[^|]* -Recurse[^|]* (C:\\|\.\.|~|\$HOME|\$env:USERPROFILE)',
  'curl[^|]*\| *(ba)?sh',
  'chmod +(-[a-zA-Z]+ +)*0?777( |$|")|chmod +0?777 +-[a-zA-Z]*R|icacls[^|]* /grant[^|]*(Everyone|Users|\*S-1-1-0):\(?[A-Z,]*F',
  'kubectl +(delete|apply)|helm +(install|upgrade|uninstall)|docker +push|terraform +(apply|destroy)',
  'nexus|artifactory.*(DELETE|--delete)'
)
foreach ($p in $deny) {
  if ([regex]::IsMatch($inputText, $p, 'IgnoreCase')) {
    Deny "BLOCKED by .github/hooks/guard.ps1: matches '$p'. Maintenance agents may not run this; do it manually if intended."
  }
}

# --- team command rules ---
if (Test-Path $rules) {
  foreach ($line in Get-Content $rules) {
    if ($line -notmatch '^- command: ') { continue }
    $rx = (($line -replace '^- command: ', '') -replace '#.*$', '').Trim()
    if (-not $rx) { continue }
    if ([regex]::IsMatch($inputText, $rx, 'IgnoreCase')) { Deny "BLOCKED by AGENT-RULES.md hard boundary (command: $rx)." }
  }
}
exit 0
