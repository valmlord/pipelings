#!/bin/bash
# PreToolUse (Read|Grep|Glob): .env files are not read; the plugin and the project's data need no prompt.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
[ -d "$PL_HOME" ] || exit 0
TARGET=$(pipeline_input "$INPUT" tool_input.file_path tool_input.path)
pipeline_resolve "$INPUT" "$TARGET" || exit 0

# Grep's `pattern` is its search text; Glob's is a path.
TOOL=$(pipeline_input "$INPUT" tool_name)
FILTER=""
case "$TOOL" in
  Grep) FILTER=$(pipeline_input "$INPUT" tool_input.glob) ;;
  Glob) FILTER=$(pipeline_input "$INPUT" tool_input.pattern) ;;
esac
if pipeline_names_env_file "$TARGET $FILTER"; then
  echo "BLOCKED: .env files hold credentials." >&2
  exit 2
fi

# A filter that climbs or starts at the root could leave the folder that is allowed.
case "$FILTER" in /*|*..*) exit 0 ;; esac
if [ -n "$TARGET" ] && python3 -I -c '
import os, sys
target, *allowed = [os.path.realpath(path) for path in sys.argv[1:]]
sys.exit(0 if any(target == folder or target.startswith(folder + os.sep) for folder in allowed) else 1)' \
  "$TARGET" "$PL_PLUGIN" "$PL_DATA"; then
  pipeline_answer allow "a file of the plugin or of the project's data"
fi
exit 0
