#!/bin/bash
# SubagentStop: saves the architect's report as the ticket's plan.md. The architect has no tool that
# writes, and a main session that retypes a long plan shortens it.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
[ -d "$PL_HOME" ] || exit 0
[ "$(pipeline_input "$INPUT" agent_type)" = "pipelings:architect" ] || exit 0
pipeline_resolve "$INPUT" || exit 0

WORK=$(mktemp -d "${TMPDIR:-/tmp}/save_plan.XXXXXX") || exit 0
trap 'rm -rf "$WORK"' EXIT
FOUND=$(printf '%s' "$INPUT" | python3 -I -X utf8 "$PL_LIB/agent-report.py" plan "$WORK/plan" 2>/dev/null)

# The hook's stderr on exit 0 is shown to nobody; systemMessage reaches the user.
say() { python3 -I -X utf8 -c 'import json, sys; print(json.dumps({"systemMessage": sys.argv[1]}))' "$1"; }

if [ "$FOUND" != "DONE" ]; then
  say "save-plan: this report holds no finished plan, so plan.md is unchanged."
  exit 0
fi
OUT=$(PIPELINE_CALLER=plan PIPELINE_CHECKOUT="$PL_ROOT" bash "$PL_SCRIPTS/pipeline-advance.sh" plan "$WORK/plan" 2>&1)
[ -z "$OUT" ] || say "save-plan: $OUT"
exit 0
