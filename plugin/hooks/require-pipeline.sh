#!/bin/bash
# PreToolUse (Edit|Write|NotebookEdit): repository files are edited only inside a pipeline, test files in
# the tester phase and any file in the coder phase; the tester edits test files only. In the data
# folder, notes are free, what is run as code or waives a check asks, and the state is closed.
# The check reads the state file rather than the transcript: a pasted report must not unlock edits.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
[ -d "$PL_HOME" ] || exit 0
FILE_PATH=$(pipeline_input "$INPUT" tool_input.file_path tool_input.notebook_path)
[ -z "$FILE_PATH" ] && exit 0
# The checkout that owns the file decides: a worktree has its own pipeline.
pipeline_resolve "$INPUT" "$FILE_PATH" || exit 0

# Real paths, so that `..` and symlinks cannot walk around a rule.
# The first line is the kind; for a repository file the second is its path in the checkout.
FOUND=$(python3 -I - "$FILE_PATH" "$PL_DATA" "$PL_ROOT" <<'PYEOF'
import os, sys

path, data, root = [os.path.realpath(p) for p in sys.argv[1:]]


def inside(folder):
    return os.path.relpath(path, folder) if path.startswith(folder + os.sep) else None


rel = inside(data)
if rel is not None:
    top = rel.split(os.sep)[0]
    if rel in ('project.conf', 'verify.conf.sh'):
        print('runs-as-code')
    elif top == 'plans' and os.path.basename(rel).lower() == 'hygiene-waivers.md':
        print('waives-a-check')
    elif top in ('plans', 'lessons', 'docs'):
        print('notes')
    elif top == 'state':
        print('state')
else:
    rel = inside(root)
    if rel is not None and rel not in ('.claude/settings.local.json', '.claude/launch.json', 'CLAUDE.local.md'):
        # Bytes, so that a locale that cannot encode the name does not lose it.
        sys.stdout.buffer.write(b'repository\n' + os.fsencode(rel))
PYEOF
)
KIND=${FOUND%%$'\n'*}
RELATIVE=${FOUND#*$'\n'}

only_tests() {
  pipeline_is_test_path "$RELATIVE" && return 0
  echo "BLOCKED: only test files can be edited here (TEST_PATH_RE in $PL_DATA/project.conf): $RELATIVE" >&2
  exit 2
}

case "$KIND" in
  notes) pipeline_answer allow "a note in the project's data folder" ;;
  runs-as-code) pipeline_answer ask "this file of the project's data is run as code" ;;
  waives-a-check) pipeline_answer ask "this file gets a finding past a check" ;;
  state)
    echo "BLOCKED: the pipeline state is written only by pipeline-advance.sh." >&2
    exit 2 ;;
  repository)
    PHASE=$(pipeline_phase "$STATE_FILE")
    case "$PHASE" in
      coder) [ "$(pipeline_input "$INPUT" agent_type)" != "pipelings:tester" ] || only_tests ;;
      tester) only_tests ;;
      "")
        echo "BLOCKED: no pipeline is running. Announce the flow, create a branch and run: bash $PL_SCRIPTS/pipeline-advance.sh init <flow>" >&2
        exit 2 ;;
      *)
        echo "BLOCKED: code is edited in the coder phase (now: $PHASE)." >&2
        exit 2 ;;
    esac ;;
esac
exit 0
