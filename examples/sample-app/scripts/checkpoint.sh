#!/usr/bin/env bash
# Everything a COMMIT POINT has to verify, in ONE call. It runs the pack's own scripts, prints one line per check and
# edits no file: the lines go into plan.md in the edit that closes the step.
# Usage: scripts/checkpoint.sh <module|.> [--tests <pattern>] [--no-tests] [--coverage <Class>] [--lint]
#                              [--dep <group:artifact>[:<version>]]... [--audit] [--matrix <Class>]
#   scripts/checkpoint.sh order-service                                  # compile + the module's tests
#   scripts/checkpoint.sh order-service --tests OrderServiceTest --matrix OrderService
#   scripts/checkpoint.sh order-service --tests PricingEngineTest --coverage PricingEngine
#   scripts/checkpoint.sh order-service --lint --audit                   # log work
#   scripts/checkpoint.sh . --no-tests --dep org.yaml:snakeyaml:2.2      # "." = the whole build; fails on any other version
# Checks, in this order, and the command behind each:
#   compile   scripts/compile-errors.sh [module]
#   tests     scripts/test-summary.sh <module> [pattern]; with "." once per module that has src/test
#             (with a pattern: per module that holds a test class of that name).
#             Not run after a failed compile: the old test reports would be read as if they were new.
#   coverage  java scripts/CoverageGaps.java <report of this run> --class <Class>: line coverage of the class by the
#             tests that ran in this call (the JaCoCo report is written in the same build-tool invocation). Informative.
#   lint      scripts/log-lint.sh <the Java files that git reports as changed or new>; outside git: the module tree
#   dep       scripts/dep-path.sh <group:artifact> [module]: the resolved version per module. With :<version> the check
#             fails when a module resolves any other version; without it the line is informative.
#   audit     java scripts/LogAudit.java <module|.> --summary     (the three count lines; informative)
#   matrix    java scripts/TestMatrix.java <module> <Class>       (the summary line and the rows with missing cases)
#   changed, diff   the changed files (12 at most, the rest counted; the task's own files under .agent-work/ only
#             counted) and the last line of git diff --stat; "n/a" outside git
# Output: "CHECK <name>: <result>" per check, indented detail lines under a failed one, then "CHECKPOINT: PASS" or
# "CHECKPOINT: FAIL (<names>)". Exit status 0 or 1.
set -u
# The script may be started from any directory, also with a Windows path (backslashes) from PowerShell.
self="${0//\\//}"; d="${self%/*}"; [ "$d" = "$self" ] && d=.
cd "$d/.." || { echo "CHECKPOINT: FAIL (cannot reach the repository root)"; exit 1; }

usage() {
  echo "usage: scripts/checkpoint.sh <module|.> [--tests <pattern>] [--no-tests] [--coverage <Class>] [--lint] [--dep <group:artifact>[:<version>]]... [--audit] [--matrix <Class>]" >&2
  [ -n "${1:-}" ] && echo "$1" >&2
  echo "CHECKPOINT: FAIL (usage)"; exit 1
}

MODULE=""; TESTS=""; NOTESTS=0; LINT=0; AUDIT=0; MATRIX=""; COVER=""; DEPS=(); NDEPS=0
while [ $# -gt 0 ]; do
  case "$1" in
    --tests)    [ $# -ge 2 ] || usage "--tests needs a pattern"; TESTS="$2"; shift;;
    --tests=*)  TESTS="${1#--tests=}";;
    --no-tests) NOTESTS=1;;
    --coverage) [ $# -ge 2 ] || usage "--coverage needs a class name"; COVER="$2"; shift;;
    --coverage=*) COVER="${1#--coverage=}";;
    --lint)     LINT=1;;
    --dep)      [ $# -ge 2 ] || usage "--dep needs group:artifact or group:artifact:version"; DEPS[$NDEPS]="$2"; NDEPS=$((NDEPS + 1)); shift;;
    --dep=*)    DEPS[$NDEPS]="${1#--dep=}"; NDEPS=$((NDEPS + 1));;
    --audit)    AUDIT=1;;
    --matrix)   [ $# -ge 2 ] || usage "--matrix needs a class name"; MATRIX="$2"; shift;;
    --matrix=*) MATRIX="${1#--matrix=}";;
    -h|--help)  usage;;
    -*)         usage "unknown option: $1";;
    *)          [ -z "$MODULE" ] || usage "one module only (or . for the whole build)"; MODULE="$1";;
  esac
  shift
done
[ -n "$MODULE" ] || usage "the first argument is the module, or . for the whole build"
# ":services:order", "services\order" and "./services/order/" all name the directory services/order.
MDIR="${MODULE//\\//}"; MDIR="${MDIR#./}"; MDIR="${MDIR#:}"; MDIR="${MDIR%/}"; MDIR="${MDIR//://}"
[ -z "$MDIR" ] && MDIR="."
[ "$MDIR" = all ] && [ ! -d all ] && MDIR="."               # some prompts say "all" for the whole build
WHOLE=0; [ "$MDIR" = "." ] && WHOLE=1
MARG=""; [ $WHOLE -eq 0 ] && MARG="$MDIR"

FAILED=""
fail() { FAILED="${FAILED:+$FAILED, }$1"; }
# Indented detail lines under a CHECK line: at most $2 lines of $1; with $3, only lines that contain it ("^text": that start with it).
detail() {
  local n=0 l
  while IFS= read -r l; do
    l="${l%$'\r'}"; [ -n "$l" ] || continue
    case "$l" in "--- failing tests"*) continue;; esac          # a heading of test-summary.sh, not a finding
    case "${3:-}" in
      "") ;;
      ^*) case "$l" in "${3#^}"*) ;; *) continue;; esac;;
      *)  case "$l" in *"$3"*) ;; *) continue;; esac;;
    esac
    n=$((n + 1)); [ $n -le "$2" ] && printf '  %s\n' "${l:0:300}"
  done <<EOF
$1
EOF
  [ $n -gt "$2" ] && echo "  ... $((n - $2)) more lines"
  return 0
}

# ---------- git state first (read-only), printed last ----------
IN_GIT=0; TRACKED=""; UNTRACKED=""; STAT=""; NAMESTAT=""
if UNTRACKED=$(git ls-files --others --exclude-standard 2>/dev/null); then
  IN_GIT=1
  TRACKED=$(git diff --name-only --relative HEAD 2>/dev/null) || TRACKED=$(git diff --name-only --relative 2>/dev/null)   # no commit yet: against the index
  STAT=$(git diff --stat --relative HEAD 2>/dev/null) || STAT=$(git diff --stat --relative 2>/dev/null)
  NAMESTAT=$(git diff --name-status --relative HEAD 2>/dev/null) || NAMESTAT=$(git diff --name-status --relative 2>/dev/null)
fi
NT=0; NU=0; JAVA_FILES=(); NJ=0
if [ $IN_GIT -eq 1 ]; then
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    NT=$((NT + 1)); case "$f" in *.java) [ -f "$f" ] && { JAVA_FILES[$NJ]="$f"; NJ=$((NJ + 1)); };; esac
  done <<EOF
$TRACKED
EOF
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    NU=$((NU + 1)); case "$f" in *.java) JAVA_FILES[$NJ]="$f"; NJ=$((NJ + 1));; esac
  done <<EOF
$UNTRACKED
EOF
fi

# ---------- compile ----------
OUT=$(bash scripts/compile-errors.sh ${MARG:+"$MARG"} 2>&1); RC=$?
FIRST="${OUT%%$'\n'*}"
COMPILED=1
if [ $RC -eq 0 ]; then echo "CHECK compile: ${FIRST:-ok}"
else
  COMPILED=0; fail compile
  echo "CHECK compile: ${FIRST:-no output (exit $RC)}"
  case "$OUT" in *$'\n'*) detail "${OUT#*$'\n'}" 20;; esac
fi

# ---------- tests ----------
TOTALS_RE='total=([0-9]+) failures=([0-9]+) errors=([0-9]+) skipped=([0-9]+)'
# --coverage: the test run also writes the JaCoCo report and names it ("COVERAGE REPORT: <file>"), so that a report
# of this run is never mixed up with an older one.
COVRUN=0; COVREPS=(); NCR=0
if [ -n "$COVER" ] && [ $NOTESTS -eq 0 ] && [ $COMPILED -eq 1 ]; then COVRUN=1; export AGENT_TEST_COVERAGE=1; fi
cov_reports() {
  local l
  while IFS= read -r l; do
    case "$l" in "COVERAGE REPORT: "*) COVREPS[$NCR]="${l#COVERAGE REPORT: }"; COVREPS[$NCR]="${COVREPS[$NCR]%$'\r'}"; NCR=$((NCR + 1));; esac
  done <<EOF
$1
EOF
}
if [ $NOTESTS -eq 1 ]; then echo "CHECK tests: not run (--no-tests)"
elif [ $COMPILED -eq 0 ]; then echo "CHECK tests: not run (compile failed)"
elif [ $WHOLE -eq 0 ]; then
  OUT=$(bash scripts/test-summary.sh "$MARG" ${TESTS:+"$TESTS"} 2>&1); RC=$?
  cov_reports "$OUT"
  FIRST="${OUT%%$'\n'*}"
  BAD=$RC
  if [[ "$FIRST" =~ $TOTALS_RE ]] && [ $((BASH_REMATCH[2] + BASH_REMATCH[3])) -gt 0 ]; then BAD=1; fi
  echo "CHECK tests: ${FIRST:-no output (exit $RC)}"
  if [ "$BAD" -ne 0 ]; then
    fail tests
    case "$OUT" in *$'\n'*) detail "${OUT#*$'\n'}" 15 "#";; esac
  fi
else
  # The whole build: every module that has test sources, one call each, summed into one line.
  # shellcheck disable=SC1091
  source scripts/lib.sh; detect_build_tool
  MODS=""
  if [ "$BUILD" = gradle ]; then
    for p in $(gradle_projects); do m="${p#:}"; m="${m//://}"; [ -d "$m/src/test" ] && MODS="$MODS $m"; done
  elif [ -f pom.xml ]; then
    while IFS= read -r l; do
      case "$l" in *"<module>"*"</module>"*) m="${l#*<module>}"; m="${m%%</module>*}"; [ -d "$m/src/test" ] && MODS="$MODS $m";; esac
    done < pom.xml
  fi
  # the root project has tests of its own in a single-project build, and sometimes beside its subprojects
  [ -d src/test ] && case " $MODS " in *" . "*) ;; *) MODS="$MODS .";; esac
  NOMATCH=""
  if [ -n "$TESTS" ] && [ -n "$MODS" ]; then
    # With a pattern, a module without a matching test class would cost a build-tool start and end as a false
    # failure. One find over the test trees picks the modules that hold such a class. The class part of
    # "com.example.OrderServiceTest.place*" is OrderServiceTest; a pattern without one (com.example.*) keeps every module.
    CLASS=""; rest="$TESTS"
    while [ -n "$rest" ]; do
      seg="${rest%%.*}"
      case "$seg" in [[:upper:]]*|\*?*) CLASS="${seg#\*}"; CLASS="${CLASS%%#*}"; break;; esac
      [ "$seg" = "$rest" ] && break
      rest="${rest#*.}"
    done
    if [ -n "$CLASS" ]; then
      DIRS=(); n=0
      for m in $MODS; do DIRS[$n]="$m/src/test"; n=$((n + 1)); done
      FOUND=$(find "${DIRS[@]}" -type f \( -name "*$CLASS.java" -o -name "*$CLASS.kt" -o -name "*$CLASS.groovy" \) 2>/dev/null)
      KEEP=""
      for m in $MODS; do case $'\n'"$FOUND" in *$'\n'"$m/src/test/"*) KEEP="$KEEP $m";; esac; done
      [ -z "$KEEP" ] && NOMATCH="no test class named like '$TESTS' under src/test of any module"
      MODS="$KEEP"
    fi
  fi
  T=0; F=0; E=0; S=0; N=0; BADMODS=""; BADOUT=""
  for m in $MODS; do
    OUT=$(bash scripts/test-summary.sh "$m" ${TESTS:+"$TESTS"} 2>&1); RC=$?
    cov_reports "$OUT"
    FIRST="${OUT%%$'\n'*}"; N=$((N + 1)); BAD=$RC
    if [[ "$FIRST" =~ $TOTALS_RE ]]; then
      T=$((T + BASH_REMATCH[1])); F=$((F + BASH_REMATCH[2])); E=$((E + BASH_REMATCH[3])); S=$((S + BASH_REMATCH[4]))
      [ $((BASH_REMATCH[2] + BASH_REMATCH[3])) -gt 0 ] && BAD=1
    fi
    [ "$BAD" -ne 0 ] && { BADMODS="$BADMODS $m"; BADOUT="$BADOUT$OUT"$'\n'; }
  done
  if [ -n "$NOMATCH" ]; then fail tests; echo "CHECK tests: not run: $NOMATCH"
  elif [ $N -eq 0 ]; then echo "CHECK tests: no module with src/test found"
  else
    echo "CHECK tests:${TESTS:+ [$TESTS]} modules=$N total=$T failures=$F errors=$E skipped=$S${BADMODS:+; failing:$BADMODS}"
    [ -n "$BADMODS" ] && { fail tests; detail "$BADOUT" 20; }
  fi
fi

# ---------- coverage of one class ----------
if [ -n "$COVER" ]; then
  if [ $COVRUN -eq 0 ]; then echo "CHECK coverage $COVER: not run (no test run in this call)"
  elif [ $NCR -eq 0 ]; then
    echo "CHECK coverage $COVER: no JaCoCo XML report in this run (no jacocoTestReport task, its XML report is off, or no test ran)"
  else
    # JaCoCo lists every class of the module, covered or not: <class name="com/example/order/OrderService" ...>
    HIT=$(grep -l -E "<class name=\"([^\"]*/)?$COVER\"" "${COVREPS[@]}" 2>/dev/null | head -n 1)
    if [ -z "$HIT" ]; then echo "CHECK coverage $COVER: no class of that name in the report of this run"
    else
      OUT=$(java scripts/CoverageGaps.java "$HIT" --class "$COVER" 2>&1)
      # the class itself when the report has it; its nested classes only when it has not
      ROWS=$(printf '%s\n' "$OUT" | awk -F' [|] ' -v want="$COVER" '
        { sub(/\r$/, "") }
        NR > 1 && NF >= 5 {
          row = $2 " line " $3 ", missed lines " $4 ", missed branches " $5
          k = split($2, part, "."); if (part[k] == want) exact = exact (exact == "" ? "" : "; ") row
          all = all (all == "" ? "" : "; ") row
        }
        END { printf "%s", (exact != "" ? exact : all) }')
      if [ -n "$ROWS" ]; then echo "CHECK coverage $COVER: $ROWS (by the tests of this run${TESTS:+: $TESTS})"
      else echo "CHECK coverage $COVER: ${OUT%%$'\n'*}"; fi
    fi
  fi
fi

# ---------- lint ----------
if [ $LINT -eq 1 ]; then
  NOTE=""
  if [ $IN_GIT -eq 0 ]; then OUT=$(bash scripts/log-lint.sh "$MDIR" 2>&1); RC=$?; NOTE=" (not a git repository: all of $MDIR)"
  elif [ $NJ -eq 0 ]; then OUT="LOG LINT: no Java files to check"; RC=0
  elif [ $NJ -gt 150 ]; then OUT=$(bash scripts/log-lint.sh "$MDIR" 2>&1); RC=$?; NOTE=" ($NJ changed Java files: all of $MDIR checked)"
  else OUT=$(bash scripts/log-lint.sh "${JAVA_FILES[@]}" 2>&1); RC=$?; NOTE=" ($NJ changed Java files)"
  fi
  LAST="${OUT##*$'\n'}"
  case "$LAST" in "LOG LINT:"*) ;; *) LAST="no verdict from log-lint.sh (exit $RC)"; RC=2;; esac
  if [ $RC -ge 2 ]; then
    fail lint; echo "CHECK lint: $LAST$NOTE"; detail "$OUT" 15 "^BLOCK "
  elif [ $RC -eq 1 ]; then
    W=0; while IFS= read -r l; do case "$l" in "WARN "*) W=$((W + 1));; esac; done <<EOF
$OUT
EOF
    echo "CHECK lint: $LAST, $W WARN lines$NOTE"
  else echo "CHECK lint: $LAST$NOTE"; fi
fi

# ---------- dependencies ----------
i=0
while [ $i -lt $NDEPS ]; do
  GA="${DEPS[$i]}"; i=$((i + 1))
  # group:artifact:version -> the version every module must resolve
  WANT=""; case "$GA" in *:*:*) WANT="${GA##*:}"; GA="${GA%:*}";; esac
  OUT=$(bash scripts/dep-path.sh "$GA" ${MARG:+"$MARG"} 2>&1)
  RES=$(printf '%s\n' "$OUT" | awk -v want="$WANT" '
    function add(m, v,   k) { k = m SUBSEP v; if (k in seen) return; seen[k] = 1; if (!(v in cnt)) order[++nv] = v; cnt[v]++; mods[v] = mods[v] (mods[v] == "" ? "" : " ") m }
    { sub(/\r$/, "") }
    /^MODULE / { mod = $2; got = 0; next }
    /^  RESOLVED / && !got { n = split($2, p, ":"); add(mod, p[3]); got = 1; next }
    /^  (DIRECT|TRANSITIVE) / && !got { n = split($NF, p, ":"); add(mod, (n >= 5) ? p[n - 1] : p[n]); got = 1; next }
    /^NO REPORT:/ { norep = 1 }
    /^NOT FOUND:/ { notfound = $0; sub(/^NOT FOUND: /, "", notfound) }
    /^--- / { marker = 1 }
    END {
      if (norep) { print "FAIL the dependency report did not run; scripts/compile-errors.sh shows why"; exit }
      if (!nv) {
        if (notfound != "") print "OK not found: " notfound
        else if (marker) print "OK not on the classpath that was checked"
        else print "FAIL no output from scripts/dep-path.sh"
        exit
      }
      s = ""
      for (i = 1; i <= nv; i++) { v = order[i]; s = s (i > 1 ? "; " : "") v " in " (cnt[v] <= 4 ? mods[v] : cnt[v] " modules") }
      if (want != "" && (nv > 1 || order[1] != want)) print "FAIL expected " want " everywhere, resolved " s
      else print "OK resolved " s
    }')
  case "$RES" in
    "OK "*) echo "CHECK dep $GA: ${RES#OK }";;
    *)      fail "dep $GA"; echo "CHECK dep $GA: ${RES#FAIL }";;
  esac
done

# ---------- log audit ----------
if [ $AUDIT -eq 1 ]; then
  # --summary prints the three count lines only; an older LogAudit prints its full report, whose first three lines are the same.
  if grep -q -e '--summary' scripts/LogAudit.java 2>/dev/null; then OUT=$(java scripts/LogAudit.java "$MDIR" --summary 2>&1)
  else OUT=$(java scripts/LogAudit.java "$MDIR" 2>&1); fi
  L1=""; L2=""; L3=""
  { IFS= read -r L1; IFS= read -r L2; IFS= read -r L3; } <<EOF
$OUT
EOF
  case "$L1" in
    "LOG AUDIT"*) echo "CHECK audit: ${L1%$'\r'}${L2:+ | ${L2%$'\r'}}${L3:+ | ${L3%$'\r'}}";;
    *) fail audit; echo "CHECK audit: ${L1:-no output from LogAudit.java}";;
  esac
fi

# ---------- test matrix ----------
if [ -n "$MATRIX" ]; then
  OUT=$(java scripts/TestMatrix.java "$MDIR" "$MATRIX" 2>&1); RC=$?
  FIRST="${OUT%%$'\n'*}"; FIRST="${FIRST%$'\r'}"
  case "$FIRST" in
    "TEST MATRIX"*"classes="*)
      echo "CHECK matrix: $FIRST"
      if [ $RC -ne 0 ]; then fail matrix; else detail "$OUT" 15 "missing: "; fi;;
    *) fail matrix; echo "CHECK matrix: ${FIRST:-no output from TestMatrix.java}";;
  esac
fi

# ---------- git ----------
if [ $IN_GIT -eq 1 ]; then
  echo "CHECK changed: $((NT + NU)) files ($NT tracked, $NU new)"
  # The files themselves, so that a change outside the task shows at the commit point: "M path", "D path", "? path" (new).
  SHOWN=0; WORKFILES=0; MORE=0
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    st="${l%%$'\t'*}"; f="${l##*$'\t'}"
    case "$f" in .agent-work/*) WORKFILES=$((WORKFILES + 1)); continue;; esac
    if [ $SHOWN -lt 12 ]; then echo "  ${st:0:1} $f"; SHOWN=$((SHOWN + 1)); else MORE=$((MORE + 1)); fi
  done <<EOF
$NAMESTAT
$(while IFS= read -r f; do [ -n "$f" ] && printf '?\t%s\n' "$f"; done <<EOF2
$UNTRACKED
EOF2
)
EOF
  [ $MORE -gt 0 ] && echo "  ... $MORE more files"
  [ $WORKFILES -gt 0 ] && echo "  ($WORKFILES of them under .agent-work/, the files of the task)"
  LAST="${STAT##*$'\n'}"; LAST="${LAST# }"
  echo "CHECK diff: ${LAST:-no change in tracked files}"
else
  echo "CHECK changed: n/a"
  echo "CHECK diff: n/a"
fi

if [ -z "$FAILED" ]; then echo "CHECKPOINT: PASS"; exit 0; fi
echo "CHECKPOINT: FAIL ($FAILED)"; exit 1
