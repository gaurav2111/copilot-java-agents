#!/usr/bin/env bash
# Show how a dependency reaches the build: direct or transitive, via which path, in which modules, resolved version.
# Usage: scripts/dep-path.sh <groupId>:<artifactId> [module]
#   scripts/dep-path.sh org.yaml:snakeyaml
#   scripts/dep-path.sh com.fasterxml.jackson.core:jackson-databind order-service
# Compact output so an agent can decide: bump direct / bump BOM or platform / constraint or dependencyManagement / exclusion.
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
GA="${1:?groupId:artifactId required}"; MODULE="${2:-}"
G="${GA%%:*}"; A="${GA#*:}"

if [ "$BUILD" = gradle ]; then
  CONF="${GRADLE_CONFIGURATION:-runtimeClasspath}"
  TASK="agentDepInsight"; [ -n "$MODULE" ] && TASK="$(gradle_path "$MODULE"):agentDepInsight"
  # ONE invocation for all projects (scripts/deps-init.gradle). Each project's report follows an "AGENT-PROJECT <path>"
  # line. dependencyInsight prints the resolved version, the selection reason and every path to the artifact.
  # shellcheck disable=SC2086
  RAW=$($BW -q $OFFLINE --console=plain --continue -I "$(dirname "$0")/deps-init.gradle" "$TASK" \
        "-Pagent.conf=$CONF" "-Pagent.dep=$A" 2>/dev/null)
  STATUS=$?
  # dependencyInsight prints the REVERSE path: the artifact first, then who requested it, up to the project.
  # So: RESOLVED = the version actually on the classpath; REQUESTED BY = the chain back to a direct dependency.
  # The last output line is "@@META|<selection reasons>|<resolved version>|<first project with a hit>|<versions per
  # project when they differ>|<number of projects reported>".
  PARSED=$(printf '%s\n' "$RAW" | awk -v ga="$G:$A" -v conf="$CONF" '
    function reason(p,   t) { if (match(low, p)) { t = substr($0, RSTART, RLENGTH); if (!(t in rs)) { rs[t] = 1; rl[++nr] = t } } }
    function flush(   i) {
      if (n > 0) {
        print "MODULE " proj " (" conf ")"
        for (i = 1; i <= n && i <= 20; i++) print buf[i]
        print "  (last REQUESTED BY line = the direct dependency to bump or constrain)"
        if (first == "") first = proj
        if (ver != "") { if (!(ver in byver)) order[++nv] = ver; byver[ver] = byver[ver] (byver[ver] == "" ? "" : ", ") proj }
      }
      n = 0; ver = ""; split("", seen); split("", seen2); split("", seen3)
    }
    { sub(/\r$/, "") }
    /^AGENT-PROJECT / { flush(); proj = substr($0, 15); ran++; next }
    proj == "" || /No dependencies matching/ { next }
    {
      isga = ($0 ~ "^" ga)
      if (!(isga || /^[ \t]*[\\+]--- / || /Selection reasons|  - |constraint|conflict resolution|By ancestor|Forced/)) next
      low = tolower($0)
      reason("by ancestor"); reason("by constraint"); reason("conflict resolution"); reason("forced"); reason("selected by rule")
      if (isga) {
        if (ver == "" && match($0, "^" ga ":[A-Za-z0-9.+-]+")) { ver = substr($0, RSTART, RLENGTH); sub(/^.*:/, "", ver) }
        v = $0; sub(/ \(.*\)$/, "", v); if (!seen[v]++) buf[++n] = "  RESOLVED      " $0
        next
      }
      if (/--- /) { line = $0; gsub(/^[ |\\+-]+/, "", line); gsub(/ \(\*\)$/, "", line); if (!seen2[line]++) buf[++n] = "  REQUESTED BY  " line; next }
      if (!seen3[$0]++) buf[++n] = "  " $0
    }
    END {
      flush()
      # distinct reasons as Gradle wrote them, in a stable order
      for (i = 2; i <= nr; i++) { x = rl[i]; for (j = i - 1; j >= 1 && tolower(rl[j]) > tolower(x); j--) rl[j + 1] = rl[j]; rl[j + 1] = x }
      reasons = ""; for (i = 1; i <= nr; i++) reasons = reasons rl[i] " "
      differ = ""
      if (nv > 1) for (i = 1; i <= nv; i++) differ = differ (i > 1 ? "; " : "") order[i] " (" byver[order[i]] ")"
      print "@@META|" reasons "|" (nv > 0 ? order[1] : "") "|" first "|" differ "|" ran
    }')
  META="${PARSED##*@@META|}"; BODY="${PARSED%@@META|*}"
  printf '%s' "$BODY"
  IFS='|' read -r REASONS RES HITP DIFFER RAN <<< "$META"
  # A report that did not run and an artifact that is absent are different facts: never print nothing for both.
  if [ "${RAN:-0}" -eq 0 ]; then echo "NO REPORT: the dependency report did not run (build exit $STATUS). Run scripts/compile-errors.sh${MODULE:+ $MODULE} for the cause; this does not say the artifact is absent."
  elif [ -z "$HITP" ]; then echo "NOT FOUND: $GA is not on $CONF of ${MODULE:-any project} ($RAN project(s) checked)"; fi
  [ -z "$HITP" ] && [ -n "$MODULE" ] && HITP="$(gradle_path "$MODULE")"

  # One walk of the tree for every build file; build output, VCS and tool directories are not entered.
  BF=(); CF=()      # BF: build and settings scripts. CF: build scripts and version catalogs.
  while IFS= read -r f; do
    case "$f" in
      "") ;;
      */settings.gradle|*/settings.gradle.kts) BF+=("$f");;
      *.toml) CF+=("$f");;
      *) BF+=("$f"); CF+=("$f");;
    esac
  done <<< "$(find . \( -name build -o -name .gradle -o -name .git -o -name node_modules \) -prune -o -type f \
               \( -name 'build.gradle' -o -name 'build.gradle.kts' -o -name 'settings.gradle' -o -name 'settings.gradle.kts' -o -name 'libs.versions.toml' \) -print 2>/dev/null | sort)"
  echo "--- Version catalog / constraints mentioning $A:"
  [ ${#CF[@]} -gt 0 ] && grep -HnE "$A" "${CF[@]}" 2>/dev/null | head -n 8
  # --- MANAGED BY: which mechanism decided the version (a BOM never appears in the requested-by tree) ---
  echo "--- MANAGED BY:"
  BOMS=""; DM_PLUGIN=""; BOOT_VER=""
  if [ ${#BF[@]} -gt 0 ]; then
    BOMS=$(grep -hoE "mavenBom[ (]+['\"][^'\"]+['\"]|platform\(['\"][^'\"]+['\"]\)|enforcedPlatform\(['\"][^'\"]+['\"]\)" "${BF[@]}" 2>/dev/null | grep -oE "[A-Za-z0-9_.-]+:[A-Za-z0-9_.-]+:[A-Za-z0-9_.+-]+" | sort -u)
    DM_PLUGIN=$(grep -lE "io\.spring\.dependency-management|spring\.dependency\.management" "${BF[@]}" gradle/libs.versions.toml 2>/dev/null | head -1)
    BOOT_VER=$(grep -hoE "org\.springframework\.boot['\"]?\)?[^0-9]*version[ (=]*['\"]?[0-9]+\.[0-9]+\.[0-9]+" "${BF[@]}" 2>/dev/null | grep -oE "[0-9]+\.[0-9]+\.[0-9]+" | head -1)
  fi
  [ -z "$BOOT_VER" ] && BOOT_VER=$(grep -hoE "^spring-boot[[:space:]]*=[[:space:]]*['\"][0-9.]+" gradle/libs.versions.toml 2>/dev/null | grep -oE "[0-9]+\.[0-9]+\.[0-9]+" | head -1)
  [ -n "$REASONS" ] && echo "  selection reasons seen: $REASONS"
  [ -n "$DIFFER" ] && echo "  resolved versions differ between modules: $DIFFER"
  if [ -n "$BOMS" ]; then echo "  BOMs declared in the build files (all of them; BomFix below says which one manages THIS artifact):"; echo "$BOMS" | sed 's/^/    /'; fi
  if [ -n "$DM_PLUGIN" ]; then
    echo "  mechanism: io.spring.dependency-management plugin (versions imposed by rule; BOM never shows in the tree)"
    case "$BOMS" in *spring-boot-dependencies*) ;; *) [ -n "$BOOT_VER" ] && echo "  implied BOM: org.springframework.boot:spring-boot-dependencies:$BOOT_VER (imported automatically by the Spring Boot plugin)";; esac
    echo "  full list: ./gradlew ${HITP}:dependencyManagement   (managed versions and imported BOMs)"
  else
    case "$REASONS" in
      *constraint*) echo "  mechanism: Gradle platform/constraint (see the (platform) entry in the path above)";;
      *) echo "  mechanism: none detected; the requested version wins (direct bump in the catalog)";;
    esac
  fi
  echo "  next: java scripts/BomFix.java $GA <fixedVersion>${MODULE:+ --module $MODULE}${RES:+ --resolved $RES}   (BOM vs resolved: stale scan, override, or which BOM release fixes it)"
else
  PL=""; [ -n "$MODULE" ] && PL="-pl $MODULE"
  # shellcheck disable=SC2086
  $BW -B $OFFLINE $PL dependency:tree -Dincludes="$GA" -Dverbose=false 2>/dev/null \
    | awk '
        /Building /                    { mod=$0; sub(/^.*Building /,"",mod); sub(/ \[.*$/,"",mod); shown=0 }
        /^\[INFO\] [+\\|` -]*[a-zA-Z0-9_.-]+:[a-zA-Z0-9_.-]+:/ {
          line=$0; sub(/^\[INFO\] /,"",line)
          depth=gsub(/[|+\\` -]{3}/,"",line)
          if (!shown) { print "MODULE " mod; shown=1 }
          kind = (depth==0) ? "DIRECT    " : "TRANSITIVE"
          print "  " kind " depth=" depth "  " line
        }'
  echo "--- Managed version (effective pom):"
  # shellcheck disable=SC2086
  $BW -B $OFFLINE $PL help:effective-pom 2>/dev/null \
    | grep -A3 "<artifactId>$A</artifactId>" | grep -E 'artifactId|version' | sed 's/^ *//' | paste - - | sort -u | head -n 5
fi
