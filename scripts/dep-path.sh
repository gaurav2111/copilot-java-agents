#!/usr/bin/env bash
# Show how a dependency reaches the build: direct or transitive, via which path, in which modules, resolved version.
# Usage: scripts/dep-path.sh <groupId>:<artifactId> [module]
#   scripts/dep-path.sh org.yaml:snakeyaml
#   scripts/dep-path.sh snakeyaml            a part of the name will do; when several artifacts contain it, they are listed
#   scripts/dep-path.sh com.fasterxml.jackson.core:jackson-databind order-service
# Compact output so an agent can decide: bump direct / bump BOM or platform / constraint or dependencyManagement / exclusion.
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
GA="${1:-}"; MODULE="${2:-}"
PART=""
case "$GA" in
  *:*:*) G="${GA%%:*}"; A="${GA#*:}"; GA="$G:${A%%:*}";;      # a version behind the artifact is dropped
  :*) PART="${GA#:}";;
  *:*) is_version "${GA%%:*}" "${GA#*:}" && PART="${GA%%:*}";;      # also behind a part of the name: "snakeyaml:1.30"
  *) PART="$GA";;
esac
[ -n "$PART" ] && GA="$PART"
A="${GA#*:}"
case "$GA" in ""|-*|:*|*:|*[!A-Za-z0-9_.:-]*)
  echo "usage: scripts/dep-path.sh <groupId>:<artifactId> [module]   (a part of the name will do)" >&2; exit 2;; esac
# pick_name <names, one g:a per line> <1 when the report has gaps>: the artifact that is meant when only a part of its name
# was given: the one that is called exactly that, or the only one that contains it. Several are listed, and the script ends.
# Without any, the part stays, and the report says "not found" or that it cannot tell. Upper and lower case count, as in
# the build tools' filters.
pick_name() {
  local n c
  n=$(awk -F: -v a="$PART" '$2 == a' <<< "$1"); [ -n "$n" ] || n="$1"
  [ -n "$n" ] || return 0
  c=$(awk 'END { print NR }' <<< "$n")
  if [ "$c" -gt 1 ]; then
    echo "WHICH ONE: $c artifacts contain \"$PART\". Run this again with one of these names:"
    sort <<< "$n" | head -n 20 | sed 's/^/  /'
    [ "$c" -gt 20 ] && echo "  and $((c - 20)) more: give a longer part of the name"
    [ "${2:-0}" -eq 0 ] || echo "  (the build could not report everything: names can be missing here)"
    exit 2
  fi
  GA="$n"; A="${GA#*:}"
}

if [ "$BUILD" = gradle ]; then
  CONF="${GRADLE_CONFIGURATION:-runtimeClasspath}"
  TASK="agentDepInsight"; [ -n "$MODULE" ] && TASK="$(gradle_path "$MODULE"):agentDepInsight"
  # ONE invocation for all projects (scripts/deps-init.gradle). Each project's report follows an "AGENT-PROJECT <path>"
  # line. dependencyInsight prints the resolved version, the selection reason and every path to the artifact.
  # --max-workers=1: the reports share one output. With the configuration cache, or with parallel projects, Gradle
  # would write several at the same time, and a line could no longer be given to its project.
  # What the build tool says on stderr is kept: it is the cause when a report does not run.
  mkdir -p "$BUILD_DIR" 2>/dev/null; ERR="$BUILD_DIR/dep-path.err"; : > "$ERR" 2>/dev/null || ERR=/dev/null
  # shellcheck disable=SC2086
  RAW=$($BW -q $OFFLINE --console=plain --continue --max-workers=1 -I "$(dirname "$0")/deps-init.gradle" "$TASK" \
        "-Pagent.conf=$CONF" "-Pagent.dep=$GA" 2>"$ERR")
  STATUS=$?
  # Gradle matches what was asked for as a part of the name, so the report already holds every artifact that contains it.
  # Only the lines between AGENT-PROJECT and AGENT-PROJECT-END count (a build can print names of its own), and of an entry
  # that a rule replaces ("g:a:1.0 -> g2:b:2.0") only the replacement: that is what is on the classpath.
  NAMES=$(printf '%s\n' "$RAW" | awk -v part="${PART:-$GA}" '
    { sub(/\r$/, "") }
    /^AGENT-PROJECT/ { on = ($1 == "AGENT-PROJECT"); next }
    on && /^[A-Za-z0-9_.-]*:[A-Za-z0-9_.-]+/ {
      t = $1; i = index($0, " -> ")
      if (i) { s = substr($0, i + 4); if (s ~ /^(root )?project /) next; sub(/ .*/, "", s); if (s ~ /:/) t = s }
      split(t, p, ":"); k = p[1] ":" p[2]; if (index(k, part) && !seen[k]++) print k }')
  GAPS=0; [ "$STATUS" -eq 0 ] || GAPS=1; case "$RAW" in *"AGENT-UNRESOLVED "*) GAPS=1;; esac
  [ -n "$PART" ] && pick_name "$NAMES" $GAPS
  # A project of the build is no library, and Gradle reports it as "project :common".
  OWNPROJECT=""; [ -n "$PART" ] && [ "$GA" = "$PART" ] && OWNPROJECT=$(printf '%s\n' "$RAW" | tr -d "\r'" | grep -E '^(root )?project ' | grep -vF -- ' -> ' | grep -F -- "$PART" | head -n 1)
  # dependencyInsight prints the REVERSE path: the artifact first, then who requested it, up to the project.
  # So: RESOLVED = the version actually on the classpath; REQUESTED BY = the libraries and projects on the paths to it,
  # with "<- declared here" behind every one the module itself declares (as a dependency, a constraint or a platform; the
  # AGENT-DECLARED lines of scripts/deps-init.gradle say which). Those are always listed; the others up to the 20th line of
  # a project, then their number;
  # UNRESOLVED = a version the build asks for and cannot get (not in the offline cache, or not in the repository).
  # CANNOT TELL = the classpath of the project holds entries the build cannot get. What those would bring in is in no
  # report, so an artifact without a line is not proven absent there; and a BOM among them can set another version, so
  # a version that is listed is not proven either.
  # A report also holds other artifacts whose name begins the same way (guava-testlib for guava). A line in the first
  # column heads the block of one artifact: "g:a:1.0", "g:a:1.0 -> 1.1", or "g:a:1.0 -> g2:b:2.0" when g2:b replaces it;
  # ":a:1.0" has no group, and "project :x" or "project :x -> g:a:1.0" is a project of the build.
  # Only the blocks of the artifact that was asked for count.
  # The last output line is "@@META|<selection reasons>|<resolved version>|<first project with a hit>|<versions per
  # project when they differ>|<number of projects reported>|<projects that cannot tell>|<projects whose report did
  # not finish, or * when reports are mixed>".
  PARSED=$(printf '%s\n' "$RAW" | awk -v ga="$GA" -v conf="$CONF" '
    # "g:a:1.0" -> "g:a"; "root project :", or "root project <name>" from Gradle 9.6 on, -> "project :"; "project :x" stays
    function key(t,   p) { gsub(/\047/, "", t); sub(/^root project .*/, "project :", t); if (t ~ /^project /) return t; split(t, p, ":"); return p[1] ":" p[2] }
    function reason(p,   t) { if (match(low, p)) { t = substr($0, RSTART, RLENGTH); if (!(t in rs)) { rs[t] = 1; rl[++nr] = t } } }
    function flush(   i) {
      if (n > 0) {
        print "MODULE " proj " (" conf ")"
        more = 0; marks = 0; shown = 0
        for (i = 1; i <= n; i++) {
          if (!(i in who)) { print buf[i]; continue }        # a version or a reason: never cut
          mark = (who[i] in decl) ? "   <- declared here" : ""
          if (mark != "") marks++
          if (++shown <= 20 || mark != "") print buf[i] mark; else more++
        }
        if (more) print "  (" more " more on the paths, none of them declared here)"
        if (marks) print "  (<- declared here: the entry to bump or constrain)"
        if (first == "") first = proj
        if (ver != "") { if (!(ver in byver)) order[++nv] = ver; byver[ver] = byver[ver] (byver[ver] == "" ? "" : ", ") proj }
      }
      if (proj != "" && (proj in blind) && !nbad) {      # after an UNRESOLVED line this would say the same again
        print "CANNOT TELL for " (proj == ":" ? "the root project" : proj) ": " blind[proj] " of " conf " cannot be resolved (not in the offline cache, or not in the repository), and " \
              (ver != "" ? "the version listed now (" ver ") may change with " them[proj] : "what would come in below is in no report")
        cut = cut (cut == "" ? "" : " ") proj
      }
      n = 0; ver = ""; nbad = 0; on = 0; split("", seen); split("", seen2); split("", seen3); top = head = ""
      split("", at); split("", who); split("", decl); split("", own)
    }
    { sub(/\r$/, "") }
    /^AGENT-PROJECT-END / { if (substr($0, 19) != proj) mixed = 1; ended[substr($0, 19)] = 1; next }
    /^AGENT-PROJECT / { flush(); proj = substr($0, 15); ran++; started[++ns] = proj; next }
    /^AGENT-UNRESOLVED / {
      if (proj != "") { t = $0; sub(/^AGENT-UNRESOLVED /, "", t); k = t; sub(/ .*/, "", k); sub(/^[0-9]+ /, "", t); gsub(/[|]/, "/", t)
                        blind[proj] = k (k == 1 ? " entry (" : " entries (first: ") t ")"; them[proj] = (k == 1 ? "it" : "them") }
      next }
    /^AGENT-DECLARED / { own[substr($0, 16)] = 1; next }
    proj == "" || /^No dependencies matching/ { next }
    /^[A-Za-z0-9_.-]*:[A-Za-z0-9_.-]+/ || /^(root )?project / {
      # "g:a:version FAILED": the build asks for that version and cannot get it. It is not a resolved version.
      line = $0; bad = sub(/ FAILED$/, "", line)
      asked = line; sel = ""; i = index(line, " -> ")
      if (i) { asked = substr(line, 1, i - 1); sel = substr(line, i + 4) }
      split(asked, p, ":"); name = key(asked); v = p[3]; wanted = name
      if (sel ~ /^(root )?project /) name = key(sel)
      else if (sel != "") { v = sel; if (split(sel, q, ":") > 1) { name = q[1] ":" q[2]; v = q[3] } }
      sub(/ .*/, "", v)                              # "1.30 (selected by rule)"
      on = (name == ga); if (!on) next
      low = tolower($0)
      reason("by ancestor"); reason("by constraint"); reason("conflict resolution"); reason("forced"); reason("selected by rule")
      if (bad) { nbad++; k = h = "  UNRESOLVED    " ga (v == "" ? "   <- the build has no version for it that it can resolve" : ":" v "   <- the build asks for this version and cannot get it") }
      else { if (ver == "") ver = v; k = h = "  RESOLVED      " line; sub(/ \(.*\)$/, "", k) }
      if (!seen[k]++) { buf[++n] = h; top = k }
      head = k
      next
    }
    !on { next }
    {
      # An entry of the tree has five characters per level, also behind other branches: "|    \--- g:a:1.0".
      depth = match($0, /^[ |]*[\\+]--- /) ? RLENGTH / 5 : 0
      if (!depth && !/Selection reasons|  - |constraint|conflict resolution|By ancestor|Forced/) next
      low = tolower($0)
      reason("by ancestor"); reason("by constraint"); reason("conflict resolution"); reason("forced"); reason("selected by rule")
      if (!depth) { if (!seen3[$0]++) buf[++n] = "  " $0; next }
      line = substr($0, depth * 5 + 1); sub(/ \(\*\)$/, "", line)
      # "x (requested g:a:1.0)": x asked for g:a:1.0 and got the entry one level above
      req = ""; i = index(line, " (requested "); if (i) { req = substr(line, i + 12); sub(/\)$/, "", req); line = substr(line, 1, i - 1) }
      if (line == conf || index(line, conf " (") == 1 || key(line) == "project " proj) {
        # The end of a path is the module itself. It declares the entry one level above, or what that one replaced.
        if (depth > 1) { if (req != "" && (key(req) in own)) decl[at[depth - 1]] = 1; next }
        if (!(ga in own) && !(wanted in own)) next
        line = (proj == ":" ? "the root project" : proj) " itself"; decl[line] = 1
      } else {
        at[depth] = line
        if (key(line) == ga) next
        if (key(line) in own) decl[line] = 1
      }
      if (seen2[line]++) next
      if (head != top) { buf[++n] = head; top = head }      # a block that goes on after another one (lock file): its heading again
      buf[++n] = "  REQUESTED BY  " line; who[n] = line
    }
    END {
      flush()
      # distinct reasons as Gradle wrote them, in a stable order
      for (i = 2; i <= nr; i++) { x = rl[i]; for (j = i - 1; j >= 1 && tolower(rl[j]) > tolower(x); j--) rl[j + 1] = rl[j]; rl[j + 1] = x }
      reasons = ""; for (i = 1; i <= nr; i++) reasons = reasons rl[i] " "
      differ = ""
      if (nv > 1) for (i = 1; i <= nv; i++) differ = differ (i > 1 ? "; " : "") order[i] " (" byver[order[i]] ")"
      broken = ""; for (i = 1; i <= ns; i++) if (!(started[i] in ended)) broken = broken (broken == "" ? "" : " ") started[i]
      if (mixed) broken = "*"
      print "@@META|" reasons "|" (nv > 0 ? order[1] : "") "|" first "|" differ "|" ran "|" cut "|" broken
    }')
  META="${PARSED##*@@META|}"; BODY="${PARSED%@@META|*}"
  IFS='|' read -r REASONS RES HITP DIFFER RAN CUT BROKEN <<< "$META"
  [ "$BROKEN" = "*" ] || printf '%s' "$BODY"
  # A report that did not run, a report that cannot tell and an artifact that is absent are three different facts:
  # never print nothing, or NOT FOUND, for the first two.
  cause() {   # what the build tool said, a few lines; the report task is the only build that knows why it failed
    local c; c=$(build_cause < "$ERR")
    [ -n "$c" ] && printf '%s\n' "$c" | sed 's/^/  /'
    c=$(crlf_advice "$(head -n 40 "$ERR" 2>/dev/null)") && echo "  $c"
  }
  if [ "${RAN:-0}" -eq 0 ]; then echo "NO REPORT: the dependency report did not run (build exit $STATUS); this does not say the artifact is absent. What the build said:"; cause
  elif [ "$BROKEN" = "*" ]; then echo "NO REPORT: the reports of several projects were written at the same time and cannot be told apart; this does not say the artifact is absent."; REASONS=""; RES=""; HITP=""; DIFFER=""
  elif [ -n "$BROKEN" ]; then echo "NO REPORT for $BROKEN: the dependency report there did not finish (build exit $STATUS); this does not say the artifact is absent there. What the build said:"; cause
  elif [ -z "$HITP" ] && [ -z "$CUT" ]; then
    # "yaml:snakeyaml": the report holds org.yaml:snakeyaml, whose name contains what was asked for
    MORE=""; [ -z "$PART" ] && [ -n "$NAMES" ] && MORE="; similar names there: $(head -n 3 <<< "$NAMES" | paste -s -d ' ' - | sed 's/ /, /g')"
    case $'\n'"$RAW" in *$'\n'"AGENT-DECLARED files"*) MORE="$MORE; jars that are added as files are in no report";; esac
    if [ -z "$PART" ]; then echo "NOT FOUND: $GA is not on $CONF of ${MODULE:-any project} ($RAN project(s) checked)$MORE"
    else echo "NOT FOUND: no artifact on $CONF of ${MODULE:-any project} contains \"$PART\" (upper and lower case count; $RAN project(s) checked)$MORE${OWNPROJECT:+. $OWNPROJECT is a project of this build, not a library}"; fi
  fi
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
  [ ${#CF[@]} -gt 0 ] && grep -HnE "$A" "${CF[@]}" 2>/dev/null | head -n 8 | tr -d '\r'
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
    echo "  full list: ./gradlew ${HITP%:}:dependencyManagement   (managed versions and imported BOMs)"
  else
    case "$REASONS" in
      *constraint*) echo "  mechanism: Gradle platform/constraint (see the (platform) entry in the path above)";;
      *) echo "  mechanism: none detected; the requested version wins (direct bump in the catalog)";;
    esac
  fi
  [ -n "$CUT$BROKEN" ] && RES=""      # a version that is not certain is not handed on as the resolved one
  case "$GA" in *:*) echo "  next: java scripts/BomFix.java $GA <fixedVersion>${MODULE:+ --module $MODULE}${RES:+ --resolved $RES}   (BOM vs resolved: stale scan, override, or which BOM release fixes it)";; esac
else
  PL=""; [ -n "$MODULE" ] && PL="-pl $MODULE"
  tree() { MOUT=$($BW -B $OFFLINE $PL dependency:tree -Dincludes="$1" -Dverbose=false 2>&1); MSTATUS=$?; }
  if [ -z "$PART" ]; then tree "$GA"
  else
    tree "*$PART*,:*$PART*"        # group or artifact contains it
    NAMES=$(printf '%s\n' "$MOUT" | tr -d '\r' | awk -v part="$PART" '
      /^\[INFO\] --- / { next }
      /^\[INFO\] [+\\|` -]+[a-zA-Z0-9_.-]+:[a-zA-Z0-9_.-]+:/ {
        sub(/^\[INFO\] [+\\|` -]+/, ""); split($0, p, ":"); k = p[1] ":" p[2]; if (index(k, part) && !seen[k]++) print k }')
    GAPS=0; { [ "$MSTATUS" -eq 0 ] && [ -z "$(printf '%s\n' "$MOUT" | maven_nopom)" ]; } || GAPS=1
    pick_name "$NAMES" $GAPS
    [ "$GA" = "$PART" ] || [ "$GA" = "$NAMES" ] || tree "$GA"      # other artifacts are in this report as well: ask for the one
  fi
  HITS=$(printf '%s\n' "$MOUT" | tr -d '\r' \
    | awk '
        # the plugin line names the module: "--- dependency:3.6.1:tree (default-cli) @ order-service ---"
        /^\[INFO\] --- .* @ [^ ]+ ---/ { mod=$0; sub(/^.* @ /,"",mod); sub(/ ---.*$/,"",mod); shown=0; next }
        /^\[INFO\] [+\\|` -]*[a-zA-Z0-9_.-]+:[a-zA-Z0-9_.-]+:/ {
          line=$0; sub(/^\[INFO\] /,"",line)
          depth = match(line, /^[|+\\` -]+/) ? RLENGTH / 3 : 0      # three characters per level
          if (depth == 0) next                       # the project itself heads its own tree
          line = substr(line, RLENGTH + 1)
          if (!shown) { print "MODULE " mod; shown=1 }
          kind = (depth==1) ? "DIRECT    " : "TRANSITIVE"
          print "  " kind " depth=" depth "  " line
        }')
  [ -n "$HITS" ] && printf '%s\n' "$HITS"
  # Maven goes on without the POM of a dependency it cannot read ("The POM for g:a:jar:v is missing, no dependency
  # information available") and lists nothing below that entry: what it would bring in is in no report.
  NOPOM=$(printf '%s\n' "$MOUT" | maven_nopom)
  if [ -n "$NOPOM" ]; then
    NP=$(printf '%s\n' "$NOPOM" | wc -l | tr -d ' ')
    echo "CANNOT TELL for ${MODULE:-the whole build}: $NP $([ "$NP" -eq 1 ] && echo entry || echo entries) (first: ${NOPOM%%$'\n'*}) without a POM the build can read (not in the offline cache, or not in the repository), and what would come in below is in no report"
  fi
  # A report that did not run and an artifact that is absent are different facts.
  if [ "$MSTATUS" -eq 0 ] && [ -z "$HITS$NOPOM" ]; then
    if [ -z "$PART" ] || [ "$GA" != "$PART" ]; then echo "NOT FOUND: $GA is not in the dependency tree of ${MODULE:-any module} (every scope is listed)"
    else echo "NOT FOUND: no artifact in the dependency tree of ${MODULE:-any module} contains \"$PART\" (every scope is listed; upper and lower case count)"; fi
  fi
  if [ "$MSTATUS" -ne 0 ]; then
    echo "NO REPORT: the dependency report did not run (build exit $MSTATUS); this does not say the artifact is absent. What the build said:"
    C=$(printf '%s\n' "$MOUT" | build_cause)
    [ -n "$C" ] && printf '%s\n' "$C" | sed 's/^/  /'
    C=$(crlf_advice "$MOUT") && echo "  $C"
  fi
  echo "--- Managed version (effective pom):"
  # shellcheck disable=SC2086
  $BW -B $OFFLINE $PL help:effective-pom 2>/dev/null \
    | grep -A3 "<artifactId>$A</artifactId>" | grep -E 'artifactId|version' | sed 's/^ *//' | paste - - | sort -u | head -n 5
fi
