#!/bin/bash
# Stop: the session may end only when the pipeline is done or explicitly paused to wait for the user.
# It never requires a commit: the user commits.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_resolve "$INPUT" || exit 0
[ -f "$STATE_FILE" ] || exit 0

# Only the session that drives this pipeline is held: two sessions can share a checkout. An
# unreadable state, a state without driver_sessions and a missing transcript path hold.
TRANSCRIPT=$(pipeline_input "$INPUT" transcript_path)
pipeline_session_drives "$TRANSCRIPT" "$STATE_FILE"
[ $? -eq 1 ] && exit 0

# A role agent still running in the background will wake this session with its task-notification,
# so ending the turn now is waiting, not abandoning the pipeline. In flight = "Async agent launched"
# in the last 2h with no notification naming its tool-use id yet; the 2h cap keeps a killed agent
# from opening the gate for good.
if [ -f "$TRANSCRIPT" ] && python3 -I - "$TRANSCRIPT" <<'PYEOF'
import json, sys
from datetime import datetime, timedelta, timezone
cutoff = datetime.now(timezone.utc) - timedelta(hours=2)
launched, lines = set(), open(sys.argv[1]).read().splitlines()
for line in lines:
    if 'Async agent launched' not in line:
        continue
    d = json.loads(line)
    ts = d.get('timestamp')
    if ts and datetime.fromisoformat(ts.replace('Z', '+00:00')) < cutoff:
        continue
    for b in (d.get('message') or {}).get('content') or []:
        if isinstance(b, dict) and b.get('type') == 'tool_result' and 'Async agent launched' in str(b.get('content')):
            launched.add(b.get('tool_use_id'))
text = '\n'.join(lines)
sys.exit(0 if any(f'<tool-use-id>{i}</tool-use-id>' not in text for i in launched) else 1)
PYEOF
then
  exit 0
fi

PHASE=$(python3 -I - "$STATE_FILE" <<'PYEOF'
import json, sys
d = json.load(open(sys.argv[1]))
paused = d.get('artifacts', {}).get('paused') or {}
last = max((e.get('ts', 0) for e in d.get('phase_history', [])), default=0)
if d.get('phase') != 'done' and not (paused and paused.get('ts', 0) >= last):
    print(d.get('phase'))
PYEOF
)
[ -z "$PHASE" ] && exit 0
echo "BLOCKED: the pipeline is not complete (phase: $PHASE). Continue it, or if you need the user's input run: bash $PL_SCRIPTS/pipeline-advance.sh pause \"<question>\"" >&2
exit 2
