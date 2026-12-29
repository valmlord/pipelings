#!/bin/bash
# SubagentStop: records a judge's verdict from the agent's final report.
#
# SubagentStop, not PostToolUse: an agent that runs in the background has no report yet when the
# Agent tool returns. Only the agent types pipelings:judge-<name> vote.
#
# VERDICT CONTRACT: the LAST non-empty line of the report, after stripping surrounding asterisks
# and whitespace, is exactly `VERDICT: PASS` or `VERDICT: FAIL`. Nothing else is read. A judge
# without that line casts no vote, and the user is told.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
[ -d "$PL_HOME" ] || exit 0
AGENT=$(pipeline_input "$INPUT" agent_type)
case "$AGENT" in pipelings:judge-*) JUDGE="${AGENT#pipelings:judge-}" ;; *) exit 0 ;; esac
# A vote belongs to the checkout the judge ran in.
pipeline_resolve "$INPUT" || exit 0

WORK=$(mktemp -d "${TMPDIR:-/tmp}/judge_vote.XXXXXX") || exit 0
trap 'rm -rf "$WORK"' EXIT
REPORT="$WORK/report"
VERDICT=$(printf '%s' "$INPUT" | python3 -I -X utf8 "$PL_LIB/agent-report.py" verdict "$REPORT" 2>/dev/null)

# The hook's stderr on exit 0 is shown to nobody; a vote that does not land was invisible for a
# whole ticket. systemMessage reaches the user either way.
say() { python3 -I -X utf8 -c 'import json, sys; print(json.dumps({"systemMessage": sys.argv[1]}))' "$1"; }

if [ -z "$VERDICT" ]; then
  say "judge-vote: $AGENT returned no VERDICT line, so no vote is recorded. Unless it reports STATUS: BLOCKED, send it a message asking for the line."
  exit 0
fi
AGENT_ID=$(pipeline_input "$INPUT" agent_id)
OUT=$(PIPELINE_CALLER=vote PIPELINE_CHECKOUT="$PL_ROOT" bash "$PL_SCRIPTS/pipeline-advance.sh" vote "$JUDGE" "$VERDICT" "$REPORT" "$AGENT_ID" 2>&1)
[ -z "$OUT" ] || say "judge-vote: $OUT"
exit 0
