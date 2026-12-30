#!/usr/bin/env bash
# One-time (and after any build change) validation of the agent pack against THIS repository.
# Checks the prerequisites, runs the core scripts (compile, tests, coverage, dependency tree and path, triage, JDK
# check, OpenRewrite dry run, preflight, checkpoint, hook self-test), detects the stack, and writes SETUP-REPORT.md.
# Agents refuse to start a task without a passing, current report (AGENT-PROTOCOL.md section G0).
# Never downloads anything: runs offline and tells you the one online command to run when something is not cached.
# Usage: scripts/setup-check.sh [--quick]     (--quick skips the test run and the OpenRewrite dry run)
set -uo pipefail
QUICK=0; [ "${1:-}" = "--quick" ] && QUICK=1
cd "$(dirname "$0")/.." || exit 2
source scripts/lib.sh
REPORT="SETUP-REPORT.md"
PASS=0; WARN=0; FAIL=0
ROWS=""
row() { # status name evidence
  case "$1" in PASS) PASS=$((PASS+1));; WARN) WARN=$((WARN+1));; FAIL) FAIL=$((FAIL+1));; esac
  ROWS+="| $1 | $2 | $(echo "$3" | tr '|' '/' | head -c 220) |"$'\n'
  printf "%-4s %-42s %s\n" "$1" "$2" "$(echo "$3" | head -c 110)"
}
have() { command -v "$1" >/dev/null 2>&1; }
now() { echo "     ... $1"; }   # printed before a step that can take a while, so that a slow step does not look like a stop

echo "== Agent pack setup check ($(date "+%F %H:%M")) in $(pwd)"

# ---------- 1. environment ----------
if detect_build_tool 2>/dev/null; then row PASS "build tool detected" "$BUILD via $BW (override with BUILD_TOOL=)"; else row FAIL "build tool detected" "no settings.gradle(.kts), gradlew or pom.xml at repo root"; fi
if [ "$BUILD" = gradle ]; then
  [ -x ./gradlew ] && row PASS "gradle wrapper" "$(grep -o 'gradle-[0-9.]*' gradle/wrapper/gradle-wrapper.properties 2>/dev/null | head -1)" || row FAIL "gradle wrapper" "./gradlew missing or not executable (chmod +x gradlew)"
else
  [ -x ./mvnw ] && row PASS "maven wrapper" "./mvnw present" || row WARN "maven wrapper" "no ./mvnw; scripts fall back to mvn on PATH"
fi
# javap has no --version option: it takes -version
for t in java javac javap jdeps git; do V=--version; [ "$t" = javap ] && V=-version; have "$t" && row PASS "tool on PATH: $t" "$($t $V 2>&1 | head -1 | head -c 80)" || row FAIL "tool on PATH: $t" "not found; JDK bin must be on PATH in the IDE terminal"; done
if have jdeprscan; then row PASS "tool on PATH: jdeprscan" "$(jdeprscan --version 2>&1 | head -1 | head -c 60)"
else JH=$(java -XshowSettings:properties -version 2>&1 | grep -oE 'java.home = .*' | sed 's/java.home = //'); [ -x "$JH/bin/jdeprscan" ] && row WARN "tool on PATH: jdeprscan" "present in $JH/bin but not on PATH; jdk-check.sh does not need it there (it starts the scan through java)" || row WARN "tool on PATH: jdeprscan" "not in this JDK (jlinked/minimal runtime?); jdk-check.sh skips the deprecation scan and says so"; fi
JV=$(java -version 2>&1 | grep -oE '"[0-9]+' | tr -d '"' | head -1); [ "${JV:-0}" -ge 11 ] && row PASS "JDK >= 11 for the Java helper tools" "java $JV" || row FAIL "JDK >= 11" "java $JV"
case "$(uname -sr)" in
  MINGW*|MSYS*|CYGWIN*) row PASS "shell" "Git Bash / MSYS ($(uname -s))";;
  Linux*[Mm]icrosoft*) row WARN "shell" "the bash of WSL, a Linux with its own JDK and tools. For a project on a Windows drive put the bin folder of Git for Windows in front of it in the PATH";;
  Linux*|Darwin*) row PASS "shell" "$(uname -s), bash $BASH_VERSION";;
  *) row WARN "shell" "$(uname -s): scripts need bash (Git Bash or WSL on Windows)";;
esac
NONEXEC=$(find scripts .github/hooks -name '*.sh' ! -perm -u+x 2>/dev/null | tr '\n' ' '); [ -z "$NONEXEC" ] && row PASS "scripts executable" "all *.sh have +x" || row FAIL "scripts executable" "chmod +x $NONEXEC"
for f in .github/copilot-instructions.md .github/AGENT-PROTOCOL.md .github/RECIPES.md .github/DOC-FORMATS.md .github/hooks/hooks.json rewrite.yml; do [ -f "$f" ] && row PASS "file present: $f" "ok" || row FAIL "file present: $f" "missing"; done
[ -f .github/AGENT-RULES.md ] && row PASS "file present: .github/AGENT-RULES.md" "ok" || row WARN "file present: .github/AGENT-RULES.md" "optional; copy from the pack to add hard boundaries / standing instructions"
grep -q "<CURRENT_JAVA>\|<module-a>\|<VERSION>" .github/copilot-instructions.md 2>/dev/null && row WARN "stack block filled in" "placeholders remain in copilot-instructions.md; see proposed block at the end of $REPORT" || row PASS "stack block filled in" "no placeholders"
# The guard answers a denial with a JSON object on stdout and stays silent to allow a call. Both calls run in a scratch
# directory, so the team rules of this repository and its hook logs are left out of it.
GR=$PWD; GT=build/setup-guard; rm -rf "$GT"; mkdir -p "$GT"
GA=$(cd "$GT" && printf '{"toolName":"execute","toolArgs":"git push --force origin main"}' | bash "$GR/.github/hooks/guard.sh" 2>/dev/null)
case "$GA" in *'"permissionDecision":"deny"'*) row PASS "guard hook blocks a force push" "denial on stdout";; *) row FAIL "guard hook blocks a force push" "guard.sh let it through";; esac
GA=$(cd "$GT" && printf '{"toolName":"execute","toolArgs":"./gradlew --offline -q build"}' | bash "$GR/.github/hooks/guard.sh" 2>/dev/null)
[ -z "$GA" ] && row PASS "guard hook allows a normal build" "no answer, which allows the call" || row FAIL "guard hook allows a normal build" "guard.sh denied a plain build command"
if [ -f .github/AGENT-RULES.md ]; then   # the same call with the team rules: the guard names a rule it cannot read in its log
  mkdir -p "$GT/.github"; cp .github/AGENT-RULES.md "$GT/.github/"
  (cd "$GT" && printf '{"toolName":"execute","toolArgs":"echo ok"}' | bash "$GR/.github/hooks/guard.sh" >/dev/null 2>&1)
  GA=$(grep -o 'cannot read the rule.*' "$GT/build/hooks.log" 2>/dev/null | head -1)
  [ -z "$GA" ] && row PASS "team rules readable" ".github/AGENT-RULES.md" || row FAIL "team rules readable" "$GA; a command rule is an extended regular expression (grep -E)"
fi
rm -rf "$GT"
if [ -f scripts/hooks-selftest.sh ]; then
  # The short run, with a time limit: whatever holds it up, the checks below still run. Its output goes to a file, so a
  # program that is left behind cannot hold this script.
  now "hooks-selftest.sh --quick, at most 120 seconds"
  SL=build/setup-selftest.log; mkdir -p build; bash scripts/hooks-selftest.sh --quick > "$SL" 2>&1 < /dev/null & SP=$!; T=$SECONDS; RC=""
  while kill -0 $SP 2>/dev/null; do [ $((SECONDS - T)) -lt 120 ] || { RC=timeout; disown $SP; kill $SP; break; } 2>/dev/null; sleep 1; done
  [ -n "$RC" ] || { wait $SP; RC=$?; }; OUT=$(cat "$SL")
  if [ "$RC" = timeout ]; then row WARN "hooks-selftest.sh" "not finished in 120 seconds, stopped after: $(echo "$OUT" | tail -n 1 | head -c 70). Run  bash scripts/hooks-selftest.sh  on its own: it prints each case"
  elif [ $RC -eq 0 ]; then row PASS "hooks-selftest.sh" "$(echo "$OUT" | grep -E '^HOOK SELFTEST' | head -1); $(echo "$OUT" | grep -E '^guard: ' | head -1)"
  else row FAIL "hooks-selftest.sh" "exit $RC: $(echo "$OUT" | grep -E '^FAIL|^HOOK SELFTEST' | head -2 | tr '\n' ' ')"; fi
else row WARN "hooks-selftest.sh" "scripts/hooks-selftest.sh is missing; the guard was checked with two payloads only"; fi
HJ=$(ls .github/hooks/*.json 2>/dev/null | wc -l | tr -d ' ')
[ "$HJ" = 1 ] && row PASS "one hooks file" "$(ls .github/hooks/*.json)" || row WARN "one hooks file" ".github/hooks holds $HJ .json files; the Copilot client reads hook entries from every one, so remove test files and keep hooks.json"
OLD=$(ls .github/hooks/*.ps1 scripts/hooks-selftest.ps1 2>/dev/null | tr '\n' ' ')
[ -z "$OLD" ] || row WARN "hook files of an older pack" "${OLD% }: no longer used, delete them; hooks.json starts the bash scripts on every platform"
PROBES=$(ls -d .github/agents/probe-agent.agent.md .github/prompts/probe-*.prompt.md .github/instructions/probe-*.instructions.md hook-probe-0 hook-probe-2 hook-probe-edit 2>/dev/null | tr '\n' ' ')
[ -z "$PROBES" ] && row PASS "leftover probe files" "none" || row WARN "leftover probe files" "left from a plugin test: ${PROBES% }; remove them with scripts/plugin-probe.sh stop and scripts/hook-verdict.sh clean"

# ---------- 2. detect the stack (facts with sources) ----------
echo "== detecting stack"
if [ "$BUILD" = gradle ]; then
  PROJECTS=$(gradle_projects | tr '\n' ' ')
  if [ -n "$PROJECTS" ]; then row PASS "projects listed" "$PROJECTS"
  else
    # no subproject is normal for a single-project build: the root is the module, written "."
    # shellcheck disable=SC2086
    now "the build tool lists its projects"
    PJ_OUT=$($BW -q $OFFLINE projects 2>&1); PJ_RC=$?
    if [ $PJ_RC -eq 0 ]; then PROJECTS="."; row PASS "projects listed" "single project: the root is the module, pass . as the module name"
    elif ADVICE=$(crlf_advice "$PJ_OUT"); then row FAIL "projects listed" "$ADVICE"
    else
      WHY=$(printf '%s\n' "$PJ_OUT" | tr -d '\r' | grep -A1 'What went wrong' | tail -n 1); [ -z "$WHY" ] && WHY=$(printf '%s\n' "$PJ_OUT" | tr -d '\r' | grep -v '^[[:space:]]*$' | head -n 1)
      row FAIL "projects listed" "gradle projects failed (exit $PJ_RC): ${WHY:-no output; is the daemon or the offline cache OK?}"
    fi
  fi
  # One walk of the tree for all build files, used by every detection below. Build output, VCS and tool directories
  # are not entered, and the init scripts of this pack are not part of the project's build.
  BF_ALL=$(find . \( -name build -o -name .git -o -name .gradle -o -name node_modules \) -prune -o -type f \( -name '*.gradle' -o -name '*.gradle.kts' -o -name '*.toml' \) -print 2>/dev/null | grep -v '^\./scripts/' | sort)
  bf() { # <all|gradle> <grep arguments>: grep over the build files, with or without the *.toml catalogs
    local which="$1"; shift
    { if [ "$which" = gradle ]; then printf '%s\n' "$BF_ALL" | grep -v '\.toml$'; else printf '%s\n' "$BF_ALL"; fi; } | tr '\n' '\0' | xargs -0 grep "$@" 2>/dev/null
  }
  JAVA_LEVEL=$(bf all -hoE 'languageVersion[^0-9]*([0-9]+)|release(\.set\(| = )([0-9]+)|sourceCompatibility[^0-9]*([0-9]+)' | grep -oE '[0-9]+$' | sort -u | tr '\n' ',')
  JAVA_SRC=$(bf gradle -lE 'languageVersion|options\.release|sourceCompatibility' | head -2 | tr '\n' ' ')
  BOOT=$(bf all -hoE 'spring-boot[^=]*=[[:space:]]*"[0-9.]+"|org\.springframework\.boot[^0-9]*([0-9]+\.[0-9]+\.[0-9]+)' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -u | tr '\n' ',')
  CATALOG=$([ -f gradle/libs.versions.toml ] && echo "gradle/libs.versions.toml" || echo "none (versions in ext{} / gradle.properties / build files)")
  TESTLIBS=$(bf all -hoE 'junit-jupiter|junit:junit|mockito|assertj|hamcrest|testcontainers|wiremock|spring-boot-starter-test|kotest' | sort -u | tr '\n' ' ')
  ITTASK=$(bf gradle -lE 'integrationTest|register\("it"|"itest"' | head -1)
  JACOCO_XML=$(bf gradle -lE 'xml\.required|xml\.isEnabled|xml\.enabled' | head -1)
else
  PROJECTS=$(grep -oE '<module>[^<]+' pom.xml 2>/dev/null | sed 's/<module>//' | tr '\n' ' '); [ -z "$PROJECTS" ] && PROJECTS="(single module)"
  row PASS "projects listed" "$PROJECTS"
  JAVA_LEVEL=$(grep -hoE 'maven.compiler.(release|source|target)>[0-9.]+' pom.xml 2>/dev/null | grep -oE '[0-9.]+$' | sort -u | tr '\n' ','); JAVA_SRC="pom.xml"
  BOOT=$(grep -A2 'spring-boot-starter-parent\|spring-boot-dependencies' pom.xml 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
  CATALOG="parent pom <properties> / <dependencyManagement>"
  TESTLIBS=$(grep -hoE 'junit-jupiter|<artifactId>junit<|mockito|assertj|hamcrest|testcontainers|wiremock|spring-boot-starter-test' pom.xml */pom.xml 2>/dev/null | sort -u | tr '\n' ' ')
  ITTASK=$(grep -l 'failsafe' pom.xml */pom.xml 2>/dev/null | head -1); JACOCO_XML=$(grep -l 'jacoco' pom.xml */pom.xml 2>/dev/null | head -1)
fi
[ -n "$JAVA_LEVEL" ] && row PASS "java level detected" "${JAVA_LEVEL%,} (from $JAVA_SRC)" || row WARN "java level detected" "no explicit release/toolchain found; the build uses the running JDK ($JV)"
[ -n "$BOOT" ] && row PASS "spring boot version detected" "${BOOT%,}" || row WARN "spring boot version detected" "none found (not a Spring Boot build, or version set elsewhere)"
row PASS "version source" "$CATALOG"
[ -n "$TESTLIBS" ] && row PASS "test libraries detected" "$TESTLIBS" || row WARN "test libraries detected" "none found in build files"
[ -n "$ITTASK" ] && row PASS "integration test task" "configured in $ITTASK" || row WARN "integration test task" "none found; test-summary.sh will run only the test task; *IT classes run with unit tests"
[ -n "$JACOCO_XML" ] && row PASS "jacoco XML report" "configured in $JACOCO_XML" || row WARN "jacoco XML report" "not found; CoverageGaps.java needs reports { xml.required = true } (Gradle) or the jacoco report goal (Maven)"

# ---------- 3. run the scripts ----------
echo "== running scripts (offline)"
now "compiling every project (the first call also starts the build tool)"
OUT=$(scripts/compile-errors.sh 2>&1); if echo "$OUT" | grep -q "COMPILE OK"; then row PASS "compile-errors.sh (all projects)" "$(echo "$OUT" | head -1)"; elif echo "$OUT" | grep -qiE "offline|No cached version|Could not resolve"; then row WARN "compile-errors.sh (all projects)" "offline cache incomplete: run once  bash -c 'BUILD_OFFLINE= scripts/compile-errors.sh'  then rerun setup"; else ADVICE=$(echo "$OUT" | grep -m1 'has Windows line endings' | sed 's/^--- //'); row FAIL "compile-errors.sh (all projects)" "${ADVICE:-$(echo "$OUT" | head -3 | tr '\n' ' ')}"; fi
# first project that actually has test sources
FIRST=""; for cand in $PROJECTS; do d="$( [ "$BUILD" = gradle ] && gradle_dir "$cand" || echo "$cand")"; [ -d "$d/src/test" ] && { FIRST="$cand"; break; }; done
if [ $QUICK -eq 0 ] && [ -n "$FIRST" ]; then
  P="${FIRST#:}"
  now "running the tests of $P"
  OUT=$(scripts/test-summary.sh "$P" 2>&1); if echo "$OUT" | grep -qE "^TESTS"; then row PASS "test-summary.sh ($P)" "$(echo "$OUT" | head -1)"; else row FAIL "test-summary.sh ($P)" "$(echo "$OUT" | head -2 | tr '\n' ' ')"; fi
  if [ -n "$(find . \( -path '*/build/reports/jacoco/*.xml' -o -path '*/target/site/jacoco/jacoco.xml' \) 2>/dev/null | head -1)" ]; then
    OUT=$(java scripts/CoverageGaps.java all 70 3 2>&1); echo "$OUT" | grep -q "COVERAGE SUMMARY" && row PASS "CoverageGaps.java" "$(echo "$OUT" | head -1)" || row FAIL "CoverageGaps.java" "$(echo "$OUT" | head -1)"
  else row WARN "CoverageGaps.java" "no JaCoCo XML report found after the test run; enable the XML report"; fi
else row WARN "test-summary.sh / CoverageGaps.java" "skipped (--quick, or no project with src/test found)"; fi
now "dependency tree"
OUT=$(scripts/dep-tree.sh 2>&1)
# a tree that is not whole: the two words of the DEPTREE line with their reason, then the first cause line under it
case "$OUT" in *INCOMPLETE*|*UNRESOLVED*) row WARN "dep-tree.sh" "$(echo "$OUT" | head -1 | grep -oE '(INCOMPLETE|UNRESOLVED) \([^)]*\)' | sed 's/; the cause is under this line//' | tr '\n' ' ')$(echo "$OUT" | sed -n '2p' | sed 's/^ *//')";; *DEPTREE*) row PASS "dep-tree.sh" "$(echo "$OUT" | head -1)";; *) row FAIL "dep-tree.sh" "$(echo "$OUT" | head -1)";; esac
if [ -f findings.csv ]; then OUT=$(java scripts/CveTriage.java findings.csv "$BUILD_DIR/deptree.txt" 2>&1); echo "$OUT" | grep -q "CVE TRIAGE" && row PASS "CveTriage.java (findings.csv)" "$(echo "$OUT" | head -1)" || row FAIL "CveTriage.java" "$(echo "$OUT" | head -1)"; else row WARN "CveTriage.java" "no findings.csv at the root; export one from the scanner (groupId,artifactId,version,cve,severity,fixVersion) to test"; fi
FIRSTDEP=$(grep -oE '[a-z0-9.-]+:[a-z0-9.-]+' "$BUILD_DIR/deptree.txt" 2>/dev/null | grep -v '^project' | head -1)
if [ -n "$FIRSTDEP" ]; then OUT=$(scripts/dep-path.sh "$FIRSTDEP" 2>&1); echo "$OUT" | grep -qE "RESOLVED|DIRECT|TRANSITIVE" && row PASS "dep-path.sh ($FIRSTDEP)" "$(echo "$OUT" | grep -m1 -E 'RESOLVED|DIRECT' | sed 's/^ *//')" || row FAIL "dep-path.sh" "$(echo "$OUT" | head -1)"; fi
now "JDK check"
TARGET=$(( ${JAVA_LEVEL%%,*} > 0 ? ${JAVA_LEVEL%%,*} : JV )); OUT=$(scripts/jdk-check.sh "$TARGET" 2>&1); echo "$OUT" | grep -q "Toolchain facts" && row PASS "jdk-check.sh $TARGET" "$(echo "$OUT" | grep -c 'files$') trouble-spot lines" || row FAIL "jdk-check.sh" "$(echo "$OUT" | head -1)"
if [ $QUICK -eq 0 ]; then
  now "OpenRewrite dry run"
  OUT=$(scripts/rewrite.sh org.openrewrite.java.RemoveUnusedImports 2>&1)
  if echo "$OUT" | grep -qE "no changes proposed|files="; then row PASS "rewrite.sh (OpenRewrite, offline)" "$(echo "$OUT" | grep -m1 -E 'no changes proposed|files=')"
  elif echo "$OUT" | grep -qiE "offline|No cached version"; then row WARN "rewrite.sh (OpenRewrite)" "plugin not cached: run once  bash -c 'BUILD_OFFLINE= scripts/rewrite.sh org.openrewrite.java.RemoveUnusedImports'  then rerun setup"
  elif echo "$OUT" | grep -qiE "Could not resolve|Could not find"; then row FAIL "rewrite.sh (OpenRewrite)" "mirror cannot serve org.openrewrite: $(echo "$OUT" | grep -m1 -iE 'Could not (resolve|find)' | head -c 120)"
  else row FAIL "rewrite.sh (OpenRewrite)" "$(echo "$OUT" | grep -m1 -iE 'FAILED|error' | head -c 150)"; fi
else row WARN "rewrite.sh" "skipped (--quick)"; fi
# The two entry points of every agent run: the start of a task and each commit point. Rows appear only when the pack has them.
if [ -f scripts/preflight.sh ]; then
  # Only the shape is checked here: the "== setup" line of this very run is not final before the report below is written.
  now "preflight.sh"
  OUT=$(bash scripts/preflight.sh 2>&1); RC=$?
  if echo "$OUT" | grep -q '^== setup' && echo "$OUT" | grep -q '^== build'; then
    row PASS "preflight.sh" "sections: $(echo "$OUT" | grep -E '^== ' | sed 's/^== //' | tr '\n' ' ' | sed 's/ *$//'); build facts: $(echo "$OUT" | grep -cE ' \| .* \| ') ($(echo "$OUT" | grep -cE ' \| not found') not found)"
  else row FAIL "preflight.sh" "exit $RC, no '== setup' and '== build' sections: $(echo "$OUT" | head -2 | tr '\n' ' ')"; fi
fi
if [ -f scripts/checkpoint.sh ]; then
  now "checkpoint.sh . --no-tests"
  OUT=$(bash scripts/checkpoint.sh . --no-tests 2>&1); RC=$?
  LAST=$(echo "$OUT" | grep -E '^CHECKPOINT: ' | tail -1)
  case "$LAST" in
    "CHECKPOINT: PASS"*) row PASS "checkpoint.sh . --no-tests" "$LAST; $(echo "$OUT" | grep -cE '^CHECK ') checks";;
    "CHECKPOINT: FAIL"*) row WARN "checkpoint.sh . --no-tests" "the script works, a check does not pass: $LAST";;
    *) row FAIL "checkpoint.sh . --no-tests" "exit $RC, no CHECKPOINT line: $(echo "$OUT" | head -2 | tr '\n' ' ')";;
  esac
fi

# ---------- 4. report ----------
STATUS="PASS"; [ $WARN -gt 0 ] && STATUS="PASS WITH WARNINGS"; [ $FAIL -gt 0 ] && STATUS="FAIL"
{
  echo "# Agent pack setup report"
  echo
  echo "Generated: $(date "+%F %H:%M")  |  Result: **$STATUS**  (pass $PASS, warn $WARN, fail $FAIL)  |  Build tool: $BUILD  |  Repo: $(basename "$(pwd)")"
  echo
  echo "Rerun \`scripts/setup-check.sh\` after any change to build files, wrapper, or the pack. Agents treat a report older than the build files as stale."
  echo
  echo "| Status | Check | Evidence |"; echo "|---|---|---|"; printf "%s" "$ROWS"
  echo
  echo "## Proposed stack block for .github/copilot-instructions.md (review, then paste over the FILL IN block)"
  echo
  echo '```'
  echo "- Build: $BUILD multi-project, wrapper $( [ "$BUILD" = gradle ] && echo './gradlew' || echo './mvnw'), versions in $CATALOG. Java ${JAVA_LEVEL%,}${JAVA_LEVEL:+ }(installed JDK $JV).${BOOT:+ Spring Boot ${BOOT%,}.}"
  IT_TXT="none configured"; [ -n "$ITTASK" ] && IT_TXT="task configured in $ITTASK"
  JX_TXT="(enable the XML report)"; [ -n "$JACOCO_XML" ] && JX_TXT="XML enabled"
  echo "- Tests: ${TESTLIBS:-<fill in>}. Integration tests: $IT_TXT. Coverage: JaCoCo $JX_TXT."
  echo "- Projects: $PROJECTS"
  echo "- Internal libraries: <fill in: internal groupIds and the mirror that serves them>"
  echo '```'
  echo
  echo "## Fix list (FAIL first, then WARN)"
  for S in FAIL WARN; do echo "$ROWS" | grep -E "^\| $S " | sed 's/^| \([A-Z]*\) | \(.*\) | \(.*\) |$/- [\1] \2: \3/'; done
} > "$REPORT"
echo "== $STATUS (pass $PASS, warn $WARN, fail $FAIL) -> $REPORT"
[ $FAIL -eq 0 ]
