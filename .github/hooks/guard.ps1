# preToolUse guard, PowerShell version of guard.sh for Windows machines where the agent runs commands in PowerShell.
# Reads the tool call JSON from stdin; exit 2 denies. Same rules as guard.sh: git history writes, downloads and installs,
# publish and deploy, recursive deletes outside the tree, and the '- path:' / '- command:' lines of .github/AGENT-RULES.md.
$ErrorActionPreference = 'Continue'
$inputText = [Console]::In.ReadToEnd()
if (-not $inputText) { exit 0 }

function Deny([string]$msg) {
  $json = '{"permissionDecision":"deny","permissionDecisionReason":"' + ($msg -replace '"', '\"') + '"}'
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
  'chmod +-R +777',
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
