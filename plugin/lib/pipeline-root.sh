#!/bin/bash
# Sourced by every hook and script. It finds the data folder of the repository being worked on,
# loads its project.conf and holds what more than one of them needs.
#
# The plugin is shared by every project, so no path here points into the plugin for project data:
# the project comes from a folder or a file, and its data lives under $PL_HOME.
#
# A state belongs to a BRANCH of a checkout: <data>/state/<checkout>/<branch>.json, the branch's `/`
# written as `__`. One file per checkout made two tickets in one checkout collide.

PL_PLUGIN="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PL_LIB="$PL_PLUGIN/lib"
PL_SCRIPTS="$PL_PLUGIN/scripts"
PL_HOME="${PIPELINGS_HOME:-$HOME/.pipelings}"
[ -d "$PL_HOME" ] && PL_HOME="$(cd -P "$PL_HOME" && pwd -P)"
export PL_PLUGIN PL_LIB PL_SCRIPTS PL_HOME

# --- the data folder ----------------------------------------------------------------------------
pipeline_slug() {
  local name
  name=$(printf '%s' "$(basename "$1")" | LC_ALL=C tr -c 'A-Za-z0-9._-' '-')
  name="${name#"${name%%[!.-]*}"}"
  echo "${name:-repository}"
}

# git, not shasum: minimal Linux images have no shasum.
pipeline_hash() { printf '%s' "$1" | git hash-object --stdin | cut -c1-8; }

# Usage: pipeline_find_data <main checkout>  - its data folder, or nothing. A folder belongs to the
# checkout its `repo` file names; only the two names a setup can give are tried.
pipeline_find_data() {
  local name dir
  name=$(pipeline_slug "$1")
  for dir in "$PL_HOME/$name" "$PL_HOME/$name-$(pipeline_hash "$1")"; do
    if [ -f "$dir/repo" ] && [ "$(cat "$dir/repo")" = "$1" ]; then echo "$dir"; return 0; fi
  done
}

pipeline_detect_remote() {
  local remotes
  remotes=$(git -C "$1" remote 2>/dev/null)
  if printf '%s\n' "$remotes" | grep -qx origin; then echo origin; else printf '%s\n' "$remotes" | head -1; fi
}

# Usage: pipeline_detect_base <checkout> <remote>
pipeline_detect_base() {
  local head name
  head=$(git -C "$1" symbolic-ref -q --short "refs/remotes/$2/HEAD" 2>/dev/null)
  [ -n "$head" ] && { echo "${head#"$2"/}"; return; }
  for name in main master; do
    if git -C "$1" rev-parse -q --verify "refs/remotes/$2/$name" >/dev/null 2>&1 \
      || git -C "$1" rev-parse -q --verify "refs/heads/$name" >/dev/null 2>&1; then
      echo "$name"; return
    fi
  done
}

# The defaults of project.conf, set on every load so that two loads in one process do not mix.
pipeline_defaults() {
  USER_NAME=''
  CHAT_LANGUAGE=''
  FORBID_TEXT_RE=''
  REFUSE_AI_ATTRIBUTION=0
  PLAIN_PUNCTUATION=0
  REMOTE=''
  BASE_BRANCH=''
  TICKET_RE=''
  TITLE_RE=''
  GUARD_DENY_RE=''
  TEST_PATH_RE='(^|/)(tests?|__tests__|specs?)/|[._-](test|spec)\.[A-Za-z]+$|(^|/)test_[^/]+\.py$|_test\.(go|py|rb)$'
  TEST_COMMAND=''
}

pipeline_refuse() { PL_REASON="$1"; printf '%s\n' "$PL_REASON" >&2; }

# Usage: pipeline_load <dir>. Sets PL_ROOT (the checkout), PL_MAIN, PL_DATA, PL_PLANS, PL_STATE and
# the settings. Returns 1: not a git checkout. 2: not set up (PL_DATA is set when an unfinished setup
# left a folder). 3: project.conf does not load; paths and defaults are set. The reason is printed on
# stderr and kept in PL_REASON.
pipeline_load() {
  local common error status=0
  PL_ROOT="" PL_MAIN="" PL_DATA="" PL_REASON=""
  common=$([ -n "$1" ] && git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  PL_ROOT=$([ -n "$common" ] && git -C "$1" rev-parse --show-toplevel 2>/dev/null)
  case "$common" in */.git) PL_MAIN="${common%/.git}" ;; esac
  # A folder inside .git has no work tree, but it is inside the repository all the same.
  [ -n "$PL_ROOT" ] || PL_ROOT="$PL_MAIN"
  [ -n "$PL_ROOT" ] || { pipeline_refuse "Not a git checkout: $1."; return 1; }
  [ -z "$PL_MAIN" ] || PL_DATA=$(pipeline_find_data "$PL_MAIN")
  if [ -z "$PL_DATA" ] || [ ! -f "$PL_DATA/project.conf" ]; then
    pipeline_refuse "This repository is not set up. Run /pipelings:setup."
    return 2
  fi
  pipeline_defaults
  PL_PLANS="$PL_DATA/plans"
  PL_STATE="$PL_DATA/state"
  if error=$(bash -n "$PL_DATA/project.conf" 2>&1); then
    # shellcheck source=/dev/null
    source "$PL_DATA/project.conf" >/dev/null
  else
    pipeline_refuse "$PL_DATA/project.conf does not load: $(printf '%s\n' "$error" | head -1)."
    status=3
  fi
  [ -n "$REMOTE" ] || REMOTE=$(pipeline_detect_remote "$PL_MAIN")
  [ -n "$BASE_BRANCH" ] || BASE_BRANCH=$(pipeline_detect_base "$PL_MAIN" "$REMOTE")
  export PL_ROOT PL_MAIN PL_DATA PL_PLANS PL_STATE
  return "$status"
}

# --- hooks ----------------------------------------------------------------------------------------
# Usage: pipeline_input "$INPUT" <key>...  - the first of the keys that holds a value; `a.b` is nested.
pipeline_input() {
  local input="$1"; shift
  printf '%s' "$input" | python3 -I -c '
import json, sys
data = json.loads(sys.stdin.buffer.read())
for key in sys.argv[1:]:
    value = data
    for part in key.split("."):
        value = value.get(part) if isinstance(value, dict) else None
    if value:
        # Bytes, not print: a value that the locale cannot encode, or with a lone surrogate, would be lost
        # and a guard would see no command.
        sys.stdout.buffer.write(str(value).encode("utf-8", "surrogatepass") + b"\n")
        break' "$@" 2>/dev/null
}

# Usage: pipeline_answer <allow|ask> <reason>
pipeline_answer() {
  python3 -I -c '
import json, sys
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": sys.argv[1],
                                         "permissionDecisionReason": sys.argv[2]}}))' "$1" "$2"
}

# Usage: pipeline_resolve "$INPUT" [path]  - for hooks. Candidates: the path, the input's cwd, the
# folder the session started in. The first one inside a git repository decides alone, so a repository
# without setup is left alone. The data folder and the plugin count as outside every repository,
# because some users keep their home folder in git. Returns 1 when no set-up repository was found;
# else sets what pipeline_load sets and STATE_FILE.
pipeline_resolve() {
  local candidate
  [ -d "$PL_HOME" ] || return 1
  while IFS= read -r candidate; do
    pipeline_load "$candidate" 2>/dev/null
    case $? in
      1) continue ;;
      2) return 1 ;;
      *) STATE_FILE=$(pipeline_state_file "$PL_ROOT"); return 0 ;;
    esac
  # The cwd is decoded from UTF-8 JSON, so paths must be encoded as UTF-8 in every locale.
  done < <(printf '%s' "$1" | python3 -I -X utf8 -c '
import json, os, sys
cwd = json.loads(sys.stdin.buffer.read()).get("cwd") or ""
path, start, *outside = sys.argv[1:]
outside = [os.path.realpath(folder) for folder in outside]
for candidate in (path, cwd, start):
    if not candidate:
        continue
    folder = os.path.realpath(os.path.join(cwd, candidate))
    # A file to be written may sit in folders that do not exist yet.
    while not os.path.isdir(folder):
        folder = os.path.dirname(folder)
    if not any(folder == other or folder.startswith(other + os.sep) for other in outside):
        sys.stdout.buffer.write(os.fsencode(folder) + b"\n")' "${2:-}" "${CLAUDE_PROJECT_DIR:-}" "$PL_HOME" "$PL_PLUGIN" 2>/dev/null)
  return 1
}

# Usage: pipeline_names_env_file <text>  - true when any name in the text is a .env file that holds
# values. Any letter case: macOS volumes ignore case.
pipeline_names_env_file() {
  printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9_.-' '\n' | grep -iE '^\.env(\.|$)' \
    | grep -qivE '\.(example|template|sample|dist)$'
}

# --- state and ticket -----------------------------------------------------------------------------
pipeline_checkout_key() {
  local dir
  dir=$(cd -P "$1" 2>/dev/null && pwd -P) || dir="$1"
  if [ "$dir" = "$PL_MAIN" ]; then echo main; else echo "$(pipeline_slug "$dir")-$(pipeline_hash "$dir")"; fi
}

# Usage: pipeline_state_file <checkout> [noadopt] [branch]  - the state path of the checkout's
# current branch, or of the named one (abort --branch).
# A branch renamed with `git branch -m` leaves its running state under the old name; a branch without
# a state adopts the unfinished state of the branch its reflog says it was renamed from. Not any
# orphan: a deleted branch would hand its state to an unrelated new one. `noadopt` only looks.
pipeline_state_file() {
  local branch file dir
  dir="$PL_STATE/$(pipeline_checkout_key "$1")"
  branch="${3:-$(git -C "$1" branch --show-current 2>/dev/null)}"
  if [ -z "$branch" ]; then
    echo "$dir/HEAD.json"
    return
  fi
  file="$dir/${branch//\//__}.json"
  [ -f "$file" ] || [ -n "${2:-}" ] || [ ! -d "$dir" ] || python3 -I - "$1" "$file" "$branch" "$dir" <<'PYEOF' 2>/dev/null
import glob, json, os, re, subprocess, sys
checkout, target, branch, state_dir = sys.argv[1:]
log = subprocess.run(['git', '-C', checkout, 'reflog', 'show', '--format=%gs', 'refs/heads/' + branch],
                     capture_output=True, text=True).stdout
old = set(re.findall(r'renamed refs/heads/(\S+) to refs/heads/' + re.escape(branch) + r'$', log, re.M))
for f in glob.glob(os.path.join(state_dir, '*.json')):
    try:
        d = json.load(open(f))
    except Exception:
        continue
    name = d.get('branch') or os.path.basename(f)[:-5].replace('__', '/')
    if name in old and d.get('phase') != 'done' and d.get('checkout') in (None, '', checkout):
        d['branch'] = branch
        with open(f + '.tmp', 'w') as out:
            json.dump(d, out, indent=2)
        os.replace(f + '.tmp', f)
        os.rename(f, target)
        break
PYEOF
  echo "$file"
}

# Every writer reads the whole state and writes it back, so two writers at once lose one update:
# a judge vote landing while `pause` ran vanished. mkdir is atomic; a lock older than 60 s is a
# crashed writer's and is taken over.
pipeline_state_lock() {
  local dir="$1.lockd" i
  [ -d "$(dirname "$1")" ] || return 0
  for i in $(seq 1 100); do
    mkdir "$dir" 2>/dev/null && return 0
    if [ -n "$(find "$dir" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      rmdir "$dir" 2>/dev/null
      continue
    fi
    sleep 0.1
  done
  return 1
}
# `|| true`: the callers run it from an EXIT trap under `set -e`, where a failed rmdir (no lock was
# taken) would turn their exit status into 1.
pipeline_state_unlock() { rmdir "$1.lockd" 2>/dev/null || true; }

# Usage: pipeline_session_drives <session transcript> <state file>
# Exit 0 when the session drives that state: pipeline-advance.sh records every session that runs it
# in driver_sessions, and the transcript's basename is the session id. Exit 1 when it does not.
# Exit 2 when that cannot be told (the caller decides).
pipeline_session_drives() {
  python3 -I - "$1" "$2" <<'PYEOF' 2>/dev/null
import json, os, sys
transcript, state_file = sys.argv[1:]
try:
    drivers = json.load(open(state_file)).get("driver_sessions")
except (OSError, ValueError):
    sys.exit(2)
sid = os.path.basename(transcript)[:-6] if transcript.endswith(".jsonl") else ""
if drivers is None or not sid:
    sys.exit(2)
sys.exit(0 if sid in drivers else 1)
PYEOF
}

# Usage: pipeline_ticket_id <branch>  - the name of the branch's folder under plans/: the first match
# of TICKET_RE, upper-cased, else the branch name. Fails for the base branch and a detached HEAD.
pipeline_ticket_id() {
  local id=""
  case "$1" in ''|"$BASE_BRANCH"|main|master) return 1 ;; esac
  [ -z "$TICKET_RE" ] || id=$(printf '%s' "$1" | grep -oiE -e "$TICKET_RE" | head -1 | tr '[:lower:]' '[:upper:]')
  printf '%s' "${id:-$1}" | LC_ALL=C sed -E 's#[^A-Za-z0-9._-]+#-#g'
}

# Usage: pipeline_ticket_dir <checkout> [branch]
pipeline_ticket_dir() {
  local id
  id=$(pipeline_ticket_id "${2:-$(git -C "$1" branch --show-current 2>/dev/null)}") || return 1
  echo "$PL_PLANS/$id"
}

# Usage: pipeline_phase <state file>  - nothing when there is no state.
pipeline_phase() {
  [ -f "$1" ] && python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("phase", ""))' "$1" 2>/dev/null
}

# --- diff and texts -------------------------------------------------------------------------------
# Usage: pipeline_is_test_path <path relative to the checkout>. An empty or broken TEST_PATH_RE makes
# nothing a test, so the edit and the red run are refused.
pipeline_is_test_path() {
  [ -n "$TEST_PATH_RE" ] && printf '%s\n' "$1" | LC_ALL=C grep -qE -e "$TEST_PATH_RE" 2>/dev/null
}

# Usage: pipeline_changed_paths <base>  - in the checkout: what differs from <base>, untracked files
# included. --no-renames keeps the old name of a moved file, or production code moved into tests/
# would pass as a test.
pipeline_changed_paths() {
  # Without this setting git prints a non-ASCII name as "caf\303\251", which no check matches.
  { git -c core.quotePath=false diff --name-only --no-renames "$1"
    git -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u
}

# Set here, not in project.conf, so a project cannot switch the secret scan off.
HYGIENE_SECRET_TOKEN_RE='-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{36}|xox[abprs]-[A-Za-z0-9-]{10,}|sk_live_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{22,}|glpat-[A-Za-z0-9_-]{20,}|AIza[A-Za-z0-9_-]{35}|sk-ant-[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{36}'
HYGIENE_SECRET_ASSIGN_RE="(password|passwd|secret|api_?key|access_?key|private_?key|auth_?token|access_?token)[\"']?[[:space:]]*[:=][[:space:]]*[\"'][^\"'[:space:]\$<{%]{8,}[\"']"

# Usage: pipeline_secret_lines <file>  - "<line>:<text>" for each line that looks like a secret. A
# caller never prints the text part. Exit 1 when the file cannot be read.
pipeline_secret_lines() {
  [ -r "$1" ] || return 1
  { LC_ALL=C grep -anE -e "$HYGIENE_SECRET_TOKEN_RE" < "$1" || true
    LC_ALL=C grep -anEi -e "$HYGIENE_SECRET_ASSIGN_RE" < "$1" || true; } | LC_ALL=C sort -t: -k1,1n -u
}

# Usage: pipeline_pr_templates <checkout>  - the repository's own PR templates, one path per line
# relative to the checkout. Untracked files count, ignored ones do not.
pipeline_pr_templates() {
  local file
  local pattern='^((\.github|docs)/)?pull_request_template(\.(md|txt)$|/[^/]+\.(md|txt)$)|^\.gitlab/merge_request_templates/[^/]+\.md$'
  git -C "$1" ls-files -z --cached --others --exclude-standard | tr '\0' '\n' | { grep -iE -e "$pattern" || true; } \
    | while IFS= read -r file; do
        if [ -f "$1/$file" ]; then printf '%s\n' "$file"; fi
      done
}

# Usage: pipeline_tree_fingerprint <checkout>  - 12 hex characters naming the content of the working
# tree, uncommitted edits included. Every path is recorded as the index holds it after `git add -A`,
# so a commit after verify does not change it, and HEAD is not part of it.
# Only dirty paths are read; clean ones keep their index id. On a git error: message, exit 1.
pipeline_tree_fingerprint() {
  python3 -I - "$1" <<'PYEOF'
import hashlib, os, subprocess, sys

os.chdir(sys.argv[1])

def git(args, data=None):
    r = subprocess.run(['git'] + args, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if r.returncode != 0:
        sys.stderr.write('fingerprint: git %s failed: %s\n' % (' '.join(os.fsdecode(a) for a in args), r.stderr.decode('utf-8', 'replace').strip()))
        sys.exit(1)
    return r.stdout

# Unmerged paths have several stages; they are always dirty, so any stage will do here.
entries = {}
for rec in git(['ls-files', '-z', '-s']).split(b'\0'):
    if rec:
        meta, path = rec.split(b'\t', 1)
        mode, blob = meta.split(b' ')[:2]
        entries[path] = (mode, blob)

dirty = set()
for out in (git(['diff', '-z', '--name-only']), git(['ls-files', '-z', '--others', '--exclude-standard'])):
    for path in out.split(b'\0'):
        if path:
            dirty.add(path[:-1] if path.endswith(b'/') else path)

regular = []
for path in sorted(dirty):
    try:
        os.lstat(path)
    except OSError:
        entries.pop(path, None)
        continue
    if os.path.islink(path):
        entries[path] = (b'120000', git(['hash-object', '--stdin'], os.readlink(path)).strip())
    elif os.path.isdir(path):
        is_gitlink = entries.get(path, (b'', b''))[0] == b'160000'
        if is_gitlink or os.path.exists(os.path.join(path, b'.git')):
            entries[path] = (b'160000', git(['-C', path, 'rev-parse', 'HEAD']).strip())
        else:
            entries.pop(path, None)
    else:
        if b'\n' in path:
            sys.stderr.write('fingerprint: a path with a newline cannot be hashed\n')
            sys.exit(1)
        regular.append(path)

if regular:
    ids = git(['hash-object', '--stdin-paths'], b'\n'.join(regular) + b'\n').split()
    for path, blob in zip(regular, ids):
        entries[path] = (b'100644', blob)

digest = hashlib.sha1()
for path in sorted(entries):
    digest.update(path + b'\0' + entries[path][1] + b'\n')
print(digest.hexdigest()[:12])
PYEOF
}
