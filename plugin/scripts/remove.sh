#!/bin/bash
# Deletes the data folder of the current repository. The repository itself is not touched.
#   remove.sh                          what would be deleted; deletes nothing
#   remove.sh --confirm <folder name>  delete it
set -uo pipefail
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"

usage() { echo "usage: remove.sh [--confirm <folder name>]" >&2; exit 2; }
fail() { echo "$1" >&2; exit 1; }
case "$#:${1:-}" in 0:|2:--confirm) ;; *) usage ;; esac

# The reason is held back: an unfinished setup and a broken project.conf must not block removal.
pipeline_load "${PIPELINE_CHECKOUT:-$PWD}" 2>/dev/null
status=$?
[ "$status" -ne 1 ] || fail "$PL_REASON"
if [ -z "$PL_DATA" ]; then
  echo "Nothing to remove."
  exit 0
fi
NAME=$(basename "$PL_DATA")

if [ $# -eq 0 ]; then
  plans=$(find "$PL_DATA/plans" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
  lessons=$(find "$PL_DATA/lessons" -type f -name '*.md' 2>/dev/null | wc -l | tr -d ' ')
  unfinished=$(find "$PL_DATA/state" -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' ')
  echo "Data folder: $PL_DATA"
  echo "Size: $(du -sh "$PL_DATA" | cut -f1 | tr -d ' ')"
  echo "Plans: $plans"
  echo "Lesson files: $lessons"
  echo "Unfinished pipelines: $unfinished"
  echo "To delete it: remove.sh --confirm $NAME"
  exit 0
fi

[ "$2" = "$NAME" ] || fail "The folder of this repository is $NAME, not $2. Nothing was deleted."
[ ! -L "$PL_DATA" ] || fail "$PL_DATA is a symlink. Nothing was deleted."
[ -f "$PL_DATA/repo" ] || fail "$PL_DATA has no repo file. Nothing was deleted."
rm -rf "$PL_DATA" || fail "Could not delete $PL_DATA."
echo "Removed: $PL_DATA"
