#!/usr/bin/env bash
#
#  xcodebuild-annotate.sh
#  CarMirror
#
#  Developer: Sanam Jena
#  Date: 28 November 2026
#
#  Purpose:
#  Wrapper used by the GitHub Actions workflow (build.yml) around xcodebuild. The full
#  xcodebuild output is very long, so it is written to a log file instead of the console.
#  Afterwards the script picks out compile errors and test failures and prints them as
#  GitHub annotations, so they show up on the run's summary page, prints a short summary,
#  and exits with xcodebuild's own exit code so the CI step still passes or fails correctly.
#
# Runs xcodebuild with the given arguments, saves the log, and turns compile errors and
# test failures into GitHub annotations so they show up on the run page.
# Usage: xcodebuild-annotate.sh <log-file> <xcodebuild args...>

# Treat use of an unset variable as an error. (`-e` is not used on purpose: the script must
# keep going after xcodebuild fails so it can still report the errors.)
set -u
# First argument is the log file name; `shift` removes it so "$@" is only the xcodebuild arguments.
log="$1"; shift
# Run xcodebuild with all remaining arguments, sending both normal output and errors to the log.
xcodebuild "$@" > "$log" 2>&1
# Remember xcodebuild's exit code (0 = success) to return it at the end.
status=$?

# Repository root with a trailing "/" (GitHub's workspace, or the current folder when run
# locally). It is removed from paths below so annotations show short, relative file paths.
root="${GITHUB_WORKSPACE:-$PWD}/"
# Collect the problem lines: compiler "error:" lines, "Test Case ... failed" lines and the
# final "** BUILD FAILED **" / "** TEST FAILED **" line. Then strip the root path, drop
# duplicates (sort -u) and keep at most 60 lines so the annotation stays readable.
problems=$(grep -E "error:|Test Case .* failed|\*\* (BUILD|TEST) FAILED" "$log" \
  | sed "s#${root}##g" | sort -u | head -60)
# Only if there were problems:
if [ -n "$problems" ]; then
  # Print one "::error" workflow command titled with the log name. A GitHub annotation must
  # be a single line, so "%" is escaped as %25 first, then each newline is turned into %0A
  # (awk joins the lines with that separator); GitHub turns them back into line breaks.
  echo "::error title=${log}::$(printf '%s\n' "$problems" | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"}1')"
fi
# Show success summaries as "::notice" annotations: one line per test bundle
# ("Test Suite 'CarMirrorTests.xctest' passed ...") and "** BUILD/TEST SUCCEEDED **".
# sort -u removes the duplicates xcodebuild prints.
grep -E "Test Suite '.+\.xctest' (passed|failed)|\*\* (BUILD|TEST) SUCCEEDED" "$log" | sort -u | sed 's/^/::notice::/'
# Also one notice per distinct "Executed N tests, with M failures" summary, with the
# leading indentation removed so identical summaries collapse into one.
grep -E "Executed [0-9]+ tests?" "$log" | sed -E 's/^[[:space:]]+//' | sort -u | sed 's/^/::notice::/'
# The UI tests print the on-screen element tree prefixed with "UITREE| " when they fail.
# Collect up to 150 of those lines (the first failure's tree) without the prefix.
tree=$(grep "UITREE| " "$log" | sed 's/^.*UITREE| //' | head -150)
# If any were printed, show them as one "::warning" annotation, encoded the same way as the
# errors above, so the run page shows what was on screen when the test failed.
if [ -n "$tree" ]; then
  echo "::warning title=Screen at first UI test failure::$(printf '%s\n' "$tree" | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"}1')"
fi
# Also print the last 80 test results and errors in the step's console output for quick reading.
grep -E "Test Case .* (passed|failed)|error:" "$log" | tail -80
# Exit with xcodebuild's code, so the CI step fails exactly when xcodebuild failed.
exit $status
