#!/bin/bash
# Runs the named test files on the old code and records that they fail, which is what lets
# pipeline-advance.sh leave the tester phase. One call names every test file that must fail; a file is
# given as git prints it, relative to the checkout.
# Usage: red-test.sh <test file>...

source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_load "${PIPELINE_CHECKOUT:-$PWD}" || exit 1
cd "$PL_ROOT" || exit 1
[ $# -gt 0 ] || { echo "usage: red-test.sh <test file>..." >&2; exit 2; }
refuse() { echo "REFUSED: $1" >&2; exit 1; }

PHASE=$(pipeline_phase "$(pipeline_state_file "$PL_ROOT")")
[ "$PHASE" = "tester" ] || refuse "a failing test is recorded only in the tester phase (now: ${PHASE:-none})."
[ -n "$TEST_COMMAND" ] || refuse "TEST_COMMAND is not set in $PL_DATA/project.conf. Propose a value to the user. If the project has no tests, ask them, then run: pipeline-advance.sh waive-test \"<why>\""

# Only tests may differ from the base, or what runs here is not the old code.
CHANGED=$(pipeline_changed_paths "$(bash "$PL_SCRIPTS/ticket-base.sh" "$PL_ROOT")")
OTHERS=""
while IFS= read -r path; do
  [ -z "$path" ] || pipeline_is_test_path "$path" || OTHERS="$OTHERS $path"
done <<< "$CHANGED"
[ -z "$OTHERS" ] || refuse "these changed files are not tests, so this is no longer the old code:$OTHERS. Undo the changes; ask the user to ignore a personal file that git does not track in .git/info/exclude instead. If the work came back from the coder phase, ask the user, then run: pipeline-advance.sh waive-test \"<why>\""

for file in "$@"; do
  { [ -f "$file" ] && printf '%s\n' "$CHANGED" | grep -qxF -e "$file"; } \
    || refuse "$file is not a new or changed test file (write the path as git prints it, relative to the repository). A test that already failed proves nothing."
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/red_test.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
for file in "$@"; do
  echo "== $file"
  ( eval "$TEST_COMMAND \"\$file\"" ) </dev/null > "$WORK/run" 2>&1
  status=$?
  { printf '== %s\n' "$file"; cat "$WORK/run"; printf '\nexit status: %s\n' "$status"; } >> "$WORK/output"
  tail -n 40 "$WORK/run"
  echo "exit status: $status"
  [ "$status" -ne 0 ] || refuse "$file passes on the old code, so it does not show the problem."
  # 126 and higher: not found, not executable or killed by a signal.
  [ "$status" -lt 126 ] || refuse "the test command did not run to its end (exit $status)."
done

# Taken after the runs: a file the tests themselves write belongs to the tree the gate compares.
TREE=$(pipeline_tree_fingerprint "$PL_ROOT") || exit 1
PAIRS=()
for file in "$@"; do
  PAIRS+=("$file=$(git hash-object -- "$file")")
done
PIPELINE_CALLER=red-test PIPELINE_CHECKOUT="$PL_ROOT" \
  bash "$PL_SCRIPTS/pipeline-advance.sh" red-test "$TREE" "$WORK/output" "${PAIRS[@]}"
