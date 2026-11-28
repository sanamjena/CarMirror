#!/usr/bin/env bash
# Runs xcodebuild with the given arguments, saves the log, and turns compile errors and
# test failures into GitHub annotations so they show up on the run page.
# Usage: xcodebuild-annotate.sh <log-file> <xcodebuild args...>
set -u
log="$1"; shift
xcodebuild "$@" > "$log" 2>&1
status=$?

root="${GITHUB_WORKSPACE:-$PWD}/"
problems=$(grep -E "error:|Test Case .* failed|\*\* (BUILD|TEST) FAILED" "$log" \
  | sed "s#${root}##g" | sort -u | head -60)
if [ -n "$problems" ]; then
  echo "::error title=${log}::$(printf '%s\n' "$problems" | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"}1')"
fi
grep -E "Test Suite '.+\.xctest' (passed|failed)|\*\* (BUILD|TEST) SUCCEEDED" "$log" | sort -u | sed 's/^/::notice::/'
grep -E "Executed [0-9]+ tests?" "$log" | sed -E 's/^[[:space:]]+//' | sort -u | sed 's/^/::notice::/'
tree=$(grep "UITREE| " "$log" | sed 's/^.*UITREE| //' | head -150)
if [ -n "$tree" ]; then
  echo "::warning title=Screen at first UI test failure::$(printf '%s\n' "$tree" | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"}1')"
fi
grep -E "Test Case .* (passed|failed)|error:" "$log" | tail -80
exit $status
