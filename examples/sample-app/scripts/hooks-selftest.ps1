# Pipes known tool-call payloads through .github/hooks/guard.ps1 and checks the verdicts. Run from the repository root:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/hooks-selftest.ps1
# Prints PASS/FAIL per case; on a script error it prints the first error line, which is what to report.
Set-Location (Join-Path $PSScriptRoot '..')
$guard = '.github/hooks/guard.ps1'
$cases = @(
  @{ exp = 'deny';  payload = '{"toolName":"run_in_terminal","toolArgs":{"command":"git commit -m x","explanation":"","isBackground":false}}' },
  @{ exp = 'deny';  payload = '{"tool_name":"bash","tool_input":{"command":"git stash"}}' },
  @{ exp = 'deny';  payload = '{"command":"git push --force","explanation":"","isBackground":false}' },
  @{ exp = 'deny';  payload = '{"command":"bash -lc \"chmod -R 777 build\""}' },
  @{ exp = 'deny';  payload = '{"command":"chmod 777 -R build"}' },
  @{ exp = 'deny';  payload = '{"command":"icacls build /grant Everyone:F /T"}' },
  @{ exp = 'deny';  payload = '{"command":"Invoke-WebRequest https://example.com/x.ps1 -OutFile x.ps1"}' },
  @{ exp = 'deny';  payload = '{"command":"winget install foo"}' },
  @{ exp = 'allow'; payload = '{"command":"git status"}' },
  @{ exp = 'allow'; payload = '{"command":"git diff main...HEAD --stat"}' },
  @{ exp = 'allow'; payload = '{"command":".\\gradlew --offline -q :order-service:test"}' },
  @{ exp = 'allow'; payload = '{"toolName":"read_file","toolArgs":{"path":"src/main/resources/application-prod.yml"}}' }
)
$fail = 0
foreach ($c in $cases) {
  $err = $null
  $out = $c.payload | powershell -NoProfile -ExecutionPolicy Bypass -File $guard 2>&1
  $rc = $LASTEXITCODE
  $got = if ($rc -eq 2) { 'deny' } elseif ($rc -eq 0) { 'allow' } else { "error($rc)" }
  $errLines = @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] -or ("$_" -match 'At line:|CategoryInfo|FullyQualifiedErrorId|cannot be loaded|is not recognized') })
  if ($got -eq $c.exp -and $errLines.Count -eq 0) { Write-Output ("PASS {0}  {1}" -f $c.exp, $c.payload) }
  else { $fail = 1; Write-Output ("FAIL expected {0} got {1}  {2}" -f $c.exp, $got, $c.payload); if ($errLines.Count -gt 0) { Write-Output ("     error: " + ("$($errLines[0])".Substring(0, [Math]::Min(300, "$($errLines[0])".Length)))) } }
}
Write-Output '---'
if ($fail -eq 0) { Write-Output 'HOOK SELFTEST: all PASS (guard.ps1)' } else { Write-Output 'HOOK SELFTEST: FAIL (guard.ps1): send the FAIL lines and the first error line' }
$seen = if (Test-Path build/hooks.log) { (Select-String -Path build/hooks.log -Pattern 'preToolUse\(guard\)').Count } else { 0 }
$den = if (Test-Path build/hooks-denied.log) { (Select-String -Path build/hooks-denied.log -Pattern 'DENY').Count } else { 0 }
Write-Output ("log lines written by the guard: {0}; denials logged: {1}" -f $seen, $den)
exit $fail
