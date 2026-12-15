# Audit hook, PowerShell version: one line per event in build/hooks.log. Never blocks.
if (-not [Console]::IsInputRedirected) { exit 0 }
$inputText = [Console]::In.ReadToEnd()
New-Item -ItemType Directory -Force -Path build | Out-Null
$evt = if ($env:HOOK_EVENT) { $env:HOOK_EVENT } else { 'event?' }
$line = ($inputText -replace "`r?`n", ' ')
if ($line.Length -gt 600) { $line = $line.Substring(0, 600) }
Add-Content -Path build/hooks.log -Value ("{0} {1} {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $evt, $line)
exit 0
