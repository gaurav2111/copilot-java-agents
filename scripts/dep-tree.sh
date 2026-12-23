#!/usr/bin/env bash
# Dump the full runtime dependency tree of every module into ONE file for scripts/CveTriage.java.
# Usage: scripts/dep-tree.sh [outfile] [--module <project>]
#   Gradle default: build/deptree.txt     Maven default: target/deptree.txt
#   --module limits the dump to one project (when a scanner report covers a single module's artifact).
# The agent never reads this file; CveTriage.java does.
# Gradle: ONE invocation for all projects (scripts/deps-init.gradle), whatever the number of modules.
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
OUT="$BUILD_DIR/deptree.txt"; ONLY=""
while [ $# -gt 0 ]; do case "$1" in --module) ONLY="$2"; shift 2;; *) OUT="$1"; shift;; esac; done
mkdir -p "$(dirname "$OUT")"; : > "$OUT"

STATUS=0
if [ "$BUILD" = gradle ]; then
  CONF="${GRADLE_CONFIGURATION:-runtimeClasspath}"
  # Each project writes its own file; the files are joined in project-path order afterwards.
  PARTS="$BUILD_DIR/agent-deptree"; rm -rf "$PARTS"
  TASK="agentDepTree"; [ -n "$ONLY" ] && TASK="$(gradle_path "$ONLY"):agentDepTree"
  # shellcheck disable=SC2086
  $BW -q $OFFLINE --console=plain --continue -I "$(dirname "$0")/deps-init.gradle" "$TASK" \
    "-Pagent.conf=$CONF" "-Pagent.deps.dir=$PARTS" >/dev/null 2>&1
  STATUS=$?
  cat "$PARTS"/*.txt > "$OUT" 2>/dev/null
else
  # shellcheck disable=SC2086
  $BW -q -B $OFFLINE ${ONLY:+-pl "$ONLY"} dependency:tree -DoutputType=text -DoutputFile="$PWD/$OUT" -DappendOutput=true >/dev/null 2>&1 || true
fi
LINES=$(wc -l < "$OUT" | tr -d ' ')
# An empty or partial tree must not be read as "the artifact is not there": say so on the line callers print.
NOTE=""; { [ "$STATUS" -ne 0 ] || [ "$LINES" -eq 0 ]; } && NOTE=" INCOMPLETE (build exit $STATUS; run scripts/compile-errors.sh for the cause)"
echo "DEPTREE [$BUILD]${ONLY:+ (module $ONLY only)}$NOTE -> $OUT ($LINES lines). Next: java scripts/CveTriage.java <findings.csv> $OUT"
