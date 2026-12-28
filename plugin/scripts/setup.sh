#!/bin/bash
# Creates the data folder of a repository, then turns the hooks on once its files are filled in.
#   setup.sh start [--new]   --new: start a new folder although one of a moved repository has the name
#   setup.sh finish
# The hooks act only where project.conf exists, so an interrupted setup leaves the repository alone.
set -uo pipefail
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"

usage() { echo "usage: setup.sh start [--new] | setup.sh finish" >&2; exit 2; }
fail() { echo "$1" >&2; exit 1; }
# Usage: at_least <version> <major> <minor>
at_least() {
  local major="${1%%.*}" rest="${1#*.}"
  local minor="${rest%%.*}"
  [ "$major" -gt "$2" ] 2>/dev/null || { [ "$major" -eq "$2" ] && [ "$minor" -ge "$3" ]; } 2>/dev/null
}

COMMAND="${1:-}"
case "$COMMAND:${2:-}" in start:|start:--new|finish:) ;; *) usage ;; esac

version=$(git --version 2>/dev/null | sed -nE 's/^git version ([0-9]+\.[0-9]+[0-9.]*).*/\1/p')
at_least "$version" 2 31 || fail "Pipelings needs git 2.31 or newer; found: ${version:-no git}."
version=$(python3 -I -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null)
at_least "$version" 3 9 || fail "Pipelings needs python3 3.9 or newer; found: ${version:-no python3}."

common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || fail "Not a git checkout: $PWD."
case "$common" in */.git) ;; *) fail "Pipelings needs a checkout whose git folder is <checkout>/.git; found: $common." ;; esac
MAIN="${common%/.git}"
git rev-parse -q --verify HEAD >/dev/null || fail "This repository has no commit yet. Make the first commit, then run setup again."

DATA=$(pipeline_find_data "$MAIN")

if [ "$COMMAND" = "start" ]; then
  if [ -n "$DATA" ] && [ -f "$DATA/project.conf" ]; then
    echo "Already set up: $DATA"
    exit 0
  fi
  umask 077
  mkdir -p "$PL_HOME" || fail "Could not create $PL_HOME."
  PL_HOME=$(cd -P "$PL_HOME" && pwd -P)
  if [ -z "$DATA" ]; then
    DATA="$PL_HOME/$(pipeline_slug "$MAIN")"
    if [ -f "$DATA/repo" ] || [ -f "$DATA/project.conf" ]; then
      old=$(cat "$DATA/repo" 2>/dev/null)
      if [ ! -d "$old" ] && [ "${2:-}" != "--new" ]; then
        echo "$DATA holds the data of a repository that was at $old." >&2
        echo "Same repository, moved: put $MAIN into $DATA/repo and run setup again." >&2
        echo "A different repository: run setup.sh start --new. The old data stays where it is." >&2
        exit 1
      fi
      DATA="$DATA-$(pipeline_hash "$MAIN")"
    fi
  fi
  mkdir -p "$DATA/docs" || fail "Could not create $DATA."
  [ -f "$DATA/repo" ] || printf '%s\n' "$MAIN" > "$DATA/repo"
  for file in project.conf.new verify.conf.sh docs/project.md; do
    [ -f "$DATA/$file" ] || cp "$PL_PLUGIN/seed/$file" "$DATA/$file" || fail "Could not write $DATA/$file."
  done
  remote=$(pipeline_detect_remote "$MAIN")
  base=$(pipeline_detect_base "$MAIN" "$remote")
  echo "Data folder: $DATA"
  echo "Remote: ${remote:-none found}"
  echo "Base branch: ${base:-none found}"
  exit 0
fi

[ -n "$DATA" ] || fail "Setup has not started here. Run: setup.sh start"
[ -f "$DATA/project.conf" ] && [ ! -f "$DATA/project.conf.new" ] && { echo "Already set up: $DATA"; exit 0; }

PROBLEMS=""
problem() { PROBLEMS="$PROBLEMS  $1
"; }
for file in project.conf.new verify.conf.sh docs/project.md; do
  if [ ! -f "$DATA/$file" ]; then problem "$file is missing"; continue; fi
  grep -q '<fill in:' "$DATA/$file" && problem "$file still holds a <fill in: ...> placeholder"
  case "$file" in *.md) continue ;; esac
  error=$(bash -n "$DATA/$file" 2>&1) || problem "$file is not valid bash: $(printf '%s\n' "$error" | head -1)"
done
if [ -f "$DATA/project.conf.new" ] && bash -n "$DATA/project.conf.new" 2>/dev/null; then
  error=$(
    pipeline_defaults
    # shellcheck source=/dev/null
    source "$DATA/project.conf.new" >/dev/null
    [ -n "$BASE_BRANCH" ] || echo "BASE_BRANCH is empty in project.conf.new"
    # The same grep and locale as the guards, which cannot enforce a pattern it does not accept.
    for name in GUARD_DENY_RE TEST_PATH_RE; do
      [ -n "${!name}" ] || continue
      reason=$(printf '\n' | LC_ALL=C grep -qE -e "${!name}" 2>&1)
      [ $? -le 1 ] || echo "$name does not compile: $reason"
    done
    FORBID_TEXT_RE="$FORBID_TEXT_RE" python3 -I -X utf8 -c '
import os, re, sys
try:
    re.compile(os.environ["FORBID_TEXT_RE"])
except re.error as error:
    print("FORBID_TEXT_RE does not compile: %s" % error)'
  ) || problem "project.conf.new stops with an error when it is loaded; the error is above"
  [ -z "$error" ] || problem "$error"
fi
if [ -n "$PROBLEMS" ]; then
  printf 'Setup is not finished. In %s:\n%s' "$DATA" "$PROBLEMS" >&2
  exit 1
fi
mv "$DATA/project.conf.new" "$DATA/project.conf" || fail "Could not write $DATA/project.conf."
echo "Set up: $DATA"
