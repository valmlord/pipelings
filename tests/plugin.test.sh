#!/bin/bash
# End-to-end tests of the plugin: sets up throwaway repositories under a temp folder and drives the
# hooks and scripts the way Claude Code does, through their command lines, exit codes, hook JSON and
# data files. Touches nothing outside its temp folder. Exit 0 = every check passed.
#
#   bash tests/plugin.test.sh [-v] [plugin dir]
set -uo pipefail

VERBOSE=0; PLUGIN_ARG=""
for arg in "$@"; do
  case "$arg" in -v) VERBOSE=1 ;; *) PLUGIN_ARG="$arg" ;; esac
done
ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PLUGIN_ARG="${PLUGIN_ARG:-$ROOT/plugin}"

# The interpreter that runs this file also runs the scripts under test (bash 3.2 on macOS).
PATH="$(dirname "$BASH"):$PATH"; export PATH
bash --version | head -1

HOOK_NAMES="require-pipeline bash-code-guard read-guard phase-gate judge-vote save-plan phase-complete context"
SCRIPT_NAMES="pipeline-advance verify ticket-base text-check setup remove red-test"
missing=""
[ -f "$PLUGIN_ARG/.claude-plugin/plugin.json" ] || missing="$missing .claude-plugin/plugin.json"
[ -f "$PLUGIN_ARG/hooks/hooks.json" ] || missing="$missing hooks/hooks.json"
for name in $HOOK_NAMES; do [ -f "$PLUGIN_ARG/hooks/$name.sh" ] || missing="$missing hooks/$name.sh"; done
for name in $SCRIPT_NAMES; do [ -f "$PLUGIN_ARG/scripts/$name.sh" ] || missing="$missing scripts/$name.sh"; done
if [ -n "$missing" ]; then
  echo "  FAIL the plugin is missing or incomplete at $PLUGIN_ARG"
  echo "       not found:$missing"
  echo "plugin.test: 0 passed, 1 failed"
  exit 1
fi
PLUGIN="$(cd -P "$PLUGIN_ARG" && pwd -P)"
SCRIPTS="$PLUGIN/scripts"

W="$(mktemp -d "${TMPDIR:-/tmp}/pipelings-test.XXXXXX")"; W="$(cd -P "$W" && pwd -P)"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home" "$W/pipelings"
export HOME="$W/home" PIPELINGS_HOME="$W/pipelings" CLAUDE_CONFIG_DIR="$W/claude" CLAUDE_PLUGIN_ROOT="$PLUGIN"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export CLAUDE_CODE_SESSION_ID=sess-1
unset CLAUDE_PROJECT_DIR PIPELINE_CHECKOUT PIPELINE_CALLER

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); [ "$VERBOSE" -eq 1 ] && echo "  ok   $1"; return 0; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -5 | sed 's/^/       /'; return 0; }
check() { local name="$1" out; shift; if out=$("$@" 2>&1); then ok "$name"; else bad "$name" "$out"; fi; }
# expect <exit code> <name> <command...>
expect() { local want="$1" name="$2" out rc; shift 2; out=$("$@" 2>&1); rc=$?
  if [ "$rc" -eq "$want" ]; then ok "$name"; else bad "$name (exit $rc, wanted $want)" "$out"; fi; }
# expect_msg <exit code> <name> <pattern> <command...>: the exit code and a line of the output
expect_msg() { local want="$1" name="$2" pat="$3" out rc; shift 3; out=$("$@" 2>&1); rc=$?
  if [ "$rc" -eq "$want" ] && printf '%s' "$out" | grep -qE -- "$pat"; then ok "$name"; else bad "$name (exit $rc, wanted $want)" "$out"; fi; }
has()   { if printf '%s' "$2" | grep -qE -- "$3"; then ok "$1"; else bad "$1" "$2"; fi; }
lacks() { if printf '%s' "$2" | grep -qE -- "$3"; then bad "$1" "$2"; else ok "$1"; fi; }
same()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got: $2 / wanted: $3"; fi; }
# Every file under a folder with its checksum, to show that nothing in it changed.
tree_sum() { (cd "$1" 2>/dev/null && find . -type f -exec cksum {} \; | LC_ALL=C sort); }

adv()    { bash "$SCRIPTS/pipeline-advance.sh" "$@"; }
verify() { bash "$SCRIPTS/verify.sh" "$@"; }
textcheck() { bash "$SCRIPTS/text-check.sh" "$@"; }

# --- hook inputs ---------------------------------------------------------------------------------
TRANSCRIPT="$W/transcripts/sess-1.jsonl"; OTHER_TRANSCRIPT="$W/transcripts/sess-2.jsonl"
mkdir -p "$W/transcripts"; : > "$TRANSCRIPT"; : > "$OTHER_TRANSCRIPT"
CWD=""   # the session's folder in the next hook input
# tool_json <tool> [<key> <value>]...
tool_json() {
  python3 -c '
import json, sys
a = sys.argv[1:]
print(json.dumps({"hook_event_name": "PreToolUse", "cwd": a[0], "session_id": "sess-1", "tool_name": a[1],
                  "tool_input": dict(zip(a[2::2], a[3::2]))}))' "$CWD" "$@"
}
edit_json()  { tool_json Edit file_path "$1"; }
bash_json()  { tool_json Bash command "$1"; }
agent_json() { tool_json Agent subagent_type "$1" prompt "Review the change."; }
stop_json()  { printf '{"hook_event_name": "Stop", "cwd": "%s", "session_id": "%s", "transcript_path": "%s"}' "$CWD" "$1" "$2"; }
# judge_json <agent type> <report> [<agent transcript>] [<agent id>]
judge_json() {
  python3 -c '
import json, sys
a = sys.argv[1:]
print(json.dumps({"hook_event_name": "SubagentStop", "cwd": a[0], "session_id": "sess-1", "transcript_path": a[1],
                  "agent_type": a[2], "last_assistant_message": a[3], "agent_transcript_path": a[4],
                  **({"agent_id": a[5]} if a[5] else {})}))' \
    "$CWD" "$TRANSCRIPT" "$1" "$2" "${3:-}" "${4:-}"
}

# hook <name> <json>: sets RC, OUT (stdout), ERR (stderr) and DECISION (block, ask, allow, none, error)
hook() {
  printf '%s' "$2" | bash "$PLUGIN/hooks/$1.sh" > "$W/hook.out" 2> "$W/hook.err"; RC=$?
  OUT=$(cat "$W/hook.out"); ERR=$(cat "$W/hook.err")
  local said=""
  case "$OUT" in
    *permissionDecision*|*'"decision"'*) said=$(printf '%s' "$OUT" | python3 -c '
import json, sys
d = json.load(sys.stdin)
v = (d.get("hookSpecificOutput") or {}).get("permissionDecision") or d.get("decision") or ""
print({"deny": "block", "approve": "allow"}.get(v, v))' 2>/dev/null) ;;
  esac
  if [ "$RC" -eq 2 ]; then DECISION=block
  elif [ "$RC" -ne 0 ]; then DECISION=error
  else DECISION="${said:-none}"; fi
}
# decide <block|ask|allow|none> <name> <hook> <json> [<pattern of the message>]
decide() {
  hook "$3" "$4"
  if [ "$DECISION" = "$1" ] && { [ -z "${5:-}" ] || printf '%s\n%s' "$OUT" "$ERR" | grep -qE -- "$5"; }; then ok "$2"
  else bad "$2 (answer $DECISION, exit $RC, wanted $1)" "$ERR $OUT"; fi
}
HISTORY_MSG='BLOCKED: only the user commits, pushes or rewrites history'
ENV_MSG='BLOCKED: \.env files hold credentials'

# --- fixtures ------------------------------------------------------------------------------------
new_repo() {  # <dir>: a repository on main with a remote and one commit
  mkdir -p "$1" && git -C "$1" init -q && git -C "$1" symbolic-ref HEAD refs/heads/main && mkdir -p "$1/src" "$1/tests"
  echo 'print("a")' > "$1/src/app.py"; echo 'def test_a(): pass' > "$1/tests/test_app.py"
  git -C "$1" add -A && git -C "$1" commit -q -m init
  git init -q --bare "$1.origin.git" && git -C "$1" remote add origin "$1.origin.git" && git -C "$1" push -q origin main
}
write_conf() {  # <file>: every text setting on, for a made-up user
  cat > "$1" <<'CONF'
USER_NAME='Robin'
CHAT_LANGUAGE='Esperanto'
FORBID_TEXT_RE='[\u0400-\u04ff]'
REFUSE_AI_ATTRIBUTION='1'
PLAIN_PUNCTUATION='1'
REMOTE='origin'
BASE_BRANCH='main'
TICKET_RE=''
TITLE_RE='^(feat|fix|refactor|perf|test|docs|chore)(\([^)]+\))?!?: [^ ].*[^.]$'
GUARD_DENY_RE='make[[:space:]]+deploy'
TEST_COMMAND='python3 -B'
CONF
}
write_verify_conf() {  # <file>
  cat > "$1" <<'CONF'
py_syntax() { local f; for f in $(existing_changed '\.py$'); do python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$f" || return 1; done; }
has_change '\.py$' && step py-syntax py_syntax
CONF
}
fill_data() {  # <data folder>
  write_conf "$1/project.conf.new"; write_verify_conf "$1/verify.conf.sh"
  mkdir -p "$1/docs"; printf '# Project\n\nA small Python app. No test suite.\n' > "$1/docs/project.md"
}
setup_project() {  # <repo> <data folder name>
  (cd "$1" && bash "$SCRIPTS/setup.sh" start) > "$W/setup.log" 2>&1 || { bad "setup start in $2" "$(cat "$W/setup.log")"; return 1; }
  fill_data "$PIPELINGS_HOME/$2"
  (cd "$1" && bash "$SCRIPTS/setup.sh" finish) > "$W/setup.log" 2>&1 || { bad "setup finish in $2" "$(cat "$W/setup.log")"; return 1; }
}

# Non-ASCII fixtures are built from octal escapes, so this file stays ASCII.
EM_DASH=$(printf '\342\200\224'); CURLY_APOSTROPHE=$(printf '\342\200\231'); ROCKET=$(printf '\360\237\232\200')
CYRILLIC_WORD=$(printf '\320\276\321\210\320\270\320\261\320\272\320\260')
# The installed locales that cannot encode Cyrillic. Linux lists ISO8859-1 as en_US.iso88591.
installed_locales() { locale -a 2>/dev/null | grep -ixE "en_US\.($1)" || true; }
LATIN1_LOCALE=$(installed_locales 'iso-?8859-?1')
NARROW_LOCALES="$(installed_locales 'us-ascii') $LATIN1_LOCALE"

echo "== the plugin's scripts parse"
SH_COUNT=0
while IFS= read -r script; do
  SH_COUNT=$((SH_COUNT + 1)); check "bash -n ${script#"$PLUGIN"/}" bash -n "$script"
done < <(find "$PLUGIN" -type f -name '*.sh' | sort)
while IFS= read -r script; do
  check "python compiles ${script#"$PLUGIN"/}" python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$script"
done < <(find "$PLUGIN" -type f -name '*.py' | sort)
[ "$SH_COUNT" -gt 0 ] && ok "found shell scripts" || bad "found shell scripts"

echo "== the hooks are wired to their events"
while read -r event matcher file; do
  check "hooks.json runs $file on $event ($matcher)" python3 - "$PLUGIN/hooks/hooks.json" "$event" "$matcher" "$file" <<'PY'
import json, sys
path, event, matcher, name = sys.argv[1:]
data = json.load(open(path))
groups = data.get('hooks', data).get(event, [])
wanted = 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/%s"' % name
found = [g.get('matcher', '') for g in groups for h in g.get('hooks', []) if h.get('command') == wanted]
assert found == ['' if matcher == '-' else matcher], 'matchers for %s: %r' % (wanted, found)
PY
done <<'ROWS'
PreToolUse Edit|Write|NotebookEdit require-pipeline.sh
PreToolUse Bash bash-code-guard.sh
PreToolUse Read|Grep|Glob read-guard.sh
PreToolUse Agent phase-gate.sh
SubagentStop - judge-vote.sh
SubagentStop - save-plan.sh
Stop - phase-complete.sh
SessionStart - context.sh
SubagentStart ^pipelings: context.sh
ROWS

echo "== setup"
A="$W/client-app"; new_repo "$A"; DATA="$PIPELINGS_HOME/client-app"
mkdir -p "$A/.claude"; echo '{"permissions": {}}' > "$A/.claude/settings.local.json"; echo 'mine' > "$A/CLAUDE.local.md"
cp "$A/.claude/settings.local.json" "$W/settings.before"; cp "$A/CLAUDE.local.md" "$W/claude-local.before"
STATUS_BEFORE=$(git -C "$A" status --porcelain)
cd "$A" || exit 1
CWD="$A"
expect 0 "setup start succeeds" bash "$SCRIPTS/setup.sh" start
check "start creates the data folder with its seed files" test -f "$DATA/repo" -a -f "$DATA/project.conf.new" -a -f "$DATA/verify.conf.sh" -a -f "$DATA/docs/project.md"
same "the data folder records the main checkout" "$(cat "$DATA/repo" 2>/dev/null)" "$A"
same "the data folder is private to its owner" "$(python3 -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$DATA" 2>&1)" 0o700
check "start does not turn the settings on" test ! -e "$DATA/project.conf"
decide none "before finish a commit is not blocked" bash-code-guard "$(bash_json 'git commit -m x')"
decide none "before finish an edit is not blocked" require-pipeline "$(edit_json "$A/src/app.py")"
expect 1 "finish refuses the unfilled seed files" bash "$SCRIPTS/setup.sh" finish
fill_data "$DATA"
for part in project.conf.new verify.conf.sh docs/project.md; do
  cp "$DATA/$part" "$W/part.bak"; printf '# <fill in: something>\n' >> "$DATA/$part"
  expect_msg 1 "finish refuses a placeholder left in $part" "$(basename "$part" .new)" bash "$SCRIPTS/setup.sh" finish
  cp "$W/part.bak" "$DATA/$part"
done
for part in project.conf.new verify.conf.sh; do
  cp "$DATA/$part" "$W/part.bak"; echo 'if then' >> "$DATA/$part"
  expect 1 "finish refuses a $part that is not valid bash" bash "$SCRIPTS/setup.sh" finish
  cp "$W/part.bak" "$DATA/$part"
done
cp "$DATA/project.conf.new" "$W/part.bak"
printf "BASE_BRANCH=''\n" >> "$DATA/project.conf.new"
expect_msg 1 "finish refuses an empty base branch" 'BASE_BRANCH' bash "$SCRIPTS/setup.sh" finish
cp "$W/part.bak" "$DATA/project.conf.new"; printf "FORBID_TEXT_RE='['\n" >> "$DATA/project.conf.new"
expect_msg 1 "finish refuses a forbidden pattern that does not compile" 'FORBID_TEXT_RE' bash "$SCRIPTS/setup.sh" finish
cp "$W/part.bak" "$DATA/project.conf.new"
printf "GUARD_DENY_RE='(npm|yarn run deploy'\n" >> "$DATA/project.conf.new"
expect_msg 1 "finish refuses a deny pattern that does not compile" 'GUARD_DENY_RE does not compile: .' bash "$SCRIPTS/setup.sh" finish
# A range that runs backwards in characters and forwards in bytes; the guard matches bytes.
cp "$W/part.bak" "$DATA/project.conf.new"; printf "GUARD_DENY_RE='[\321\217-\320\260]'\nBASE_BRANCH=''\n" >> "$DATA/project.conf.new"
lacks "finish judges a deny pattern as the shell guard does" "$(LC_ALL=en_US.UTF-8 bash "$SCRIPTS/setup.sh" finish 2>&1)" 'GUARD_DENY_RE'
cp "$W/part.bak" "$DATA/project.conf.new"; echo 'TITLE_RE="$NOT_SET"' >> "$DATA/project.conf.new"
expect_msg 1 "finish refuses settings that refer to an unset variable" 'NOT_SET' bash "$SCRIPTS/setup.sh" finish
cp "$W/part.bak" "$DATA/project.conf.new"
check "a refused finish leaves the hooks off" test ! -e "$DATA/project.conf"
expect 0 "finish accepts filled files" bash "$SCRIPTS/setup.sh" finish
check "finish turns the settings on" test -f "$DATA/project.conf" -a ! -e "$DATA/project.conf.new"
decide block "after finish a commit is blocked" bash-code-guard "$(bash_json 'git commit -m x')" "$HISTORY_MSG"
same "setup leaves git status as it was" "$(git -C "$A" status --porcelain)" "$STATUS_BEFORE"
check "setup leaves an existing settings.local.json unchanged" cmp "$A/.claude/settings.local.json" "$W/settings.before"
check "setup leaves an existing CLAUDE.local.md unchanged" cmp "$A/CLAUDE.local.md" "$W/claude-local.before"
# The two personal files would otherwise leave every later tree dirty.
printf '.claude/\nCLAUDE.local.md\n' >> "$A/.git/info/exclude"
SUM=$(tree_sum "$DATA")
expect_msg 0 "start in a set up repository names the folder" "$DATA" bash "$SCRIPTS/setup.sh" start
same "start in a set up repository changes nothing" "$(tree_sum "$DATA")" "$SUM"
mkdir -p "$W/plain"
expect 1 "setup outside a git repository fails" bash -c 'cd "$1" && bash "$2" start' _ "$W/plain" "$SCRIPTS/setup.sh"
git init -q "$W/unborn"
expect 1 "setup in a repository without a commit fails" bash -c 'cd "$1" && bash "$2" start' _ "$W/unborn" "$SCRIPTS/setup.sh"

HALF="$W/half-done"; new_repo "$HALF"
(cd "$HALF" && bash "$SCRIPTS/setup.sh" start) >/dev/null 2>&1
echo '# my notes' >> "$PIPELINGS_HOME/half-done/docs/project.md"; rm -f "$PIPELINGS_HOME/half-done/verify.conf.sh"
expect 0 "an interrupted setup can be started again" bash -c 'cd "$1" && bash "$2" start' _ "$HALF" "$SCRIPTS/setup.sh"
check "starting again keeps the existing files" grep -q '^# my notes$' "$PIPELINGS_HOME/half-done/docs/project.md"
check "starting again adds the missing file" test -f "$PIPELINGS_HOME/half-done/verify.conf.sh"

mkdir -p "$W/site"; printf 'open("%s", "w")\n' "$W/site-ran" > "$W/site/sitecustomize.py"
(cd "$HALF" && PYTHONPATH="$W/site" bash "$SCRIPTS/setup.sh" start) >/dev/null 2>&1
check "setup runs no python from the caller's PYTHONPATH" test ! -e "$W/site-ran"

SPACED="$W/.my app"; new_repo "$SPACED"
(cd "$SPACED" && bash "$SCRIPTS/setup.sh" start) >/dev/null 2>&1
check "the data folder name has no spaces and no leading dot" test -f "$PIPELINGS_HOME/my-app/repo"

echo "== one basename, two repositories, and a moved one"
mkdir -p "$W/one" "$W/two"; new_repo "$W/one/twin"; new_repo "$W/two/twin"
setup_project "$W/one/twin" twin
(cd "$W/two/twin" && bash "$SCRIPTS/setup.sh" start) >/dev/null 2>&1
SECOND=$(ls "$PIPELINGS_HOME" | grep -E '^twin-[0-9a-f]{8}$' | head -1)
has "the second repository of a basename gets a suffixed folder" "$SECOND" '^twin-[0-9a-f]{8}$'
same "the first folder still belongs to the first repository" "$(cat "$PIPELINGS_HOME/twin/repo" 2>/dev/null)" "$W/one/twin"
same "the suffixed folder belongs to the second repository" "$(cat "$PIPELINGS_HOME/$SECOND/repo" 2>/dev/null)" "$W/two/twin"
mkdir -p "$W/old-place" "$W/new-place"; new_repo "$W/old-place/gone"; setup_project "$W/old-place/gone" gone
rm -rf "$W/old-place/gone"; new_repo "$W/new-place/gone"
SUM=$(tree_sum "$PIPELINGS_HOME/gone")
OUT=$(cd "$W/new-place/gone" && bash "$SCRIPTS/setup.sh" start 2>&1); RC=$?
same "start stops when the folder belongs to a path that is gone" "$RC" 1
has "it names the old path" "$OUT" "$W/old-place/gone"
has "it offers to correct the repo file" "$OUT" "$W/new-place/gone"
has "it offers a new folder" "$OUT" 'start --new'
same "the stopped start changes nothing" "$(tree_sum "$PIPELINGS_HOME/gone")" "$SUM"
expect 0 "start --new succeeds" bash -c 'cd "$1" && bash "$2" start --new' _ "$W/new-place/gone" "$SCRIPTS/setup.sh"
same "start --new leaves the old folder unchanged" "$(tree_sum "$PIPELINGS_HOME/gone")" "$SUM"
check "start --new uses a suffixed folder" bash -c 'ls "$1" | grep -qE "^gone-[0-9a-f]{8}$"' _ "$PIPELINGS_HOME"

echo "== a repository that is not set up is left alone"
B="$W/untouched"; new_repo "$B"; echo 'K=1' > "$B/.env"
cd "$A" || exit 1
git switch -q -c fix/first
expect 0 "a pipeline starts in the set up repository" adv init FIX
export CLAUDE_PROJECT_DIR="$A"
CWD="$B"
silent() {  # <name> <hook> <json>
  hook "$2" "$3"
  if [ "$RC" -eq 0 ] && [ -z "$OUT$ERR" ]; then ok "$1"; else bad "$1 (exit $RC)" "$ERR $OUT"; fi
}
silent "the edit guard says nothing there" require-pipeline "$(edit_json "$B/src/app.py")"
silent "the shell guard says nothing there" bash-code-guard "$(bash_json 'git commit -m x')"
silent "the read guard says nothing there" read-guard "$(tool_json Read file_path "$B/.env")"
silent "the role gate says nothing there" phase-gate "$(agent_json pipelings:coder-backend)"
silent "the vote hook says nothing there" judge-vote "$(judge_json pipelings:judge-behavior $'ok\nVERDICT: PASS')"
silent "the stop hook says nothing there" phase-complete "$(stop_json sess-1 "$TRANSCRIPT")"
silent "the context hook says nothing there" context "{\"hook_event_name\": \"SessionStart\", \"cwd\": \"$B\"}"
CWD="$W/plain"; export CLAUDE_PROJECT_DIR="$A/src"
decide block "from outside any repository the session's start folder decides" bash-code-guard "$(bash_json 'git commit -m x')" "$HISTORY_MSG"
CWD="$DATA/plans"
decide block "from inside the data folder the session's start folder decides" bash-code-guard "$(bash_json 'git commit -m x')" "$HISTORY_MSG"
unset CLAUDE_PROJECT_DIR
CWD="$A"

echo "== history writes are blocked"
TICKET="$DATA/plans/fix-first"
# One command per row, only ever passed to the hook as JSON. <NL> is a line break, <TAB> a tab,
# <T> the ticket folder, <S> the plugin's script folder.
guard_rows() {  # <block|pass>
  local row cmd want="$1"
  while IFS= read -r row; do
    cmd=${row//<NL>/$'\n'}; cmd=${cmd//<TAB>/$'\t'}; cmd=${cmd//<T>/$TICKET}; cmd=${cmd//<S>/$SCRIPTS}
    hook bash-code-guard "$(bash_json "$cmd")"
    if [ "$want" = block ]; then
      if [ "$DECISION" = block ] && printf '%s' "$ERR$OUT" | grep -q "$HISTORY_MSG"; then ok "blocks: $row"
      else bad "blocks: $row (answer $DECISION)" "$ERR $OUT"; fi
    else
      if [ "$DECISION" != block ] && [ "$DECISION" != error ]; then ok "passes: $row"
      else bad "passes: $row (answer $DECISION, exit $RC)" "$ERR $OUT"; fi
    fi
  done
}
# rows: history-blocked
guard_rows block <<'ROWS'
git commit -m x
git push
cd src && git push origin main
git merge feature
git rebase main
git tag v1
git cherry-pick abc123
git reset --hard
# note<NL>git commit -m x
a#;git commit -m x
# it's fine<NL>git commit -m x
# <<EOF<NL>git commit -m x<NL>EOF
# note \<NL>git commit -m x
echo it\'s done<NL>git commit -m x
echo \ #; git commit -m x
git \<NL>commit -m x
echo $'a\'b'; git commit -m $'c\'d'
echo `ls # x` && git commit -m x
echo `git commit -m x`
cat <<EOF && git commit -m x<NL>text<NL>EOF
cat <<EOF<NL>text<NL>EOF<NL>git commit -m x
(ls); git push
(ls)&&git push
(git add a && git commit -m x)
git add a;git commit -m x
echo $(git commit -m x)
x=$(git commit -m x)
git push>log
if true; then git commit -m x; fi
if git commit -m x; then echo ok; fi
for f in a b; do git commit -m $f; done
! git commit -m x
timeout 60 git commit -m x
echo a | xargs -n1 git commit -m
git diff --quiet || { git add a; git commit -m x; }
git -C "my dir" commit
git reset HEAD@{1} --hard
bash -c "git commit -m x"
bash -lc "git commit -m x"
timeout 60 bash -c "git commit -m x"
eval "git commit -m x"
eval eval eval eval true
echo 'x
echo "a \" b"; git commit -m x
echo 'a\'; git commit -m x
echo $#; git commit -m x
echo ${#PATH}; git commit -m x
echo ${PATH#a}; git commit -m x
echo ""#; git commit -m x
echo a'b'#c; git commit -m x
case a in a) git commit -m x;; esac
f() { git commit -m x; }; f
function f {<NL>git commit -m x<NL>}<NL>f
cat <<EOF # it's<NL>x<NL>EOF<NL>git commit -m x
cat <<'A B' ; git commit -m x<NL>x<NL>A B
cat <<\EOF<NL>it's<NL>EOF<NL>git commit -m x
cat <<"E"<NL>`<NL>E<NL>git commit -m x
cat <<"EOF"<NL>x<NL>EOF<NL>git commit -m x
cat <<E"O"F<NL>q<NL>EOF<NL>git commit -m x
cat <<EOF<NL>EOF <NL>EOF<NL>git commit -m x
cat <<EOF >f<NL>x<NL> EOF<NL>EOF<NL>git commit -m x
cat <<EOF | cat<NL># it's<NL>EOF<NL>git commit -m x
cat <<-E<NL><TAB>'<NL><TAB>E<NL>git commit -m x
cat <<A <<-B<NL>'<NL>A<NL>"<NL><TAB>B<NL>git commit -m x
cat <<A - <<B<NL>1<NL>A<NL>2<NL>B<NL>git commit -m x
cat <<A<NL><<B<NL>A<NL>git commit -m x
x=$(cat <<E<NL>it's<NL>E<NL>)<NL>git commit -m x
echo $(( 1 << 2 ))<NL>git commit -m x
echo $((1+2)); git commit -m x
cat <<< "a # b"; git commit -m x
cat <<<EOF<NL>git commit -m x
cat <<<x<NL>git commit -m x
echo a >&2; git commit -m x
echo a &>/dev/null; git commit -m x
echo a &>/dev/null&git commit -m x; wait
ls &>/dev/null&&git commit -m x
ls >/dev/null 2>&1 || true; git commit -m x
ls 2>&1 | cat; git commit -m x
true |& git commit -m x
echo a &<NL>git commit -m x
2>&1 git commit -m x
>/dev/null git commit -m x
GIT_DIR=x git commit -m x
echo \\; git commit -m x
echo \\# x; git commit -m x
echo \<NL># note<NL>git commit -m x
echo a\<NL>#b; git commit -m x
echo a \<NL>#b<NL>git commit -m x
echo a\<NL>#;git commit -m x
echo a#b<NL>git commit -m x
echo a;# it's<NL>git commit -m x
(# it's<NL>git commit -m x)
(<NL># note (it's)<NL>git commit -m x<NL>)
echo $(ls # it's<NL>); git commit -m x
echo $"it's"; git commit -m x
echo $'a\\'; git commit -m x
echo "$'"; git commit -m x; echo "'"
echo 'it'\''s'; git commit -m x
echo "`echo a`"; git commit -m x
echo `echo "a"`; git commit -m x
echo "`date`" && git commit -m x
echo "$(date)" && git commit -m x
# `x<NL>git commit -m x
echo {a,b}; git commit -m x
[[ a == a ]] && git commit -m x
[[ a =~ ^a ]] && git commit -m x
(( 1 )) && git commit -m x
arr=(a b); git commit -m x
{ git commit -m x; }
while git commit -m x; do break; done
while true; do git commit -m x; break; done
until false; do git commit -m x; break; done
if ! git commit -m x; then :; fi
time git commit -m x
exec git commit -m x
env git commit -m x
command git commit -m x
g""it commit -m x
git 'commit' -m x
git -c a.b="c d" commit
git --no-pager commit
git -C . push
git -C "$(pwd)" commit -m x
git -C "${PWD}" commit -m x
git -C ${PWD} commit -m x
D=.; git -C $D commit -m x
git add -A && git \<NL>  commit -m x
git commit -m "$(cat <<'EOF'<NL>it's "x"<NL>EOF<NL>)"
git add a; git commit -F - <<'EOF'<NL>it's<NL>EOF
find . -maxdepth 0 -exec git commit -m x \;
bash -c 'echo a # b<NL>git commit -m x'
bash -c 'bash -lc "git commit -m x"'
bash -e -o pipefail -c 'git commit -m x'
sh -ec "git commit -m x"
bash -c "echo it\\'s; git commit -m x"
eval echo a \; git commit -m x
diff <(git commit -m x) /dev/null
cat <<E | cat; git commit -m x<NL>x<NL>E
"gi\<NL>t" commit -m x
/usr/bin/git commit -m x
git --git-dir .git commit -m x
git --work-tree . commit -m x
git --namespace n push
zsh -c "git commit -m x"
$'git' commit -m x
cat <<<x<NL>git commit -m x<NL>x
ROWS
# rows: history-passing
guard_rows pass <<'ROWS'
git status --short
# it's fine<NL>git status
echo "# x"
echo "git commit -m x"
git log --grep commit
git stash push
git merge-base a b
git reset a; ls --hard
cat > x.sh <<EOT<NL>git commit -m y<NL>EOT
cat > out.txt <<'EOF'<NL>the user's "git commit" `x<NL>EOF
echo "it's" # git commit
git log --oneline -5 # then git commit
git log --format="%h %s" | head -5
git diff HEAD~1 -- src/commit.ts
git add -- a.txt
git checkout -b fix/push-merge
grep -rn "git commit" . || true
echo 'a # b' && git status
echo a#b; git status
python3 -c "print('git commit')"
git status --short; git branch --show-current
echo "$(git rev-parse HEAD)"
bash -c "git status"
bash --check "git commit -m x"
eval true
"g\it" commit -m x
cat <<EOF<NL><TAB>EOF<NL>git commit -m x<NL>EOF
cat <<-EOF<NL><TAB>git commit -m x<NL><TAB>EOF
echo $'it\'s; git commit'
ROWS

echo "== the commit script is the user's to run"
# rows: script-blocked
guard_rows block <<'ROWS'
<T>/commit.sh
./commit.sh
bash <T>/commit.sh
source <T>/commit.sh
. <T>/commit.sh
bash < <T>/commit.sh
if true; then bash <T>/commit.sh; fi
if true; then <T>/commit.sh; fi
timeout 60 <T>/commit.sh
timeout 60 bash <T>/commit.sh
bash -c "bash <T>/commit.sh; echo ok"
bash -c ./commit.sh
eval "<T>/commit.sh"
cat commit.sh; ./commit.sh
cat commit.sh && bash ./commit.sh
[ -f commit.sh ] && . ./commit.sh
{ ./commit.sh; }
x=$(./commit.sh)
echo `./commit.sh`
bash -x commit.sh
env bash commit.sh
ls | bash commit.sh
cat a\<NL>; bash commit.sh
ls # x<NL>./commit.sh
nohup ./commit.sh
awk '{ print $1 }' commit.sh
bash /elsewhere/text-check.sh commit <T>/commit.sh
ROWS
# rows: script-passing
guard_rows pass <<'ROWS'
ls <T>/commit.sh
ls -l commit.sh
cat <T>/commit.sh
cat -- commit.sh | head -2
head -3 commit.sh
tail -3 commit.sh
wc -l < commit.sh
grep -n add <T>/commit.sh
diff commit.sh other.sh
stat commit.sh
chmod +x <T>/commit.sh
test -f commit.sh
[ -f commit.sh ]
[[ -f commit.sh ]] && echo yes
echo <T>/commit.sh
git diff --no-index /dev/null <T>/commit.sh
bash <S>/text-check.sh commit <T>/commit.sh
bash <S>/pipeline-advance.sh pause "the user runs <T>/commit.sh"
bash scripts/pre-commit.sh
cmp commit.sh other.sh
rm commit.sh
printf '%s' commit.sh
cat <&0 commit.sh
ROWS

echo "== other commands the shell guard stops"
stops() {  # <name> <command>
  decide block "$1" bash-code-guard "$(bash_json "$2")" 'BLOCKED'
}
stops "a command from the project's own deny list" 'make deploy'
stops "a compose teardown that drops volumes" 'docker compose down -v'
stops "a dump piped into a database" 'psql app < dump.sql'
stops "a forced install" 'npm install --force'
stops "a peer-dependency bypass" 'npm ci --legacy-peer-deps'
stops "deleting the data folder" "rm -rf $DATA"
stops "deleting the pipeline state" "rm -rf $DATA/state"
stops "moving the pipeline state away" "mv $DATA/state /tmp/elsewhere"
stops "naming the variable that marks the plugin's own records" "PIPELINE_CALLER=vote bash $SCRIPTS/pipeline-advance.sh vote behavior PASS /tmp/r"
decide none "an ordinary command gets no answer" bash-code-guard "$(bash_json 'ls -la src')"
decide none "an ordinary install gets no answer" bash-code-guard "$(bash_json 'npm ci')"

cp "$DATA/project.conf" "$W/conf.saved"; printf "GUARD_DENY_RE='(npm|yarn run deploy'\n" >> "$DATA/project.conf"
decide block "a deny pattern that does not compile blocks and is named" bash-code-guard "$(bash_json 'npm run deploy')" 'GUARD_DENY_RE in .*/project\.conf does not work'
cp "$W/conf.saved" "$DATA/project.conf"
surrogate_json() { printf '{"cwd": "%s", "tool_name": "Bash", "tool_input": {"command": "%s # \\ud800"}}' "$CWD" "$1"; }
decide block "a push beside a lone surrogate is blocked" bash-code-guard "$(surrogate_json 'git push')" "$HISTORY_MSG"
decide block "deleting the state beside a lone surrogate is blocked" bash-code-guard "$(surrogate_json "rm -rf $DATA/state")" 'do not delete or move'
if [ -n "$LATIN1_LOCALE" ]; then
  LC_ALL=$LATIN1_LOCALE decide block "a push is blocked in a locale that cannot encode the command" bash-code-guard \
    "$(bash_json "echo $CYRILLIC_WORD; git push")" "$HISTORY_MSG"
fi
surrogate_first_json() { printf '{"cwd": "%s", "tool_name": "Bash", "tool_input": {"command": "\\ud800; %s"}}' "$CWD" "$1"; }
for command in 'make deploy' 'docker compose down -v' 'npm install --force' "rm -rf $DATA/state" \
  "find $DATA/state -delete" "cd $DATA && rm -rf state"; do
  LC_ALL=en_US.UTF-8 decide block "a lone surrogate first does not hide: $command" bash-code-guard \
    "$(surrogate_first_json "$command")" 'BLOCKED'
done
# Claude Code sends UTF-8 itself, not the \u escapes that python writes by default.
raw_json() {  # <tool> <key> <value>
  printf '{"cwd": "%s", "tool_name": "%s", "tool_input": {"%s": "%s"}}' "$CWD" "$1" "$2" "$3"
}
if locale -a 2>/dev/null | grep -x 'en_US.US-ASCII' >/dev/null; then
  LC_ALL=en_US.US-ASCII decide block "a push beside Cyrillic text is blocked in an ASCII locale" bash-code-guard \
    "$(raw_json Bash command "echo $CYRILLIC_WORD; git push")" "$HISTORY_MSG"
  LC_ALL=en_US.US-ASCII decide block "a .env under a Cyrillic folder is not read in an ASCII locale" read-guard \
    "$(raw_json Read file_path "$A/$CYRILLIC_WORD/.env")" "$ENV_MSG"
fi
CYRILLIC_REPO="$W/$CYRILLIC_WORD/cyrillic-app"; new_repo "$CYRILLIC_REPO"
setup_project "$CYRILLIC_REPO" cyrillic-app
CYRILLIC_PLUGIN="$W/$CYRILLIC_WORD/plugin"; cp -R "$PLUGIN" "$CYRILLIC_PLUGIN"
for locale in $NARROW_LOCALES; do
  CWD="$CYRILLIC_REPO"
  LC_ALL=$locale decide block "a checkout under a Cyrillic folder is guarded in $locale" bash-code-guard \
    "$(raw_json Bash command 'git push')" "$HISTORY_MSG"
  CWD="$A"
  PLUGIN="$CYRILLIC_PLUGIN" LC_ALL=$locale decide allow "a script of a plugin under a Cyrillic folder is allowed in $locale" \
    bash-code-guard "$(bash_json "bash \"$CYRILLIC_PLUGIN/scripts/verify.sh\"")"
  PLUGIN="$CYRILLIC_PLUGIN" LC_ALL=$locale decide allow "that plugin may check a commit script in $locale" \
    bash-code-guard "$(bash_json "bash \"$CYRILLIC_PLUGIN/scripts/text-check.sh\" commit $A/commit.sh")"
  PLUGIN="$CYRILLIC_PLUGIN" LC_ALL=$locale hook context "{\"hook_event_name\": \"SessionStart\", \"cwd\": \"$CWD\"}"
  has "the context names a Cyrillic plugin folder in $locale" \
    "$(printf '%s' "$OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>&1)" \
    "<plugin> = $CYRILLIC_PLUGIN"
done
BROKEN_PLUGIN="$W/broken-plugin"; cp -R "$PLUGIN" "$BROKEN_PLUGIN"; echo 'raise RuntimeError("crash")' > "$BROKEN_PLUGIN/lib/git-write-check.py"
PLUGIN="$BROKEN_PLUGIN" decide block "a crash of the history reader blocks" bash-code-guard "$(bash_json 'ls')" "$HISTORY_MSG"

echo "== the plugin's own scripts need no prompt"
P="bash $SCRIPTS"
own() {  # <allow|ask|none> <command>
  decide "$1" "$1 for: ${2//$SCRIPTS/<scripts>}" bash-code-guard "$(bash_json "$2")"
}
own allow "$P/pipeline-advance.sh status"
own allow "$P/pipeline-advance.sh pause \"the user runs $TICKET/commit.sh\""
own allow "$P/pipeline-advance.sh init 'FIX'"
own allow "bash \"$SCRIPTS/pipeline-advance.sh\" coder"
own allow "$P/verify.sh --baseline"
own allow "$P/ticket-base.sh"
own allow "$P/text-check.sh commit $TICKET/commit.sh"
own allow "$P/remove.sh"
own allow "$P/red-test.sh tests/a.py"
own allow "$P/pipeline-advance.sh pause \"say \\\"en\\\"\""
own ask "$P/pipeline-advance.sh waive-test \"x\""
own none "$P/pipeline-advance.sh pause \"a\\\\\""
own ask "$P/remove.sh --confirm client-app"
own ask "$P/pipeline-advance.sh waive-verify \"the suite is down\""
own ask "$P/pipeline-advance.sh \"waive-verify\" \"the suite is down\""
own ask "$P/pipeline-advance.sh 'abort' 'not needed'"
own ask "$P/pipeline-advance.sh abort \"not needed\""
own none "$P/verify.sh; rm -rf build"
own none "$P/verify.sh a#; rm -rf build"
own none "$P/verify.sh \$(cat list)"
own none "$P/verify.sh \"\$(cat list)\""
own none "$P/verify.sh"$'\n'"rm -rf build"
own none "$P/verify.sh && rm -rf build"
own none "$P/verify.sh > out.txt"
own none "bash /elsewhere/scripts/verify.sh"
own none "bash $SCRIPTS/../scripts/verify.sh"
own none "$P/setup.sh start"
decide block "a blocking rule wins over an own script" bash-code-guard "$(bash_json "$P/verify.sh; git push")" "$HISTORY_MSG"

# Unquoted, the shell would split a script path at the space and run something else.
SPACED_PLUGIN="$W/spaced plugin"; cp -R "$PLUGIN" "$SPACED_PLUGIN"
PLUGIN="$SPACED_PLUGIN" decide none "an unquoted script path with a space gets no answer" bash-code-guard "$(bash_json "bash $SPACED_PLUGIN/scripts/verify.sh")"
PLUGIN="$SPACED_PLUGIN" decide allow "the same path in quotes is allowed" bash-code-guard "$(bash_json "bash \"$SPACED_PLUGIN/scripts/verify.sh\"")"

echo "== .env files are not read"
# <block|pass> <tool> <field> <value>
env_case() {
  local want="$1" tool="$2" field="$3" value="$4" guard=read-guard
  [ "$tool" = Bash ] && guard=bash-code-guard
  if [ "$want" = block ]; then
    decide block ".env blocked: $tool $field $value" "$guard" "$(tool_json "$tool" "$field" "$value")" "$ENV_MSG"
  else
    hook "$guard" "$(tool_json "$tool" "$field" "$value")"
    if [ "$DECISION" != block ] && [ "$DECISION" != error ]; then ok ".env rule passes: $tool $field $value"
    else bad ".env rule passes: $tool $field $value (answer $DECISION)" "$ERR $OUT"; fi
  fi
}
for name in .env .env.local .ENV .Env.Production .env.example.bak; do
  env_case block Read file_path "$A/$name"
  env_case block Bash command "cat $name"
done
for name in .env.example .env.local.example .env.template .env.sample .env.dist .envrc environment.ts process.env.ts; do
  env_case pass Read file_path "$A/$name"
  env_case pass Bash command "cat $name"
done
env_case block Bash command 'cat .env.example .env'
env_case block Bash command 'cat src/.env|head -1'
env_case block Bash command 'export $(cat ./.env)'
env_case block Grep path "$A/.env"
env_case block Grep glob '**/.env*'
env_case block Glob pattern '**/.env'
env_case block Glob path "$A/.env"
env_case pass Grep pattern '.env'
env_case pass Grep glob '*.py'
env_case pass Glob pattern '**/*.ts'

ln -s .env "$A/settings.txt"
env_case block Read file_path "$A/settings.txt"
env_case block Grep path settings.txt
rm "$A/settings.txt"

echo "== reading the plugin and its data needs no prompt"
decide allow "a file of the plugin may be read" read-guard "$(tool_json Read file_path "$PLUGIN/.claude-plugin/plugin.json")"
decide allow "a file of the data folder may be read" read-guard "$(tool_json Read file_path "$DATA/docs/project.md")"
decide allow "the data folder may be searched" read-guard "$(tool_json Grep pattern x path "$DATA")"
decide none "a repository file gets no answer" read-guard "$(tool_json Read file_path "$A/src/app.py")"
decide none "a path that leaves the data folder gets no answer" read-guard "$(tool_json Read file_path "$DATA/../../elsewhere.txt")"
decide none "a search filter that climbs out of the data folder gets no answer" read-guard "$(tool_json Glob path "$DATA" pattern '../../**')"
decide none "a search filter that starts at the root gets no answer" read-guard "$(tool_json Glob path "$DATA" pattern "$W/*")"

echo "== edits of the data folder and of personal files"
decide allow "a plan file is editable" require-pipeline "$(edit_json "$TICKET/task.md")"
decide allow "a lesson is editable" require-pipeline "$(edit_json "$DATA/lessons/judge.md")"
decide allow "a project doc is editable" require-pipeline "$(edit_json "$DATA/docs/project.md")"
decide ask "editing project.conf asks" require-pipeline "$(edit_json "$DATA/project.conf")"
decide ask "editing the ticket's hygiene waivers asks" require-pipeline "$(edit_json "$TICKET/hygiene-waivers.md")"
decide ask "editing verify.conf.sh asks" require-pipeline "$(edit_json "$DATA/verify.conf.sh")"
decide ask "a path through plans/ to verify.conf.sh asks" require-pipeline "$(edit_json "$DATA/plans/../verify.conf.sh")"
decide block "the state folder is not editable" require-pipeline "$(edit_json "$DATA/state/main/fix-first.json")" 'BLOCKED'
for name in .claude/settings.local.json .claude/launch.json CLAUDE.local.md; do
  decide none "$name gets no answer" require-pipeline "$(edit_json "$A/$name")"
done
decide none "a file outside every repository gets no answer" require-pipeline "$(edit_json "$W/plain/notes.md")"
ln -s "$A" "$W/link-to-a"
decide block "an edit through a symlink to the repository is gated" require-pipeline "$(edit_json "$W/link-to-a/src/app.py")" 'BLOCKED'
decide block "a notebook edit is gated" require-pipeline "$(tool_json NotebookEdit notebook_path "$A/src/notes.ipynb")" 'BLOCKED'

# --- pipeline helpers ----------------------------------------------------------------------------
# state_json: the state of the branch of the current folder, from state/ or, once done, from its ticket.
state_file() {
  local branch live
  branch=$(git branch --show-current)
  live=$(find "$DATA/state" -type f -name "${branch//\//__}.json" 2>/dev/null | head -1)
  [ -n "$live" ] && { echo "$live"; return; }
  ls -t "$DATA/plans/${branch//\//-}"/pipeline-state*.json 2>/dev/null | head -1
}
state_get() {  # <python expression over d>
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$(state_file)" "$1" 2>/dev/null
}
phase_is() { same "$1" "$(state_get 'd["phase"]')" "$2"; }
vote() { hook judge-vote "$(judge_json "pipelings:judge-$1" "$1 report"$'\n'"VERDICT: $2")"; }
pass_both() { vote behavior PASS; vote security PASS; }
reset_tree() { git checkout -q -- . && git clean -qfd -e .claude -e CLAUDE.local.md; }
# fresh <branch> [<flow>]: a clean tree on a new branch from main, pipeline initialised
fresh() {
  reset_tree; git switch -q main; git switch -q -c "$1"
  TICKET="$DATA/plans/${1//\//-}"
  adv init "${2:-FIX}" > "$W/init.log" 2>&1 || bad "init on $1" "$(cat "$W/init.log")"
}
change() { echo 'print("b")' > src/app.py; }
to_judge_code() { adv coder >/dev/null 2>&1; change; adv judge_code >/dev/null 2>&1; }
to_verify() { to_judge_code; pass_both; adv verify >/dev/null 2>&1; }
to_handoff() { to_verify; verify >/dev/null 2>&1; adv handoff >/dev/null 2>&1; }
write_pr() {  # <file>: a PR text with nothing wrong in it
  cat > "$1" <<'EOF'
fix(app): print the right letter

## Summary
The app prints the right letter.

Closes #12

## Changes
- app: print the right letter

## Technical notes
None

## Testing
Ran the app. The packaged build was not tested.

## Out of scope / follow-ups
None
EOF
}
write_commit() { printf "git add src/app.py\ngit commit -F - <<'MSG'\nfix(app): print the right letter\nMSG\n" > "$1"; }
write_note() { printf 'fix(app): print the right letter\n' > "$1"; }
# Handoff files are written after the phase starts; the pause covers coarse file timestamps.
write_handoff() { sleep 0.1; mkdir -p "$TICKET"; write_note "$TICKET/handoff.md"; write_pr "$TICKET/pr.md"; write_commit "$TICKET/commit.sh"; }

echo "== the small-fix flow"
reset_tree; git switch -q main
FLOWS=$(adv flows 2>&1)
same "flows prints the three flows and their phases" "$(printf '%s\n' "$FLOWS" | grep -v 'judges:')" \
'FIX: init -> coder -> judge_code -> verify -> handoff -> done
BUG: init -> tester -> coder -> judge_code -> verify -> handoff -> done
FEATURE: init -> architect -> judge_design -> tester -> coder -> judge_code -> verify -> handoff -> done'
same "flows names both judges for every flow" "$(printf '%s\n' "$FLOWS" | grep -c 'judges:.*behavior.*security')" 3
expect_msg 1 "init is refused on the base branch" 'Create a branch first' adv init FIX
git switch -q -c master 2>/dev/null
expect_msg 1 "init is refused on master" 'Create a branch first' adv init FIX
git switch -q --detach main
expect_msg 1 "init is refused on a detached HEAD" 'Create a branch first' adv init FIX
git switch -q -c feat/header
TICKET="$DATA/plans/feat-header"
decide block "a coder is blocked on a branch without a pipeline" phase-gate "$(agent_json pipelings:coder-backend)" 'BLOCKED: no pipeline is running'
decide block "a judge is blocked on a branch without a pipeline" phase-gate "$(agent_json pipelings:judge-security)" 'BLOCKED: no pipeline is running'
expect 1 "an unknown flow is refused" adv init NOPE
expect_msg 0 "init prints the ticket folder" "$TICKET" adv init FIX
check "init creates the ticket folder" test -d "$TICKET"
same "the state records the flow" "$(state_get 'd["flow"]')" FIX
phase_is "a new pipeline is in init" init
expect 1 "a second init is refused" adv init FIX
expect_msg 0 "status shows the ticket folder" "$TICKET" adv status
decide block "an edit is blocked in init" require-pipeline "$(edit_json "$A/src/app.py")" 'BLOCKED: code is edited in the coder phase \(now: init\)'
decide block "a coder is blocked before its phase" phase-gate "$(agent_json pipelings:coder-backend)" 'BLOCKED'
decide block "the frontend coder is blocked before its phase" phase-gate "$(agent_json pipelings:coder-frontend)" 'BLOCKED'
decide none "another agent called coder-backend is not gated" phase-gate "$(agent_json coder-backend)"
decide none "another plugin's coder is not gated" phase-gate "$(agent_json other:coder-backend)"
decide none "another agent called tester is not gated" phase-gate "$(agent_json tester)"
decide block "a judge is blocked outside a judge phase" phase-gate "$(agent_json pipelings:judge-behavior)" 'BLOCKED'
expect 1 "a phase cannot be skipped" adv judge_code
expect 0 "init leads to coder" adv coder
decide none "a coder is allowed in its phase" phase-gate "$(agent_json pipelings:coder-backend)"
decide none "an edit is allowed in the coder phase" require-pipeline "$(edit_json "$A/src/app.py")"
change
expect 0 "coder leads to judge_code" adv judge_code
for judge in behavior security; do
  decide none "judge-$judge may run in judge_code" phase-gate "$(agent_json "pipelings:judge-$judge")"
done
decide block "a judge that is not in the flow is blocked" phase-gate "$(agent_json pipelings:judge-data)" 'BLOCKED'
decide block "an edit is blocked in judge_code" require-pipeline "$(edit_json "$A/src/app.py")" 'BLOCKED: code is edited in the coder phase \(now: judge_code\)'
printf 'x\nVERDICT: PASS\n' > "$W/report.txt"
expect 1 "a vote typed by hand is refused" adv vote behavior PASS "$W/report.txt"
expect 1 "judge_code cannot be left without votes" adv verify
for agent in judge-behavior other:judge-behavior; do
  hook judge-vote "$(judge_json "$agent" $'ok\nVERDICT: PASS')"
  same "a report from $agent casts no vote" "$(state_get 'len(d["artifacts"].get("judge_votes", []))')" 0
done
hook judge-vote "$(judge_json pipelings:judge-behavior 'no verdict here')"
has "a report without a verdict is reported to the user" "$OUT" 'systemMessage.*behavior'
hook judge-vote "$(judge_json pipelings:judge-behavior $'VERDICT: PASS\nbut one more thing')"
same "a verdict that is not the last line casts no vote" "$(state_get 'len(d["artifacts"].get("judge_votes", []))')" 0
vote behavior PASS
same "a prefixed judge votes" "$(state_get 'len(d["artifacts"]["judge_votes"])')" 1
expect 1 "one PASS does not open verify" adv verify
vote security PASS
phase_is "two PASS votes leave the phase for the main session" judge_code
expect 0 "two PASS votes open verify" adv verify
decide block "an edit is blocked in verify" require-pipeline "$(edit_json "$A/src/app.py")" 'BLOCKED: code is edited in the coder phase \(now: verify\)'
expect 1 "verify cannot be left before it passed" adv handoff
expect 0 "verify.sh passes" verify
expect 0 "a passed verify opens handoff" adv handoff
decide block "an edit is blocked in handoff" require-pipeline "$(edit_json "$A/src/app.py")" 'BLOCKED: code is edited in the coder phase \(now: handoff\)'
expect 1 "done is refused without the handoff files" adv done
write_handoff
expect 0 "done with the handoff files" adv done
phase_is "the finished pipeline is done" done
expect 0 "a new pipeline can start on a finished branch" adv init FIX

echo "== a FAIL sends the work back"
fresh fix/returned; to_judge_code
hook judge-vote "$(judge_json pipelings:judge-security $'finding SEC-MARK\nVERDICT: FAIL')"
phase_is "one FAIL does not end the round early" judge_code
hook judge-vote "$(judge_json pipelings:judge-behavior $'fine BEH-MARK\nVERDICT: PASS')"
phase_is "a FAIL and a PASS return to coder" coder
same "the history names the judge who refused" "$(state_get 'd["phase_history"][-1].get("returned_by")')" "['security']"
same "the history entry of the return is the coder phase" "$(state_get 'd["phase_history"][-1]["phase"]')" coder
LOG="$TICKET/judge-log.md"
same "the failing report is in the judge log once" "$(grep -c SEC-MARK "$LOG")" 1
same "the passing report is in the judge log once" "$(grep -c BEH-MARK "$LOG")" 1
check "the log heads a report with round, judge and verdict" grep -qE '^## judge_code [0-9]+: security, FAIL' "$LOG"
cp "$LOG" "$W/log.before"
hook judge-vote "$(judge_json pipelings:judge-behavior $'late LATE-MARK\nVERDICT: PASS')"
has "a vote after the return is reported to the user" "$OUT" 'systemMessage'
check "a vote after the return is not logged" cmp "$LOG" "$W/log.before"
decide none "an edit is allowed after the return" require-pipeline "$(edit_json "$A/src/app.py")"
expect 0 "the returned work goes to the judges again" adv judge_code
vote behavior PASS
expect 1 "after a return one PASS does not open verify" adv verify
vote security PASS
expect 0 "after a return both PASS votes open verify" adv verify
check "the second round is logged after the first" grep -q 'security report' "$LOG"
same "the first round stays in the log" "$(grep -c SEC-MARK "$LOG")" 1

echo "== a verdict delivered by hand-back"
fresh fix/handback; to_judge_code
python3 -c '
import json, sys
print(json.dumps({"type": "user", "message": {"content": "Review."}}))
print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "SubagentHandback",
      "input": {"message": "checked HAND-MARK\nVERDICT: PASS"}}]}}))' > "$W/agent.jsonl"
hook judge-vote "$(judge_json pipelings:judge-behavior '' "$W/agent.jsonl")"
same "a verdict in a hand-back call is recorded" "$(state_get 'd["artifacts"]["judge_votes"][-1]["verdict"]')" PASS
same "the handed back report is logged" "$(grep -c HAND-MARK "$TICKET/judge-log.md" 2>/dev/null)" 1
if locale -a 2>/dev/null | grep -x 'en_US.US-ASCII' >/dev/null; then
  RAW_VOTE=$(printf '{"cwd": "%s", "agent_type": "pipelings:judge-security", "last_assistant_message": "%s\\nVERDICT: PASS"}' "$CWD" "$CYRILLIC_WORD")
  LC_ALL=en_US.US-ASCII hook judge-vote "$RAW_VOTE"
  same "a report with Cyrillic text votes in an ASCII locale" "$(state_get 'd["artifacts"]["judge_votes"][-1]["agent"]')" security
fi
# A copy without the script that records votes: the hook then reports bash's error, which names a path.
MUTE_PLUGIN="$W/$CYRILLIC_WORD/mute-plugin"; cp -R "$PLUGIN" "$MUTE_PLUGIN"; rm "$MUTE_PLUGIN/scripts/pipeline-advance.sh"
cp "$W/agent.jsonl" "$W/$CYRILLIC_WORD/agent.jsonl"
for locale in $NARROW_LOCALES; do
  VOTES=$(state_get 'len(d["artifacts"]["judge_votes"])')
  LC_ALL=$locale hook judge-vote "$(judge_json pipelings:judge-behavior '' "$W/$CYRILLIC_WORD/agent.jsonl")"
  same "a transcript under a Cyrillic folder votes in $locale" "$(state_get 'len(d["artifacts"]["judge_votes"])')" $((VOTES + 1))
  PLUGIN="$MUTE_PLUGIN" LC_ALL=$locale hook judge-vote "$(judge_json pipelings:judge-behavior 'VERDICT: PASS')"
  has "the vote message names a Cyrillic folder as it is in $locale" \
    "$(printf '%s' "$OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["systemMessage"])' 2>&1)" \
    "$MUTE_PLUGIN/scripts/pipeline-advance"
done

echo "== a state is replaced, never rewritten in place"
# A second link keeps the old file: it changes only when a writer rewrites the file a hook may be reading.
fresh fix/replaced; to_verify
ln "$(state_file)" "$W/seen-before-verify"; cp "$(state_file)" "$W/state.copy"
verify >/dev/null 2>&1
check "verify records its pass by replacing the state" cmp "$W/seen-before-verify" "$W/state.copy"
has "the pass is recorded" "$(cat "$(state_file)")" 'verify_ts'
ln "$(state_file)" "$W/seen-before-rename"; cp "$(state_file)" "$W/state.copy"
git branch -q -m fix/renamed; adv status >/dev/null 2>&1
check "a renamed branch takes the state over by replacing it" cmp "$W/seen-before-rename" "$W/state.copy"
same "the state follows the renamed branch" "$(state_get 'd["branch"]')" fix/renamed

echo "== going back from verify and handoff"
fresh fix/from-verify; to_verify
expect 0 "coder is reachable from verify" adv coder
decide none "an edit is allowed after going back" require-pipeline "$(edit_json "$A/src/app.py")"
expect 0 "judge_code follows" adv judge_code
expect 1 "the earlier votes do not count again" adv verify
fresh fix/from-handoff; to_handoff; write_handoff
expect 0 "coder is reachable from handoff" adv coder
echo 'print("c")' > src/app.py
adv judge_code >/dev/null 2>&1; pass_both; adv verify >/dev/null 2>&1; verify >/dev/null 2>&1
expect 0 "the pipeline reaches handoff again" adv handoff
sleep 0.1; write_note "$TICKET/handoff.md"; write_pr "$TICKET/pr.md"
touch -t 202001010000 "$TICKET/commit.sh"
expect_msg 1 "a commit script from the earlier handoff is refused" 'commit\.sh' adv done
write_commit "$TICKET/commit.sh"
expect 0 "a rewritten commit script is accepted" adv done

echo "== what done requires"
# Each case breaks one file; a refused done leaves the phase in handoff for the next one.
fresh fix/gates; to_handoff
refused_done() {  # <name> <pattern>
  expect_msg 1 "$1" "$2" adv done
}
write_handoff; rm -f "$TICKET/handoff.md";      refused_done "done is refused without a handoff note" 'handoff\.md'
write_handoff; rm -f "$TICKET/pr.md";           refused_done "done is refused without a PR text" 'pr\.md'
write_handoff; rm -f "$TICKET/commit.sh";       refused_done "done is refused without a commit script while the tree is dirty" 'commit\.sh'
write_handoff; touch -t 202001010000 "$TICKET/pr.md";      refused_done "a PR text from an earlier phase is refused" 'pr\.md'
write_handoff; touch -t 202001010000 "$TICKET/handoff.md"; refused_done "a handoff note from an earlier phase is refused" 'handoff\.md'
write_handoff; printf 'fix: typo\n\nCo-Authored-By: someone\n' > "$TICKET/handoff.md"; refused_done "a handoff note with AI attribution is refused" 'AI attribution'
write_handoff; printf 'fix(app): a title\n\nNo sections.\n' > "$TICKET/pr.md"; refused_done "a PR text without sections is refused" 'missing section: Summary'
write_handoff; printf "git commit -F - <<'MSG'\nno type here\nMSG\n" > "$TICKET/commit.sh"; refused_done "a commit script with a bad subject is refused" 'TITLE_RE'
write_handoff; mv "$TICKET/verify-report.md" "$W/report.bak"; refused_done "done is refused without a verify report" 'verify report'
mv "$W/report.bak" "$TICKET/verify-report.md"
echo 'print("c")' >> src/app.py;                 refused_done "done is refused when the tree changed after verify" 'stale'
change; sed -i.bak 's/^Result: PASSED/Result: FAILED/' "$TICKET/verify-report.md"; refused_done "done is refused when the report did not pass" 'did not pass'
mv "$TICKET/verify-report.md.bak" "$TICKET/verify-report.md"
phase_is "refused attempts leave the phase in handoff" handoff
expect 0 "done once everything is in place" adv done

fresh fix/clean-tree; adv coder >/dev/null 2>&1; change; git add -A; git commit -q -m change
adv judge_code >/dev/null 2>&1; pass_both; adv verify >/dev/null 2>&1; verify >/dev/null 2>&1; adv handoff >/dev/null 2>&1
write_handoff; rm -f "$TICKET/commit.sh"
expect 0 "a clean tree finishes without a commit script" adv done

echo "== pause, stop and abort"
fresh fix/stop
decide block "stop is blocked while the pipeline is unfinished" phase-complete "$(stop_json sess-1 "$TRANSCRIPT")" 'pause'
decide none "another session is not held" phase-complete "$(stop_json sess-2 "$OTHER_TRANSCRIPT")"
expect 0 "pause" adv pause "a question for the user"
decide none "a paused pipeline lets the session stop" phase-complete "$(stop_json sess-1 "$TRANSCRIPT")"
expect 0 "a paused pipeline goes on" adv coder
decide block "stop is blocked again after going on" phase-complete "$(stop_json sess-1 "$TRANSCRIPT")" 'BLOCKED'
expect 0 "abort" adv abort "not needed"
decide none "stop is allowed after abort" phase-complete "$(stop_json sess-1 "$TRANSCRIPT")"
check "the aborted state is kept with the ticket" bash -c 'ls "$1"/pipeline-state-aborted-*.json >/dev/null' _ "$TICKET"
expect 0 "the branch is free after abort" adv init FIX

echo "== the diff base and the context"
fresh fix/context
INIT_HEAD=$(git rev-parse HEAD)
change; git add -A; git commit -q -m checkpoint
same "the diff base stays at the commit of init" "$(bash "$SCRIPTS/ticket-base.sh" 2>&1)" "$INIT_HEAD"
context_of() {  # <event>
  hook context "{\"hook_event_name\": \"$1\", \"cwd\": \"$CWD\", \"session_id\": \"sess-1\", \"agent_type\": \"pipelings:coder-backend\"}"
  printf '%s' "$OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>/dev/null
}
CONTEXT=$(context_of SubagentStart)
has "a role is told the pipeline is on" "$CONTEXT" 'Pipelings is on for this repository'
has "a role gets the plugin folder" "$CONTEXT" "$PLUGIN"
has "a role gets the data folder" "$CONTEXT" "$DATA"
has "a role gets the ticket folder" "$CONTEXT" "$TICKET"
has "a role gets the diff base" "$CONTEXT" "$INIT_HEAD"
has "a role gets the flow and phase" "$CONTEXT" 'FIX, init'
has "a role gets the PR target" "$CONTEXT" 'origin/main'
has "a role gets the user's name" "$CONTEXT" 'Robin'
has "a role gets the chat language" "$CONTEXT" 'Esperanto'
[ "${#CONTEXT}" -gt 0 ] && [ "${#CONTEXT}" -lt 10000 ] && ok "the context is under the size cap" || bad "the context is under the size cap" "${#CONTEXT} characters"
lacks "a role is not told to run the pipeline" "$CONTEXT" 'rules/pipeline\.md'
has "a session is told to read the pipeline rules" "$(context_of SessionStart)" 'rules/pipeline\.md'
reset_tree; git switch -q main
CONTEXT=$(context_of SessionStart)
has "a session on the base branch gets the context" "$CONTEXT" 'Pipelings is on'
lacks "on the base branch there is no ticket folder" "$CONTEXT" '<ticket> =|client-app/plans/'
lacks "on the base branch there is no diff base" "$CONTEXT" 'Diff base'
cp "$DATA/project.conf" "$W/conf.saved"
printf "REMOTE=''\nBASE_BRANCH=''\n" >> "$DATA/project.conf"
has "an empty remote and base branch are detected" "$(context_of SessionStart)" 'PR target: origin/main'
cp "$W/conf.saved" "$DATA/project.conf"

echo "== a ticket id in the branch name"
cp "$DATA/project.conf" "$W/conf.saved"
printf "TICKET_RE='[A-Za-z]+-[0-9]+'\n" >> "$DATA/project.conf"
git switch -q -c feat/abc-12-cart
expect_msg 0 "the ticket id names the folder" '/plans/[Aa][Bb][Cc]-12([^-0-9a-z]|$)' adv init FIX
git switch -q main; git switch -q -c feat/no-id
expect_msg 0 "a branch without an id falls back to its name" '/plans/feat-no-id' adv init FIX
cp "$W/conf.saved" "$DATA/project.conf"

echo "== a worktree"
reset_tree; git switch -q main; git worktree add -q "$W/wt" -b fix/in-worktree >/dev/null 2>&1
git switch -q -c fix/in-main; adv init FIX >/dev/null 2>&1; adv coder >/dev/null 2>&1
FOLDERS=$(ls "$PIPELINGS_HOME")
cd "$W/wt" || exit 1; CWD="$W/wt"
expect_msg 0 "a worktree uses the data folder of its main checkout" "$DATA/plans/fix-in-worktree" adv init FIX
same "a worktree gets no data folder of its own" "$(ls "$PIPELINGS_HOME")" "$FOLDERS"
phase_is "the worktree has its own phase" init
decide block "the worktree is gated by its own phase" require-pipeline "$(edit_json "$W/wt/src/app.py")" 'now: init'
MAIN_STATE=$(find "$DATA/state" -name 'fix__in-main.json' | head -1); WT_STATE=$(find "$DATA/state" -name 'fix__in-worktree.json' | head -1)
[ -n "$MAIN_STATE" ] && [ -n "$WT_STATE" ] && [ "$(dirname "$MAIN_STATE")" != "$(dirname "$WT_STATE")" ] \
  && ok "the two checkouts keep separate state folders" || bad "the two checkouts keep separate state folders" "$MAIN_STATE $WT_STATE"
cd "$A" || exit 1; CWD="$A"
phase_is "the main checkout keeps its phase" coder

echo "== diff hygiene and the verify report"
# Fixtures that would trip a built-in check are built from split literals, so this file's own added
# lines pass the same scan.
BP="break""point()"; TM="TO""DO"; SECRET_VALUE="abcd""efgh1234"; PEM_HEAD="-----BEGIN ""RSA PRIVATE KEY-----"
fresh fix/hygiene; to_verify
VR="$TICKET/verify-report.md"; WAIVERS="$TICKET/hygiene-waivers.md"
report() { cat "$VR" 2>/dev/null; }
echo "$BP" >> src/app.py
OUT=$(verify 2>&1)
has "debug output in an added line fails verify" "$OUT" 'VERIFY FAILED:.*diff-hygiene'
has "a debug finding prints path and line only" "$OUT" 'debug-output: src/app.py:2$'
has "a failing run writes a FAILED report" "$(report)" '^Result: FAILED'
has "the report row names the failed check" "$(report)" '[|] diff-hygiene [|] FAILED [|]'
expect 1 "a failed verify does not open handoff" adv handoff
printf -- '- src/app.py :: point() :: kept for the demo\n' > "$WAIVERS"
expect 0 "a waived finding passes verify" verify
has "the waiver reason is in the report row" "$(report)" 'waived: kept for the demo'
printf -- '- src/app.py :: point()\n' > "$WAIVERS"
has "a waiver line without a reason fails closed" "$(verify 2>&1)" 'malformed waiver'
rm -f "$WAIVERS"; change
printf '%s\n' "$BP" > "src/my notes.txt"; git add -N "src/my notes.txt"
has "a finding in a path with a space keeps the whole path" "$(verify 2>&1)" 'debug-output: src/my notes.txt:1$'
git rm -q --cached -f "src/my notes.txt"; rm -f "src/my notes.txt"
mkdir -p config
{ printf '%s\n' "$PEM_HEAD"
  printf 'api_key = "%s" # %s\n' "$SECRET_VALUE" "$TM"
  printf '# password = "%s"\n' "$SECRET_VALUE"
  printf '# secret = "%s"\n' "$SECRET_VALUE"; } > config/keys.txt
OUT=$(verify 2>&1)
has "a private key line is a secret finding" "$OUT" 'secret: config/keys.txt:1$'
has "a key assignment is a secret finding" "$OUT" 'secret: config/keys.txt:2$'
has "a task marker beside a secret is its own finding" "$OUT" 'task-marker: config/keys.txt:2$'
has "commented-out assignments in an untracked file are found" "$OUT" 'commented-out-code: config/keys.txt:3$'
lacks "verify output never repeats a secret value" "$OUT" "$SECRET_VALUE"
rm -rf config
printf 'api_key = "%s"\n' "$SECRET_VALUE" > "k=v.txt"; printf '# %s later\n' "$TM" > zz-later.txt
OUT=$(verify 2>&1)
has "an untracked file named like an assignment is still scanned" "$OUT" 'secret: k=v.txt:1$'
has "an untracked file after it is still scanned" "$OUT" 'task-marker: zz-later.txt:1$'
rm -f "k=v.txt" zz-later.txt
printf 'one\n' > ./-s; printf 'api_key = "%s"\n' "$SECRET_VALUE" > src/late.txt
has "an untracked file after a dash-leading name is still scanned" "$(verify 2>&1)" 'secret: src/late.txt:1$'
rm -f -- ./-s src/late.txt
printf 'one\n' > ./-; printf 'api_key = "%s"\n' "$SECRET_VALUE" > src/late.txt
has "an untracked file after a file named dash is still scanned" "$(verify 2>&1)" 'secret: src/late.txt:1$'
rm -f -- ./- src/late.txt
TAB_CHAR=$(printf '\t')
printf 'api_key = "%s"\n' "$SECRET_VALUE" > 'src/a"b\c.txt'; printf 'api_key = "%s"\n' "$SECRET_VALUE" > "src/t${TAB_CHAR}ab.txt"
OUT=$(verify 2>&1)
has "a file with a quote and a backslash in its name is shown quoted" "$OUT" 'secret: "src/a\\"b\\\\c\.txt":1$'
has "a file with a TAB in its name is shown quoted" "$OUT" 'secret: "src/t\\tab\.txt":1$'
rm -f 'src/a"b\c.txt' "src/t${TAB_CHAR}ab.txt"
# A root run can read a mode 000 file, so the case runs only when the file is really unreadable.
printf 'one\n' > src/locked.txt; chmod 000 src/locked.txt
if [ ! -r src/locked.txt ]; then
  OUT=$(verify 2>&1)
  has "an unreadable untracked file is reported" "$OUT" 'could not read src/locked.txt'
  has "an unreadable untracked file fails verify through diff-hygiene" "$OUT" 'VERIFY FAILED:.*diff-hygiene'
fi
chmod 600 src/locked.txt; rm -f src/locked.txt
git init -q nested-repo
OUT=$(verify 2>&1)
has "a nested repository without a commit fails the fingerprint with a message" "$OUT" 'fingerprint: git .*rev-parse HEAD failed'
lacks "the fingerprint failure is not a traceback" "$OUT" 'Traceback'
rm -rf nested-repo
printf '# total = 1\n# count = 2\n' > src/old.py
has "two adjacent commented-out lines are a finding" "$(verify 2>&1)" 'commented-out-code: src/old.py:1$'
printf '# total = 1\n' > src/old.py
expect 0 "one commented-out line is not a finding" verify
rm -f src/old.py
printf '%s\ndef test_x(): pass\n' "@pytest.mark.""skip" > tests/test_off.py
has "a switched-off test is a finding" "$(verify 2>&1)" 'disabled-test: tests/test_off.py:1$'
rm -f tests/test_off.py
printf '# %s later\n' "$TM" > src/notes.py
has "a new task marker is a finding" "$(verify 2>&1)" 'task-marker: src/notes.py:1$'
rm -f src/notes.py
rm -f "$VR"; verify --baseline >/dev/null 2>&1
check "--baseline writes no report" test ! -f "$VR"
expect 0 "verify is green on a clean change" verify
has "a passing run writes a PASSED report" "$(report)" '^Result: PASSED'
has "the report lists the project's check" "$(report)" '[|] py-syntax [|] OK [|]'
has "the report names the commit and the open changes" "$(report)" '^Commit: [0-9a-f]{7,} plus uncommitted changes'
has "the report carries a tree fingerprint" "$(report)" '^Tree: [0-9a-f]{12}$'
rm tests/test_app.py
expect 0 "verify passes after a test file is deleted" verify
git add -A
expect 0 "a pass after a deletion opens handoff" adv handoff
git reset -q; reset_tree
fresh fix/uncovered; adv coder >/dev/null 2>&1; echo 'text' > notes.txt
expect_msg 1 "verify fails when no check covers the diff" 'verify\.conf\.sh' verify
# The checks above a syntax error would still run and could pass on their own.
reset_tree; change
cp "$DATA/verify.conf.sh" "$W/verify.saved"; echo 'if then' >> "$DATA/verify.conf.sh"
expect_msg 1 "verify fails when verify.conf.sh does not parse" 'VERIFY FAILED: .*verify\.conf\.sh' verify
cp "$W/verify.saved" "$DATA/verify.conf.sh"

fresh fix/names; adv coder >/dev/null 2>&1; change
ACCENTED="src/caf$(printf '\303\251').py"; echo 'def broken(' > "$ACCENTED"
expect_msg 1 "an untracked file with a non-ASCII name is checked" 'VERIFY FAILED:.*py-syntax' verify
git add -A
expect_msg 1 "an added file with a non-ASCII name is checked" 'VERIFY FAILED:.*py-syntax' verify
git reset -q; rm "$ACCENTED"
# Assembled here, so that no file holds something that looks like a key.
TOKEN_TAIL=$(printf 'a1%.0s' $(seq 1 20))
for prefix in "github""_pat_" "gl""pat-" "AI""za" "sk-""ant-" "np""m_"; do
  printf '%s%s\n' "$prefix" "$TOKEN_TAIL" > src/token.txt
  has "a token that starts with $prefix is a secret finding" "$(verify 2>&1)" 'secret: src/token.txt:1$'
done
reset_tree

echo "== a waived verify can finish"
fresh fix/waived; adv coder >/dev/null 2>&1; echo "$BP" >> src/app.py
adv judge_code >/dev/null 2>&1; pass_both
expect 1 "verify cannot be waived outside its phase" adv waive-verify "too early"
adv verify >/dev/null 2>&1
expect 1 "verify fails on the finding" verify
expect 0 "waive-verify" adv waive-verify "the finding is intended"
expect 0 "a waiver opens handoff" adv handoff
write_handoff
expect 0 "done with a waived verify and a FAILED report" adv done

echo "== PR and commit texts"
reset_tree; git switch -q main; git switch -q -c fix/texts
TXT="$W/text"; mkdir -p "$TXT"
write_pr "$TXT/pr.md"
OUT=$(textcheck pr "$TXT/pr.md" 2>&1); RC=$?
[ "$RC" -eq 0 ] && ! printf '%s' "$OUT" | grep -q 'NOTE' && ok "a well formed PR text passes without a note" || bad "a well formed PR text passes without a note" "exit $RC: $OUT"
{ cat "$TXT/pr.md"; printf '\nCo-Authored-By: someone\n'; } > "$TXT/attributed.md"
expect_msg 1 "AI attribution in a PR text is refused" 'AI attribution' textcheck pr "$TXT/attributed.md"
sed 's/^Ran the app.*/<!-- What was really run. -->/' "$TXT/pr.md" > "$TXT/unfilled.md"
expect_msg 1 "a section holding only a comment is empty" 'empty section: Testing' textcheck pr "$TXT/unfilled.md"
sed 's/^The app prints the right letter\.$/The app prints\
the right letter./' "$TXT/pr.md" > "$TXT/wrapped.md"
expect_msg 1 "a hard-wrapped paragraph is refused" 'hard-wrapped line' textcheck pr "$TXT/wrapped.md"
sed "s/^The app prints the right letter\.\$/The app prints the right letter $EM_DASH at last./" "$TXT/pr.md" > "$TXT/dash.md"
expect_msg 1 "a long dash is refused" 'U\+2014' textcheck pr "$TXT/dash.md"
sed "s/^The app prints the right letter\.\$/The app prints $CYRILLIC_WORD./" "$TXT/pr.md" > "$TXT/cyrillic.md"
expect 1 "a forbidden word in a PR text is refused" textcheck pr "$TXT/cyrillic.md"
sed '1s/.*/Fix the letter/' "$TXT/pr.md" > "$TXT/title.md"
expect_msg 1 "a title without a type is refused" 'TITLE_RE' textcheck pr "$TXT/title.md"
# "fix(app): " is 10 characters, so the two subjects are 73 and 72 long.
LONG_SUBJECT="fix(app): $(printf 'a%.0s' $(seq 1 63))"
printf "git add src/app.py\ngit commit -F - <<'MSG'\n%s\nMSG\n" "$LONG_SUBJECT" > "$TXT/long.sh"
expect_msg 1 "a commit subject of 73 characters is refused" 'subject is longer than 72 characters' textcheck commit "$TXT/long.sh"
printf "git add 'src/%s.py'\ngit commit -F - <<'MSG'\n%s\nMSG\n" "$CYRILLIC_WORD" "${LONG_SUBJECT%a}" > "$TXT/short.sh"
expect 0 "only the commit messages of a script are checked" textcheck commit "$TXT/short.sh"
sed 's/^Closes #12$/<!-- Closes #12 -->/' "$TXT/pr.md" > "$TXT/unlinked.md"
expect_msg 0 "a PR without an issue link gets a note and passes" 'NOTE: the PR links no issue' textcheck pr "$TXT/unlinked.md"
printf 'plain line\n%s line\nanother\n' "$CYRILLIC_WORD" > "$TXT/lines.txt"
OUT=$(textcheck added "$TXT/lines.txt" 2>/dev/null); RC=$?
same "added exits 0 when it could check" "$RC" 0
same "added prints only the matching lines" "$OUT" "$CYRILLIC_WORD line"
echo "note = '$CYRILLIC_WORD'" >> src/app.py
has "a forbidden word in an added line fails verify" "$(verify 2>&1)" 'VERIFY FAILED:.*no-forbidden-text'
reset_tree

echo "== text rules that are off"
cp "$DATA/project.conf" "$W/conf.saved"
set_conf() { cp "$W/conf.saved" "$DATA/project.conf"; printf '%s\n' "$1" >> "$DATA/project.conf"; }
set_conf "FORBID_TEXT_RE=''"
expect 0 "without a forbidden pattern the word passes in a PR text" textcheck pr "$TXT/cyrillic.md"
echo "note = '$CYRILLIC_WORD'" >> src/app.py
expect 0 "without a forbidden pattern the word passes verify" verify
reset_tree
set_conf "REFUSE_AI_ATTRIBUTION='0'"
expect 0 "with attribution allowed the trailer passes in a PR text" textcheck pr "$TXT/attributed.md"
printf 'fix: typo\n\nCo-Authored-By: someone\n' > "$TXT/handoff.md"
expect 0 "with attribution allowed the trailer passes in a handoff note" textcheck handoff "$TXT/handoff.md"
set_conf "PLAIN_PUNCTUATION='0'"
expect 0 "with plain punctuation off a long dash passes" textcheck pr "$TXT/dash.md"
set_conf "FORBID_TEXT_RE='['"
expect 1 "added fails on a pattern that does not compile" textcheck added "$TXT/lines.txt"
echo 'x = 1' >> src/app.py
expect_msg 1 "verify fails on a pattern that does not compile" 'VERIFY FAILED:.*no-forbidden-text' verify
reset_tree
cp "$W/conf.saved" "$DATA/project.conf"

echo "== the repository's own PR template"
OWNED="$ROCKET What${CURLY_APOSTROPHE}s changed"
OWN_TEMPLATE="$A/docs/PULL_REQUEST_TEMPLATE.md"
mkdir -p "$A/docs"; printf '## %s\n<!-- Describe the change. -->\n' "$OWNED" > "$OWN_TEMPLATE"
printf 'fix(cart): keep the total\n\n## %s\nThe total stays after a reload.\n' "$OWNED" > "$TXT/own.md"
expect 0 "a heading of the repository's template is accepted as written" textcheck pr "$TXT/own.md"
{ cat "$TXT/own.md"; printf '\n## Rollout %s\nNone\n' "$ROCKET"; } > "$TXT/own-extra.md"
expect_msg 1 "a heading the template does not own is still checked" 'not plain punctuation' textcheck pr "$TXT/own-extra.md"
printf '\n<!--\n## Hidden heading\n-->\n\n```\n## Fenced heading\n```\n' >> "$OWN_TEMPLATE"
expect 0 "a commented or fenced heading is not a required section" textcheck pr "$TXT/own.md"
rm "$OWN_TEMPLATE"; mkdir -p "$A/.github/PULL_REQUEST_TEMPLATE"
printf '## Summary\n' > "$A/.github/PULL_REQUEST_TEMPLATE/a-short.md"
printf '## Summary\n\n## %s Rollout\n' "$ROCKET" > "$A/.github/PULL_REQUEST_TEMPLATE/b-full.md"
printf 'fix(cart): keep the total\n\n## Summary\nThe total stays.\n\n## %s Rollout\nNone\n' "$ROCKET" > "$TXT/second.md"
expect 0 "a heading of any of the repository's templates is accepted" textcheck pr "$TXT/second.md"
reset_tree; rm -rf "$A/docs" "$A/.github"

echo "== why a project does not load"
expect_msg 1 "outside a repository a script says so" "Not a git checkout: $W/plain" bash -c 'cd "$1" && bash "$2" status' _ "$W/plain" "$SCRIPTS/pipeline-advance.sh"
expect_msg 1 "in a repository without setup a script says how to set up" 'This repository is not set up\. Run /pipelings:setup\.' bash -c 'cd "$1" && bash "$2" status' _ "$B" "$SCRIPTS/pipeline-advance.sh"
cp "$DATA/project.conf" "$W/conf.saved"; echo 'if then' >> "$DATA/project.conf"
expect_msg 1 "with a broken project.conf a script names the file" "$DATA/project\.conf does not load: " adv status
decide block "with a broken project.conf a commit is still blocked" bash-code-guard "$(bash_json 'git commit -m x')" "$HISTORY_MSG"
has "with a broken project.conf the context shows the reason" "$(context_of SessionStart)" 'project\.conf does not load'
cp "$W/conf.saved" "$DATA/project.conf"

# --- the bug and feature flows -------------------------------------------------------------------
art() { state_get "d['artifacts'].get('$1', '')"; }
# in_phase <phase> <arguments of decide>: an answer counts only in a pipeline that is really there.
in_phase() {
  local phase="$1"; shift
  if [ "$(state_get 'd["phase"]')" = "$phase" ]; then decide "$@"; else bad "$2 (the pipeline is not in $phase)"; fi
}
# as_agent <agent type> <hook input>: the same input, sent from inside that agent
as_agent() { python3 -c 'import json,sys; d=json.loads(sys.argv[2]); d["agent_type"]=sys.argv[1]; print(json.dumps(d))' "$1" "$2"; }
# plan_body <title> [<section to leave out>] [<text of the last section>]
plan_body() {
  local section
  printf '# Plan - %s' "$1"
  for section in Facts Contract Data Steps Tests Deletions "Failure paths"; do
    [ "$section" = "${2:-}" ] || printf '\n\n## %s\nNone' "$section"
  done
  printf '\n\n## Not doing\n%s' "${3-None}"
}
# plan_report <plan> [<status line>]: what the architect returns around its plan
plan_report() { printf 'The plan follows.\n\n%s\n\n\n%s\nOUTPUT: the plan above\nWARNINGS: none' "$1" "${2-STATUS: DONE}"; }
# architect_stop <report> [<agent transcript>] [<agent type>]
architect_stop() { hook save-plan "$(judge_json "${3:-pipelings:architect}" "$1" "${2:-}")"; }
save_plan() { architect_stop "$(plan_report "$(plan_body "$1")")"; }
handback() {  # <transcript> <message>
  python3 -c '
import json, sys
print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "SubagentHandback",
      "input": {"message": sys.argv[1]}}]}}))' "$2" > "$1"
}
plan_is() {  # <name> <plan>: plan.md holds exactly these bytes and one newline
  printf '%s\n' "$2" > "$W/plan.want"; check "$1" cmp "$W/plan.want" "$TICKET/plan.md"
}
# not_saved <name> <report> [<agent transcript>]: the user is told, and plan.md stays as it was
not_saved() {
  local before
  before=$(cksum "$TICKET/plan.md" 2>/dev/null)
  architect_stop "$2" "${3:-}"
  if printf '%s' "$OUT" | grep -q 'save-plan: this report holds no finished plan' \
    && [ "$(cksum "$TICKET/plan.md" 2>/dev/null)" = "$before" ]; then ok "$1"; else bad "$1 (exit $RC)" "$ERR $OUT"; fi
}
# design_round <title>: from the architect phase, a saved plan goes to the judges
design_round() { save_plan "$1"; adv judge_design >/dev/null 2>&1; }
to_tester() { pass_both; adv tester >/dev/null 2>&1; }
redtest() { bash "$SCRIPTS/red-test.sh" "$@"; }
red_file() { printf 'print("RED-MARK")\nraise SystemExit(3)\n' > "$1"; }
nothing_recorded() { [ -z "$(art red_tree)$(art red_files)" ] && [ ! -e "$TICKET/red-test.txt" ]; }
# refused_red <name> <pattern> <test file>...
refused_red() {
  local name="$1" pattern="$2" out rc; shift 2
  out=$(redtest "$@" 2>&1); rc=$?
  if [ "$rc" -eq 1 ] && printf '%s' "$out" | grep -qE -- "$pattern" && nothing_recorded; then ok "$name"
  else bad "$name (exit $rc)" "$out"; fi
}
no_red='BLOCKED: no failing test is recorded'
no_plan='BLOCKED: there is no plan from the architect'

echo "== a feature is planned before any code"
fresh feat/plan-gate FEATURE
expect_msg 1 "a feature cannot skip from init to the coder" "cannot go from 'init' to 'coder'" adv coder
adv architect >/dev/null 2>&1
decide block "an edit is blocked in architect" require-pipeline "$(edit_json "$A/src/app.py")" 'now: architect'
expect_msg 1 "architect cannot be left without a plan" "$no_plan" adv judge_design
mkdir -p "$TICKET"; printf '%s\n' "$(plan_body 'by hand')" > "$TICKET/plan.md"
expect_msg 1 "a plan written by hand does not open judge_design" "$no_plan" adv judge_design
rm -f "$TICKET/plan.md"
architect_stop "$(plan_report "$(plan_body 'no contract' Contract)")"
expect_msg 1 "a plan without a section is refused, and the section is named" 'missing section: Contract' adv judge_design
architect_stop "$(plan_report "$(plan_body 'empty end' '' '')")"
expect_msg 1 "a plan whose last section is empty is refused" 'empty section: Not doing' adv judge_design

echo "== the architect's report is saved as the plan"
fresh feat/plan-saved FEATURE; adv architect >/dev/null 2>&1
for agent in architect other:architect pipelings:coder-backend; do
  architect_stop "$(plan_report "$(plan_body foreign)")" "" "$agent"
done
FOREIGN=$([ -e "$TICKET/plan.md" ] && echo saved || echo none)
save_plan own
same "only the plugin's architect saves a plan" "$FOREIGN $([ -e "$TICKET/plan.md" ] && echo saved || echo none)" 'none saved'
for status in 'STATUS: DONE' '**STATUS: DONE**' '**STATUS:** DONE' 'STATUS: [DONE]' '  STATUS: DONE' \
  'STATUS: **DONE**' '**STATUS:** **DONE**'; do
  architect_stop "$(plan_report "$(plan_body "status $status")" "$status")"
  plan_is "the plan ends before the status line written as: $status" "$(plan_body "status $status")"
done
handback "$W/architect.jsonl" "$(plan_report "$(plan_body handed)")"
architect_stop "" "$W/architect.jsonl"
plan_is "a plan delivered only by hand-back is saved" "$(plan_body handed)"
save_plan 'as text'
handback "$W/architect.jsonl" "$(plan_report "$(plan_body 'delivered last')")"
architect_stop "" "$W/architect.jsonl"
plan_is "a hand-back with another plan replaces the one saved from the text" "$(plan_body 'delivered last')"
not_saved "a report that needs input is not saved" "$(plan_report "$(plan_body asking)" 'STATUS: NEEDS_INPUT')"
not_saved "a report whose last status line is not DONE is not saved" \
  "$(plan_report "$(plan_body 'asked after done')" $'STATUS: DONE\nOne more question.\nSTATUS: NEEDS_INPUT')"
not_saved "a report without a status line is not saved" "$(plan_body 'cut short')"
handback "$W/summary.jsonl" $'The plan is in my last message.\nSTATUS: DONE'
not_saved "a hand-back that only summarises leaves the saved plan" "" "$W/summary.jsonl"
LONG_LINES=$(for i in $(seq 1 400); do printf -- '- src/app.py:%s %s %s\n' "$i" "$CYRILLIC_WORD" "$EM_DASH"; done)
architect_stop "$(plan_report "$(plan_body long '' "$LONG_LINES")")"
plan_is "a 400 line plan with Cyrillic and a long dash is saved byte for byte" "$(plan_body long '' "$LONG_LINES")"
expect 0 "a complete saved plan opens judge_design" adv judge_design
cp "$TICKET/plan.md" "$W/plan.kept" 2>/dev/null
architect_stop "$(plan_report "$(plan_body long '' "$LONG_LINES")")"
same "the same report once more, after the phase, is silent" "$RC|$OUT" '0|'
architect_stop "$(plan_report "$(plan_body 'too late')")"
if printf '%s' "$OUT" | grep -q 'systemMessage.*save-plan' && cmp -s "$W/plan.kept" "$TICKET/plan.md"; then
  ok "another plan after the phase is refused and the user is told"
else bad "another plan after the phase is refused and the user is told" "$ERR $OUT"; fi

echo "== the design round"
fresh feat/design-round FEATURE; adv architect >/dev/null 2>&1; design_round first
in_phase judge_design block "an edit is blocked in judge_design" require-pipeline "$(edit_json "$A/src/app.py")" 'now: judge_design'
for judge in behavior security; do
  in_phase judge_design none "judge-$judge may run in judge_design" phase-gate "$(agent_json "pipelings:judge-$judge")"
done
vote behavior PASS
expect_msg 1 "one PASS does not open tester" 'BLOCKED: cannot leave judge_design' adv tester
vote security FAIL
phase_is "a FAIL on the plan returns to the architect" architect
expect_msg 1 "after a FAIL the refused plan does not open judge_design" "$no_plan" adv judge_design
design_round second; pass_both
{ cp "$TICKET/plan.md" "$W/plan.kept"; echo 'One more step.' >> "$TICKET/plan.md"; } 2>/dev/null
expect_msg 1 "a plan changed after it was saved does not open tester" "$no_plan" adv tester
cp "$W/plan.kept" "$TICKET/plan.md" 2>/dev/null
expect 0 "two PASS votes open tester" adv tester

echo "== going back to the architect"
red_file tests/test_red.py; redtest tests/test_red.py >/dev/null 2>&1; adv coder >/dev/null 2>&1
expect 0 "architect is reachable from coder in a feature" adv architect
expect_msg 1 "the plan from before the return does not open judge_design" "$no_plan" adv judge_design
design_round third; to_tester
expect_msg 1 "the red run from before the return does not open coder" "$no_red" adv coder
adv waive-test "no test can express it" >/dev/null 2>&1; adv coder >/dev/null 2>&1
adv architect >/dev/null 2>&1; design_round fourth; to_tester
expect_msg 1 "the waiver from before the return does not open coder" "$no_red" adv coder
adv waive-test "no test can express it" >/dev/null 2>&1; adv coder >/dev/null 2>&1; change
adv judge_code >/dev/null 2>&1; pass_both; adv verify >/dev/null 2>&1
expect 0 "architect is reachable from verify in a feature" adv architect
fresh fix/bug-no-plan BUG; adv tester >/dev/null 2>&1; adv waive-test "no tests" >/dev/null 2>&1; adv coder >/dev/null 2>&1
expect_msg 1 "a bug has no architect to go back to" "'architect' is not part of BUG" adv architect

echo "== the architect and the tester run in their own phases"
ARCHITECT=$(agent_json pipelings:architect); TESTER=$(agent_json pipelings:tester)
fresh feat/roles FEATURE; adv architect >/dev/null 2>&1
in_phase architect none "the architect may run in architect" phase-gate "$ARCHITECT"
in_phase architect block "the tester is blocked in architect" phase-gate "$TESTER" 'BLOCKED'
design_round roles; to_tester
in_phase tester none "the tester may run in tester" phase-gate "$TESTER"
adv waive-test "no tests" >/dev/null 2>&1; adv coder >/dev/null 2>&1
in_phase coder none "the tester may run in coder" phase-gate "$TESTER"
in_phase coder block "the architect is blocked in coder" phase-gate "$ARCHITECT" 'BLOCKED'
change; adv judge_code >/dev/null 2>&1
in_phase judge_code block "the tester is blocked in judge_code" phase-gate "$TESTER" 'BLOCKED'
fresh fix/roles-small FIX; adv coder >/dev/null 2>&1
in_phase coder block "the tester is not a role of a small fix" phase-gate "$TESTER" 'tester is not a role of FIX'
in_phase coder block "the architect is not a role of a small fix" phase-gate "$ARCHITECT" 'architect is not a role of FIX'

echo "== who edits what"
ONLY_TESTS='BLOCKED: only test files can be edited here'
fresh fix/edits BUG; adv tester >/dev/null 2>&1
TEST_EDIT=$(edit_json "$A/tests/test_app.py"); SOURCE_EDIT=$(edit_json "$A/src/app.py")
in_phase tester none "a test file is editable in tester" require-pipeline "$TEST_EDIT"
in_phase tester none "a new test file is editable by the tester" require-pipeline \
  "$(as_agent pipelings:tester "$(edit_json "$A/pkg/tests/new_case.py")")"
in_phase tester block "a source file is not editable in tester" require-pipeline "$SOURCE_EDIT" "$ONLY_TESTS"
in_phase tester block "a source file is not editable by the tester" require-pipeline \
  "$(as_agent pipelings:tester "$SOURCE_EDIT")" "$ONLY_TESTS"
for locale in $NARROW_LOCALES; do
  LC_ALL=$locale in_phase tester none "a test under a Cyrillic folder is editable in $locale" require-pipeline \
    "$(raw_json Edit file_path "$A/tests/$CYRILLIC_WORD/a.py")"
  LC_ALL=$locale in_phase tester block "a source file under a Cyrillic folder is not editable in tester in $locale" \
    require-pipeline "$(raw_json Edit file_path "$A/src/$CYRILLIC_WORD/a.py")" "$ONLY_TESTS"
done
cp "$DATA/project.conf" "$W/conf.saved"
set_conf "TEST_PATH_RE='^checks/'"
in_phase tester none "the project's own TEST_PATH_RE names the test files" require-pipeline "$(edit_json "$A/checks/a.py")"
in_phase tester block "a path its own TEST_PATH_RE does not match is not a test" require-pipeline "$TEST_EDIT" "$ONLY_TESTS"
set_conf "TEST_PATH_RE='['"
in_phase tester block "a broken TEST_PATH_RE blocks and is named" require-pipeline "$TEST_EDIT" 'TEST_PATH_RE'
set_conf "TEST_PATH_RE=''"
in_phase tester block "an empty TEST_PATH_RE blocks and is named" require-pipeline "$TEST_EDIT" 'TEST_PATH_RE'
cp "$W/conf.saved" "$DATA/project.conf"
adv waive-test "no tests" >/dev/null 2>&1; adv coder >/dev/null 2>&1
in_phase coder none "the tester edits a test file in coder" require-pipeline "$(as_agent pipelings:tester "$TEST_EDIT")"
in_phase coder block "the tester does not edit a source file in coder" require-pipeline \
  "$(as_agent pipelings:tester "$SOURCE_EDIT")" "$ONLY_TESTS"
in_phase coder none "a coder edits a test file in coder" require-pipeline "$(as_agent pipelings:coder-backend "$TEST_EDIT")"
in_phase coder none "a coder edits a source file in coder" require-pipeline "$(as_agent pipelings:coder-backend "$SOURCE_EDIT")"
change; adv judge_code >/dev/null 2>&1
in_phase judge_code block "the tester does not edit a test file in judge_code" require-pipeline \
  "$(as_agent pipelings:tester "$TEST_EDIT")" 'now: judge_code'
PATHS_REPO="$W/test-paths"; new_repo "$PATHS_REPO"
(cd "$PATHS_REPO" && bash "$SCRIPTS/setup.sh" start) >/dev/null 2>&1
fill_data "$PIPELINGS_HOME/test-paths"; printf "TEST_PATH_RE='['\n" >> "$PIPELINGS_HOME/test-paths/project.conf.new"
expect_msg 1 "finish refuses a test path pattern that does not compile" 'TEST_PATH_RE' \
  bash -c 'cd "$1" && bash "$2" finish' _ "$PATHS_REPO" "$SCRIPTS/setup.sh"

echo "== what red-test.sh refuses"
cp "$DATA/project.conf" "$W/conf.saved"
fresh fix/red-refused BUG
red_file tests/test_red.py
set_conf "TEST_COMMAND='touch \"$W/test-ran\"; python3 -B'"
OUT=$(redtest tests/test_red.py 2>&1); RC=$?
if [ "$RC" -eq 1 ] && printf '%s' "$OUT" | grep -q 'only in the tester phase (now: init)' \
  && [ ! -e "$W/test-ran" ] && nothing_recorded; then ok "outside tester nothing is run or recorded"
else bad "outside tester nothing is run or recorded (exit $RC)" "$OUT"; fi
cp "$W/conf.saved" "$DATA/project.conf"
adv tester >/dev/null 2>&1
expect 2 "red-test.sh without a file is a usage error" redtest
printf 'pass\n' > tests/test_pass.py
refused_red "a test that passes is refused" 'tests/test_pass\.py passes on the old code' tests/test_pass.py
refused_red "each file runs alone: one that passes refuses the call" 'tests/test_pass\.py passes on the old code' \
  tests/test_red.py tests/test_pass.py
rm -f tests/test_pass.py
refused_red "a file that does not exist is refused" 'tests/test_none\.py' tests/test_none.py
change
refused_red "a changed source file is refused and named" 'these changed files are not tests.*src/app\.py' tests/test_red.py
git checkout -q -- src/app.py; echo 'x = 1' > src/new.py
refused_red "an untracked source file is refused" 'not tests.*src/new\.py' tests/test_red.py
git add src/new.py; git commit -q -m "code after init"
refused_red "source committed after init is refused" 'not tests.*src/new\.py' tests/test_red.py
git reset -q --hard HEAD~1
git mv src/app.py tests/moved.py
refused_red "a source file moved into tests/ is refused under its old name" 'not tests.*src/app\.py' tests/test_red.py
git reset -q --hard
set_conf "TEST_COMMAND='no_such_runner_here'"
refused_red "a test command that is not there is refused" 'did not run to its end \(exit 127\)' tests/test_red.py
set_conf "TEST_COMMAND=''"
refused_red "an empty TEST_COMMAND is refused" 'TEST_COMMAND is not set' tests/test_red.py
cp "$W/conf.saved" "$DATA/project.conf"
reset_tree; git switch -q main; git switch -q -c fix/old-red; TICKET="$DATA/plans/fix-old-red"
red_file tests/test_old.py; git add tests/test_old.py; git commit -q -m "a test that fails already"
adv init BUG >/dev/null 2>&1; adv tester >/dev/null 2>&1
refused_red "an unchanged test that fails already is refused" 'tests/test_old\.py' tests/test_old.py

echo "== a failing test opens the coder phase"
fresh fix/red-gate BUG; adv tester >/dev/null 2>&1
expect_msg 1 "tester cannot be left without a red run" "$no_red" adv coder
red_file tests/test_red.py
expect 0 "a failing test is recorded" redtest tests/test_red.py
same "the record names the file and its content" "$(state_get 'list(d["artifacts"]["red_files"].items())')" \
  "[('tests/test_red.py', '$(git hash-object -- tests/test_red.py)')]"
RECORD=$(cat "$TICKET/red-test.txt" 2>/dev/null)
has "red-test.txt heads the output with the file" "$RECORD" '^== tests/test_red\.py'
has "red-test.txt holds the run's output" "$RECORD" 'RED-MARK'
has "red-test.txt holds the exit status" "$RECORD" 'exit[^0-9]*3([^0-9]|$)'
expect 0 "a recorded red run opens coder" adv coder
fresh fix/red-stale BUG; adv tester >/dev/null 2>&1
red_file tests/test_red.py; redtest tests/test_red.py >/dev/null 2>&1; echo '# one more case' >> tests/test_red.py
expect_msg 1 "a test edited after the red run does not open coder" "$no_red" adv coder
fresh fix/red-kept BUG; adv tester >/dev/null 2>&1
# Fails until a file outside the repository appears, so the outcome changes and the tree does not.
rm -f "$W/now-passing"
printf 'import os\nraise SystemExit(0 if os.path.exists(%s) else 1)\n' "'$W/now-passing'" > tests/test_red.py
redtest tests/test_red.py >/dev/null 2>&1
cp "$TICKET/red-test.txt" "$W/red.kept" 2>/dev/null; RECORDED="$(art red_tree) $(art red_files)"
: > "$W/now-passing"
expect_msg 1 "the same test, now passing, is refused" 'passes on the old code' redtest tests/test_red.py
if [ -n "$(art red_tree)" ] && [ "$(art red_tree) $(art red_files)" = "$RECORDED" ] && cmp -s "$W/red.kept" "$TICKET/red-test.txt"; then
  ok "a refused call leaves the record and red-test.txt as they were"
else bad "a refused call leaves the record and red-test.txt as they were" "$RECORDED"; fi
expect 0 "after a refused call the earlier red run still opens coder" adv coder
fresh fix/red-twice BUG; adv tester >/dev/null 2>&1
red_file tests/test_one.py; redtest tests/test_one.py >/dev/null 2>&1
red_file "tests/test two=b.py"
cp "$DATA/project.conf" "$W/conf.saved"
set_conf $'run_one() { python3 -B "$1"; }\nTEST_COMMAND=run_one'
expect 0 "TEST_COMMAND may name a function, and a path may hold a space and =" redtest "tests/test two=b.py"
cp "$W/conf.saved" "$DATA/project.conf"
same "a second red run replaces the recorded files" "$(state_get 'list(d["artifacts"]["red_files"])')" "['tests/test two=b.py']"
RECORD=$(cat "$TICKET/red-test.txt" 2>/dev/null)
if printf '%s' "$RECORD" | grep -q '^== tests/test two=b\.py' && ! printf '%s' "$RECORD" | grep -q 'test_one'; then
  ok "a second red run replaces red-test.txt"
else bad "a second red run replaces red-test.txt" "$RECORD"; fi
printf 'import sys\nraise SystemExit(0 if sys.stdin.read() else 1)\n' > tests/test_stdin.py
if printf 'typed\n' | redtest tests/test_stdin.py > "$W/red.log" 2>&1; then ok "a test run reads no input"
else bad "a test run reads no input" "$(cat "$W/red.log")"; fi

echo "== going on without a failing test"
fresh fix/waive-test BUG
# waive_refused <name> <phase> <reason>
waive_refused() {
  local out rc
  out=$(adv waive-test "$3" 2>&1); rc=$?
  if [ "$rc" -eq 1 ] && [ "$(state_get 'd["phase"]')" = "$2" ] && [ -z "$(art test_waiver)" ]; then ok "$1"
  else bad "$1 (exit $rc)" "$out"; fi
}
waive_refused "waive-test is refused outside tester" init "too early"
adv tester >/dev/null 2>&1
waive_refused "waive-test needs a reason" tester ""
expect 0 "waive-test" adv waive-test "the project has no tests"
same "the waiver keeps its reason" "$(art test_waiver)" 'the project has no tests'
expect 0 "a waiver opens coder" adv coder
fresh fix/waive-then-red BUG; adv tester >/dev/null 2>&1; adv waive-test "no runner yet" >/dev/null 2>&1
red_file tests/test_red.py; redtest tests/test_red.py >/dev/null 2>&1
if [ -n "$(art red_tree)" ] && [ -z "$(art test_waiver)" ]; then ok "a red run removes an earlier waiver"
else bad "a red run removes an earlier waiver" "$(adv status 2>&1)"; fi

echo "== plans and red runs are recorded only by the plugin"
fresh feat/typed FEATURE; adv architect >/dev/null 2>&1
printf '%s\n' "$(plan_body typed)" > "$W/typed.md"
expect_msg 1 "a plan typed by hand is refused" "REJECTED: 'plan' is recorded only by the plugin" adv plan "$W/typed.md"
design_round typed; to_tester
expect_msg 1 "a red run typed by hand is refused" "REJECTED: 'red-test' is recorded only by the plugin" \
  adv red-test 0123456789ab "$W/typed.md" tests/test_app.py=0123456789ab

echo "== one vote per agent, and FAIL wins"
# vote_as <judge> <PASS|FAIL> <agent id>
vote_as() {
  hook judge-vote "$(judge_json "pipelings:judge-$1" "$1 $3 $2-MARK"$'\n'"VERDICT: $2" "" "$3")"
}
votes_logged() { state_get 'sum(1 for e in d["phase_history"] if e["phase"].startswith("judge:"))'; }
fresh fix/vote-twice; to_judge_code
vote_as behavior PASS agent-1; vote_as behavior PASS agent-1
same "the same verdict from the same agent says nothing" "$RC|$OUT" '0|'
same "the same verdict from the same agent is counted once" "$(votes_logged) $(grep -c 'PASS-MARK' "$TICKET/judge-log.md")" '1 1'
same "the history keeps the agent of a vote" \
  "$(state_get '[e.get("agent_id") for e in d["phase_history"] if e["phase"].startswith("judge:")][:1]')" "['agent-1']"
vote_as security FAIL agent-2; vote_as behavior FAIL agent-1
phase_is "a PASS turned into a FAIL returns the work" coder
BEFORE=$(votes_logged); vote_as security FAIL agent-2
same "a repeated verdict after the return says nothing" "$RC|$OUT|$(votes_logged)" "0||$BEFORE"
fresh fix/vote-pass-fail; to_judge_code
vote_as behavior PASS agent-1; vote_as behavior FAIL agent-1; vote_as security PASS agent-2
phase_is "PASS then FAIL from one agent counts as FAIL" coder
same "both reports of that agent are logged" "$(grep -c 'behavior agent-1' "$TICKET/judge-log.md")" 2
fresh fix/vote-fail-pass; to_judge_code
vote_as behavior FAIL agent-1; vote_as behavior PASS agent-1
has "a PASS after a FAIL is reported as not counted" "$OUT" 'systemMessage.*behavior has already voted FAIL'
vote_as security PASS agent-2
phase_is "FAIL then PASS from one agent counts as FAIL" coder
fresh fix/vote-late; to_judge_code
vote_as behavior PASS agent-1; vote_as security PASS agent-2; adv verify >/dev/null 2>&1
cp "$TICKET/judge-log.md" "$W/log.before"
vote_as behavior FAIL agent-1
has "a FAIL after the round is reported to the user" "$OUT" 'systemMessage.*REFUSED'
has "the report of a late FAIL names the judge and the round" "$OUT" 'behavior said FAIL after the judge_code round'
phase_is "a FAIL after the round does not move the phase" verify
check "a FAIL after the round is not logged" cmp "$TICKET/judge-log.md" "$W/log.before"
fresh fix/vote-rounds; to_judge_code
vote_as behavior FAIL agent-1; vote_as security PASS agent-2; adv judge_code >/dev/null 2>&1
vote_as behavior PASS agent-1; vote_as security PASS agent-2
expect 0 "the same agents vote again in the next round" adv verify
fresh fix/vote-no-id; to_judge_code; vote behavior PASS; vote behavior PASS
same "votes without an agent id are all counted" "$(votes_logged)" 2

echo "== a state written by 0.1.0 is finished by this version"
reset_tree; git switch -q main; git switch -q -c fix/from-0.1.0; TICKET="$DATA/plans/fix-from-0.1.0"
mkdir -p "$DATA/state/main" "$TICKET"
python3 - "$DATA/state/main/fix__from-0.1.0.json" "$A" "$(git rev-parse HEAD)" <<'PY'
import json, sys, time

path, checkout, base = sys.argv[1:]
names = ['init', 'coder', 'judge_code', 'judge:behavior:PASS']
history = [{'phase': name, 'ts': time.time(), 'ts_str': time.strftime('%Y-%m-%dT%H:%M:%S')} for name in names]
json.dump({'flow': 'FIX', 'phase': 'judge_code', 'checkout': checkout, 'branch': 'fix/from-0.1.0', 'base_commit': base,
           'phases': 'init coder judge_code verify handoff done'.split(), 'judges': ['behavior', 'security'],
           'artifacts': {'judge_votes': [{'agent': 'behavior', 'verdict': 'PASS'}]}, 'phase_history': history},
          open(path, 'w'), indent=2)
PY
change; vote_as security PASS agent-2
expect 0 "its earlier vote still counts" adv verify
verify >/dev/null 2>&1; adv handoff >/dev/null 2>&1; write_handoff
expect 0 "it reaches done" adv done

if [ -n "$LATIN1_LOCALE" ]; then
  echo "== a Cyrillic pattern under a Latin-1 locale"
  CYRILLIC_A=$(printf '\320\260'); CYRILLIC_YA=$(printf '\321\217')
  reset_tree; cp "$DATA/project.conf" "$W/conf.saved"
  set_conf "FORBID_TEXT_RE='[$CYRILLIC_A-$CYRILLIC_YA]'"
  same "a literal Cyrillic pattern matches in $LATIN1_LOCALE" \
    "$(LC_ALL=$LATIN1_LOCALE textcheck added "$TXT/lines.txt" 2>/dev/null)" "$CYRILLIC_WORD line"
  cp "$W/conf.saved" "$DATA/project.conf"
  LATIN_REPO="$W/latin-app"; new_repo "$LATIN_REPO"
  (cd "$LATIN_REPO" && bash "$SCRIPTS/setup.sh" start) >/dev/null 2>&1
  fill_data "$PIPELINGS_HOME/latin-app"
  # A look-behind needs one width: true of these two only when the letter is read as one character.
  printf "FORBID_TEXT_RE='(?<=%s|b)x'\n" "$CYRILLIC_A" >> "$PIPELINGS_HOME/latin-app/project.conf.new"
  LC_ALL=$LATIN1_LOCALE expect 0 "finish compiles a Cyrillic pattern in $LATIN1_LOCALE" \
    bash -c 'cd "$1" && bash "$2" finish' _ "$LATIN_REPO" "$SCRIPTS/setup.sh"
fi

echo "== removing a project's data"
remove_in() { local dir="$1"; shift; (cd "$dir" && bash "$SCRIPTS/remove.sh" "$@"); }
OUT=$(remove_in "$B" 2>&1); RC=$?
same "a repository that was never set up has nothing to remove" "$RC|$OUT" '0|Nothing to remove.'
SUM=$(tree_sum "$PIPELINGS_HOME")
expect_msg 0 "remove without arguments prints the folder" "$DATA" remove_in "$A"
same "remove without arguments deletes nothing" "$(tree_sum "$PIPELINGS_HOME")" "$SUM"
expect 1 "a wrong folder name is refused" remove_in "$A" --confirm twin
same "a wrong folder name deletes nothing" "$(tree_sum "$PIPELINGS_HOME")" "$SUM"
expect 1 "remove outside a repository fails" remove_in "$W/plain" --confirm client-app
mv "$DATA" "$W/moved-data"; ln -s "$W/moved-data" "$DATA"
expect 1 "a data folder that is a symlink is refused" remove_in "$A" --confirm client-app
check "the symlink's target is kept" test -f "$W/moved-data/project.conf"
rm "$DATA"; mv "$W/moved-data" "$DATA"
cp "$DATA/project.conf" "$W/conf.saved"; echo 'if then' >> "$DATA/project.conf"
expect_msg 0 "a broken project.conf does not block removal" "$DATA" remove_in "$A"
cp "$W/conf.saved" "$DATA/project.conf"
OTHERS=$(ls "$PIPELINGS_HOME" | grep -v '^client-app$')
REPO_HEAD=$(git -C "$A" rev-parse HEAD); REPO_STATUS=$(git -C "$A" status --porcelain)
expect 0 "remove --confirm with the folder name" remove_in "$A" --confirm client-app
check "the data folder is gone" test ! -e "$DATA"
same "every other data folder is kept" "$(ls "$PIPELINGS_HOME")" "$OTHERS"
same "the repository is not touched" "$(git -C "$A" rev-parse HEAD) $(git -C "$A" status --porcelain)" "$REPO_HEAD $REPO_STATUS"
decide none "after removal the repository is left alone" bash-code-guard "$(bash_json 'git commit -m x')"
expect 0 "an unfinished setup can be summarised" remove_in "$HALF"
expect 0 "an unfinished setup can be removed" remove_in "$HALF" --confirm half-done
check "the unfinished folder is gone" test ! -e "$PIPELINGS_HOME/half-done"

echo "== the shipped texts point at things that exist"
cat > "$W/references.py" <<'PY'
import os
import re
import sys

plugin = sys.argv[1]


def names(folder):
    path = os.path.join(plugin, folder)
    return [f[:-3] for f in os.listdir(path) if f.endswith('.md')] if os.path.isdir(path) else []


agents, commands = names('agents'), names('commands')
documents = [os.path.join(top, f) for top, _, files in os.walk(plugin) for f in files if f.endswith('.md')]
# The folders and files of a project's data and of one ticket. A trailing slash allows anything below.
data_paths = ('repo', 'project.conf', 'project.conf.new', 'verify.conf.sh', 'docs/', 'docs/project.md',
              'lessons/', 'plans/', 'state/')
ticket_paths = ('task.md', 'judge-log.md', 'verify-report.md', 'hygiene-waivers.md', 'commit.sh',
                'handoff.md', 'pr.md', 'pipeline-state', 'snapshots/', 'patches/', 'plan.md', 'red-test.txt')
gone = (r'\b(researcher|debugger|estimator|client-writer|keeper|merge-resolver)\b',
        r'\bjudge-(architecture|simplicity|data)\b',
        r'\b(publish|board-setup|repo-templates|diff-size|test-dup|with-db-lock|pipeline-report|incident-log|scope-check)\.sh\b',
        r'\b(gh-check|test-dup|ticket)\.py\b', r'\barchitect_checklist\.md\b', r'\bstack\.md\b',
        r'\binvariants\.md\b', r'\bonboard\.md\b', r'\bworktree-setup\.sh\b', r'_mistakes\.md',
        r'\$B\b')


def known(path, allowed):
    path = path.rstrip('.')
    return not path or any(path == a or path == a.rstrip('/') or (a.endswith('/') and path.startswith(a))
                           or (a == 'pipeline-state' and path.startswith(a)) for a in allowed)


problems = {}
for document in documents:
    text = open(document, encoding='utf-8').read()
    found = []
    for path in re.findall(r'<plugin>/([A-Za-z0-9_./-]*)', text):
        if not os.path.exists(os.path.join(plugin, path.rstrip('.'))):
            found.append('no such plugin path: ' + path)
    for name in re.findall(r'\bpipelings:([a-z][a-z-]*)', text):
        partial = name.endswith('-') and any(a.startswith(name) for a in agents)
        if name not in agents and name not in commands and not partial:
            found.append('no such role or command: ' + name)
    for path in re.findall(r'<data>/([A-Za-z0-9_./-]*)', text):
        if not known(path, data_paths):
            found.append('unknown data path: ' + path)
    for path in re.findall(r'<ticket>/([A-Za-z0-9_./-]*)', text):
        if not known(path, ticket_paths):
            found.append('unknown ticket path: ' + path)
    for pattern in gone:
        match = re.search(pattern, text)
        if match:
            found.append('names something that does not ship: ' + match.group())
    problems[os.path.relpath(document, plugin)] = found

for name in ('architect', 'tester', 'coder-backend', 'coder-frontend', 'judge-behavior', 'judge-security', 'committer'):
    print(('OK ' if name in agents else 'BAD ') + 'the role %s ships' % name)
for name in ('setup', 'remove'):
    print(('OK ' if name in commands else 'BAD ') + 'the command %s ships' % name)
for document, found in sorted(problems.items()):
    if found:
        print('BAD references in %s: %s' % (document, '; '.join(sorted(set(found)))))
    else:
        print('OK references in %s resolve' % document)
PY
python3 "$W/references.py" "$PLUGIN" > "$W/references.log" 2>&1 || echo 'BAD the reference check itself failed' >> "$W/references.log"
while IFS= read -r line; do
  case "$line" in
    "OK "*) ok "${line#OK }" ;;
    *) bad "${line#BAD }" ;;
  esac
done < "$W/references.log"

echo
echo "plugin.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
