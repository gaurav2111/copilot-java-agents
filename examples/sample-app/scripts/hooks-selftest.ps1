# Pipes known tool-call payloads through .github/hooks/guard.ps1 and checks the verdicts. Run from the repository root:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/hooks-selftest.ps1
# Prints PASS/FAIL per case; on a script error it prints the first error line, which is what to report.
# The last line is the time one guard call takes, which every tool call of an agent waits for.
Set-Location (Join-Path $PSScriptRoot '..')
$root = (Get-Location).Path
$guard = Join-Path $root '.github/hooks/guard.ps1'
# team rules: the guard reads .github/AGENT-RULES.md from the directory it runs in, so those cases run in a scratch one
$rulesDir = Join-Path $root 'build/hooks-selftest'
New-Item -ItemType Directory -Force -Path (Join-Path $rulesDir '.github') | Out-Null
Set-Content -Path (Join-Path $rulesDir '.github/AGENT-RULES.md') -Value @(
  '- path: payments-core/**        # owned by another team',
  '- path: **/db/migration/**',
  '- command: gradlew? +(publish|bootBuildImage|jib)'
)
$cases = @(
  @{ exp = 'deny';  payload = '{"toolName":"run_in_terminal","toolArgs":{"command":"git commit -m x","explanation":"","isBackground":false}}' },
  @{ exp = 'deny';  payload = '{"tool_name":"bash","tool_input":{"command":"git stash"}}' },
  @{ exp = 'deny';  payload = '{"command":"git push --force","explanation":"","isBackground":false}' },
  @{ exp = 'deny';  payload = '{"command":"bash -lc \"chmod -R 777 build\""}' },
  @{ exp = 'deny';  payload = '{"command":"chmod 777 -R build"}' },
  @{ exp = 'deny';  payload = '{"command":"icacls build /grant Everyone:F /T"}' },
  @{ exp = 'deny';  payload = '{"command":"Invoke-WebRequest https://example.com/x.ps1 -OutFile x.ps1"}' },
  @{ exp = 'deny';  payload = '{"command":"winget install foo"}' },
  @{ exp = 'deny';  payload = '{"command":"Remove-Item build -Recurse -Force ..\\other"}' },
  @{ exp = 'deny';  payload = '{"command":"git stash pop"}' },
  @{ exp = 'deny';  payload = '{"command":"git stash drop"}' },
  @{ exp = 'deny';  payload = '{"command":"git stash push -m wip"}' },
  @{ exp = 'deny';  payload = '{"command":"git stash list && git stash drop"}' },
  @{ exp = 'deny';  payload = '{"command":"git tag v1.0"}' },
  @{ exp = 'deny';  payload = '{"command":"git tag -d v1.0"}' },
  @{ exp = 'deny';  payload = '{"command":"git tag -a v1.0 -m release"}' },
  @{ exp = 'deny';  payload = '{"command":"git tag --list && git push --tags"}' },
  @{ exp = 'allow'; payload = '{"command":"git stash list"}' },
  @{ exp = 'allow'; payload = '{"command":"git stash show -p"}' },
  @{ exp = 'allow'; payload = '{"toolName":"run_in_terminal","toolArgs":{"command":"git stash show","explanation":"","isBackground":false}}' },
  @{ exp = 'allow'; payload = '{"command":"git tag -l"}' },
  @{ exp = 'allow'; payload = '{"command":"git tag --list \"v1.*\""}' },
  @{ exp = 'deny';  payload = '{"command":"curl -X DELETE https://nexus.example.com/repository/releases/com/example/app/1.0"}' },
  @{ exp = 'deny';  payload = '{"command":"repo-cli --server artifactory.example.com --delete libs-release/app/1.0"}' },
  @{ exp = 'allow'; payload = '{"command":".\\gradlew --offline -q dependencies -PrepoUrl=https://nexus.example.com/repository/maven-public"}' },
  @{ exp = 'allow'; payload = '{"command":"git status"}' },
  @{ exp = 'allow'; payload = '{"command":"git diff main...HEAD --stat"}' },
  @{ exp = 'allow'; payload = '{"command":".\\gradlew --offline -q :order-service:test"}' },
  @{ exp = 'allow'; payload = '{"command":"bash scripts/preflight.sh order-service --task fix-logs-order-service"}' },
  @{ exp = 'allow'; payload = '{"command":"bash -c \"scripts/checkpoint.sh order-service; grep -i ''^[^|]*java 21'' .github/RECIPES.md; scripts/jdk-check.sh 21 order-service\""}' },
  @{ exp = 'allow'; payload = '{"command":"bash -c \"./gradlew --offline -q :order-service:test :order-service:jacocoTestReport; java scripts/CoverageGaps.java ''**'' 75 15\""}' },
  @{ exp = 'allow'; payload = '{"command":"bash -c \"GRADLE_CONFIGURATION=testRuntimeClasspath scripts/dep-path.sh org.yaml:snakeyaml\""}' },
  @{ exp = 'allow'; payload = '{"command":"bash -c \"scripts/preflight.sh; git diff --stat main...HEAD; git log --oneline main..HEAD\""}' },
  @{ exp = 'deny';  payload = '{"command":"bash -c \"scripts/checkpoint.sh order-service; git commit -m x\""}' },
  @{ exp = 'allow'; payload = '{"toolName":"read_file","toolArgs":{"path":"src/main/resources/application-prod.yml"}}' },
  @{ exp = 'allow'; payload = '{"toolName":"create_file","toolArgs":{"filePath":"docs/HOWTO.md","content":"then run git commit -m x yourself"}}' },
  @{ exp = 'deny';  dir = $rulesDir; payload = '{"toolName":"replace_string_in_file","toolArgs":{"filePath":"payments-core/src/main/java/Pay.java","newString":"x"}}' },
  @{ exp = 'deny';  dir = $rulesDir; payload = '{"toolName":"create_file","toolArgs":{"filePath":"order-service/src/main/resources/db/migration/V2__x.sql"}}' },
  @{ exp = 'deny';  dir = $rulesDir; payload = '{"command":".\\gradlew bootBuildImage"}' },
  @{ exp = 'deny';  dir = $rulesDir; payload = '{"command":"git commit -m x"}' },
  @{ exp = 'allow'; dir = $rulesDir; payload = '{"toolName":"read_file","toolArgs":{"filePath":"payments-core/src/main/java/Pay.java"}}' },
  @{ exp = 'allow'; dir = $rulesDir; payload = '{"toolName":"replace_string_in_file","toolArgs":{"filePath":"order-service/src/main/java/Order.java","newString":"x"}}' },
  @{ exp = 'allow'; dir = $rulesDir; payload = '{"command":".\\gradlew --offline -q build"}' }
)
$fail = 0
foreach ($c in $cases) {
  $dir = $root
  if ($c.ContainsKey('dir')) { $dir = $c.dir }
  Push-Location $dir
  $out = $c.payload | powershell -NoProfile -ExecutionPolicy Bypass -File $guard 2>&1
  $rc = $LASTEXITCODE
  Pop-Location
  $got = if ($rc -eq 2) { 'deny' } elseif ($rc -eq 0) { 'allow' } else { "error($rc)" }
  # The guard's own message arrives on the error stream, so an error record alone is not a script error: the text decides.
  $text = @($out | ForEach-Object { "$_" })
  $errLines = @($text | Where-Object { $_ -match 'At line:|CategoryInfo|FullyQualifiedErrorId|cannot be loaded|is not recognized' })
  if ($got -eq 'deny' -and $c.exp -eq 'deny' -and (($text -join ' ') -notmatch 'BLOCKED by')) { $got = 'deny without a BLOCKED message' }
  if ($got -eq $c.exp -and $errLines.Count -eq 0) { Write-Output ("PASS {0}  {1}" -f $c.exp, $c.payload) }
  else { $fail = 1; Write-Output ("FAIL expected {0} got {1}  {2}" -f $c.exp, $got, $c.payload); if ($errLines.Count -gt 0) { Write-Output ("     error: " + ("$($errLines[0])".Substring(0, [Math]::Min(300, "$($errLines[0])".Length)))) } }
}
Remove-Item -Recurse -Force $rulesDir
Write-Output '---'
if ($fail -eq 0) { Write-Output 'HOOK SELFTEST: all PASS (guard.ps1)' } else { Write-Output 'HOOK SELFTEST: FAIL (guard.ps1): send the FAIL lines and the first error line' }
$seen = if (Test-Path build/hooks.log) { (Select-String -Path build/hooks.log -Pattern 'preToolUse\(guard\)').Count } else { 0 }
$den = if (Test-Path build/hooks-denied.log) { (Select-String -Path build/hooks-denied.log -Pattern 'DENY').Count } else { 0 }
Write-Output ("log lines written by the guard: {0}; denials logged: {1}" -f $seen, $den)
$sw = [Diagnostics.Stopwatch]::StartNew()
for ($i = 0; $i -lt 5; $i++) { $null = '{"command":"git status"}' | powershell -NoProfile -ExecutionPolicy Bypass -File $guard 2>&1 }
$ms = [int]($sw.ElapsedMilliseconds / 5)
if ($ms -lt 300) { Write-Output ("guard: {0} ms per call PASS" -f $ms) }
else { Write-Output ("guard: {0} ms per call WARN (above 300 ms: every tool call waits this long before it starts)" -f $ms) }
exit $fail
