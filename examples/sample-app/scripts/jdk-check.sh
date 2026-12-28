#!/usr/bin/env bash
# Deterministic JDK compatibility check for an upgrade, using the JDK's own tools. Read-only, no downloads.
# Usage: scripts/jdk-check.sh <targetJava> [module]
#   scripts/jdk-check.sh 21 order-service
# Prints: current toolchain facts, JDK-internal API usage (jdeps), APIs deprecated-for-removal (jdeprscan),
# and the known trouble spots in the sources.
# Compile the module first (scripts/compile-errors.sh <module>) so build/classes exists.
#
# One jdeps run and one jdeprscan run cover all class directories; results are grouped as
#   <API> | <number of classes> | <where: module (classes) or jar (count)>
# Both tools are started as `java @<argument file> -m jdk.jdeps/...`: the same tools as the jdeps and jdeprscan
# commands, but the classpath of a large build does not fit on a Windows command line and an argument file has no
# such limit. A tool that fails prints SKIPPED with its message, never "none found".
set -uo pipefail
source "$(dirname "$0")/lib.sh"; detect_build_tool
TARGET="${1:?target java version required, e.g. 21}"; MODULE="${2:-}"
if [ "$BUILD" = gradle ]; then MDIR="$(gradle_dir "$MODULE")"; else MDIR="${MODULE%/}"; fi
WORK="$BUILD_DIR/agent-jdk"; rm -rf "$WORK"; mkdir -p "$WORK"

# One walk of the tree for build files and Java sources; build output, VCS and tool directories are not entered.
find . \( -name "$BUILD_DIR" -o -name .git -o -name .gradle -o -name node_modules \) -prune -o -type f \
  \( -name '*.java' -o -name '*.gradle' -o -name '*.gradle.kts' -o -name '*.toml' \) -print > "$WORK/files.txt" 2>/dev/null

echo "== Toolchain facts (paste into facts.md with these sources)"
echo "java -version:       $(java -version 2>&1 | head -1)"
if [ "$BUILD" = gradle ]; then
  echo "gradle wrapper:      $(grep -o 'gradle-[0-9.]*' gradle/wrapper/gradle-wrapper.properties 2>/dev/null | head -1)  (gradle/wrapper/gradle-wrapper.properties)"
  grep -E '\.gradle(\.kts)?$|\.toml$' "$WORK/files.txt" | tr '\n' '\0' \
    | xargs -0 grep -HnE 'languageVersion|sourceCompatibility|targetCompatibility|options\.release|release\.set|JavaVersion\.' 2>/dev/null | sed 's/^/  /' | head -n 10 | tr -d '\r'
else
  grep -nE 'maven.compiler.(release|source|target)|<release>|<source>|<target>' pom.xml 2>/dev/null | sed 's/^/  pom.xml:/' | head -n 6 | tr -d '\r'
fi

# --- class directories and runtime classpath, as TAB-separated "AGENT-..." lines (format: scripts/classpath-init.gradle)
if [ "$BUILD" = gradle ]; then
  P="$(gradle_path "$MODULE")"; TASK="${P}:printRuntimeClasspath"; [ -z "$P" ] && TASK="printRuntimeClasspath"
  # ONE invocation for all projects
  # shellcheck disable=SC2086
  FACTS=$($BW $OFFLINE -q --console=plain --continue -I "$(dirname "$0")/classpath-init.gradle" "$TASK" 2>/dev/null)
  STATUS=$?
  case "$FACTS" in
    *AGENT-SEP*) ;;
    *) echo "could not read the class directories from the build (build exit $STATUS); run scripts/compile-errors.sh${MODULE:+ $MODULE} for the cause"
       [ $STATUS -ge 126 ] && crlf_advice ""      # 126, 127: the shell could not start the script at all
       exit 1;;
  esac
else
  SEP=":"; case "${OSTYPE:-}" in msys*|cygwin*|win*) SEP=";";; esac
  TMP=$(mktemp); $BW -q $OFFLINE ${MODULE:+-pl "$MODULE"} dependency:build-classpath -Dmdep.outputFile="$TMP" >/dev/null 2>&1
  TAB=$'\t'
  FACTS=$( echo "AGENT-SEP${TAB}$SEP"
           find "${MDIR:-.}" \( -name .git -o -name node_modules \) -prune -o -type d \( -path '*/target/classes' -o -path '*/src/main/java' \) -print -prune 2>/dev/null \
             | sed -e 's#^\./##' -e "s#^\\(.*\\)/src/main/java\$#AGENT-MODULE${TAB}\\1#" -e "s#^src/main/java\$#AGENT-MODULE${TAB}.#" \
                   -e "s#^\\(.*\\)/target/classes\$#AGENT-CLASSES${TAB}\\1${TAB}&#" -e "s#^target/classes\$#AGENT-CLASSES${TAB}.${TAB}&#"
           tr "$SEP" '\n' < "$TMP" 2>/dev/null | sed "s/^/AGENT-CP${TAB}/" )
  rm -f "$TMP"
fi

# Writes the two argument files and dirs.tsv (module <TAB> class directory); prints "<scanned> <modules> <classpath entries>|<modules without classes>".
SUMMARY=$(printf '%s\n' "$FACTS" | TARGET="$TARGET" WORK="$WORK" awk '
  function q(s) { gsub(/\\/, "/", s); return "\"" s "\"" }      # argument-file quoting; Java accepts / on Windows
  BEGIN { FS = "\t" }
  { sub(/\r$/, "") }
  $1 == "AGENT-SEP" { sep = $2; next }
  $1 == "AGENT-MODULE" { if (!($2 in mod)) { mod[$2] = 1; morder[++nm] = $2 } next }
  $1 == "AGENT-CLASSES" { m = $2; d = $3
                          if (!(m in mod)) { mod[m] = 1; morder[++nm] = m }
                          if (!(d in seen)) { seen[d] = 1; has[m] = 1; dirs[++nd] = d; dmod[nd] = m } next }
  $1 == "AGENT-CP" { e = $2; if (e != "" && !(e in cps)) { cps[e] = 1; cp = cp (ncp++ ? sep : "") e } next }
  END {
    work = ENVIRON["WORK"]; target = ENVIRON["TARGET"]
    a = work "/jdeps.args"; b = work "/jdeprscan.args"; t = work "/dirs.tsv"
    print "-m\njdk.jdeps/com.sun.tools.jdeps.Main\n--jdk-internals\n-q\n--multi-release\n" target > a
    print "-m\njdk.jdeps/com.sun.tools.jdeprscan.Main\n--release\n" target "\n--for-removal" > b
    if (ncp) { print "--class-path\n" q(cp) > a; print "--class-path\n" q(cp) > b }
    for (i = 1; i <= nd; i++) { print q(dirs[i]) > a; print q(dirs[i]) > b; print dmod[i] "\t" dirs[i] > t }
    close(a); close(b); close(t)
    scanned = 0; missing = ""
    for (i = 1; i <= nm; i++) { if (morder[i] in has) scanned++; else missing = missing (missing == "" ? "" : ", ") morder[i] }
    print scanned, nm + 0, ncp + 0 "|" missing
  }')
read -r SCANNED MODULES NCP <<< "${SUMMARY%%|*}"; NOT_COMPILED="${SUMMARY#*|}"
if [ "${SCANNED:-0}" -eq 0 ]; then echo "no compiled classes found; run scripts/compile-errors.sh ${MODULE:-<module>} first"; exit 1; fi
echo "scanned $SCANNED of $MODULES modules${NOT_COMPILED:+; no compiled classes, NOT scanned (run scripts/compile-errors.sh first): $NOT_COMPILED}"
# Runtime classpath so jdeps/jdeprscan can resolve referenced classes (otherwise every reference is an error: cannot find class).
[ "${NCP:-0}" -eq 0 ] && echo "(note: could not obtain the runtime classpath; jdeps/jdeprscan results will be partial)"

# Groups tool output as "<API> | <n> classes | <where>". $1 = jdeps | jdeprscan, stdin = the tool output.
group() {
  KIND="$1" DIRS="$WORK/dirs.tsv" LC_ALL=C awk '
    function modof(cls,   i, f, junk) {            # the module whose class directory holds this class
      if (cls in owner) return owner[cls]
      f = cls; gsub(/\./, "/", f)
      for (i = 1; i <= nd; i++) if ((getline junk < (ddir[i] "/" f ".class")) >= 0) { close(ddir[i] "/" f ".class"); return owner[cls] = dmod[i] }
      return owner[cls] = arch
    }
    function add(api, where, cls, own,   k) {
      if (!(api in total)) apis[++na] = api
      total[api]++
      k = api SUBSEP where
      if (!(k in cnt)) { nw[api]++; wh[api, nw[api]] = where; isown[k] = own }
      cnt[k]++
      if (own && cnt[k] <= 3) names[k] = names[k] (cnt[k] > 1 ? ", " : "") cls
    }
    BEGIN {
      kind = ENVIRON["KIND"]
      while ((getline l < ENVIRON["DIRS"]) > 0) { split(l, p, "\t"); nd++; dmod[nd] = p[1]; ddir[nd] = p[2]; bydir[p[2]] = p[1] }
    }
    { sub(/\r$/, "") }
    kind == "jdeps" && /^[^ ].* -> / { arch = $0; sub(/ -> .*$/, "", arch); own = (arch !~ /\.jar$/); next }
    kind == "jdeps" && /^ +[^ ]+ +-> +[^ ]+/ {
      d = ""; for (i = 4; i <= NF; i++) d = d " " $i
      add($3 d, own ? modof($1) : arch, $1, own); next
    }
    kind == "jdeprscan" && /^Directory / { d = $0; sub(/^Directory /, "", d); sub(/:$/, "", d); gsub(/\\/, "/", d); arch = (d in bydir) ? bydir[d] : d; own = 1; next }
    kind == "jdeprscan" && /^Jar file / { arch = $0; sub(/^Jar file /, "", arch); sub(/:$/, "", arch); sub(/^.*[\/\\]/, "", arch); own = 0; next }
    kind == "jdeprscan" && /^class .* deprecated / {
      for (i = 3; i <= NF; i++) if ($i == "deprecated") break
      add($(i + 2) " (" $(i + 1) ")", arch, $2, own); next
    }
    kind == "jdeprscan" && /^error: cannot find class / { if (++miss <= 3) missed = missed (miss > 1 ? ", " : "") $5; next }
    /^(error|Error|Exception)|^Usage: / { if (err == "") err = $0 }
    END {
      for (a = 1; a <= na && a <= 25; a++) {
        api = apis[a]; s = ""; shown = 0
        for (pass = 1; pass >= 0; pass--)                      # modules first, then jars
          for (w = 1; w <= nw[api]; w++) {
            k = api SUBSEP wh[api, w]; if (isown[k] != pass) continue
            if (++shown > 8) continue
            s = s (s == "" ? "" : "; ") wh[api, w] " (" (pass ? names[k] (cnt[k] > 3 ? ", +" (cnt[k] - 3) " more" : "") : cnt[k]) ")"
          }
        if (shown > 8) s = s "; +" (shown - 8) " more places"
        print "  " api " | " total[api] (total[api] == 1 ? " class" : " classes") " | " s
      }
      if (na > 25) print "  (+" (na - 25) " more APIs not shown)"
      if (miss) print "  (" miss " referenced classes are not on the classpath, e.g. " missed "; the result may be partial)"
      print "@@END|" na + 0 "|" err
    }'
}
run_tool() { # <jdeps|jdeprscan> [hint added to a SKIPPED line]
  local out rc res na err
  out=$(java "@$WORK/$1.args" 2>&1); rc=$?
  res=$(printf '%s\n' "$out" | group "$1")
  err="${res##*@@END|}"; na="${err%%|*}"; err="${err#*|}"; res="${res%@@END|*}"
  printf '%s' "$res"
  if [ "$rc" -ne 0 ]; then
    echo "SKIPPED: $1 did not finish (exit $rc): ${err:-$(printf '%s\n' "$out" | head -n 1)}${2:+ $2} Record this in facts.md; it does NOT mean 'none found'."
  elif [ "$na" -eq 0 ]; then echo "none found"
  else echo "(a module entry needs a code change; a jar entry needs a newer version of that library)"; fi
}

echo; echo "== JDK-internal API usage (jdeps --jdk-internals): these break or warn on newer JDKs"
run_tool jdeps

echo; echo "== Deprecated-for-removal API usage against JDK $TARGET (jdeprscan --release $TARGET)"
run_tool jdeprscan "(A usage message means this JDK cannot scan against release $TARGET.)"

echo; echo "== Known trouble spots in sources (count of files)"
# One grep finds the files that contain any of the patterns; one awk then counts the files per pattern.
SPOTS='javax\.xml\.bind
javax\.annotation\.
sun\.misc\.
com\.sun\.
SecurityManager
Thread\.stop\(
new URL\(
\.finalize\(
Nashorn|jdk\.nashorn
javax\.(servlet|persistence|validation)'
PRE="./${MDIR:+$MDIR/}" awk 'index($0, ENVIRON["PRE"]) == 1 && /\.java$/' "$WORK/files.txt" | tr '\n' '\0' \
  | xargs -0 grep -lE "$(printf '%s' "$SPOTS" | tr '\n' '|')" 2>/dev/null \
  | SPOTS="$SPOTS" LC_ALL=C awk '
      BEGIN { n = split(ENVIRON["SPOTS"], pat, "\n") }
      { f = $0; split("", hit); left = n
        while (left > 0 && (getline line < f) > 0) for (i = 1; i <= n; i++) if (!(i in hit) && line ~ pat[i]) { hit[i] = 1; files[i]++; left-- }
        close(f) }
      END { for (i = 1; i <= n; i++) if (files[i] > 0) printf "  %-40s %s files\n", pat[i], files[i] }'
echo "(each non-zero line is a plan.md step for the upgrader; the UpgradeToJava* recipes cover most of them)"
