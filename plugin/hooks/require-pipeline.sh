#!/bin/bash
# PreToolUse (Edit|Write|NotebookEdit): repository files are edited only in the coder phase of a
# pipeline. In the data folder, notes are free, what is run as code asks, and the state is closed.
# The check reads the state file rather than the transcript: a pasted report must not unlock edits.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
[ -d "$PL_HOME" ] || exit 0
FILE_PATH=$(pipeline_input "$INPUT" tool_input.file_path tool_input.notebook_path)
[ -z "$FILE_PATH" ] && exit 0
# The checkout that owns the file decides: a worktree has its own pipeline.
pipeline_resolve "$INPUT" "$FILE_PATH" || exit 0

# Real paths, so that `..` and symlinks cannot walk around a rule.
KIND=$(python3 -I - "$FILE_PATH" "$PL_DATA" "$PL_ROOT" <<'PYEOF'
import os, sys

path, data, root = [os.path.realpath(p) for p in sys.argv[1:]]


def inside(folder):
    return os.path.relpath(path, folder) if path.startswith(folder + os.sep) else None


rel = inside(data)
if rel is not None:
    top = rel.split(os.sep)[0]
    if rel in ('project.conf', 'verify.conf.sh'):
        print('runs-as-code')
    elif top in ('plans', 'lessons', 'docs'):
        print('notes')
    elif top == 'state':
        print('state')
else:
    rel = inside(root)
    if rel is not None and rel not in ('.claude/settings.local.json', '.claude/launch.json', 'CLAUDE.local.md'):
        print('repository')
PYEOF
)

case "$KIND" in
  notes) pipeline_answer allow "a note in the project's data folder" ;;
  runs-as-code) pipeline_answer ask "this file of the project's data is run as code" ;;
  state)
    echo "BLOCKED: the pipeline state is written only by pipeline-advance.sh." >&2
    exit 2 ;;
  repository)
    PHASE=$([ -f "$STATE_FILE" ] && python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("phase", ""))' "$STATE_FILE" 2>/dev/null)
    case "$PHASE" in
      coder) ;;
      "")
        echo "BLOCKED: no pipeline is running. Announce the flow, create a branch and run: bash $PL_SCRIPTS/pipeline-advance.sh init FIX" >&2
        exit 2 ;;
      *)
        echo "BLOCKED: code is edited in the coder phase (now: $PHASE)." >&2
        exit 2 ;;
    esac ;;
esac
exit 0
