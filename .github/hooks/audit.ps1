# Audit hook, PowerShell version: one line per event in build/hooks.log. Never blocks.
# Runs after every tool call: the file is written with .NET calls, which cost less than the cmdlets for the same work.
if (-not [Console]::IsInputRedirected) { exit 0 }
$inputText = [Console]::In.ReadToEnd()
$evt = if ($env:HOOK_EVENT) { $env:HOOK_EVENT } else { 'event?' }
$line = ($inputText -replace "`r?`n", ' ')
if ($line.Length -gt 600) { $line = $line.Substring(0, 600) }
$now = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')
try {
  $buildDir = [IO.Path]::Combine($PWD.ProviderPath, 'build')
  [void][IO.Directory]::CreateDirectory($buildDir)
  [IO.File]::AppendAllText([IO.Path]::Combine($buildDir, 'hooks.log'), ("{0} {1} {2}" -f $now, $evt, $line) + [Environment]::NewLine)
} catch { }
exit 0
