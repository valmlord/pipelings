#!/bin/bash
# PreToolUse (Bash): hard stops for what no role may do, then no prompt for the plugin's own scripts.
# The rules read the text of the command; they stop ordinary mistakes and are not a sandbox.

INPUT=$(cat)
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_resolve "$INPUT" || exit 0
CMD=$(pipeline_input "$INPUT" tool_input.command)
[ -z "$CMD" ] && exit 0

block() { echo "BLOCKED: $1" >&2; exit 2; }

printf '%s' "$CMD" | python3 -I -X utf8 "$PL_LIB/git-write-check.py" "$PL_SCRIPTS"
# 10 is the reader's "no history write"; a crash exits with something else and blocks.
if [ $? -ne 10 ]; then
  block "only the user commits, pushes or rewrites history. In the handoff phase the committer writes commit.sh into the ticket folder, and the user runs it. If this command only mentions such a write, put the phrase in quotes; to read commit.sh, use cat."
fi

# Every grep on the command reads bytes: in UTF-8, a lone surrogate before a match hides it.
if [ -n "$GUARD_DENY_RE" ]; then
  printf '%s\n' "$CMD" | LC_ALL=C grep -qE -e "$GUARD_DENY_RE" 2>/dev/null
  case $? in
    0) block "this command is the user's to run, not the pipeline's (GUARD_DENY_RE in $PL_DATA/project.conf)." ;;
    1) ;;
    # An error must not look like "no match": that would switch the ban off without a word.
    *) block "GUARD_DENY_RE in $PL_DATA/project.conf does not work, so no command can be checked against it. Fix it there." ;;
  esac
fi

if printf '%s\n' "$CMD" | LC_ALL=C grep -qE 'docker[[:space:]]+compose.*[[:space:]]down[[:space:]].*-v|(psql|mysql)[^|;&]*<'; then
  block "this resets or overwrites a database. Only the user does that."
fi

if printf '%s\n' "$CMD" | LC_ALL=C grep -qE '(npm|pnpm|yarn)[[:space:]]+(install|i|ci|add)([[:space:]].*)?[[:space:]](--force|--legacy-peer-deps)'; then
  block "never bypass a dependency conflict. Report it instead."
fi

case "$CMD" in
  *PIPELINE_CALLER*) block "votes, plans and test results are recorded only by the plugin." ;;
esac

if pipeline_names_env_file "$CMD"; then
  block ".env files hold credentials."
fi

# The data folder, its state and the folder above it, however the command spells them: the absolute
# path, ~/, $HOME/ or ${HOME}/, a doubled slash or /./ inside it, a trailing /*, and a bare `state`
# when the command runs in, or names, the data folder. Deleting means rm or mv (also as /bin/rm) or
# find with -delete or -exec rm.
re() { printf '%s' "$1" | sed 's/[][\.^$*+?(){}|]/\\&/g'; }
spellings() {
  case "$1" in
    "$HOME"/*) echo "($(re "$1")|"'(~|\$HOME|\$\{HOME\})'"$(re "${1#"$HOME"}"))" ;;
    *) re "$1" ;;
  esac
}
END='([[:space:]";&|)]|'"'"'|$)'
DATA_RE="$(spellings "$PL_DATA")"
STATE_RE="$DATA_RE/state(/|$END)"
WHOLE_RE="($DATA_RE|$(spellings "$PL_HOME"))(/|/\\*)?$END"
RM_RE='(^|[;&|[:space:]/])(rm|mv)[[:space:]]'
FIND_RE='(^|[;&|[:space:]/])find[[:space:]]'
RELATIVE_RE='(.*([[:space:]"]|'"'"'))?(\.\.?/)?(state|'"$(re "$(basename "$PL_DATA")")"')(/|'"$END"')'
PLAIN=$(printf '%s' "$CMD" | LC_ALL=C sed -E 's#/(\./)+#/#g; s#//+#/#g')
IN_DATA=0
case "$(pipeline_input "$INPUT" cwd)/" in "$PL_DATA"/*|"$PL_HOME/") IN_DATA=1 ;; esac
printf '%s\n' "$PLAIN" | LC_ALL=C grep -qE -e "$DATA_RE" && IN_DATA=1
if printf '%s\n' "$PLAIN" | LC_ALL=C grep -qE -e "$RM_RE.*($STATE_RE|$WHOLE_RE)" \
   || printf '%s\n' "$PLAIN" | LC_ALL=C grep -qE -e "$FIND_RE.*($STATE_RE|$WHOLE_RE).*-(delete|exec[[:space:]]+(/bin/)?rm)" \
   || { [ "$IN_DATA" -eq 1 ] && printf '%s\n' "$PLAIN" | LC_ALL=C grep -qE -e "$RM_RE$RELATIVE_RE"; }; then
  block "do not delete or move the data folder or a pipeline state in it; finish the pipeline or abort it. The user removes the data with /pipelings:remove."
fi

case "$(printf '%s' "$CMD" | python3 -I -X utf8 "$PL_LIB/own-command.py" "$PL_SCRIPTS")" in
  allow) pipeline_answer allow "a script of the plugin" ;;
  ask) pipeline_answer ask "this deletes data or passes a gate without its check" ;;
esac
exit 0
