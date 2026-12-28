#!/bin/bash
# PreToolUse (Agent): a role of this plugin that has a phase runs only where the phase order allows it.
# Agents of other names are the user's own and are not gated.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
[ -d "$PL_HOME" ] || exit 0
ROLE=$(pipeline_input "$INPUT" tool_input.subagent_type)
case "$ROLE" in pipelings:architect|pipelings:tester|pipelings:coder-*|pipelings:judge-*) ROLE="${ROLE#pipelings:}" ;; *) exit 0 ;; esac
pipeline_resolve "$INPUT" || exit 0

block() { echo "BLOCKED: $1" >&2; exit 2; }
[ -f "$STATE_FILE" ] || block "no pipeline is running, so $ROLE has nothing to work on. Start one with: bash $PL_SCRIPTS/pipeline-advance.sh init <flow>"

MESSAGE=$(python3 -I - "$STATE_FILE" "$ROLE" <<'PYEOF'
import json, sys

state = json.load(open(sys.argv[1]))
role = sys.argv[2]
phase = state['phase']
own_phases = {'architect': ('architect',), 'tester': ('tester', 'coder')}.get(role)
if own_phases:
    if own_phases[0] not in state['phases']:
        print('%s is not a role of %s.' % (role, state['flow']))
    elif phase not in own_phases:
        print('the %s runs in the %s phase (now: %s).' % (role, ' or '.join(own_phases), phase))
elif role.startswith('coder'):
    if state['phases'].index(phase) < state['phases'].index('coder'):
        print('the coders run from the coder phase on (now: %s).' % phase)
elif role[len('judge-'):] not in state['judges']:
    print('%s is not a judge of %s. Its judges: %s.' % (role, state['flow'], ' '.join(state['judges'])))
elif not phase.startswith('judge_'):
    print('judges run in a judge phase (now: %s).' % phase)
PYEOF
)
[ -z "$MESSAGE" ] || block "$MESSAGE"
exit 0
