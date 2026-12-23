#!/usr/bin/env bash
# Shared build-tool detection. Source this; do not run it.
#   source "$(dirname "$0")/lib.sh"
# Sets: BUILD (gradle|maven), BW (wrapper command), OFFLINE flag, and helpers gradle_path / maven_pl.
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
  $BW -q projects 2>/dev/null | grep -oE "Project '(:[^']+)'" | sed -E "s/Project '(.*)'/\1/" | sort -u
}
