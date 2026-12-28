#!/usr/bin/env bash
# Compile main + test sources for one module (or everything) and print ONLY the distinct compiler errors, capped.
# Usage: scripts/compile-errors.sh [module] [max-lines]
#   scripts/compile-errors.sh                      # whole build
#   scripts/compile-errors.sh order-service        # Gradle :order-service / Maven -pl order-service -am
#   scripts/compile-errors.sh services/order 80    # nested Gradle project -> :services:order
# Why: agents must never read raw build output. This keeps the context small.
# The build goes on after the first failing module, so ONE call shows every module that does not compile:
# an "errors per module" line comes before the capped list, and file paths start at the repository root.
# AGENT_GRADLE_FLAGS adds Gradle flags to this invocation (see scripts/lib.sh); the summary line shows them.
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
MODULE="${1:-}"; MAX="${2:-60}"

if [ "$BUILD" = gradle ]; then
  P="$(gradle_path "$MODULE")"
  # No module: run the tasks in EVERY project (bare task names). With a module: that project only (":p:task").
  if [ -z "$P" ]; then TASKS="compileJava compileTestJava"; else TASKS="${P}:compileJava ${P}:compileTestJava"; fi
  # --continue: projects that do not depend on a failed one are still compiled.
  # shellcheck disable=SC2086
  OUT=$($BW -q $OFFLINE --console=plain --continue $GRADLE_FLAGS $TASKS -x test 2>&1)
  STATUS=$?
  ERR_RE='\.java:[0-9]+: error:|^e: |error: |cannot find symbol|package .* does not exist|incompatible types|does not override'
else
  # shellcheck disable=SC2086
  OUT=$($BW -q -B $OFFLINE --fail-at-end $(maven_pl "$MODULE") -DskipTests -Dmaven.javadoc.skip=true test-compile 2>&1)
  STATUS=$?
  ERR_RE='^\[ERROR\] .*\.java:\[[0-9]+,[0-9]+\]|error: |cannot find symbol|package .* does not exist|incompatible types|does not override'
fi

OUT="${OUT//$'\r'/}"      # Windows tools end lines with CR LF
if [ $STATUS -eq 0 ]; then echo "COMPILE OK${MODULE:+ ($MODULE)} [$BUILD]$FLAGS_NOTE"; exit 0; fi

# The compiler prints absolute paths. The same directory can be spelled three ways: as typed, with symbolic links
# resolved, and as a Windows path (pwd -W exists in Git Bash only).
ROOTS="$PWD
$(pwd -P 2>/dev/null)
$(pwd -W 2>/dev/null)"

# One pass over the build output: line 1 = errors per module, line 2 = number of error lines, then the error lines.
PARSED=$(printf '%s\n' "$OUT" | ROOTS="$ROOTS" ERR_RE="$ERR_RE" awk '
  BEGIN {
    re = ENVIRON["ERR_RE"]      # from the environment: awk -v would eat the backslashes of the pattern
    nroots = split(ENVIRON["ROOTS"], roots, "\n")
    for (i = 1; i <= nroots; i++) { gsub(/\\/, "/", roots[i]); sub(/\/+$/, "", roots[i]); roots[i] = tolower(roots[i]) }
  }
  /\.java:(\[)?[0-9]+/ { total++ }
  $0 ~ re {
    line = $0
    sub(/^\[ERROR\] /, "", line); sub(/^e: file:\/\//, "", line)
    # path part = up to the first ".java:" or ".kt:"; backslashes (Windows) become slashes there only
    cut = match(line, /\.(java|kt):/)
    if (cut) {
      path = substr(line, 1, cut - 1); rest = substr(line, cut)
      gsub(/\\/, "/", path)
      if (path ~ /^\/[A-Za-z]:\//) path = substr(path, 2)      # file:///C:/... leaves /C:/...
      rel = ""
      for (i = 1; i <= nroots; i++)
        if (roots[i] != "" && index(tolower(path), roots[i] "/") == 1) { rel = substr(path, length(roots[i]) + 2); break }
      if (rel == "" && match(path, /\/src\/(main|test)\//)) {      # outside every known root: keep module/src/...
        head = substr(path, 1, RSTART - 1); sub(/^.*\//, "", head); rel = head substr(path, RSTART)
      }
      if (rel == "") rel = path
      line = rel rest
      if (rest ~ /^\.java:(\[)?[0-9]+/ && !(line in seen)) {
        mod = rel; if (!sub(/\/src\/.*$/, "", mod)) mod = "(root)"
        if (!(mod in count)) order[++nmod] = mod
        count[mod]++
      }
    }
    if (!(line in seen)) { seen[line] = 1; lines[++n] = line }
  }
  END {
    s = ""; for (i = 1; i <= nmod; i++) s = s (i > 1 ? ", " : "") order[i] " " count[order[i]]
    print s; print total + 0
    for (i = 1; i <= n; i++) print lines[i]
  }')
PER_MODULE="${PARSED%%$'\n'*}"; REST="${PARSED#*$'\n'}"; TOTAL="${REST%%$'\n'*}"; ERRORS="${REST#*$'\n'}"
[ "$ERRORS" = "$REST" ] && ERRORS=""

echo "COMPILE FAILED${MODULE:+ ($MODULE)} [$BUILD]$FLAGS_NOTE - distinct errors (max $MAX):"
[ -n "$PER_MODULE" ] && echo "--- errors per module: $PER_MODULE"
[ -n "$ERRORS" ] && printf '%s\n' "$ERRORS" | sort -u | head -n "$MAX"
[ "$TOTAL" -gt 0 ] && echo "--- total error lines: $TOTAL (showing up to $MAX distinct)"
# Non-compiler failures (plugin, dependency resolution)
CAUSE=$(printf '%s\n' "$OUT" | grep -E 'Could not resolve|Could not find|No cached version|Failed to execute goal|Non-resolvable|BUILD FAILURE|FAILURE: Build failed|FAILURE: Build completed|What went wrong' -A1 | grep -vE '^--$|^(\[ERROR\])?[[:space:]]*$' | sort -u | head -n 12)
if [ -n "$CAUSE" ]; then
  printf '%s\n' "$CAUSE"
  case "$CAUSE" in
    *"No cached version"*|*"offline mode"*)
      echo "--- not in the offline cache. One online build fetches it, and the user starts it: $(online_cmd "${ONLINE_HINT:-scripts/compile-errors.sh${MODULE:+ $MODULE}}")";;
    *"was not found in any of the following sources"*|*"Could not resolve plugin artifact"*)
      # a plugin version: offline, Gradle does not say that the cache is the reason
      [ -n "$OFFLINE" ] && echo "--- this build ran offline. If that plugin version exists, one online build fetches it, and the user starts it: $(online_cmd "${ONLINE_HINT:-scripts/compile-errors.sh${MODULE:+ $MODULE}}")";;
  esac
elif [ -z "$ERRORS" ]; then
  # neither a compiler error nor a known build failure: the build did not get as far as compiling
  echo "--- the build ended with exit status $STATUS before it compiled anything. Its first lines:"
  printf '%s\n' "$OUT" | grep -v '^[[:space:]]*$' | head -n 6 | cut -c1-300
  ADVICE=$(crlf_advice "$OUT") && echo "--- $ADVICE"
fi
exit $STATUS
