#!/bin/bash
# The pipeline state machine. Usage:
#   pipeline-advance.sh flows | status | init <FLOW>
#   pipeline-advance.sh coder | judge_code | verify | handoff | done
#   pipeline-advance.sh pause "<why>" | waive-verify "<why>" | abort "<why>" [--branch <name>]
#   pipeline-advance.sh vote <judge> <PASS|FAIL> <report file>     (only the judge hook)
# The state is stored per branch in <data>/state/ (lib/pipeline-root.sh).
# Written for bash 3.2 (the macOS system bash): no associative arrays.

set -euo pipefail
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_load "${PIPELINE_CHECKOUT:-$PWD}" || exit 1

FLOWS="FIX"
JUDGES="behavior security"
phases_for() {
  case "$1" in
    FIX) echo "init coder judge_code verify handoff done" ;;
  esac
}

PHASE="${1:?Usage: pipeline-advance.sh <phase> [args...]}"
shift

if [ "$PHASE" = "flows" ]; then
  for flow in $FLOWS; do
    echo "$flow: $(phases_for "$flow" | sed 's/ / -> /g')"
    echo "  judges: $JUDGES"
  done
  exit 0
fi

STATE_FILE="$(pipeline_state_file "$PL_ROOT")"
BRANCH="$(git -C "$PL_ROOT" branch --show-current 2>/dev/null)"
TICKET_DIR="$(pipeline_ticket_dir "$PL_ROOT")" || TICKET_DIR=""

# The only code that reads or writes a state. Usage: state <operation> [args...]
state() {
  python3 -I - "$STATE_FILE" "$@" <<'PYEOF'
import json, os, sys, time

path, operation, args = sys.argv[1], sys.argv[2], sys.argv[3:]


def load():
    with open(path) as handle:
        return json.load(handle)


def save(data, target=path):
    with open(target + '.tmp', 'w') as handle:
        json.dump(data, handle, indent=2)
    os.replace(target + '.tmp', target)


def record(data, name, **details):
    now = time.time()
    entry = dict(phase=name, ts=now, ts_str=time.strftime('%Y-%m-%dT%H:%M:%S'), **details)
    data.setdefault('phase_history', []).append(entry)
    data.setdefault('artifacts', {})['last_ts'] = entry['ts_str']
    return now


def latest_votes(data):
    return {vote['agent']: vote['verdict'] for vote in data['artifacts'].get('judge_votes', [])}


if operation == 'new':
    flow, phases, judges, checkout, branch, base = args
    data = {'flow': flow, 'phase': 'init', 'checkout': checkout, 'branch': branch, 'base_commit': base,
            'phases': phases.split(), 'judges': judges.split(), 'artifacts': {}}
    data['session_ts'] = record(data, 'init')
    save(data)
elif operation == 'get':
    print(load().get(args[0], ''))
elif operation == 'show':
    print(json.dumps(load(), indent=2))
elif operation == 'driver':
    data = load()
    drivers = data.setdefault('driver_sessions', [])
    if args[0] not in drivers:
        drivers.append(args[0])
        save(data)
elif operation == 'enter':
    data = load()
    data['phase'] = args[0]
    record(data, args[0])
    # Each round needs every judge again, and each verify phase its own pass or waiver.
    if args[0].startswith('judge_'):
        data['artifacts']['judge_votes'] = []
    if args[0] == 'verify':
        data['artifacts'].pop('verify_waiver', None)
    save(data)
elif operation == 'started':
    data = load()
    print(max([e['ts'] for e in data['phase_history'] if e['phase'] == data['phase']] or [0]))
elif operation == 'refusals':
    data = load()
    votes = latest_votes(data)
    print(' '.join('%s:%s' % (judge, votes.get(judge, 'NOTVOTED')) for judge in data['judges']
                   if votes.get(judge) != 'PASS'))
elif operation == 'verified':
    data = load()
    print(data['artifacts'].get('verify_ts', 0))
elif operation == 'waived':
    print('yes' if load()['artifacts'].get('verify_waiver') else 'no')
elif operation == 'pause':
    data = load()
    data['artifacts']['paused'] = {'ts': time.time(), 'reason': args[0]}
    save(data)
elif operation == 'waive':
    data = load()
    now = time.time()
    data['artifacts']['verify_ts'] = now
    data['artifacts']['verify_waiver'] = {'reason': args[0], 'ts': now}
    save(data)
elif operation == 'abort':
    data = load()
    now = record(data, 'abort')
    data['artifacts']['aborted'] = {'ts': now, 'reason': args[0]}
    save(data, args[1])
    os.remove(path)
elif operation == 'vote':
    judge, verdict, report, log = args
    data = load()
    phase = data['phase']
    if not phase.startswith('judge_'):
        sys.exit('REFUSED: the pipeline is not in a judge phase (now: %s).' % phase)
    if judge not in data['judges']:
        sys.exit('REFUSED: %s is not a judge of this flow. Its judges: %s.' % (judge, ' '.join(data['judges'])))
    rounds = sum(1 for e in data['phase_history'] if e['phase'] == phase)
    with open(report, encoding='utf-8', errors='replace') as handle:
        text = handle.read()
    os.makedirs(os.path.dirname(log), exist_ok=True)
    with open(log, 'a', encoding='utf-8') as handle:
        handle.write('## %s %d: %s, %s\n\n%s\n\n' % (phase, rounds, judge, verdict, text.rstrip()))
    data['artifacts'].setdefault('judge_votes', []).append({'agent': judge, 'verdict': verdict, 'source': 'hook'})
    record(data, 'judge:%s:%s' % (judge, verdict))
    votes = latest_votes(data)
    refused = [name for name in data['judges'] if votes.get(name) == 'FAIL']
    message = 'Vote recorded in %s: %s=%s.' % (phase, judge, verdict)
    if refused and all(name in votes for name in data['judges']):
        data['phase'] = 'coder'
        record(data, 'coder', returned_by=refused)
        message += ' Refused by %s: the work is back in the coder phase.' % ', '.join(refused)
    save(data)
    print(message)
PYEOF
}

if [ "$PHASE" = "status" ]; then
  echo "$STATE_FILE"
  echo "ticket: ${TICKET_DIR:-none (this branch has no ticket)}"
  if [ -f "$STATE_FILE" ]; then state show; else echo "(no pipeline on this branch)"; fi
  exit 0
fi

# One writer at a time: the judge hook may vote while the main session advances.
[ "$PHASE" != "init" ] || mkdir -p "$(dirname "$STATE_FILE")"
pipeline_state_lock "$STATE_FILE" || { echo "ERROR: the pipeline state is locked by another writer ($STATE_FILE.lockd)." >&2; exit 1; }
trap 'pipeline_state_unlock "$STATE_FILE"' EXIT

# Every session that drives this state is recorded, so the Stop gate can tell the driver from another
# session in the same checkout. The judge hook is not a driver.
record_driver() {
  [ -f "$STATE_FILE" ] && [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -z "${JUDGE_HOOK_CALLER:-}" ] || return 0
  state driver "$CLAUDE_CODE_SESSION_ID"
}

if [ "$PHASE" = "init" ]; then
  FLOW="${1:?Usage: pipeline-advance.sh init <FLOW>}"
  [ -n "$(phases_for "$FLOW")" ] || { echo "ERROR: unknown flow: $FLOW (one of: $FLOWS)" >&2; exit 1; }
  [ -n "$TICKET_DIR" ] || { echo "ERROR: ${BRANCH:-a detached HEAD} cannot hold a pipeline. Create a branch first." >&2; exit 1; }
  # Whatever its age: a paused pipeline can wait for weeks, and init over it lost its history.
  if [ -f "$STATE_FILE" ] && [ "$(state get phase)" != "done" ]; then
    echo "ERROR: this branch already has a pipeline (phase=$(state get phase)): $STATE_FILE" >&2
    echo "  finish it or run: pipeline-advance.sh abort \"<why>\"" >&2
    exit 1
  fi
  state new "$FLOW" "$(phases_for "$FLOW")" "$JUDGES" "$PL_ROOT" "$BRANCH" "$(git -C "$PL_ROOT" rev-parse HEAD)"
  record_driver
  mkdir -p "$TICKET_DIR"
  echo "Pipeline initialized: flow=$FLOW"
  echo "Phases: $(phases_for "$FLOW")"
  echo "Judges (spawn exactly these, in ONE message): $JUDGES"
  echo "Ticket folder: $TICKET_DIR"
  exit 0
fi

if [ "$PHASE" = "abort" ]; then
  USAGE='Usage: pipeline-advance.sh abort "<why>" [--branch <name>]'
  WHY="${1:-}"
  { [ -n "$WHY" ] && [ "$WHY" != "--branch" ]; } || { echo "$USAGE" >&2; exit 1; }
  if [ $# -ge 2 ]; then
    { [ "$2" = "--branch" ] && [ -n "${3:-}" ]; } || { echo "$USAGE" >&2; exit 1; }
    BRANCH="$3"
    TARGET="$(pipeline_state_file "$PL_ROOT" noadopt "$BRANCH")"
    if [ "$TARGET" != "$STATE_FILE" ]; then
      pipeline_state_lock "$TARGET" || { echo "ERROR: the pipeline state is locked by another writer ($TARGET.lockd)." >&2; exit 1; }
      trap 'pipeline_state_unlock "$TARGET"; pipeline_state_unlock "$STATE_FILE"' EXIT
      STATE_FILE="$TARGET"
    fi
    TICKET_DIR="$(pipeline_ticket_dir "$PL_ROOT" "$BRANCH")" || TICKET_DIR=""
  fi
  { [ -f "$STATE_FILE" ] && [ -n "$TICKET_DIR" ]; } || { echo "ERROR: no pipeline state to abort: $STATE_FILE" >&2; exit 1; }
  [ "$(state get phase)" != "done" ] || { echo "ERROR: the pipeline is done: nothing to abort." >&2; exit 1; }
  mkdir -p "$TICKET_DIR"
  DEST="$TICKET_DIR/pipeline-state-aborted-$(date +%Y%m%d-%H%M%S).json"
  state abort "$WHY" "$DEST"
  echo "Aborted: $DEST"
  exit 0
fi

[ -f "$STATE_FILE" ] || { echo "ERROR: no pipeline on this branch ($STATE_FILE). Run: pipeline-advance.sh init <FLOW>" >&2; exit 1; }
record_driver
FLOW="$(state get flow)"
CURRENT="$(state get phase)"

if [ "$PHASE" = "vote" ]; then
  if [ "${JUDGE_HOOK_CALLER:-}" != "judge-vote-hook" ]; then
    echo "REJECTED: votes come only from judges. Spawn them in ONE message:" >&2
    for judge in $JUDGES; do echo "  pipelings:judge-$judge" >&2; done
    exit 1
  fi
  [ $# -eq 3 ] && { [ "$2" = "PASS" ] || [ "$2" = "FAIL" ]; } && [ -n "$TICKET_DIR" ] \
    || { echo "Usage: pipeline-advance.sh vote <judge> <PASS|FAIL> <report file>, on a ticket branch" >&2; exit 1; }
  state vote "$1" "$2" "$3" "$TICKET_DIR/judge-log.md"
  exit 0
fi

if [ "$PHASE" = "pause" ]; then
  REASON="${1:?Usage: pipeline-advance.sh pause \"<question for the user>\"}"
  state pause "$REASON"
  echo "Paused at $CURRENT, waiting for the user."
  exit 0
fi

if [ "$PHASE" = "waive-verify" ]; then
  REASON="${1:-}"
  [ -n "$REASON" ] || { echo 'Usage: pipeline-advance.sh waive-verify "<reason>"' >&2; exit 1; }
  [ "$CURRENT" = "verify" ] || { echo "ERROR: waive-verify works only in the verify phase (current: $CURRENT)." >&2; exit 1; }
  state waive "$REASON"
  echo "Verify waived: $REASON"
  exit 0
fi

# --- phase order --------------------------------------------------------------------------------
ORDER=($(phases_for "$FLOW"))
cur_idx=-1; next_idx=-1
for i in "${!ORDER[@]}"; do
  [ "${ORDER[$i]}" = "$CURRENT" ] && cur_idx=$i
  [ "${ORDER[$i]}" = "$PHASE" ] && next_idx=$i
done
[ "$next_idx" -ne -1 ] || { echo "ERROR: phase '$PHASE' is not part of $FLOW." >&2; exit 1; }

# Later code changes go back to the coder and through the judges again.
GOES_BACK=0
[ "$PHASE" = "coder" ] && { [ "$CURRENT" = "verify" ] || [ "$CURRENT" = "handoff" ]; } && GOES_BACK=1

if [ "$GOES_BACK" -eq 0 ] && [ "$next_idx" -ne $((cur_idx + 1)) ]; then
  echo "ERROR: cannot go from '$CURRENT' to '$PHASE'. Next: '${ORDER[$((cur_idx + 1))]:-none}'" >&2
  exit 1
fi

# --- exit gates of the current phase ------------------------------------------------------------
blocked() { echo "BLOCKED: $1" >&2; exit 1; }
at_or_after() { python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= float(sys.argv[2]) else 1)' "$1" "$2"; }
# Usage: written_in_phase <file> <text-check mode>
written_in_phase() {
  local modified
  modified=$([ -s "$1" ] && python3 -I -c 'import os, sys; print(os.path.getmtime(sys.argv[1]))' "$1") || modified=0
  at_or_after "${modified:-0}" "$STARTED" || blocked "write $1 during this phase (save it again if it is still right)."
  bash "$PL_SCRIPTS/text-check.sh" "$2" "$1" || blocked "$1 is not ready; fix the lines above."
}

STARTED="$(state started)"
if [ "$GOES_BACK" -eq 0 ] && [ "$CURRENT" = "judge_code" ]; then
  REFUSALS="$(state refusals)"
  [ -z "$REFUSALS" ] || blocked "cannot leave judge_code without a PASS from every judge. Status: $REFUSALS"
fi

if [ "$GOES_BACK" -eq 0 ] && [ "$CURRENT" = "verify" ]; then
  at_or_after "$(state verified)" "$STARTED" || blocked "verify has not passed in this phase. Run: bash $PL_SCRIPTS/verify.sh"
fi

if [ "$GOES_BACK" -eq 0 ] && [ "$CURRENT" = "handoff" ]; then
  [ -n "$TICKET_DIR" ] || blocked "this branch has no ticket folder."
  written_in_phase "$TICKET_DIR/handoff.md" handoff
  written_in_phase "$TICKET_DIR/pr.md" pr
  [ -z "$(git -C "$PL_ROOT" status --porcelain)" ] || written_in_phase "$TICKET_DIR/commit.sh" commit
  REPORT="$TICKET_DIR/verify-report.md"
  [ -f "$REPORT" ] || blocked "no verify report at $REPORT. Run: bash $PL_SCRIPTS/verify.sh"
  [ "$(state waived)" = "yes" ] || grep -q '^Result: PASSED' "$REPORT" \
    || blocked "the verify report at $REPORT did not pass. Fix the failures and run: bash $PL_SCRIPTS/verify.sh"
  FINGERPRINT="$(pipeline_tree_fingerprint "$PL_ROOT")" || blocked "could not fingerprint the tree; see the error above."
  [ "$(sed -n 's/^Tree: //p' "$REPORT")" = "$FINGERPRINT" ] \
    || blocked "the verify report is stale: the tree changed after it was written. Run: bash $PL_SCRIPTS/verify.sh"
fi

state enter "$PHASE"
echo "Advanced: $CURRENT -> $PHASE (flow=$FLOW)"

# A finished pipeline leaves state/, which lists only pipelines in flight, and is kept with its ticket.
if [ "$PHASE" = "done" ]; then
  KEEP="$TICKET_DIR/pipeline-state.json"
  [ -e "$KEEP" ] && KEEP="$TICKET_DIR/pipeline-state-$(date +%Y%m%d-%H%M%S).json"
  mv "$STATE_FILE" "$KEEP" && echo "State kept with the ticket: $KEEP"
fi
