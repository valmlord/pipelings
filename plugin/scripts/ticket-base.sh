#!/bin/bash
# Prints the commit this pipeline's changes are measured from, for `git diff <base>`.
# The user may commit while a pipeline runs, so `git diff HEAD` no longer shows the whole change.
# The base is HEAD as it was at `init`. Without a state it is HEAD.
#
#   ticket-base.sh [checkout]      default: the current directory
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_load "${1:-${PIPELINE_CHECKOUT:-$PWD}}" || exit 1
STATE_FILE=$(pipeline_state_file "$PL_ROOT" noadopt)
BASE=$([ -f "$STATE_FILE" ] && python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("base_commit", ""))' "$STATE_FILE" 2>/dev/null)
# A rebase or a reset would orphan the base.
if [ -n "$BASE" ] && git -C "$PL_ROOT" merge-base --is-ancestor "$BASE" HEAD 2>/dev/null; then
  echo "$BASE"
else
  echo HEAD
fi
