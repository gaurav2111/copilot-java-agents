#!/usr/bin/env bash
# Run an OpenRewrite recipe WITHOUT modifying the build. Dry run by default; pass --apply to write changes.
# ALWAYS run from the repository root: the plugin parses the whole build and runs recipes once over all modules.
# Scope with preconditions in rewrite.yml, or revert out-of-scope modules afterwards with `git checkout -- <module>`.
#
# Usage: scripts/rewrite.sh <recipe> [recipeArtifact[,artifact2]] [--apply] [--module <dir>] [-- extra build args]
#   --module <dir>   keep only the changes under that directory (one module of a multi-module build). The recipe still
#                    parses the whole build; with --apply the filtered patch is applied to the working tree, nothing
#                    outside the module is touched, no revert needed afterwards.
#   scripts/rewrite.sh org.openrewrite.java.migrate.UpgradeToJava21 org.openrewrite.recipe:rewrite-migrate-java
#   scripts/rewrite.sh com.example.SpringBoot3Upgrade org.openrewrite.recipe:rewrite-spring,org.openrewrite.recipe:rewrite-migrate-java --apply
#   scripts/rewrite.sh org.openrewrite.java.RemoveUnusedImports            # core recipe, no artifact needed
#
# Gradle (default): init script scripts/rewrite-init.gradle, patch at build/reports/rewrite/rewrite.patch.
# Maven: plugin invoked by coordinates, patch at <module>/target/rewrite/rewrite.patch.
#
# Output: the build log goes to <build dir>/rewrite-last.log and is printed (last 40 lines) only when the run fails.
# A successful run prints recipe validation errors and warnings from the log (10 lines at most), the log path and
# the patch summary.
# Heap (Gradle): the daemon of the project is used as it is when org.gradle.jvmargs gives it at least REWRITE_MIN_HEAP
# (default 4g). Below that, this run gets the project's own JVM arguments with only -Xmx raised to REWRITE_MIN_HEAP;
# Gradle then starts a second daemon for it, which stops after 30 idle minutes. Raise REWRITE_MIN_HEAP (for example
# 8g) when a large build runs out of memory while parsing.
# Apply after a dry run (Gradle, inside a git work tree): --apply applies the patch the dry run wrote, without parsing
# the build a second time, when nothing changed in between: same recipe, artifacts and arguments, same rewrite.yml,
# same HEAD, same working tree (tracked changes and untracked files), and `git apply --check` accepts the patch.
# Anything else runs the recipe again. REWRITE_REUSE=0 always runs it again.
# Versions: recipe artifacts stopped publishing to Maven Central / Plugin Portal in August 2026 (see README).
# Defaults below are the last public versions; override via env when your mirror proxies Code Genome.
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
RECIPE="${1:?recipe name required}"; shift
ARTIFACTS=""
if [ $# -gt 0 ] && [[ "$1" != --* ]]; then ARTIFACTS="$1"; shift; fi
GOAL="dryRun"; MODULE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) GOAL="run"; shift;;
    --module) MODULE="${2:?--module needs a directory}"; MODULE="${MODULE%/}"; [ "$MODULE" = "." ] && MODULE=""; shift 2;;   # "." = whole build
    --) shift; break;;
    *) break;;
  esac
done
[ -n "$MODULE" ] && [ ! -d "$MODULE" ] && { echo "no such module directory: $MODULE"; exit 2; }
APPLY=0; [ "$GOAL" = run ] && APPLY=1
APPLY_FILTERED=0
if [ "$GOAL" = run ] && [ -n "$MODULE" ]; then GOAL="dryRun"; APPLY_FILTERED=1; fi   # dry run, then apply only the module's part

ARTIFACT_VERSION="${REWRITE_RECIPE_VERSION:-RELEASE}"      # RELEASE / latest.release = newest your mirror can see
COORDS=""
if [ -n "$ARTIFACTS" ]; then
  IFS=',' read -ra A <<< "$ARTIFACTS"
  for a in "${A[@]}"; do
    case "$a" in *:*:*) COORDS+="$a,";; *) COORDS+="$a:$ARTIFACT_VERSION,";; esac
  done
  COORDS="${COORDS%,}"
fi
[ "$BUILD" = gradle ] && COORDS="${COORDS//:RELEASE/:latest.release}"
CONFIG="${REWRITE_CONFIG:-rewrite.yml}"
LOG="$BUILD_DIR/rewrite-last.log"; mkdir -p "$BUILD_DIR"
GRADLE_PATCH="./build/reports/rewrite/rewrite.patch"      # the init script applies the plugin to the root project only
STAMP="./build/reports/rewrite/agent-dryrun.stamp"
if [ "$BUILD" = gradle ]; then PLUGIN_VERSION="${REWRITE_PLUGIN_VERSION:-7.39.0}"   # 7.40+ need rewrite-bom 8.91 which is Code Genome only
else PLUGIN_VERSION="${REWRITE_PLUGIN_VERSION:-6.46.1}"; fi

# Everything a dry-run patch depends on. Two equal stamps mean the patch still describes what the recipe would do.
# A git command that fails makes the stamp unusable instead of making two stamps look equal.
stamp() {
  local head tree
  head=$(git rev-parse HEAD 2>/dev/null) || return 1
  tree=$( { git status --porcelain && git diff HEAD && git ls-files -z --others --exclude-standard | xargs -0 cksum; } 2>/dev/null | cksum ) || return 1
  printf '%s\n' "recipe=$RECIPE" "artifacts=$COORDS" "plugin=$PLUGIN_VERSION repo=${REWRITE_PLUGIN_REPO:-} offline=$OFFLINE" \
    "config=$CONFIG $(cksum < "$CONFIG" 2>/dev/null)" "args=$*" "head=$head" "tree=$tree"
}
# Keeps the part of patch $1 that is under the module (a unified diff is split at each "diff --git" header); prints the file to apply.
module_patch() {
  if [ -z "$MODULE" ]; then echo "$1"; return; fi
  local f="${1%.patch}-$(echo "$MODULE" | tr '/' '_').patch"
  awk -v M="$MODULE/" '/^diff --git /{keep = index($0, "diff --git a/" M) == 1} keep' "$1" > "$f"
  echo "$f"
}

echo "openrewrite $GOAL [$BUILD] recipe=$RECIPE artifacts=${COORDS:-<built-in>}${MODULE:+ module=$MODULE}"

# --- apply right after a matching dry run: use its patch, do not parse the build again
NOW_STAMP=""
if [ "$BUILD" = gradle ] && [ "${REWRITE_REUSE:-1}" != 0 ] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  NOW_STAMP=$(stamp "$@") || NOW_STAMP=""
fi
if [ "$APPLY" -eq 1 ] && [ -n "$NOW_STAMP" ] && [ -s "$GRADLE_PATCH" ] && [ -f "$STAMP" ] && [ "$NOW_STAMP" = "$(cat "$STAMP")" ]; then
  f=$(module_patch "$GRADLE_PATCH")
  if [ ! -s "$f" ]; then
    echo "--- dry-run patch reused (nothing changed since the dry run): nothing to apply under $MODULE"; exit 0
  elif git apply --check --whitespace=nowarn "$f" 2>/dev/null && git apply --whitespace=nowarn "$f"; then
    rm -f "$STAMP"
    echo "--- dry-run patch reused (recipe, artifacts, $CONFIG, HEAD and working tree are unchanged since the dry run):"
    echo "    applied ${MODULE:+to $MODULE: }$(grep -c '^diff --git' "$f") file(s) from $f; the build was not parsed again (REWRITE_REUSE=0 forces a new run)"
    exit 0
  fi
  echo "--- the dry-run patch does not apply cleanly; running the recipe again"
fi

# Remove patches and data tables from earlier runs so a "no changes" run is never misread as the previous run's result.
if [ "$BUILD" = gradle ]; then
  rm -f "$GRADLE_PATCH" "$STAMP"; rm -rf ./build/reports/rewrite/datatables
else
  find . \( -path '*/target/rewrite/rewrite.patch' \) -delete 2>/dev/null
  find . \( -path '*/target/rewrite/datatables' \) -type d -prune -exec rm -rf {} + 2>/dev/null
fi

if [ "$BUILD" = gradle ]; then
  TASK="rewriteDryRun"; [ "$GOAL" = run ] && TASK="rewriteRun"
  # --- heap: org.gradle.jvmargs as the build would get it (user home overrides the project file)
  MIN="${REWRITE_MIN_HEAP:-4g}"
  heap_mb() { # "<jvm args>" -> HEAP_MB = megabytes of the last -Xmx, empty when there is none
    local w re='^-Xmx([0-9]+)([kKmMgG]?)$'; HEAP_MB=""
    set -f      # the arguments are split into words, not expanded as file patterns
    for w in $1; do
      if [[ "$w" =~ $re ]]; then
        case "${BASH_REMATCH[2]}" in
          g|G) HEAP_MB=$((BASH_REMATCH[1] * 1024));; m|M) HEAP_MB=${BASH_REMATCH[1]};;
          k|K) HEAP_MB=$((BASH_REMATCH[1] / 1024));; *) HEAP_MB=$((BASH_REMATCH[1] / 1048576));;
        esac
      fi
    done
    set +f
  }
  PROJECT_ARGS=""; ARGS_FROM=""
  re='^[[:space:]]*org\.gradle\.jvmargs[[:space:]]*[=:][[:space:]]*(.*)$'
  for pf in gradle.properties "${GRADLE_USER_HOME:-$HOME/.gradle}/gradle.properties"; do
    [ -f "$pf" ] || continue
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      if [[ "$line" =~ $re ]]; then PROJECT_ARGS="${BASH_REMATCH[1]}"; ARGS_FROM="$pf"; fi
    done < "$pf"
  done
  heap_mb "-Xmx$MIN"; MIN_MB="${HEAP_MB:-4096}"
  heap_mb "$PROJECT_ARGS"; HAVE_MB="$HEAP_MB"
  JVM=()
  case "${GRADLE_OPTS:-}" in
    *org.gradle.jvmargs*) echo "heap: org.gradle.jvmargs is set in GRADLE_OPTS; used as it is";;
    *)
      if [ -n "$HAVE_MB" ] && [ "$HAVE_MB" -ge "$MIN_MB" ]; then
        echo "heap: ${HAVE_MB}m from $ARGS_FROM (at least REWRITE_MIN_HEAP=$MIN); the project's own Gradle daemon is used"
      else
        KEEP=""; set -f; for w in $PROJECT_ARGS; do case "$w" in -Xmx*) ;; *) KEEP="$KEEP$w ";; esac; done; set +f
        JVM=("-Dorg.gradle.jvmargs=${KEEP}-Xmx$MIN" "-Dorg.gradle.daemon.idletimeout=1800000")
        GIVES="org.gradle.jvmargs is not set"; [ -n "$ARGS_FROM" ] && GIVES="$ARGS_FROM has no -Xmx"; [ -n "$HAVE_MB" ] && GIVES="$ARGS_FROM gives ${HAVE_MB}m"
        echo "heap: -Xmx$MIN for this run ($GIVES, below REWRITE_MIN_HEAP=$MIN); a second Gradle daemon serves it and stops after 30 idle minutes"
      fi;;
  esac
  # shellcheck disable=SC2086
  $BW --console=plain $OFFLINE "$TASK" --init-script "$(dirname "$0")/rewrite-init.gradle" \
    -Drewrite.activeRecipe="$RECIPE" \
    ${COORDS:+-Drewrite.recipeArtifacts="$COORDS"} \
    -Drewrite.pluginVersion="$PLUGIN_VERSION" \
    ${REWRITE_PLUGIN_REPO:+-Drewrite.pluginRepo="$REWRITE_PLUGIN_REPO"} \
    -Drewrite.configFile="$CONFIG" \
    ${JVM[@]+"${JVM[@]}"} \
    "$@" > "$LOG" 2>&1
  STATUS=$?
  NOISE='^(Download|Progress|> Task)'
  PATCHES=""; [ -s "$GRADLE_PATCH" ] && PATCHES="$GRADLE_PATCH"
  TABLES=$(find ./build/reports/rewrite/datatables -name '*.csv' 2>/dev/null | head -n 20)
else
  export MAVEN_OPTS="${MAVEN_OPTS:--Xmx8g -XX:+UseParallelGC}"
  # shellcheck disable=SC2086
  $BW -B ${REWRITE_UPDATE:-} "org.openrewrite.maven:rewrite-maven-plugin:${PLUGIN_VERSION}:${GOAL}" \
    -Drewrite.activeRecipes="$RECIPE" \
    ${COORDS:+-Drewrite.recipeArtifactCoordinates="$COORDS"} \
    -Drewrite.exportDatatables=true \
    -Drewrite.configLocation="$CONFIG" \
    "$@" > "$LOG" 2>&1
  STATUS=$?
  NOISE='^\[INFO\] (Downloading|Downloaded|Progress)'
  PATCHES=$(find . -path '*/target/rewrite/rewrite.patch' -size +0 2>/dev/null)
  TABLES=$(find . -path '*/target/rewrite/datatables/*' -name '*.csv' 2>/dev/null | head -n 20)
fi

# One pass over the log: recipe validation errors first, then other warnings, 10 lines in all.
# The list of changed files is not a warning (the Maven plugin logs it at WARNING level): the patch summary covers it.
LOGF="$LOG" awk '
  { sub(/\r$/, "") }
  /Recipe validation error/ { if (++nv <= 10) v[nv] = $0; next }
  /Changes have been made to / { changed++; next }
  /would make changes to |Patch file available|Report available|Estimate time saved|rewrite:run|rewriteRun|--warning-mode|command_line_warnings|Deprecated Gradle features|Starting a Gradle Daemon/ { next }
  /^\[WARNING\] *$|^\[WARNING\] +[a-z]+(\.[A-Za-z0-9_]+)+/ { next }
  /(^|[^A-Za-z])(warning|Warning|WARNING|WARN)([^A-Za-z]|$)|There were problems parsing|[Uu]nable to |[Cc]ould not |[Ff]ailed to |OutOfMemory/ { if (++nw <= 10) w[nw] = $0 }
  END {
    if (nv) { print "--- RECIPE VALIDATION ERRORS (the run continued but those recipes did nothing):"; for (i = 1; i <= nv && i <= 10; i++) print "    " v[i] }
    left = 10 - (nv > 10 ? 10 : nv)
    if (nw && left > 0) { print "--- warnings in the log (" (nw < left ? nw : left) " of " nw "):"; for (i = 1; i <= nw && i <= left; i++) print "    " w[i] }
    if (changed) print "--- files changed by the run: " changed " (git diff --stat lists them)"
    print "--- log: " ENVIRON["LOGF"] " (" NR " lines" (nv > 10 || nw > left ? "; more validation errors or warnings are in it" : "") ")"
  }' "$LOG"
if [ "$STATUS" -ne 0 ]; then
  echo "--- last lines of the log:"
  grep -vE "$NOISE" "$LOG" | tail -n 40
  ADVICE=$(crlf_advice "$(head -n 40 "$LOG")") && echo "--- $ADVICE"
  echo "--- OPENREWRITE BUILD FAILED (exit $STATUS). Nothing was evaluated. Usual causes: plugin/recipe artifact not"
  echo "    resolvable offline (ask the user to run it once online: bash -c 'BUILD_OFFLINE= scripts/rewrite.sh ...'), mirror missing org.openrewrite, or an"
  echo "    unresolvable project dependency. Fix resolution first; do not interpret an empty patch as 'no changes'."
  exit "$STATUS"
fi
if [ "$GOAL" = "dryRun" ]; then
  echo "--- patch summary (read this, not the whole patch):"
  [ -z "$PATCHES" ] && echo "no changes proposed"
  for p in $PATCHES; do
    files=$(grep -c '^diff --git' "$p"); add=$(grep -c '^+[^+]' "$p"); del=$(grep -c '^-[^-]' "$p")
    echo "$p  files=$files +$add -$del"
    grep '^diff --git' "$p" | sed 's#^diff --git a/##; s# b/.*##' | awk -F/ '{print ($0 ~ /\//) ? $1 : "(root)"}' | sort | uniq -c | sort -rn | head -n 15
    echo "  (per top-level module; list files with: grep '^diff --git' $p)"
    grep -q 'Unable to download POM\|Failed to parse or resolve\|~~(' "$p" && echo "  WARNING: unresolved types/POMs in patch markers; recipe matches may be incomplete"
    if [ -n "$MODULE" ]; then
      inside=$(grep -c "^diff --git a/$MODULE/" "$p"); echo "  in module $MODULE: $inside file(s); outside (ignored): $((files - inside))"
    fi
  done
  if [ "$APPLY_FILTERED" -eq 1 ]; then
    applied=0
    for p in $PATCHES; do
      f=$(module_patch "$p")
      [ -s "$f" ] || continue
      if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then git apply --whitespace=nowarn "$f"; else patch -p1 -s < "$f"; fi \
        && { echo "--- applied to $MODULE: $(grep -c '^diff --git' "$f") file(s) from $f"; applied=1; } \
        || { echo "--- APPLY FAILED for $f (working tree may be partially changed; inspect it)"; exit 1; }
    done
    [ "$applied" -eq 0 ] && echo "--- nothing to apply under $MODULE"
  elif [ -n "$NOW_STAMP" ] && [ -n "$PATCHES" ]; then
    # a later --apply may use this patch as long as the stamp still matches
    printf '%s\n' "$NOW_STAMP" > "$STAMP"
  fi
fi
echo "--- data tables (CSV) if any:"; echo "${TABLES:-none}"
exit "$STATUS"
