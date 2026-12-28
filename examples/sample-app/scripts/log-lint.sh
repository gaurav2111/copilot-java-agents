#!/usr/bin/env bash
# Gate for log statements before a COMMIT POINT. Exits 2 when something must not ship, 1 on warnings only.
# Usage: scripts/log-lint.sh [--counts] [path ...]   (default: files changed in the working tree + staged; scripts/, build/ and tests are skipped)
#   scripts/log-lint.sh                        # git diff against HEAD
#   scripts/log-lint.sh order-service/src/main  # a tree
#   scripts/log-lint.sh order-service --counts  # one line per kind ("3 WARN concat") instead of one line per finding: a baseline
# One awk process reads every file. The patterns use only what every awk and grep has: no \b, no \s, no Perl syntax
# (grep -P is missing from the grep of macOS, and \b means backspace inside an awk pattern).
set -uo pipefail
COUNTS=0; PATHS=(); NP=0
for a in "$@"; do if [ "$a" = "--counts" ]; then COUNTS=1; else PATHS[$NP]="$a"; NP=$((NP + 1)); fi; done
{
  if [ $NP -gt 0 ]; then
    find "${PATHS[@]}" \( -name build -o -name target -o -name .gradle -o -name .git -o -name node_modules -o -name scripts \) -prune -o -name '*.java' -print 2>/dev/null
  else
    git diff --name-only HEAD -- '*.java' 2>/dev/null; git diff --name-only --cached -- '*.java' 2>/dev/null
  fi
} | sort -u | LC_ALL=C awk -v counts="$COUNTS" '
  BEGIN {
    W = "(^|[^A-Za-z0-9_])"                                   # start of a word
    CALL  = W "(log|logger|LOG|LOGGER)\\.(trace|debug|info|warn|error)[ \t]*\\("
    CALLI = W "(log|logger|LOG|LOGGER)\\.(info|warn|error)[ \t]*\\("
    # compared with the lower-cased rest of the line, so the words match in any case
    PII = "(^|[^a-z0-9_])(password|passwd|pwd|secret|token|apikey|api_key|authorization|bearer|cookie|ssn|credit[_-]?card|cardnumber|cvv|iban|account[_-]?number)([^a-z0-9_]|$)"
    CONCAT  = CALL "[ \t]*\"[^\"]*\"[ \t]*\\+"
    PAYLOAD = W "(request|response|body|entity|payload|headers)([^A-Za-z0-9_]|$)"
    LOOP = W "(for|while)[ \t]*\\(|\\.forEach\\("
  }
  # scripts/*.java are CLI tools and print on purpose
  $0 == "" || $0 ~ /\/src\/test\// || $0 ~ /(^|\/)(scripts|build|target|\.gradle)\// { next }
  {
    f = $0; candidates++; n1 = n2 = n3 = n4 = n5 = 0; nr = 0; prevloop = 0
    while ((getline line < f) > 0) {
      nr++; sub(/\r$/, "", line); at = f ":" nr ":" line
      call = match(line, CALL) ? RSTART + RLENGTH : 0
      # 1. personal data / secrets in a log call (block)
      if (call && tolower(substr(line, call)) ~ PII) r1[++n1] = "BLOCK pii-in-log " at
      # 2. System.out / printStackTrace (block)
      if (line ~ /System\.(out|err)\.print|\.printStackTrace\(/) r2[++n2] = "BLOCK sysout " at
      # 3. string concatenation in a log call (warn; recipe-fixable)
      if (call && line ~ CONCAT) r3[++n3] = "WARN concat " at
      # 4. whole-object logging (warn)
      calli = match(line, CALLI) ? RSTART + RLENGTH : 0
      if (calli && substr(line, calli) ~ PAYLOAD && line !~ /\.(id|getId|size)\(/) r4[++n4] = "WARN payload " at
      # 5. INFO+ inside an obvious loop: the loop starts on the previous line, or earlier on the same line (warn)
      loop = match(line, LOOP) ? RSTART : 0
      if (calli && (prevloop || (loop && loop < calli))) r5[++n5] = "WARN info-in-loop " at
      prevloop = loop
    }
    close(f)
    if (counts) { c1 += n1; c2 += n2; c3 += n3; c4 += n4; c5 += n5 }
    else {
      for (i = 1; i <= n1; i++) print r1[i]
      for (i = 1; i <= n2; i++) print r2[i]
      for (i = 1; i <= n3; i++) print r3[i]
      for (i = 1; i <= n4; i++) print r4[i]
      for (i = 1; i <= n5; i++) print r5[i]
    }
    if (n1 + n2) block = 1
    if (n3 + n4 + n5) warn = 1
  }
  END {
    if (counts && candidates) {
      if (c1) print c1 " BLOCK pii-in-log"; if (c2) print c2 " BLOCK sysout"
      if (c3) print c3 " WARN concat"; if (c4) print c4 " WARN payload"; if (c5) print c5 " WARN info-in-loop"
    }
    exit candidates == 0 ? 3 : block ? 2 : warn ? 1 : 0
  }'
case "${PIPESTATUS[2]}" in
  3) echo "LOG LINT: no Java files to check"; exit 0;;
  2) echo "LOG LINT: BLOCK (fix the BLOCK lines before the commit point)"; exit 2;;
  1) echo "LOG LINT: warnings only"; exit 1;;
esac
echo "LOG LINT: clean"; exit 0
