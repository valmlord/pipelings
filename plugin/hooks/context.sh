#!/bin/bash
# SessionStart and SubagentStart: tells the session or the role where things are and how this user
# wants to be worked with. Files opened with Read get no variable substitution, so the texts name
# <plugin>, <data> and <ticket>, and this is where their values come from.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_resolve "$INPUT" || exit 0

TICKET="" FLOW="" BASE=""
if [ -f "$STATE_FILE" ]; then
  TICKET=$(pipeline_ticket_dir "$PL_ROOT") || TICKET=""
  FLOW=$(python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1])); print("%s, %s" % (d.get("flow"), d.get("phase")))' "$STATE_FILE" 2>/dev/null)
  BASE=$(bash "$PL_SCRIPTS/ticket-base.sh" "$PL_ROOT" 2>/dev/null)
fi

EVENT=$(pipeline_input "$INPUT" hook_event_name) TICKET="$TICKET" FLOW="$FLOW" BASE="$BASE" REASON="$PL_REASON" \
  TARGET="${REMOTE:+$REMOTE/}$BASE_BRANCH" USER_NAME="$USER_NAME" CHAT_LANGUAGE="$CHAT_LANGUAGE" \
  FORBID_TEXT_RE="$FORBID_TEXT_RE" REFUSE_AI_ATTRIBUTION="$REFUSE_AI_ATTRIBUTION" PLAIN_PUNCTUATION="$PLAIN_PUNCTUATION" \
  python3 -I -X utf8 - <<'PYEOF'
import json, os

env = os.environ
lines = ['Pipelings is on for this repository.', '<plugin> = ' + env['PL_PLUGIN'], '<data> = ' + env['PL_DATA']]
if env['REASON']:
    lines.append(env['REASON'] + ' The guards run on the defaults until it is fixed.')
if env['TICKET']:
    lines.append('<ticket> = ' + env['TICKET'])
if env['FLOW']:
    lines += ['Flow and phase: ' + env['FLOW'], 'Diff base: ' + env['BASE']]
lines.append('PR target: ' + env['TARGET'])

rules = []
if env['FORBID_TEXT_RE']:
    rules.append('no added line, commit or PR text matches ' + env['FORBID_TEXT_RE'])
if env['REFUSE_AI_ATTRIBUTION'] == '1':
    rules.append('no AI attribution')
if env['PLAIN_PUNCTUATION'] == '1':
    rules.append('plain punctuation')
lines.append('The user: %s. Chat language: %s. Text rules on: %s.' % (
    env['USER_NAME'] or 'no name given, say "the user"',
    env['CHAT_LANGUAGE'] or 'the language the user writes in',
    '; '.join(rules) or 'none'))

event = env['EVENT']
if event == 'SessionStart':
    lines.append('You run the pipeline: read <plugin>/rules/pipeline.md before acting.')
print(json.dumps({'hookSpecificOutput': {'hookEventName': event, 'additionalContext': '\n'.join(lines)}}))
PYEOF
exit 0
