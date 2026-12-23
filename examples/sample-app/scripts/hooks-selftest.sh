#!/usr/bin/env bash
# Pipes known tool-call payloads through .github/hooks/guard.sh and checks the verdicts. Run from the repository root.
# Prints PASS/FAIL per case and exits 1 on any FAIL. Nothing is executed; only the guard is exercised.
# Also checks that guard.sh and guard.ps1 hold the same patterns, and times one guard call.
set -u
cd "$(dirname "$0")/.." || exit 2
ROOT=$PWD; G=.github/hooks/guard.sh; fail=0
check() { # expected(allow|deny) payload [directory to run the guard in] [text the denial message must contain]
  local exp="$1" payload="$2" dir="${3:-.}" want="${4:-BLOCKED by}" rc err
  err=$( { cd "$dir" && printf '%s' "$payload" | bash "$ROOT/$G" >/dev/null; } 2>&1 ); rc=$?
  local got="allow"; [ "$rc" -eq 2 ] && got="deny"; [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ] && got="error($rc)"
  if [ "$got" = deny ] && [ "$exp" = deny ]; then case "$err" in *"$want"*) ;; *) got="deny without '$want' in the message";; esac; fi
  if [ "$got" = "$exp" ]; then echo "PASS $exp  $payload"; else echo "FAIL expected $exp got $got  $payload"; [ -n "$err" ] && echo "     stderr: ${err:0:160}"; fail=1; fi
}
check deny  '{"toolName":"run_in_terminal","toolArgs":{"command":"git commit -m x","explanation":"","isBackground":false}}'
check deny  '{"tool_name":"bash","tool_input":{"command":"git stash"}}'
check deny  '{"command":"git push --force","explanation":"","isBackground":false}'
check deny  '{"command":"bash -lc \"chmod -R 777 build\""}'
check deny  '{"command":"chmod 777 -R build"}'
check deny  '{"command":"icacls build /grant Everyone:F /T"}'
check deny  '{"command":"npm install left-pad"}'
check deny  '{"command":"curl -O https://example.com/x.sh"}'
check deny  '{"command":"./gradlew wrapper --gradle-version 8.10"}'
check deny  '{"command":"Invoke-WebRequest https://example.com/x.ps1 -OutFile x.ps1"}'
check deny  '{"command":"winget install foo"}'
check deny  '{"command":"Remove-Item build -Recurse -Force ..\\other"}'
# git verbs that write stay denied; their read-only forms pass
check deny  '{"command":"git stash pop"}'
check deny  '{"command":"git stash drop"}'
check deny  '{"command":"git stash push -m wip"}'
check deny  '{"command":"git stash list && git stash drop"}'
check deny  '{"command":"git tag v1.0"}'
check deny  '{"command":"git tag -d v1.0"}'
check deny  '{"command":"git tag -a v1.0 -m release"}'
check deny  '{"command":"git tag --list && git push --tags"}'
check allow '{"command":"git stash list"}'
check allow '{"command":"git stash show -p"}'
check allow '{"toolName":"run_in_terminal","toolArgs":{"command":"git stash show","explanation":"","isBackground":false}}'
check allow '{"command":"git tag -l"}'
check allow '{"command":"git tag --list \"v1.*\""}'
# a repository manager is denied only together with a delete
check deny  '{"command":"curl -X DELETE https://nexus.example.com/repository/releases/com/example/app/1.0"}'
check deny  '{"command":"repo-cli --server artifactory.example.com --delete libs-release/app/1.0"}'
check allow '{"command":"./gradlew --offline -q dependencies -PrepoUrl=https://nexus.example.com/repository/maven-public"}'
check allow '{"command":"git status"}'
check allow '{"command":"git diff main...HEAD --stat"}'
check allow '{"command":"./gradlew --offline -q :order-service:test"}'
check allow '{"command":"scripts/cve-flow.sh xray.json --module order-service"}'
# the forms the agent files use for one call with several commands
check allow '{"command":"bash scripts/preflight.sh order-service --task fix-logs-order-service"}'
check allow '{"command":"bash -c \"scripts/checkpoint.sh order-service; grep -i '"'"'^[^|]*java 21'"'"' .github/RECIPES.md; scripts/jdk-check.sh 21 order-service\""}'
check allow '{"command":"bash -c \"./gradlew --offline -q :order-service:test :order-service:jacocoTestReport; java scripts/CoverageGaps.java '"'"'**'"'"' 75 15\""}'
check allow '{"command":"bash -c \"GRADLE_CONFIGURATION=testRuntimeClasspath scripts/dep-path.sh org.yaml:snakeyaml\""}'
check allow '{"command":"bash -c \"scripts/preflight.sh; git diff --stat main...HEAD; git log --oneline main..HEAD\""}'
check deny  '{"command":"bash -c \"scripts/checkpoint.sh order-service; git commit -m x\""}'
check allow '{"toolName":"read_file","toolArgs":{"path":"src/main/resources/application-prod.yml"}}'
check allow '{"toolName":"create_file","toolArgs":{"filePath":"docs/HOWTO.md","content":"then run git commit -m x yourself"}}'
check deny  '{"command":"git checkout -b feature/x"}' . "matches 'git +checkout +(-b|-B|--orphan|\\.)'"

# team rules: the guard reads .github/AGENT-RULES.md from the directory it runs in, so these cases run in a scratch one
T=build/hooks-selftest
mkdir -p "$T/.github"
printf '%s\n' '- path: payments-core/**        # owned by another team' '- path: **/db/migration/**' '- command: gradlew? +(publish|bootBuildImage|jib)' > "$T/.github/AGENT-RULES.md"
printf -- '- path: **/secrets/*.yml\r\n' >> "$T/.github/AGENT-RULES.md"
check deny  '{"toolName":"replace_string_in_file","toolArgs":{"filePath":"payments-core/src/main/java/Pay.java","newString":"x"}}' "$T" "(path: payments-core/**)"
check deny  '{"toolName":"create_file","toolArgs":{"filePath":"order-service/src/main/resources/db/migration/V2__x.sql"}}' "$T" "(path: **/db/migration/**)"
check deny  '{"toolName":"create_file","toolArgs":{"filePath":"config/secrets/prod.yml"}}' "$T" "(path: **/secrets/*.yml)"
check deny  '{"command":"./gradlew bootBuildImage"}' "$T" "(command: gradlew? +(publish|bootBuildImage|jib))"
check deny  '{"command":"git commit -m x"}' "$T"
check allow '{"toolName":"read_file","toolArgs":{"filePath":"payments-core/src/main/java/Pay.java"}}' "$T"
check allow '{"toolName":"replace_string_in_file","toolArgs":{"filePath":"order-service/src/main/java/Order.java","newString":"x"}}' "$T"
check allow '{"command":"./gradlew --offline -q build"}' "$T"
rm -rf "$T"

# guard.sh and guard.ps1 must hold the same deny patterns and the same read-only exception
patterns() { sed -n "/^$2/,/^)/p" "$1" | sed -n "s/^  '\(.*\)',\{0,1\}[[:space:]]*\$/\1/p"; }
sh_list=$(patterns .github/hooks/guard.sh 'DENY_PATTERNS=(';  sed -n "s/^READONLY_GIT='\(.*\)'[[:space:]]*\$/\1/p" .github/hooks/guard.sh)
ps_list=$(patterns .github/hooks/guard.ps1 '\$deny = @(';     sed -n "s/^\$readOnlyGit = '\(.*\)'[[:space:]]*\$/\1/p" .github/hooks/guard.ps1)
n=$(printf '%s\n' "$sh_list" | grep -c .)
if [ "$n" -gt 1 ] && [ "$sh_list" = "$ps_list" ]; then echo "PASS twins  guard.sh and guard.ps1 hold the same $n patterns"
else echo "FAIL twins  guard.sh and guard.ps1 differ: compare DENY_PATTERNS and READONLY_GIT with \$deny and \$readOnlyGit"; fail=1; fi

echo "---"; [ $fail -eq 0 ] && echo "HOOK SELFTEST: all PASS (guard.sh)" || echo "HOOK SELFTEST: FAIL (guard.sh)"
echo "log lines written by the guard: $(grep -c 'preToolUse(guard)' build/hooks.log 2>/dev/null || echo 0); denials logged: $(grep -c DENY build/hooks-denied.log 2>/dev/null || echo 0)"
# time of one allowed call: this is what every tool call of an agent waits for
TIMEFORMAT=%R
t=$( { time { for i in 1 2 3 4 5 6 7 8 9 10; do printf '%s' '{"command":"git status"}' | bash "$G" >/dev/null 2>&1; done; }; } 2>&1 )
t=${t/[.,]/}; ms=$(( 10#${t:-0} / 10 ))
if [ "$ms" -lt 300 ]; then echo "guard: $ms ms per call PASS"; else echo "guard: $ms ms per call WARN (above 300 ms: every tool call waits this long before it starts)"; fi
exit $fail
