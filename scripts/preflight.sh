#!/usr/bin/env bash
# Start of every agent run in ONE call: setup gate, unfinished tasks, team rules, build facts, working folder.
# Reads files only: no build tool, no network, no git. Works for Gradle (Kotlin and Groovy DSL) and Maven.
# Usage: scripts/preflight.sh [module] [--task <slug>] [--resume <folder>] [--report <folder>]
#   scripts/preflight.sh                                   # gate, unfinished tasks, rules, build facts
#   scripts/preflight.sh order-service --task fix-logs     # the same, plus the module and .agent-work/<date>-fix-logs/
#     (a finished folder of the same name from today is left alone: the new one becomes <date>-fix-logs-2, -3, ...)
#   scripts/preflight.sh --resume .agent-work/2026-10-28-fix-logs   # gate, rules, then everything a new chat needs
#     (a build file newer than the setup report does not stop a resume: the task itself may have edited it, and the
#     verify command printed last checks the build; a missing or failed report still stops)
#   scripts/preflight.sh --report .agent-work/2026-10-28-fix-logs   # the four files, for the final report
# Sections are headed "== name". Fact lines are "<fact> | <value> | <file>:<line>"; a fact that the files do not
# state is printed as "not found" and never guessed. A line that starts with "STOP:" ends the run.
set -u
# The script may be started from any directory, also with a Windows path (backslashes) from PowerShell.
self="${0//\\//}"; d="${self%/*}"; [ "$d" = "$self" ] && d=.
cd "$d/.." || exit 2

WORK=".agent-work"
RULES=".github/AGENT-RULES.md"
PROTOCOL=".github/AGENT-PROTOCOL.md"
REPORT_FILE="SETUP-REPORT.md"
MAX_UNFINISHED=5

usage() { echo "usage: scripts/preflight.sh [module] [--task <slug>] [--resume <folder>] [--report <folder>]" >&2; exit 2; }

MODULE=""; TASK=""; RESUME=""; REPORT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --task)     [ $# -ge 2 ] || usage; TASK="$2"; shift;;
    --task=*)   TASK="${1#--task=}";;
    --resume)   [ $# -ge 2 ] || usage; RESUME="$2"; shift;;
    --resume=*) RESUME="${1#--resume=}";;
    --report)   [ $# -ge 2 ] || usage; REPORT="$2"; shift;;
    --report=*) REPORT="${1#--report=}";;
    -h|--help)  usage;;
    -*)         echo "unknown option: $1" >&2; usage;;
    *)          [ -z "$MODULE" ] || usage; MODULE="$1";;
  esac
  shift
done
# ":services:order", "services/order/" and "./services/order" all name the directory services/order; "." is the whole build.
MODULE="${MODULE//\\//}"; MODULE="${MODULE#./}"; MODULE="${MODULE#:}"; MODULE="${MODULE%/}"; MODULE="${MODULE//://}"
[ "$MODULE" = "." ] && MODULE=""
[ "$MODULE" = all ] && [ ! -d all ] && MODULE=""            # some prompts say "all" for the whole build

# ---------- helpers ----------
# Print a file under its own heading without starting a process; a missing or empty file counts as empty.
show_file() {
  echo "== $1"
  if [ -s "$1" ]; then
    while IFS= read -r l || [ -n "$l" ]; do printf '%s\n' "${l%$'\r'}"; done < "$1"
  else echo "(empty)"; fi
}

# "folder", ".agent-work/folder" or a path with a trailing slash -> the existing folder, or a STOP line.
task_folder() {
  local f="${1%/}"
  [ -d "$f" ] || f="$WORK/${f##*/}"
  if [ ! -f "$f/plan.md" ]; then
    echo "STOP: no plan.md under '$1'. Folders that exist:"
    for p in "$WORK"/*/plan.md; do [ -f "$p" ] && echo "  ${p%/plan.md}"; done
    exit 1
  fi
  FOLDER="$f"
}

# ---------- --report: the four files, nothing else ----------
if [ -n "$REPORT" ]; then
  task_folder "$REPORT"
  for f in plan.md facts.md decisions.md issues.md; do show_file "$FOLDER/$f"; done
  exit 0
fi

[ -n "$RESUME" ] && task_folder "$RESUME"

# ---------- build tool (same rule as scripts/lib.sh, but a missing build is a fact here, not an error) ----------
SETTINGS=""; [ -f settings.gradle ] && SETTINGS=settings.gradle; [ -f settings.gradle.kts ] && SETTINGS=settings.gradle.kts
ROOTBUILD=""; [ -f build.gradle ] && ROOTBUILD=build.gradle; [ -f build.gradle.kts ] && ROOTBUILD=build.gradle.kts
if [ -n "${BUILD_TOOL:-}" ]; then TOOL="$BUILD_TOOL"
elif [ -n "$SETTINGS" ] || [ -f gradlew ]; then TOOL=gradle
elif [ -f pom.xml ]; then TOOL=maven
else TOOL=none; fi
CATALOG=""; [ -f gradle/libs.versions.toml ] && CATALOG=gradle/libs.versions.toml
PROPS=""; [ -f gradle.properties ] && PROPS=gradle.properties
WRAPPER=""; [ -f gradle/wrapper/gradle-wrapper.properties ] && WRAPPER=gradle/wrapper/gradle-wrapper.properties
[ "$TOOL" = maven ] && { WRAPPER=""; [ -f .mvn/wrapper/maven-wrapper.properties ] && WRAPPER=.mvn/wrapper/maven-wrapper.properties; }
# Convention plugins often hold the Java level of a large build; the one tree walk is limited to those folders.
CONV=""
if [ "$TOOL" = gradle ]; then
  CONV_DIRS=""; for c in buildSrc build-logic build-conventions; do [ -d "$c" ] && CONV_DIRS="$CONV_DIRS $c"; done
  # shellcheck disable=SC2086
  [ -n "$CONV_DIRS" ] && CONV=$(find $CONV_DIRS \( -name build -o -name .gradle \) -prune -o -type f \( -name '*.gradle' -o -name '*.gradle.kts' \) -print 2>/dev/null)
fi

# ---------- build facts: one awk process reads every build file ----------
# Output lines: "B|<fact line>" (build section), "M|<fact line>" (module section), "F|<file>" (a build file, for the stale check).
FACTS=""
if [ -z "$RESUME" ] || [ -f "$REPORT_FILE" ]; then
FACTS=$(PF_CONV="$CONV" awk -v tool="$TOOL" -v settings="$SETTINGS" -v rootbuild="$ROOTBUILD" -v catalog="$CATALOG" \
    -v props="$PROPS" -v wrapper="$WRAPPER" -v module="$MODULE" -v factsoff="${RESUME:+1}" '
function trim(s) { sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
function cut(s, n) { return length(s) > n ? substr(s, 1, n - 3) "..." : s }
function emit(sec, fact, value, src) { gsub(/\|/, "/", value); print sec "|" fact " | " value " | " src }
function readfile(f,   n, line) {            # lines into L[1..n]; 0 for a missing or empty file
  n = 0
  while ((getline line < f) > 0) { sub(/\r$/, "", line); L[++n] = line }
  close(f); return n
}
function exists(f,   r, line) { r = (getline line < f); close(f); return r >= 0 }
function quoted(s,   a, b, c) {              # first quoted string; the text after it goes to QREST
  a = index(s, "\""); b = index(s, SQ)
  if (!a && !b) { QREST = ""; return "" }
  if (!a || (b && b < a)) { c = SQ; a = b } else c = "\""
  s = substr(s, a + 1); b = index(s, c)
  if (!b) { QREST = ""; return "" }
  QREST = substr(s, b + 1); return substr(s, 1, b - 1)
}
function gcomment(s,   p, q, t) {            # drop a // comment, but keep "https://"
  t = s; sub(/^[ \t]+/, "", t)
  if (t ~ /^(\/\/|\/\*|\*)/) return ""
  q = 0
  while ((p = index(substr(s, q + 1), "//")) > 0) {
    p += q
    if (p == 1 || substr(s, p - 1, 1) != ":") return substr(s, 1, p - 1)
    q = p + 1
  }
  return s
}
function tcomment(s,   i, c, inq, n) {       # drop a # comment outside double quotes
  if (!index(s, "#")) return s
  n = length(s); inq = 0
  for (i = 1; i <= n; i++) { c = substr(s, i, 1); if (c == "\"") inq = !inq; else if (c == "#" && !inq) return substr(s, 1, i - 1) }
  return s
}
function xcomment(s,   out, b, e) {          # drop <!-- --> comments, also across lines (state in XIN)
  out = ""
  while (1) {
    if (XIN) { e = index(s, "-->"); if (!e) return out; s = substr(s, e + 3); XIN = 0 }
    b = index(s, "<!--"); if (!b) return out s
    out = out substr(s, 1, b - 1); s = substr(s, b + 4); XIN = 1
  }
}
function tval(s, name,   rest, e) {          # value of name = "..." inside a TOML inline table
  if (!match(s, "[{, \t]" name "[ \t]*=[ \t]*\"")) return ""
  rest = substr(s, RSTART + RLENGTH); e = index(rest, "\""); return e ? substr(rest, 1, e - 1) : ""
}
function xval(s, tag,   v) {                 # text of <tag>...</tag> on one line
  if (!match(s, "<" tag ">[^<]*")) return ""
  v = substr(s, RSTART, RLENGTH); sub(/^<[^>]*>/, "", v); return trim(v)
}

# ---- facts collected while scanning ----
function addjava(value, src) {
  if (value in JSEEN) return
  JSEEN[value] = 1; NJ++
  if (NJ <= 4) { JVAL[NJ] = value; JSRC[NJ] = src }
}
function javanum(k, rest, whole,   v) {
  if (match(rest, /VERSION_[0-9_]+/)) { v = substr(rest, RSTART + 8, RLENGTH - 8); gsub(/_/, ".", v) }
  else if (match(rest, /[0-9]+(\.[0-9]+)?/)) v = substr(rest, RSTART, RLENGTH)
  else return cut(trim(whole), 90)            # a variable or a catalog reference: show the line as written
  return k " " v
}
function javascan(s, f, i, kind,   k, p) {
  if (kind == "build") {
    if (match(s, /languageVersion|jvmToolchain/)) k = "toolchain"
    else if (match(s, /options\.release|--release/)) k = "release"
    else if (match(s, /sourceCompatibility/)) k = "sourceCompatibility"
    else if (match(s, /targetCompatibility/)) k = "targetCompatibility"
    else return
    addjava(javanum(k, substr(s, RSTART + RLENGTH), s), f ":" i)
  } else if (kind == "key") {                 # catalog [versions] and gradle.properties
    if (s !~ /^[ \t]*(java|jdk|jvm|javaVersion|java-version|java_version|java\.version|jdkVersion|jdk-version|javaLanguageVersion|sourceCompatibility|targetCompatibility)[ \t]*[=:]/) return
    p = match(s, /[=:]/); k = trim(substr(s, 1, p - 1))
    addjava(javanum(k, substr(s, p + 1), s), f ":" i)
  } else {                                    # pom
    if (match(s, /<(maven\.compiler\.release|maven\.compiler\.source|maven\.compiler\.target|java\.version)>[^<]+/)) {
      k = substr(s, RSTART + 1, RLENGTH - 1); p = index(k, ">")
      addjava(substr(k, 1, p - 1) " " trim(substr(k, p + 1)), f ":" i)
    } else if (match(s, /<(release|source|target)>[0-9][0-9.]*</)) {
      k = substr(s, RSTART + 1, RLENGTH - 2); p = index(k, ">")
      addjava(substr(k, 1, p - 1) " " substr(k, p + 1), f ":" i)
    }
  }
}
function setboot(v, src) { if (BOOT == "" && v != "") { BOOT = v; BOOTSRC = src } }
function bootscan(s, f, i, kind) {
  if (BOOT != "") return
  if (kind == "build") {
    if (s ~ /org\.springframework\.boot|spring[-_.]?[bB]oot[-_.]?[vV]ersion[ \t]*[=:]/ && match(s, /[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9.-]*/)) setboot(substr(s, RSTART, RLENGTH), f ":" i)
  } else if (kind == "key") {
    if (s ~ /^[ \t]*spring[-_.]?[bB]oot([-_.]?[vV]ersion)?[ \t]*[=:]/ && match(s, /[0-9]+\.[0-9]+[A-Za-z0-9.-]*/)) setboot(substr(s, RSTART, RLENGTH), f ":" i)
  }
}
function testscan(s, f, i,   j) {
  for (j = 1; j <= NT; j++) if (!(j in TSRC) && s ~ TRE[j]) TSRC[j] = f ":" i
}
function scanbuild(f, n, root,   i, s) {
  for (i = 1; i <= n; i++) {
    s = gcomment(L[i]); if (s ~ /^[ \t]*$/) continue
    javascan(s, f, i, "build"); bootscan(s, f, i, "build"); testscan(s, f, i)
    if (root && EXTSRC == "" && s ~ /^[ \t]*(ext[ \t]*\{|ext\.[A-Za-z_]|ext\[)|extra\[|by extra/) EXTSRC = f ":" i
    if (root == 2 && SHARED == "" && match(s, /^[ \t]*(subprojects|allprojects)[ \t]*\{/)) { SHARED = trim(substr(s, RSTART, RLENGTH - 1)); SHAREDSRC = f ":" i }
  }
}

# ---- Gradle ----
function settingsmods(f,   n, i, s, t, col, name, found) {
  n = readfile(f); col = 0
  for (i = 1; i <= n; i++) {
    s = trim(gcomment(L[i])); if (s == "") continue
    t = s
    if (!col) {
      if (t ~ /^include[ \t(]/) { col = 1; if (!MODLINE) MODLINE = i; t = substr(t, 8) }
      else { if (t ~ /(^|[^A-Za-z.])include[ \t(]/) { DYN = 1; if (!DYNLINE) DYNLINE = i }; continue }
    }
    found = 0
    while ((name = quoted(t)) != "") { t = QREST; sub(/^:/, "", name); if (name != "") { MOD[++NM] = name; found = 1 } }
    if (!found && s !~ /^[(),]*$/ && s !~ /^include[ \t]*\($/) { DYN = 1; if (!DYNLINE) DYNLINE = i }
    if (s !~ /[,(]$/) col = 0
  }
}
function libcoords(val,   m, g, a, v, r) {
  if (val ~ /^"/) return quoted(val)
  m = tval(val, "module")
  if (m == "") { g = tval(val, "group"); a = tval(val, "name"); if (g != "" || a != "") m = g ":" a }
  v = tval(val, "version")
  if (v == "") { r = tval(val, "version\\.ref"); if (r != "") v = (r in CV) ? CV[r] : "version.ref " r }
  return m (v != "" ? ":" v : "")
}
function plugcoords(val,   id, v, r) {
  if (val ~ /^"/) { id = quoted(val); sub(/:/, " ", id); return id }
  id = tval(val, "id"); v = tval(val, "version")
  if (v == "") { r = tval(val, "version\\.ref"); if (r != "") v = (r in CV) ? CV[r] : "version.ref " r }
  return id (v != "" ? " " v : "")
}
function readcatalog(f,   n, i, s, sect, p, key, val, k2, pass) {
  n = readfile(f); if (!n) return
  CATLINE = 1
  for (pass = 1; pass <= 2; pass++) {        # versions first: a library may refer to a version declared below it
    sect = ""
    for (i = 1; i <= n; i++) {
      s = trim(tcomment(L[i])); if (s == "") continue
      if (s ~ /^\[/) { sect = s; sub(/^\[+[ \t]*/, "", sect); sub(/[ \t]*\].*$/, "", sect); if (sect == "versions") CATLINE = i; continue }
      p = index(s, "="); if (!p) continue
      key = trim(substr(s, 1, p - 1)); gsub(/"/, "", key); val = trim(substr(s, p + 1))
      k2 = key; gsub(/[-_]/, ".", k2)
      if (pass == 1) {
        if (sect == "versions") { NCV++; CV[key] = quoted(val); javascan(s, f, i, "key"); bootscan(s, f, i, "key") }
        continue
      }
      if (sect == "libraries") { NCL++; CLIB[k2] = libcoords(val) }
      else if (sect == "plugins") {
        CPL[k2] = plugcoords(val)
        if (val ~ /"org\.springframework\.boot"/ && match(CPL[k2], / [0-9][^ ]*$/)) setboot(substr(CPL[k2], RSTART + 1), f ":" i)
      }
      if (sect != "versions") testscan(s, f, i)
    }
  }
}
function scankeys(f,   n, i, s, first, c) {  # gradle.properties
  n = readfile(f); c = 0
  for (i = 1; i <= n; i++) {
    s = L[i]; if (s ~ /^[ \t]*[#!]/ || s ~ /^[ \t]*$/) continue
    javascan(s, f, i, "key"); bootscan(s, f, i, "key")
    if (s ~ /^[ \t]*[A-Za-z0-9_.-]*[vV]ersion[ \t]*[=:]/) { c++; if (!first) first = i }
  }
  if (c) { PROPCOUNT = c; PROPSRC = f ":" first }
}
function plugin(p, f, i,   val, acc, key, id, v) {
  p = trim(p); if (p == "" || p ~ /^[{}()]*$/) return
  if (p ~ /^alias[ \t]*\(/) {
    acc = p; sub(/^alias[ \t]*\([ \t]*/, "", acc); sub(/\).*$/, "", acc); acc = trim(acc)
    key = acc; sub(/^libs\.plugins\./, "", key)
    val = (key in CPL) ? CPL[key] " (" acc ")" : acc
  } else if (p ~ /^id[ \t(]/) {
    id = quoted(p); v = ""
    if (QREST ~ /version/) v = quoted(QREST)
    val = id (v != "" ? " " v : "")
  } else { val = p; gsub(/`/, "", val); sub(/[ \t]+apply[ \t(]+false\)?$/, "", val) }
  if (p ~ /apply[ \t(]+false/) val = val " (apply false)"
  NMP++; if (NMP <= 12) emit("M", "plugin", cut(val, 110), f ":" i)
}
function gradlemodule(f, n,   i, s, t, inpl, c, body, k, parts, j, arg, acc, key) {
  emit("M", "build file", f " (" n " lines)", f ":1")
  inpl = 0
  for (i = 1; i <= n; i++) {
    t = trim(gcomment(L[i])); if (t == "") continue
    if (!inpl && t ~ /^plugins[ \t]*\{/) { inpl = 1; t = substr(t, index(t, "{") + 1) }
    if (inpl) {
      c = index(t, "}"); if (c) { body = substr(t, 1, c - 1); inpl = 0 } else body = t
      k = split(body, parts, ";"); for (j = 1; j <= k; j++) plugin(parts[j], f, i)
      continue
    }
    if (t ~ /^apply[ \t(]/ && t ~ /plugin/) { arg = quoted(t); if (arg != "") plugin(arg " (applied)", f, i); continue }
    s = t
    if (s ~ /^dependencies[ \t]*\{.*\}$/) { sub(/^dependencies[ \t]*\{[ \t]*/, "", s); sub(/[ \t]*\}$/, "", s) }
    sub(/^"/, "", s)
    if (s ~ /^(test|integrationTest|intTest|itest|functionalTest)(Fixtures)?(Implementation|Api|RuntimeOnly|CompileOnly|AnnotationProcessor|Compile|Runtime)"?[ \t(]/) {
      match(s, /^[A-Za-z]+/); key = substr(s, 1, RLENGTH); arg = substr(s, RLENGTH + 1)
      sub(/^"?[ \t(]+/, "", arg); sub(/[ \t]*\{[ \t]*$/, "", arg); sub(/\)[ \t]*$/, "", arg); arg = trim(arg)
      if (arg == "" && i < n) arg = trim(gcomment(L[i + 1]))
      if (match(arg, /libs\.[A-Za-z0-9_.]+/)) {
        acc = substr(arg, RSTART + 5, RLENGTH - 5)
        if (acc in CLIB) arg = CLIB[acc] " (" substr(arg, RSTART, RLENGTH) ")"
      } else gsub("[\"" SQ "]", "", arg)
      NMD++; if (NMD <= 12) emit("M", "test dependency", key " " cut(arg, 100), f ":" i)
      continue
    }
    if (match(t, /useJUnitPlatform|useJUnit\(|useTestNG/)) { s = substr(t, RSTART, RLENGTH); sub(/\($/, "", s); emit("M", "test platform", s, f ":" i) }
  }
  if (NMP > 12) emit("M", "plugin", "+" (NMP - 12) " more", f)
  if (NMD > 12) emit("M", "test dependency", "+" (NMD - 12) " more", f)
  if (!NMP) emit("M", "plugin", "not found", "-")
  if (!NMD) emit("M", "test dependency", "not found", "-")
}
function modulefile(dir,   f) {
  f = dir "/build.gradle.kts"; if (exists(f)) return f
  f = dir "/build.gradle"; if (exists(f)) return f
  return ""
}
function gradle(   src, dsl, n, i, v, f, dir, list, k, cf) {
  dsl = (settings ~ /\.kts$/ || rootbuild ~ /\.kts$/) ? "kotlin dsl" : "groovy dsl"
  src = (settings != "") ? settings : ((rootbuild != "") ? rootbuild : "gradlew")
  if (settings != "") { settingsmods(settings); print "F|" settings }
  if (rootbuild != "") print "F|" rootbuild
  if (catalog != "") { print "F|" catalog; readcatalog(catalog) }
  if (factsoff) {                             # --resume needs the file list for the stale check and nothing else
    for (i = 1; i <= NM; i++) { dir = MOD[i]; gsub(/:/, "/", dir); f = modulefile(dir); if (f != "") print "F|" f }
    return
  }
  emit("B", "build tool", "gradle (" dsl ")", src ":1")
  if (wrapper != "") {
    n = readfile(wrapper); v = ""
    for (i = 1; i <= n; i++) if (L[i] ~ /^distributionUrl/ && match(L[i], /gradle-[0-9][0-9A-Za-z.-]*-(bin|all)/)) { v = substr(L[i], RSTART + 7, RLENGTH - 11); emit("B", "wrapper", "gradle " v, wrapper ":" i); break }
    if (v == "") emit("B", "wrapper", "not found", "-")
  } else emit("B", "wrapper", "not found", "-")
  if (NM) {
    list = ""; for (i = 1; i <= NM && i <= 12; i++) list = list (i > 1 ? ", " : "") MOD[i]
    if (NM > 12) list = list ", +" (NM - 12) " more"
    emit("B", "modules", NM ": " list (DYN ? " (settings adds more in code, line " DYNLINE ")" : ""), settings ":" MODLINE)
  } else if (settings == "") emit("B", "modules", "not found", "-")
  else if (DYN) emit("B", "modules", "not found", settings ":" DYNLINE)
  else emit("B", "modules", "none (single project)", settings ":1")

  if (rootbuild != "") { n = readfile(rootbuild); scanbuild(rootbuild, n, 2) }
  if (settings != "") { n = readfile(settings); scanbuild(settings, n, 0) }
  if (props != "") scankeys(props)
  k = split(ENVIRON["PF_CONV"], cf, "\n")
  for (i = 1; i <= k && i <= 40; i++) if (cf[i] != "") { n = readfile(cf[i]); scanbuild(cf[i], n, 1); if (CONVSRC == "") CONVSRC = cf[i] ":1" }
  if (module != "") {
    f = modulefile(module)
    if (f != "") { n = readfile(f); scanbuild(f, n, 0); gradlemodule(f, n); TARGET = f }
    else emit("M", "build file", "not found", "-")
    if (SHARED != "") emit("M", "shared configuration", SHARED " block in the root build file applies to this module", SHAREDSRC)
  }
  for (i = 1; i <= NM; i++) {
    dir = MOD[i]; gsub(/:/, "/", dir); f = modulefile(dir); if (f == "") continue
    print "F|" f
    if (f != TARGET) { n = readfile(f); scanbuild(f, n, 0) }
  }
  javaout()
  if (BOOT != "") emit("B", "spring boot", BOOT, BOOTSRC); else emit("B", "spring boot", "not found", "-")
  if (catalog != "" && (NCV || NCL)) { emit("B", "versions in", "version catalog (" NCV " versions, " NCL " libraries)", catalog ":" CATLINE); k = 1 } else k = 0
  if (EXTSRC != "") { emit("B", "versions in", "ext block", EXTSRC); k++ }
  if (PROPCOUNT) { emit("B", "versions in", "gradle.properties (" PROPCOUNT " version keys)", PROPSRC); k++ }
  if (CONVSRC != "") emit("B", "convention plugins", "present", CONVSRC)
  if (!k) emit("B", "versions in", "not found", "-")
  testout()
}

# ---- Maven ----
function scanpom(f, n, root,   i, s, v, pend, inparent) {
  XIN = 0; pend = 0; inparent = 0
  for (i = 1; i <= n; i++) {
    s = xcomment(L[i]); if (s ~ /^[ \t]*$/) continue
    if (root) {
      if ((v = xval(s, "module")) != "") { MOD[++NM] = v; if (!MODLINE) MODLINE = i }
      if (PROPSRC == "" && s ~ /<properties>/) PROPSRC = f ":" i
      if (DMSRC == "" && s ~ /<dependencyManagement>/) DMSRC = f ":" i
      if (s ~ /<parent>/) { inparent = 1; PARENTSRC = f ":" i }
      if (inparent && PARENT == "" && (v = xval(s, "artifactId")) != "") PARENT = v
      if (s ~ /<\/parent>/) inparent = 0
    }
    javascan(s, f, i, "pom"); testscan(s, f, i)
    if (BOOT == "") {
      if (s ~ /<artifactId>spring-boot-(starter-parent|dependencies)</) pend = i
      else if (pend && i - pend <= 3 && (v = xval(s, "version")) != "") { setboot(v, f ":" i); pend = 0 }
      if ((v = xval(s, "spring-boot\\.version")) != "" || (v = xval(s, "spring\\.boot\\.version")) != "") setboot(v, f ":" i)
    } else if (BOOT ~ /^\$/ && ((v = xval(s, "spring-boot\\.version")) != "" || (v = xval(s, "spring\\.boot\\.version")) != "")) { BOOT = v; BOOTSRC = f ":" i }
  }
}
function mavenmodule(f, n,   i, s, v, indep, inpl, psub, g, a, ver, sc, dl, np, nd) {
  emit("M", "build file", f " (" n " lines)", f ":1")
  XIN = 0; indep = 0; inpl = 0; np = 0; nd = 0
  for (i = 1; i <= n; i++) {
    s = xcomment(L[i]); if (s ~ /^[ \t]*$/) continue
    if (s ~ /<plugin>/) { inpl = 1; psub = 0; g = a = ver = ""; dl = i }
    if (inpl) {
      if (s ~ /<(configuration|executions|dependencies)>/) psub = 1
      if (!psub) {
        if (g == "" && (v = xval(s, "groupId")) != "") g = v
        if (a == "" && (v = xval(s, "artifactId")) != "") { a = v; dl = i }
        if (ver == "" && (v = xval(s, "version")) != "") ver = v
      }
      if (s ~ /<\/plugin>/) { inpl = 0; np++; if (np <= 12) emit("M", "plugin", (g != "" ? g ":" : "") a (ver != "" ? " " ver : ""), f ":" dl) }
      continue
    }
    if (s ~ /<dependency>/) { indep = 1; g = a = ver = sc = ""; dl = i }
    if (indep) {
      if ((v = xval(s, "groupId")) != "") g = v
      if ((v = xval(s, "artifactId")) != "") { a = v; dl = i }
      if ((v = xval(s, "version")) != "") ver = v
      if ((v = xval(s, "scope")) != "") sc = v
      if (s ~ /<\/dependency>/) { indep = 0; if (sc == "test") { nd++; if (nd <= 12) emit("M", "test dependency", g ":" a (ver != "" ? ":" ver : ""), f ":" dl) } }
    }
  }
  if (np > 12) emit("M", "plugin", "+" (np - 12) " more", f)
  if (nd > 12) emit("M", "test dependency", "+" (nd - 12) " more", f)
  if (!np) emit("M", "plugin", "not found", "-")
  if (!nd) emit("M", "test dependency", "not found", "-")
}
function maven(   n, i, v, f, list, k) {
  print "F|pom.xml"
  n = readfile("pom.xml"); scanpom("pom.xml", n, 1)
  if (factsoff) { for (i = 1; i <= NM; i++) if (exists(MOD[i] "/pom.xml")) print "F|" MOD[i] "/pom.xml"; return }
  emit("B", "build tool", "maven", "pom.xml:1")
  if (wrapper != "") {
    k = readfile(wrapper); v = ""
    for (i = 1; i <= k; i++) if (L[i] ~ /^distributionUrl/ && match(L[i], /apache-maven-[0-9][0-9A-Za-z.-]*-bin/)) { v = substr(L[i], RSTART + 13, RLENGTH - 17); emit("B", "wrapper", "maven " v, wrapper ":" i); break }
    if (v == "") emit("B", "wrapper", "not found", "-")
  } else emit("B", "wrapper", "not found", "-")
  if (NM) {
    list = ""; for (i = 1; i <= NM && i <= 12; i++) list = list (i > 1 ? ", " : "") MOD[i]
    if (NM > 12) list = list ", +" (NM - 12) " more"
    emit("B", "modules", NM ": " list, "pom.xml:" MODLINE)
  } else emit("B", "modules", "none (single module)", "pom.xml:1")
  if (module != "") {
    f = module "/pom.xml"
    if (exists(f)) { n = readfile(f); scanpom(f, n, 0); mavenmodule(f, n); TARGET = f }
    else emit("M", "build file", "not found", "-")
  }
  for (i = 1; i <= NM; i++) {
    f = MOD[i] "/pom.xml"; if (!exists(f)) continue
    print "F|" f
    if (f != TARGET) { n = readfile(f); scanpom(f, n, 0) }
  }
  javaout()
  if (BOOT != "") emit("B", "spring boot", BOOT, BOOTSRC); else emit("B", "spring boot", "not found", "-")
  k = 0
  if (PARENT != "") { emit("B", "versions in", "parent pom " PARENT, PARENTSRC); k++ }
  if (PROPSRC != "") { emit("B", "versions in", "pom properties", PROPSRC); k++ }
  if (DMSRC != "") { emit("B", "versions in", "dependencyManagement", DMSRC); k++ }
  if (!k) emit("B", "versions in", "not found", "-")
  testout()
}

function javaout(   i) {
  if (!NJ) { emit("B", "java level", "not found", "-"); return }
  for (i = 1; i <= NJ && i <= 4; i++) emit("B", "java level", JVAL[i], JSRC[i])
  if (NJ > 4) emit("B", "java level", "+" (NJ - 4) " more distinct values in other build files", "-")
}
function testout(   j, c) {
  c = 0
  for (j = 1; j <= NT; j++) if (j in TSRC) { c++; emit("B", "test stack", TNAME[j], TSRC[j]) }
  if (!c) emit("B", "test stack", "not found", "-")
}
function tlib(name, re) { NT++; TNAME[NT] = name; TRE[NT] = re }

BEGIN {
  SQ = sprintf("%c", 39)
  tlib("junit 5 (jupiter)", "junit-jupiter|org\\.junit\\.jupiter|junit-bom")
  tlib("junit 4", "junit:junit|<artifactId>junit<|name:[ \t]*[\"" SQ "]junit[\"" SQ "]")
  tlib("spring-boot-starter-test", "spring-boot-starter-test")
  tlib("mockito", "mockito"); tlib("mockk", "io\\.mockk|mockk"); tlib("assertj", "assertj"); tlib("hamcrest", "hamcrest")
  tlib("testng", "testng"); tlib("spock", "spockframework|spock-core"); tlib("kotest", "kotest")
  tlib("testcontainers", "testcontainers"); tlib("wiremock", "wiremock"); tlib("rest-assured", "rest-assured")
  if (tool == "maven" && !exists("pom.xml")) tool = "none"
  if (tool == "gradle") gradle()
  else if (tool == "maven") maven()
  else if (!factsoff) {
    emit("B", "build tool", "not found", "-"); emit("B", "wrapper", "not found", "-"); emit("B", "modules", "not found", "-")
    emit("B", "java level", "not found", "-"); emit("B", "spring boot", "not found", "-"); emit("B", "versions in", "not found", "-")
    emit("B", "test stack", "not found", "-")
    if (module != "") emit("M", "build file", "not found", "-")
  }
}' 2>/dev/null)
fi

BUILD_LINES=""; MODULE_LINES=""; NEWER=""
while IFS= read -r line; do
  case "$line" in
    "B|"*) BUILD_LINES+="${line#B|}"$'\n';;
    "M|"*) MODULE_LINES+="${line#M|}"$'\n';;
    "F|"*) f="${line#F|}"; [ -z "$NEWER" ] && [ -f "$REPORT_FILE" ] && [ "$f" -nt "$REPORT_FILE" ] && NEWER="$f";;
  esac
done <<EOF
$FACTS
EOF

# ---------- == setup ----------
STOP=0
echo "== setup"
if [ ! -f "$REPORT_FILE" ]; then echo "SETUP: MISSING"; STOP=1
else
  RESULT=""; n=0
  while IFS= read -r l && [ $n -lt 12 ]; do
    n=$((n + 1))
    case "$l" in *"Result: **"*) RESULT="${l#*Result: \*\*}"; RESULT="${RESULT%%\*\**}"; break;; esac
  done < "$REPORT_FILE"
  case "$RESULT" in
    PASS|"PASS WITH WARNINGS")
      if [ -n "$NEWER" ] && [ -n "$RESUME" ]; then
        echo "SETUP: $RESULT, report older than $NEWER (accepted on a resume: the task may have changed that file; the verify command below checks the build. Run scripts/setup-check.sh before the next new task)"
      elif [ -n "$NEWER" ]; then echo "SETUP: STALE ($NEWER is newer than $REPORT_FILE)"; STOP=1
      else echo "SETUP: $RESULT"; fi;;
    *) echo "SETUP: FAIL"; STOP=1;;
  esac
fi
[ $STOP -eq 1 ] && echo "STOP: run scripts/setup-check.sh and start again"
# A stopped run ends the turn, so a resume does not spend output on the task files.
[ $STOP -eq 1 ] && [ -n "$RESUME" ] && exit 0

# ---------- == unfinished (skipped for --resume: the folder is already chosen) ----------
UNFINISHED=()
if [ -z "$RESUME" ]; then
  echo "== unfinished"
  PLANS=()
  for p in "$WORK"/*/plan.md; do
    [ -f "$p" ] || continue
    if [ -s "$p" ]; then PLANS+=("$p"); else UNFINISHED+=("${p%/plan.md} | unknown (plan.md is empty) | open the folder"); fi
  done
  if [ ${#PLANS[@]} -gt 0 ]; then
    OPEN=$(awk '
  function flush(   s, w) {
    if (file == "") return
    s = (st != "") ? st : fst
    w = toupper(s); sub(/[^A-Z].*$/, "", w)
    if (w != "DONE") {
      if (s == "") s = "unknown (no Handoff block)"
      if (na == "") na = "open plan.md"
      if (length(na) > 140) na = substr(na, 1, 137) "..."
      sub(/\/plan\.md$/, "", file); print file " | " s " | " na
    }
  }
  FNR == 1 { flush(); file = FILENAME; inh = 0; st = ""; na = ""; fst = "" }
  { sub(/\r$/, "") }
  /^## / { inh = ($0 ~ /^## Hand-?off[ \t]*$/) }
  /^[-* \t]*Status:/ {
    v = $0; sub(/^[-* \t]*Status:[ \t]*/, "", v); sub(/[ \t]+$/, "", v)
    if (inh) st = v; else if (fst == "") fst = v
  }
  inh && /^[-* \t]*Next action:/ { na = $0; sub(/^[-* \t]*Next action:[ \t]*/, "", na); sub(/[ \t]+$/, "", na) }
  END { flush() }' "${PLANS[@]}" 2>/dev/null)
    while IFS= read -r l; do [ -n "$l" ] && UNFINISHED+=("$l"); done <<EOF
$OPEN
EOF
  fi
  u=${#UNFINISHED[@]}
  if [ "$u" -eq 0 ]; then echo "none"
  else
    # Folder names start with the date, so the last entries are the newest: show those first.
    i=$((u - 1)); shown=0
    while [ $i -ge 0 ] && [ $shown -lt $MAX_UNFINISHED ]; do echo "${UNFINISHED[$i]}"; i=$((i - 1)); shown=$((shown + 1)); done
    [ "$u" -gt $MAX_UNFINISHED ] && echo "... $((u - MAX_UNFINISHED)) older unfinished folders not shown (they are under $WORK/)"
  fi
fi

# ---------- == rules: every active line, never capped (a hard boundary must not be cut off) ----------
echo "== rules"
RULE_LINES=""
if [ -f "$RULES" ]; then
  RULE_LINES=$(awk '
    {
      sub(/\r$/, ""); s = $0; out = ""
      while (1) {                              # HTML comments hold the examples; they may span lines
        if (inc) { e = index(s, "-->"); if (!e) { s = ""; break } s = substr(s, e + 3); inc = 0 }
        b = index(s, "<!--"); if (!b) break
        out = out substr(s, 1, b - 1); s = substr(s, b + 4); inc = 1
      }
      out = out s; sub(/[ \t]+$/, "", out)
      # A rule is a list item, whatever its keyword, marker ("-", "*", "+", "1.") or indentation. Items that start
      # with a backtick describe the format ("- `- path: <glob>`"). Paragraphs and headings are explanation.
      r = out; sub(/^[ \t]+/, "", r)
      if (r !~ /^([-*+]|[0-9]+[.)])[ \t]+[^ \t`]/) next
      sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", r)
      # the hook reads "- path: " and "- command: " at the start of a line only
      if (r ~ /^(path|command):/ && out !~ /^- (path|command): /) r = r "   [NOT enforced by the hook: write this line as \"- path: ...\" or \"- command: ...\" starting in the first column]"
      print NR "\t- " r
    }' "$RULES" 2>/dev/null)
fi
if [ -z "$RULE_LINES" ]; then echo "none"
else
  while IFS= read -r l; do printf '%s\n' "${l#*$'\t'}"; done <<EOF
$RULE_LINES
EOF
fi

# ---------- == build, == module ----------
if [ -z "$RESUME" ]; then
  echo "== build"
  [ -n "$BUILD_LINES" ] || BUILD_LINES="build facts | not found (the awk scan did not run; read the build files) | -"$'\n'
  printf '%s' "$BUILD_LINES"
  if [ -n "$MODULE" ]; then
    echo "== module $MODULE"
    printf '%s' "$MODULE_LINES"
  fi
fi

# ---------- --resume: the state of one task ----------
if [ -n "$RESUME" ]; then
  STATE=$(awk -v q='`' '
  function command(b,   rest, c, t) {         # the command that proves a step: after "verify:", else the first command in backticks
    c = ""
    if (match(b, /[Vv]erif[a-z ]*:/)) {
      rest = substr(b, RSTART + RLENGTH)
      if (match(rest, q "[^" q "]+" q)) c = substr(rest, RSTART + 1, RLENGTH - 2)
    }
    if (c == "") {
      t = b
      while (match(t, q "[^" q "]+" q)) {
        rest = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH)
        if (rest ~ /^(scripts\/|java scripts\/|bash scripts\/|\.\/gradlew|\.\/mvnw|gradle |mvn |git )/) { c = rest; break }
      }
    }
    return c
  }
  { sub(/\r$/, "") }
  /^## / { inh = ($0 ~ /^## Hand-?off[ \t]*$/); instep = 0 }
  inh {
    H[++nh] = $0
    if ($0 ~ /Last closed step:/ && match($0, /Last closed step:[ \t]*(step[ \t]*)?[0-9]+/)) { last = substr($0, RSTART, RLENGTH); sub(/^.*[^0-9]/, "", last) }
    next
  }
  /^[ \t]*([0-9]+[.)]|[-*])[ \t]+\[[ xX!]\]/ {
    ns++; S[ns] = $0; instep = 1
    M[ns] = substr($0, index($0, "[") + 1, 1)
    num = $0; sub(/^[ \t]*/, "", num); N[ns] = (num ~ /^[0-9]/) ? num + 0 : ""
    next
  }
  instep && /^[ \t]*$/ { instep = 0 }
  instep { S[ns] = S[ns] "\n" $0 }
  END {
    print "== handoff"
    if (nh) { for (i = 1; i <= nh; i++) if (H[i] != "" || i < nh) print H[i] } else print "not found: plan.md has no Handoff block"
    print "== open steps"
    c = 0
    for (i = 1; i <= ns; i++) if (M[i] == " " || M[i] == "!") { print S[i]; c++ }
    if (!ns) print "not found: plan.md has no step lines of the form \"N. [ ] ...\"; read plan.md"
    else if (!c) print "none"
    pick = 0
    if (last != "") for (i = 1; i <= ns; i++) if (N[i] != "" && N[i] == last + 0 && M[i] != " " && M[i] != "!") pick = i
    if (!pick) for (i = 1; i <= ns; i++) if (M[i] == "x" || M[i] == "X") pick = i
    if (!pick) print "V|none: no step is finished yet"
    else {
      cmd = command(S[pick]); label = (N[pick] != "") ? "step " N[pick] : "last finished step"
      if (cmd != "") print "V|" label ": " cmd
      else { line = S[pick]; sub(/\n.*/, "", line); print "V|not found: " label " names no command. The step reads: " line }
    }
  }' "$FOLDER/plan.md" 2>/dev/null)
  VERIFY=""
  while IFS= read -r l; do
    case "$l" in "V|"*) VERIFY+="${l#V|}"$'\n';; *) printf '%s\n' "$l";; esac
  done <<EOF
$STATE
EOF
  show_file "$FOLDER/facts.md"
  show_file "$FOLDER/decisions.md"
  show_file "$FOLDER/issues.md"
  echo "== verify (run it and compare with the result recorded in the Handoff block)"
  printf '%s' "${VERIFY:-not found: plan.md could not be read}"
  [ -n "$VERIFY" ] || echo
  exit 0
fi

# ---------- == task: the working folder ----------
if [ -n "$TASK" ]; then
  echo "== task"
  SLUG=$(printf '%s\n' "$TASK" | LC_ALL=C sed -e 'y/ABCDEFGHIJKLMNOPQRSTUVWXYZ/abcdefghijklmnopqrstuvwxyz/' -e 's/[^a-z0-9][^a-z0-9]*/-/g')
  SLUG="${SLUG#-}"; SLUG="${SLUG%-}"; SLUG="${SLUG:0:60}"; SLUG="${SLUG%-}"
  [ -n "$SLUG" ] || SLUG=task
  TODAY=$(date +%Y-%m-%d)
  DIR="$WORK/$TODAY-$SLUG"
  # An unfinished folder with the same slug from another day is the same task: point at it instead of starting a twin.
  TWIN=""; OPEN_TODAY=0
  for l in ${UNFINISHED[@]+"${UNFINISHED[@]}"}; do
    case "${l%% | *}" in
      "$DIR") OPEN_TODAY=1;;
      "$WORK"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$SLUG") TWIN="${l%% | *}";;
    esac
  done
  # Today's folder for this slug is finished: the new task gets the next free number, so that no second call is needed.
  n=2
  while [ $STOP -eq 0 ] && [ -d "$DIR" ] && [ $OPEN_TODAY -eq 0 ] && [ -s "$DIR/plan.md" ] && [ $n -le 30 ]; do
    DIR="$WORK/$TODAY-$SLUG-$n"; n=$((n + 1))
    for l in ${UNFINISHED[@]+"${UNFINISHED[@]}"}; do [ "${l%% | *}" = "$DIR" ] && OPEN_TODAY=1; done
  done
  if [ $STOP -eq 1 ]; then echo "not created: the setup gate says STOP"
  elif [ -d "$DIR" ] && [ $OPEN_TODAY -eq 0 ] && [ -s "$DIR/plan.md" ]; then echo "$DIR/ exists and is DONE (nothing overwritten); a new task needs another slug, for example --task $SLUG-2"
  elif [ -d "$DIR" ]; then echo "$DIR/ exists (nothing overwritten); to continue it: scripts/preflight.sh --resume $DIR"
  elif [ -n "$TWIN" ]; then echo "$TWIN/ exists (unfinished, same slug; nothing created); resume it or choose another slug"
  elif ! mkdir -p "$DIR" 2>/dev/null; then echo "not created: cannot write $DIR"; exit 1
  else
    NFACTS=0; MISSING=""
    {
      echo "# Facts (every line: fact - source - value)"
      echo
      echo "## Build (scripts/preflight.sh, $TODAY)"
      while IFS= read -r l; do
        [ -n "$l" ] || continue
        fact="${l%% | *}"; rest="${l#* | }"; src="${rest##* | }"; value="${rest% | *}"
        if [ "$value" = "not found" ]; then MISSING+="$fact, "; else echo "- $fact - $src - $value"; NFACTS=$((NFACTS + 1)); fi
      done <<EOF
$BUILD_LINES
EOF
      if [ -n "$MODULE" ]; then
        echo
        echo "## Module $MODULE (scripts/preflight.sh, $TODAY)"
        while IFS= read -r l; do
          [ -n "$l" ] || continue
          fact="${l%% | *}"; rest="${l#* | }"; src="${rest##* | }"; value="${rest% | *}"
          if [ "$value" = "not found" ]; then MISSING+="$MODULE $fact, "; else echo "- $fact - $src - $value"; NFACTS=$((NFACTS + 1)); fi
        done <<EOF
$MODULE_LINES
EOF
      fi
      if [ -n "$RULE_LINES" ]; then
        echo
        echo "## Team rules (constraints)"
        while IFS= read -r l; do r="${l#*$'\t'}"; echo "- rule - $RULES:${l%%$'\t'*} - ${r#- }"; done <<EOF
$RULE_LINES
EOF
      fi
      if [ -n "$MISSING" ]; then
        echo
        echo "## Not found by preflight (read the build file or ask at G1; not facts yet)"
        echo "- ${MISSING%, }"
      fi
    } > "$DIR/facts.md"
    {
      echo "# Decisions (append-only: question, options offered, answer, who decided, reason)"
      echo
      echo "| # | Question | Options offered (recommended marked) | Answer | Decided by | Reason |"
      echo "|---|---|---|---|---|---|"
    } > "$DIR/decisions.md"
    {
      echo "# Issues found, out of scope for this task (append-only: severity, where, why it matters, suggested owner)"
      echo
    } > "$DIR/issues.md"
    # The Handoff lines come from the protocol file, so the skeleton follows that format when the format changes.
    HANDOFF=""
    [ -f "$PROTOCOL" ] && HANDOFF=$(awk -v today="$TODAY" '
      { sub(/\r$/, "") }
      !inb && /^## Handoff[ \t]*$/ { inb = 1; next }
      inb && /^- / {
        key = $0; sub(/^- /, "", key); sub(/:.*$/, "", key)
        if (key == "Status") print "- Status: executing"
        else if (key == "Last closed step") print "- Last closed step: none"
        else if (key == "Next action") print "- Next action: G1 - \"complete facts.md, then show the facts and the open questions\""
        else if (key == "Open questions") print "- Open questions: not listed yet"
        else { gsub(/<yyyy-mm-dd>/, today); print }
        next
      }
      inb { exit }' "$PROTOCOL" 2>/dev/null)
    case "$HANDOFF" in
      *"- Status: executing"*) ;;
      *) HANDOFF="- Status: executing
- Last closed step: none
- Next action: G1 - \"complete facts.md, then show the facts and the open questions\"
- Open questions: not listed yet
- Session: agent=<agent name>, model=<name as shown in the picker>, client=<IntelliJ Copilot x.y.z>, date=$TODAY, by=<user>";;
    esac
    {
      echo "# Plan: $SLUG"
      echo
      echo "<!-- One numbered line per step; --resume reads the command after \"verify:\"."
      echo "N. [ ] what - tool: recipe | script | manual - verify: \`command\` - result: its last one-line result"
      echo "   COMMIT POINT: suggested message"
      echo "[ ] open, [x] done, [!] blocked -->"
      echo
      echo "## Steps"
      echo
      echo "## Handoff"
      printf '%s\n' "$HANDOFF"
    } > "$DIR/plan.md"
    echo "$DIR/ created: facts.md ($NFACTS facts from the sections above; add to it, do not rewrite it), decisions.md, plan.md, issues.md"
  fi
fi
exit 0
