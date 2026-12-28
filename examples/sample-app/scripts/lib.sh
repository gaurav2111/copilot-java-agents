#!/usr/bin/env bash
# Shared build-tool detection. Source this; do not run it.
#   source "$(dirname "$0")/lib.sh"
# Sets: BUILD (gradle|maven), BW (wrapper command), OFFLINE flag; helpers: gradle_path, gradle_dir, gradle_projects,
# maven_pl, maven_nopom, build_cause, is_version, online_cmd, crlf_advice.
# Gradle is the default when both are present. Override with BUILD_TOOL=maven|gradle.
#
# AGENT_GRADLE_FLAGS (optional, Gradle only): extra flags for the compile and test invocations, the two calls an agent
# repeats most, for example  AGENT_GRADLE_FLAGS="--configuration-cache --parallel".  Set it only after the team has
# checked that the build supports those flags; nothing here probes for them. It reaches scripts/compile-errors.sh and
# scripts/test-summary.sh as GRADLE_FLAGS, and their summary line shows it (FLAGS_NOTE). No other script uses it:
# dependency reports, the JDK check and OpenRewrite always see the build exactly as it is configured.
detect_build_tool() {
  if [ -n "${BUILD_TOOL:-}" ]; then BUILD="$BUILD_TOOL"
  elif [ -f settings.gradle ] || [ -f settings.gradle.kts ] || [ -f gradlew ]; then BUILD=gradle
  elif [ -f pom.xml ]; then BUILD=maven
  else echo "No settings.gradle(.kts), gradlew or pom.xml here. Run scripts from the repository root." >&2; exit 2; fi

  if [ "$BUILD" = gradle ]; then
    if [ -x ./gradlew ]; then BW=./gradlew; else BW=gradle; fi
    OFFLINE="${BUILD_OFFLINE---offline}"           # set BUILD_OFFLINE="" to allow downloads (no colon: empty must count as set)
    BUILD_DIR=build
    GRADLE_FLAGS="${AGENT_GRADLE_FLAGS:-}"
    FLAGS_NOTE=""; [ -n "$GRADLE_FLAGS" ] && FLAGS_NOTE=" flags=[$GRADLE_FLAGS]"
  else
    if [ -x ./mvnw ]; then BW=./mvnw; else BW=mvn; fi
    OFFLINE="${BUILD_OFFLINE--o}"
    BUILD_DIR=target
    GRADLE_FLAGS=""; FLAGS_NOTE=""
  fi
  export BUILD BW OFFLINE BUILD_DIR
}

# ":order-service" or "order-service" or "services/order" -> ":order-service" / ":services:order"
# "", "." and ":" name the root project (a single-project build): the path is empty, so "${P}:test" is ":test".
gradle_path() {
  local m="${1:-}"; m="${m#./}"; m="${m%/}"; m="${m#:}"
  [ -z "$m" ] || [ "$m" = "." ] && { echo ""; return; }
  m="${m//\//:}"; echo ":$m"
}
# Gradle project path -> directory ("services/order"; "." for the root project)
gradle_dir() { local m; m="$(gradle_path "$1")"; m="${m#:}"; [ -z "$m" ] && { echo "."; return; }; echo "${m//://}"; }

# Maven "-pl module -am" or empty
maven_pl() { local m="${1:-}"; [ -n "$m" ] && echo "-pl $m -am" || echo ""; }

# List Gradle subproject paths (":a", ":a:b"); root excluded. Costs one Gradle invocation on every call and nothing
# is cached, so call it at most once per script. The dependency scripts do not need it (scripts/deps-init.gradle).
gradle_projects() {
  # shellcheck disable=SC2086
  $BW -q $OFFLINE projects 2>/dev/null | grep -oE "Project '(:[^']+)'" | sed -E "s/Project '(.*)'/\1/" | sort -u
}

# is_version <x> <y>: in "x:y", is y a version, so that x is an artifact and its group is missing? True for
# "snakeyaml:1.30", "json:20231013" and "guava:30-jre", not for "org.webjars:3d-force-graph": a group has a dot.
is_version() {
  case "$2" in
    "") return 0;;
    [0-9]*.*) return 0;;
    [0-9]*[!0-9]*) case "$1" in *.*) return 1;; esac; return 0;;
    [0-9]*) return 0;;
  esac
  return 1
}

# online_cmd <script and its arguments>: the same call with downloads allowed, as the user types it. The configuration
# goes with it: without it the online run would fetch, and check, another classpath.
online_cmd() { echo "bash -c \"BUILD_OFFLINE= ${GRADLE_CONFIGURATION:+GRADLE_CONFIGURATION=$GRADLE_CONFIGURATION }$1\""; }

# maven_nopom < <output of a Maven call without -q>: the dependencies whose POM Maven could not read, one "g:a:v" per
# line. Maven warns ("The POM for g:a:jar:v is missing, no dependency information available"; "is invalid" likewise),
# goes on with exit status 0 and lists nothing below such an entry.
maven_nopom() {
  tr -d '\r' | sed -nE 's/^\[WARNING\] The POM for ([^: ]+:[^: ]+):([^ ]+) is (missing|invalid).*/\1:\2/p' |
    awk -F: '{ c = $1 ":" $2 ":" $NF; if (!seen[c]++) print c }'
}

# build_cause < <output of a failed build-tool call>: the lines that name the cause, six at most, or the first four lines
# when none of the known words is there. Maven puts the artifact it cannot get at the end of one long line.
build_cause() {
  local all c; all=$(tr -d '\r')
  c=$(grep -E 'What went wrong|Could not resolve|Could not find|No cached version|was not found in any|Failed to execute goal|Non-resolvable' -A2 <<< "$all" |
      grep -vE '^--$|^\[ERROR\][[:space:]]*$|[Rr]e-run Maven|\[Help [0-9]+\] http|For more information about the errors' | awk 'NF && !seen[$0]++' | head -n 6 | cut -c1-500)
  [ -z "$c" ] && c=$(grep -v '^[[:space:]]*$' <<< "$all" | head -n 4 | cut -c1-500)
  printf '%s' "$c"
}

# crlf_advice <output of a failed build-tool call>: prints one line of advice and returns 0 when the start script
# (./gradlew, ./mvnw) is saved with Windows line endings AND that output shows that the script did not start: the
# shell said so, or nothing of the build tool's own output is there. A start script with such endings that does start
# is not blamed for a failure that has another cause. The text goes in as a here-string: behind a pipe, grep -q ends
# at the first match, and with pipefail the writer it cut off would turn "found" into "not found".
crlf_advice() {
  case "${BW:-}" in ./*) ;; *) return 1;; esac
  head -n 1 "$BW" 2>/dev/null | grep -q $'\r' || return 1
  if grep -qE "bad interpreter|[\\]r': command not found" <<< "$1" ||
     ! grep -qE 'FAILURE: |What went wrong|BUILD (SUCCESSFUL|FAILED|FAILURE|SUCCESS)|Could not |\[ERROR\]|\[INFO\]|> Task |Welcome to Gradle|Apache Maven' <<< "$1"; then
    echo "${BW#./} has Windows line endings (CR LF): save it with LF and add '${BW#./} text eol=lf' to .gitattributes"
    return 0
  fi
  return 1
}
