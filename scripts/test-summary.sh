#!/usr/bin/env bash
# Run tests for one module (optionally one test class/pattern) and print ONLY counts + failing test names.
# Usage: scripts/test-summary.sh <module> [TestClassPattern] [max-lines]
#   scripts/test-summary.sh order-service
#   scripts/test-summary.sh order-service OrderServiceTest
#   scripts/test-summary.sh order-service '*IT'          # integration tests (Gradle: task integrationTest if it exists)
# Reads JUnit XML reports, never console output.
# Gradle: ONE invocation (scripts/test-init.gradle). A pattern filters every test task that runs, so naming an
# integration test does not run the whole unit suite beside it; only the reports of the tasks that were asked for
# are counted. A pattern that matches no test fails the call.
# AGENT_GRADLE_FLAGS adds Gradle flags to this invocation (see scripts/lib.sh); the summary line shows them.
# AGENT_TEST_COVERAGE=1 also writes the JaCoCo report of this run in the same invocation (Gradle: the project's
# jacocoTestReport task, where it has one; Maven: verify writes the report anyway) and prints "COVERAGE REPORT: <file>"
# as the last line. scripts/checkpoint.sh --coverage uses it.
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
MODULE="${1:?module required}"; PATTERN="${2:-}"; MAX="${3:-40}"
# ERRF: what the build tool wrote, read only when no test ran, because then the reason is there and nowhere else.
# MARK: an empty file as old as the start of this call; a report that is not newer was written by an earlier run.
#       It lies beside the reports, in the build directory, so that both times come from the same clock.
ERRF=$(mktemp 2>/dev/null || echo "${TMPDIR:-/tmp}/agent-tests-$$.txt"); MARK="$BUILD_DIR/agent-test-start-$$"
mkdir -p "$BUILD_DIR" 2>/dev/null; : > "$MARK"; trap 'rm -f "$ERRF" "$MARK"' EXIT

RDIRS=(); COVREPS=()
if [ "$BUILD" = gradle ]; then
  P="$(gradle_path "$MODULE")"
  # The integrationTest task, when the project declares one, runs when the pattern looks like an IT or no pattern is given.
  WITH_IT=false; case "$PATTERN" in *IT*|"") WITH_IT=true;; esac
  ARGS=("-Pagent.test.it=$WITH_IT"); [ -n "$PATTERN" ] && ARGS+=("-Pagent.test.pattern=*${PATTERN#\*}")
  [ "${AGENT_TEST_COVERAGE:-0}" = 1 ] && ARGS+=("-Pagent.test.coverage=true")
  # shellcheck disable=SC2086
  INFO=$($BW -q $OFFLINE --console=plain --continue $GRADLE_FLAGS -I "$(dirname "$0")/test-init.gradle" "${P}:agentTest" "${ARGS[@]}" 2>"$ERRF")
  STATUS=$?
  # "AGENT-TEST-RESULTS <dir>": the JUnit XML directory of each test task that was asked for
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in
      "AGENT-TEST-RESULTS "*) d="${line#AGENT-TEST-RESULTS }"; [ -d "$d" ] && RDIRS+=("$d");;
      "AGENT-COVERAGE-REPORT "*) COVREPS+=("${line#AGENT-COVERAGE-REPORT }");;
    esac
  done <<< "$INFO"
  FIND_EXPR=(-name 'TEST-*.xml')
else
  TESTARG=""
  [ -n "$PATTERN" ] && TESTARG="-Dtest=$PATTERN -Dsurefire.failIfNoSpecifiedTests=false -Dit.test=$PATTERN -Dfailsafe.failIfNoSpecifiedTests=false"
  # shellcheck disable=SC2086
  $BW -q -B $OFFLINE -pl "$MODULE" -am -DtrimStackTrace=true -Dsurefire.printSummary=false $TESTARG verify >"$ERRF" 2>&1
  STATUS=$?
  [ -d "$MODULE" ] && RDIRS+=("$MODULE")
  [ "${AGENT_TEST_COVERAGE:-0}" = 1 ] && COVREPS+=("$MODULE/target/site/jacoco/jacoco.xml")
  FIND_EXPR=(-path '*/target/*-reports/TEST-*.xml')
fi

# A failed build that wrote no report in this call ran no test. The reports on disk are then those of an earlier run,
# and their numbers must not be printed as the result of this one.
STALE=0
if [ "$STATUS" -ne 0 ] && [ -f "$MARK" ] && [ ${#RDIRS[@]} -gt 0 ] && [ -n "$(find "${RDIRS[@]}" "${FIND_EXPR[@]}" 2>/dev/null | head -n 1)" ] \
   && [ -z "$(find "${RDIRS[@]}" "${FIND_EXPR[@]}" -newer "$MARK" 2>/dev/null | head -n 1)" ]; then STALE=1; RDIRS=(); fi

# One pass over all report files (the list arrives on stdin, so paths may contain spaces and the count has no limit).
# Per file: the first tests=, failures=, errors= and skipped= attribute, as written on the <testsuite> element.
# A file without failures is closed as soon as the four numbers are read. Last output line: "@@TOTALS t f e s files".
RES=""
if [ ${#RDIRS[@]} -gt 0 ]; then
  RES=$(find "${RDIRS[@]}" "${FIND_EXPR[@]}" 2>/dev/null | awk '
    function num(line, re, skip,   v) { if (match(line, re)) { v = substr(line, RSTART + skip, RLENGTH - skip - 1); return v + 0 } return -1 }
    {
      f = $0; files++; t = fl = er = sk = -1; c = n = ""
      while ((getline line < f) > 0) {
        if (t < 0)  t  = num(line, "tests=\"[0-9]*\"", 7)
        if (fl < 0) fl = num(line, "failures=\"[0-9]*\"", 10)
        if (er < 0) er = num(line, "errors=\"[0-9]*\"", 8)
        if (sk < 0) sk = num(line, "skipped=\"[0-9]*\"", 9)
        if (line ~ /<testcase/) { match(line, /name="[^"]*"/); n = substr(line, RSTART + 6, RLENGTH - 7)
                                  match(line, /classname="[^"]*"/); c = substr(line, RSTART + 11, RLENGTH - 12) }
        if (line ~ /<(failure|error)/) { match(line, /message="[^"]*"/); m = substr(line, RSTART + 9, RLENGTH - 10)
                                         gsub(/&quot;/, "\"", m); gsub(/&lt;/, "<", m); gsub(/&gt;/, ">", m); gsub(/&amp;/, "\\&", m); gsub(/&#10;/, " ", m)
                                         print c "#" n ": " substr(m, 1, 220) }
        if (t >= 0 && fl >= 0 && er >= 0 && sk >= 0 && fl + er == 0) break
      }
      close(f)
      if (t > 0) T += t; if (fl > 0) F += fl; if (er > 0) E += er; if (sk > 0) S += sk
    }
    END { print "@@TOTALS " T + 0, F + 0, E + 0, S + 0, files + 0 }')
fi
TOTALS="${RES##*@@TOTALS }"; FAILING="${RES%@@TOTALS *}"
T=0; F=0; E=0; S=0; NFILES=0
[ -n "$RES" ] && read -r T F E S NFILES <<< "$TOTALS"

if [ "$NFILES" -eq 0 ]; then
  SRC_DIR="$([ "$BUILD" = gradle ] && gradle_dir "$MODULE" || echo "$MODULE")/src/test"
  if [ ! -d "$SRC_DIR" ] || [ -z "$(find "$SRC_DIR" -name '*.java' -o -name '*.kt' 2>/dev/null | head -1)" ]; then
    echo "TESTS $MODULE [$BUILD]: no test sources under $SRC_DIR (exit $STATUS)"; exit 0
  fi
  if [ "$BUILD" = gradle ] && [ -n "$PATTERN" ] && [ "$STATUS" -eq 0 ]; then
    echo "TESTS $MODULE [$PATTERN] [$BUILD]$FLAGS_NOTE: NO TEST MATCHED the pattern (exit 1). Check the class name; nothing ran."; exit 1
  fi
  # The tests did not start. A dependency of the test run that is not in the offline cache is not a compile error:
  # scripts/compile-errors.sh would answer "COMPILE OK", so the reason the build tool gave is printed here.
  CAUSE=$(tr -d '\r' < "$ERRF" 2>/dev/null | grep -E 'Could not resolve|Could not find|No cached version|Failed to execute goal|Non-resolvable|What went wrong' -A1 | grep -v '^--$' | awk '!seen[$0]++' | head -n 8 | cut -c1-500)
  HEAD="NO TEST REPORTS FOUND for $MODULE [$BUILD] (build exit $STATUS) although test sources exist."
  [ $STALE -eq 1 ] && HEAD="NO TEST REPORTS FOUND for $MODULE [$BUILD] from this run (build exit $STATUS): no test ran, and the reports on disk are those of an earlier run."
  case "$CAUSE" in
    *"No cached version"*|*"offline mode"*)
      echo "$HEAD The tests did not start: not everything they need is in the offline cache."
      printf '%s\n' "$CAUSE"
      echo "--- One online run fetches it, and the user starts it: $(online_cmd "${ONLINE_HINT:-scripts/test-summary.sh $MODULE${PATTERN:+ '$PATTERN'}}")";;
    *)
      echo "$HEAD Run scripts/compile-errors.sh $MODULE first."
      [ -n "$CAUSE" ] && printf '%s\n' "$CAUSE"
      ADVICE=$(crlf_advice "$(head -n 40 "$ERRF" 2>/dev/null)") && echo "--- $ADVICE";;
  esac
  exit 1
fi

echo "TESTS $MODULE${PATTERN:+ [$PATTERN]} [$BUILD]: total=$T failures=$F errors=$E skipped=$S (exit $STATUS)$FLAGS_NOTE"

if [ $((F + E)) -gt 0 ]; then
  echo "--- failing tests (first $MAX lines):"
  printf '%s' "$FAILING" | sort -u | head -n "$MAX"
fi
for r in ${COVREPS[@]+"${COVREPS[@]}"}; do [ -f "$r" ] && echo "COVERAGE REPORT: $r"; done
exit $STATUS
