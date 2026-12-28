#!/bin/bash
# Installs the plugin the way a user does, from a local copy of this repository that stands in for
# GitHub, into an empty Claude Code profile. Then runs the plugin tests on the installed copy and
# updates it. Needs the `claude` CLI and no account. Exit 0 = every check passed.
#
#   bash tests/plugin-install.test.sh
set -uo pipefail

ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PATH="$(dirname "$BASH"):$PATH"; export PATH
bash --version | head -1

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | tail -15 | sed 's/^/       /'; return 0; }
finish() { echo; echo "plugin-install.test: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]; exit $?; }
stop_with() { bad "$1" "${2:-}"; finish; }

missing=""
for file in .claude-plugin/marketplace.json plugin/.claude-plugin/plugin.json; do
  [ -f "$ROOT/$file" ] || missing="$missing $file"
done
[ -z "$missing" ] || stop_with "there is no plugin to install, not found:$missing"
command -v claude >/dev/null 2>&1 || stop_with "the claude CLI is not on PATH"
echo "claude $(claude --version 2>/dev/null)"

W="$(mktemp -d "${TMPDIR:-/tmp}/pipelings-install.XXXXXX")"; W="$(cd -P "$W" && pwd -P)"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home" "$W/claude" "$W/pipelings" "$W/source"
# Nothing of the user's own profile, data or git settings is read or written.
export HOME="$W/home" CLAUDE_CONFIG_DIR="$W/claude" PIPELINGS_HOME="$W/pipelings"
export GIT_CONFIG_GLOBAL="$W/gitconfig" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
# Git may only use local repositories, so a URL that escaped the redirect fails instead of reaching a server.
export GIT_ALLOW_PROTOCOL=file GIT_SSH_COMMAND=false GIT_TERMINAL_PROMPT=0
export DISABLE_AUTOUPDATER=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
unset CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT CLAUDE_CODE_SESSION_ID PIPELINE_CHECKOUT PIPELINE_CALLER

# The working tree as it is now, tracked and new files alike.
git -C "$ROOT" ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' file; do
  [ -f "$ROOT/$file" ] || continue
  mkdir -p "$W/source/$(dirname "$file")" && cp -p "$ROOT/$file" "$W/source/$file"
done
publish() { git -C "$W/source" add -A && git -C "$W/source" commit -q -m "$1"; }
git -C "$W/source" init -q && git -C "$W/source" symbolic-ref HEAD refs/heads/main && publish release \
  && git clone -q --bare "$W/source" "$W/market.git" || stop_with "could not build the local repository"
for url in https://github.com/valmlord/pipelings.git https://github.com/valmlord/pipelings \
  git@github.com:valmlord/pipelings.git ssh://git@github.com/valmlord/pipelings.git ssh://git@github.com/valmlord/pipelings; do
  git config --file "$W/gitconfig" --add "url.file://$W/market.git.insteadOf" "$url"
done
cd "$W" || exit 1

# run <name> <command...>: the command must succeed; its output is left in OUT
run() { local name="$1" rc; shift; OUT=$("$@" 2>&1); rc=$?
  if [ "$rc" -eq 0 ]; then ok "$name"; else bad "$name (exit $rc)" "$OUT"; return 1; fi; }
# installed <key>: a field of the installed plugin's entry
installed() {
  claude plugin list --json 2>/dev/null | python3 -c '
import json, sys
print(next((p.get(sys.argv[1], "") for p in json.load(sys.stdin) if p.get("id") == "pipelings@pipelings"), ""))' "$1"
}
version_in() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$1"; }

echo "== the manifests are valid"
run "the repository passes strict validation" claude plugin validate --strict "$W/source"
run "the plugin folder passes strict validation" claude plugin validate --strict "$W/source/plugin"
for role in architect tester judge-behavior judge-security; do
  if printf '%s' "$OUT" | grep -qF "pipelings:$role"; then ok "the plugin provides pipelings:$role"; else bad "the plugin provides pipelings:$role" "$OUT"; fi
done

echo "== the two install commands"
run "marketplace add valmlord/pipelings" claude plugin marketplace add valmlord/pipelings || finish
run "install pipelings@pipelings" claude plugin install pipelings@pipelings || finish
COPY=$(installed installPath)
[ -n "$COPY" ] && [ -d "$COPY" ] || stop_with "the installed copy was not found" "$(claude plugin list --json 2>&1)"
case "$COPY" in "$W/claude/"*) ok "the copy is inside the empty profile" ;; *) stop_with "the copy is inside the empty profile" "$COPY" ;; esac
[ "$(installed version)" = "$(version_in "$ROOT/plugin/.claude-plugin/plugin.json")" ] \
  && ok "the installed version is the one in plugin.json" || bad "the installed version is the one in plugin.json" "$(installed version)"
for folder in web deploy tests; do
  [ -z "$(find "$COPY" -type d -name "$folder" 2>/dev/null)" ] && ok "the installed copy has no $folder/" || bad "the installed copy has no $folder/"
done

echo "== the plugin tests on the installed copy"
OUT=$(bash "$ROOT/tests/plugin.test.sh" "$COPY" 2>&1); RC=$?
if [ "$RC" -eq 0 ]; then ok "plugin.test.sh passes on the installed copy"; else bad "plugin.test.sh passes on the installed copy (exit $RC)" "$OUT"; fi
printf '%s\n' "$OUT" | tail -1

echo "== an update keeps a project's data and its running pipeline"
REPO="$W/project"; DATA="$PIPELINGS_HOME/project"
mkdir -p "$REPO" && git -C "$REPO" init -q && git -C "$REPO" symbolic-ref HEAD refs/heads/main
echo 'print("a")' > "$REPO/app.py"; git -C "$REPO" add -A && git -C "$REPO" commit -q -m init
cd "$REPO" || exit 1
run "setup start with the installed copy" bash "$COPY/scripts/setup.sh" start || finish
printf "REMOTE='origin'\nBASE_BRANCH='main'\n" > "$DATA/project.conf.new"
printf 'true\n' > "$DATA/verify.conf.sh"; printf '# Project\n\nA small app.\n' > "$DATA/docs/project.md"
run "setup finish" bash "$COPY/scripts/setup.sh" finish || finish
git switch -q -c fix/before-update
run "a pipeline starts" bash "$COPY/scripts/pipeline-advance.sh" init FIX || finish
run "it reaches the coder phase" bash "$COPY/scripts/pipeline-advance.sh" coder
CONF_SUM=$(cksum < "$DATA/project.conf")

python3 - "$W/source/plugin/.claude-plugin/plugin.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
data['version'] = '9.9.9'
json.dump(data, open(sys.argv[1], 'w'), indent=2)
PY
publish bump && git -C "$W/source" push -q "$W/market.git" HEAD:main || stop_with "could not publish the next version"
cd "$W" || exit 1
run "the marketplace updates" claude plugin marketplace update pipelings
run "the plugin updates" claude plugin update pipelings@pipelings
NEW=$(installed installPath)
[ "$(installed version)" = 9.9.9 ] && [ -d "$NEW" ] && ok "the new version is installed" || bad "the new version is installed" "$(installed version) $NEW"
cd "$REPO" || exit 1
STATUS=$(bash "$NEW/scripts/pipeline-advance.sh" status 2>&1)
printf '%s' "$STATUS" | grep -qE '"phase": *"coder"' && ok "the pipeline started before the update is still found" \
  || bad "the pipeline started before the update is still found" "$STATUS"
[ -f "$DATA/project.conf" ] && [ "$(cksum < "$DATA/project.conf")" = "$CONF_SUM" ] && ok "the project's settings are unchanged" || bad "the project's settings are unchanged"

finish
