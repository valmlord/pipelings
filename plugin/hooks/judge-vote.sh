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
cat > "$WORK/extract.py" <<'PYEOF'
import json, os, re, sys, time

data = json.load(sys.stdin)


def read_verdict(text):
    lines = [line for line in text.split('\n') if line.strip()]
    match = re.fullmatch(r'VERDICT: (PASS|FAIL)', lines[-1].strip().strip('*').strip()) if lines else None
    return match.group(1) if match else ''


# Some harness versions deliver the report through a hand-back tool call, so the final assistant
# message carries no text: the last `message` of a tool call in the agent's own transcript.
def last_handback(path):
    report = ''
    try:
        with open(path, encoding='utf-8') as handle:
            for line in handle:
                try:
                    record = json.loads(line)
                except ValueError:
                    continue
                if record.get('type') != 'assistant':
                    continue
                for part in record.get('message', {}).get('content') or []:
                    if isinstance(part, dict) and part.get('type') == 'tool_use':
                        message = (part.get('input') or {}).get('message')
                        if isinstance(message, str) and message.strip():
                            report = message
    except OSError:
        return ''
    return report


report = data.get('last_assistant_message') or ''
verdict = read_verdict(report)
transcript = data.get('agent_transcript_path') or ''
if not verdict and transcript:
    # SubagentStop can fire before the hand-back record reaches the transcript.
    for _ in range(20):
        report = last_handback(transcript)
        verdict = read_verdict(report)
        if verdict:
            break
        time.sleep(0.5)

with open(sys.argv[1], 'w', encoding='utf-8', errors='replace') as handle:
    handle.write(report)
print(verdict)
PYEOF
VERDICT=$(printf '%s' "$INPUT" | python3 -I "$WORK/extract.py" "$REPORT" 2>/dev/null)

# The hook's stderr on exit 0 is shown to nobody; a vote that does not land was invisible for a
# whole ticket. systemMessage reaches the user either way.
say() { python3 -I -c 'import json, sys; print(json.dumps({"systemMessage": sys.argv[1]}))' "$1"; }

if [ -z "$VERDICT" ]; then
  say "judge-vote: $AGENT returned no VERDICT line, so no vote is recorded. Send it a message asking for the line."
  exit 0
fi
OUT=$(JUDGE_HOOK_CALLER=judge-vote-hook PIPELINE_CHECKOUT="$PL_ROOT" bash "$PL_SCRIPTS/pipeline-advance.sh" vote "$JUDGE" "$VERDICT" "$REPORT" 2>&1)
say "judge-vote: $OUT"
exit 0
