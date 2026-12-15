#!/usr/bin/env bash
# Pipes known tool-call payloads through .github/hooks/guard.sh and checks the verdicts. Run from the repository root.
# Prints PASS/FAIL per case and exits 1 on any FAIL. Nothing is executed; only the guard is exercised.
set -u
cd "$(dirname "$0")/.." || exit 2
G=.github/hooks/guard.sh; fail=0
check() { # expected(allow|deny) payload
  local exp="$1" payload="$2" rc out
  out=$(printf '%s' "$payload" | bash "$G" 2>/dev/null); rc=$?
  local got="allow"; [ "$rc" -eq 2 ] && got="deny"; [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ] && got="error($rc)"
  if [ "$got" = "$exp" ]; then echo "PASS $exp  $payload"; else echo "FAIL expected $exp got $got  $payload"; [ -n "$out" ] && echo "     stdout: $(echo "$out" | cut -c1-120)"; fail=1; fi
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
check allow '{"command":"git status"}'
check allow '{"command":"git diff main...HEAD --stat"}'
check allow '{"command":"./gradlew --offline -q :order-service:test"}'
check allow '{"command":"scripts/cve-flow.sh xray.json --module order-service"}'
check allow '{"toolName":"read_file","toolArgs":{"path":"src/main/resources/application-prod.yml"}}'
echo "---"; [ $fail -eq 0 ] && echo "HOOK SELFTEST: all PASS (guard.sh)" || echo "HOOK SELFTEST: FAIL (guard.sh)"
echo "log lines written by the guard: $(grep -c 'preToolUse(guard)' build/hooks.log 2>/dev/null || echo 0); denials logged: $(grep -c DENY build/hooks-denied.log 2>/dev/null || echo 0)"
exit $fail
