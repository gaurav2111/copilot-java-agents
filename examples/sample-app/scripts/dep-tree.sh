#!/usr/bin/env bash
# Dump the full runtime dependency tree of every module into ONE file for scripts/CveTriage.java.
# Usage: scripts/dep-tree.sh [outfile] [--module <project>]
#   Gradle default: build/deptree.txt     Maven default: target/deptree.txt
#   --module limits the dump to one project (when a scanner report covers a single module's artifact).
# The agent never reads this file; CveTriage.java does.
# Gradle: ONE invocation for all projects (scripts/deps-init.gradle), whatever the number of modules.
# Output: one DEPTREE line. Two words on it say that the tree is not whole, and then no row of the triage is proof:
#   INCOMPLETE  the build stopped (exit status not 0) or wrote nothing; the cause follows in indented lines, taken
#               from the output of this very build (kept in <build dir>/deptree.log)
#   UNRESOLVED  the tree holds entries the build cannot get (Gradle writes FAILED, Maven warns about the POM); what they
#               would bring in is missing
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
OUT="$BUILD_DIR/deptree.txt"; ONLY=""
while [ $# -gt 0 ]; do case "$1" in --module) ONLY="$2"; shift 2;; *) OUT="$1"; shift;; esac; done
mkdir -p "$(dirname "$OUT")" "$BUILD_DIR"; : > "$OUT"
LOG="$BUILD_DIR/deptree.log"      # what the build tool wrote; read only when the build failed, and only its cause lines
ARGS_LINE="${ONLY:+ --module $ONLY}"

STATUS=0
if [ "$BUILD" = gradle ]; then
  CONF="${GRADLE_CONFIGURATION:-runtimeClasspath}"
  # Each project writes its own file; the files are joined in project-path order afterwards.
  PARTS="$BUILD_DIR/agent-deptree"; rm -rf "$PARTS"
  TASK="agentDepTree"; [ -n "$ONLY" ] && TASK="$(gradle_path "$ONLY"):agentDepTree"
  # shellcheck disable=SC2086
  $BW -q $OFFLINE --console=plain --continue -I "$(dirname "$0")/deps-init.gradle" "$TASK" \
    "-Pagent.conf=$CONF" "-Pagent.deps.dir=$PARTS" >"$LOG" 2>&1
  STATUS=$?
  cat "$PARTS"/*.txt > "$OUT" 2>/dev/null
else
  # without -q: the warning about a POM that cannot be read is the only sign that a part of the tree is missing
  # shellcheck disable=SC2086
  $BW -B $OFFLINE ${ONLY:+-pl "$ONLY"} dependency:tree -DoutputType=text -DoutputFile="$PWD/$OUT" -DappendOutput=true >"$LOG" 2>&1
  STATUS=$?
fi
LINES=$(wc -l < "$OUT" | tr -d ' ')
# An empty or partial tree must not be read as "the artifact is not there": say so on the line callers print.
NOTE=""; CAUSE=""
if [ "$STATUS" -ne 0 ] || [ "$LINES" -eq 0 ]; then
  # The reason is in the output of THIS build. A compile of the same project may well succeed: it runs other tasks and
  # reads other classpaths.
  CAUSE=$(build_cause < "$LOG")
  ADVICE=$(crlf_advice "$(head -n 40 "$LOG" 2>/dev/null)") && CAUSE="${CAUSE:+$CAUSE
}$ADVICE"
  NOTE=" INCOMPLETE (build exit $STATUS; the cause is under this line)"
  [ -z "$CAUSE" ] && NOTE=" INCOMPLETE (build exit $STATUS; the build printed nothing)"
  echo "# INCOMPLETE: build exit $STATUS" >> "$OUT"      # scripts/CveTriage.java reads the file, not the line below
fi
# A version the build asks for and cannot get stands in the tree with the word FAILED: it is not a resolved version,
# and Gradle lists nothing below such an entry. "g:a:<asked> -> <selected> FAILED": what the build cannot get is the
# selected version. The same entry can stand on several lines and in several projects; it counts once.
if [ "$BUILD" = gradle ]; then
  LOST=$(grep ' FAILED[[:space:]]*$' "$OUT" 2>/dev/null | sed -E 's/^[| +\\-]*//; s/ FAILED[[:space:]]*$//; s/ \([*cn]\)$//' |
         awk '{ c = $0; i = index(c, " -> "); if (i) { v = substr(c, i + 4); split(c, p, ":"); c = (v ~ /:/) ? v : p[1] ":" p[2] ":" v } if (!seen[c]++) print c }')
else
  LOST=$(maven_nopom < "$LOG")
  [ -n "$LOST" ] && printf '%s\n' "$LOST" | sed 's/^/# UNRESOLVED: /' >> "$OUT"      # for scripts/CveTriage.java, as above
fi
BAD=0; [ -n "$LOST" ] && BAD=$(printf '%s\n' "$LOST" | wc -l | tr -d ' ')
if [ "$BAD" -gt 0 ]; then
  WHICH=$(printf '%s\n' "$LOST" | head -n 3 | tr '\n' ',' | sed 's/,$//; s/,/, /g')
  E=entries; [ "$BAD" -eq 1 ] && E=entry
  NOTE="$NOTE UNRESOLVED ($BAD $E the build cannot get: $WHICH$([ "$BAD" -gt 3 ] && echo ', ...'); not in the offline cache, or not in the repository)"
fi
echo "DEPTREE [$BUILD]${ONLY:+ (module $ONLY only)}$NOTE -> $OUT ($LINES lines). Next: java scripts/CveTriage.java <findings.csv> $OUT"
[ -n "$CAUSE" ] && printf '%s\n' "$CAUSE" | sed 's/^/  /'
# One online run fetches what is only missing from the offline cache. The user starts it; a caller that has its own
# online command (scripts/cve-flow.sh, scripts/checkpoint.sh) names that one instead and sets DEPTREE_QUIET.
case "$CAUSE" in *"No cached version"*|*"offline mode"*|*"Could not resolve"*|*"Could not find"*|*"was not found in any"*) BAD=$((BAD + 1));; esac
if [ "$BAD" -gt 0 ] && [ -z "${DEPTREE_QUIET:-}" ] && [ -n "${BUILD_OFFLINE-unset}" ]; then
  echo "  if a version is only missing from the offline cache, one online run fetches it, and the user starts it: $(online_cmd "scripts/dep-tree.sh$ARGS_LINE")"
fi
exit 0
