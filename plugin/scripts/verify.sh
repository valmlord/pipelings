#!/bin/bash
# Runs the checks that the ticket diff (ticket-base.sh) calls for. On success during the
# `verify` phase it records `verify_ts`, which is what lets pipeline-advance.sh leave that phase.
#
# This file is the frame. The checks themselves are the project's: <data>/verify.conf.sh, written at
# setup from what the repository's CI really runs. The frame gives it:
#   step <name> <command...>      run one check, record ok / FAILED
#   has_change <regex>            true when the ticket diff touches a matching path
#   existing_changed <regex>      the changed paths that match and still exist, one per line
#   need_dir <dir> <hint>         fail-closed precondition (missing dependencies are a failure)
#   $IS_BASELINE                  1 for `--baseline`: run every suite regardless of the diff
#   $BASE, $CHANGED, $REPO_DIR    the diff base, the changed paths, the checkout (also the cwd)
#
# Usage: verify.sh            - the checks the diff calls for; recorded in the verify phase
#        verify.sh --baseline - the same, plus every test suite regardless of the diff; never
#                               recorded
#
# diff-hygiene always runs, whatever verify.conf.sh says; an intended finding is waived with a reason
# in the ticket's hygiene-waivers.md. Every run except --baseline writes the ticket's
# verify-report.md, unless verify.conf.sh is missing or does not parse. A branch without a ticket has
# neither file.
# A check must not write files outside .gitignore: that makes the report stale at once.
#
# Fail-closed: a check whose precondition is missing (no dependencies, test DB down) is a
# failure with a hint, never a silent skip - an unrun check must not read as a pass. For the same
# reason a run in which no check ran at all is a failure: verify.conf.sh must cover every path.

source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
pipeline_load "${PIPELINE_CHECKOUT:-$PWD}" || exit 1
REPO_DIR="$PL_ROOT"
STATE_FILE="$(pipeline_state_file "$REPO_DIR")"
TICKET_DIR="$(pipeline_ticket_dir "$REPO_DIR")" || TICKET_DIR=""
cd "$REPO_DIR" || exit 1

IS_BASELINE=0
[ "${1:-}" = "--baseline" ] && IS_BASELINE=1

# The ticket's changes: everything since the pipeline's base (commits made while it runs included)
# plus untracked files.
BASE=$(bash "$PL_SCRIPTS/ticket-base.sh" "$REPO_DIR")
# Without this setting git prints a non-ASCII name as "caf\303\251", which no check matches.
CHANGED=$( { git -c core.quotePath=false diff --name-only "$BASE"; git -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u )
has_change() { echo "$CHANGED" | grep -qE "$1"; }
existing_changed() { echo "$CHANGED" | grep -a -E "$1" | while read -r f; do [ -f "$f" ] && echo "$f"; done; }

FAILED=""
RAN=""
REPORT_ROWS=""
STEP_NOTE=""   # set by a step that has a reason to show in the report; step clears it
# Taken before the checks run, so the report names the tree the checks saw. A baseline run writes none.
TREE_AT_START=unknown
[ "$IS_BASELINE" -eq 1 ] || TREE_AT_START=$(pipeline_tree_fingerprint "$REPO_DIR" || echo unknown)

# Usage: report_row <name> <OK|FAILED|SKIPPED> <note>
report_row() {
  local note
  note=$(printf '%s' "$3" | sed 's/|/\\|/g')
  REPORT_ROWS="$REPORT_ROWS| $1 | $2 | $note |
"
}
step() {
  local name="$1"; shift
  echo "== $name"
  RAN="$RAN $name"
  if "$@"; then echo "   ok"; report_row "$name" OK "$STEP_NOTE"
  else echo "   FAILED"; FAILED="$FAILED $name"; report_row "$name" FAILED "$STEP_NOTE"; fi
  STEP_NOTE=""
}

need_dir() {
  [ -d "$1" ] && return 0
  echo "   missing $1 - run: $2"
  return 1
}

# --- added lines --------------------------------------------------------------------------------
# Usage: added_lines_since <ref> <locfile>  - the text of every line this change ADDS, on stdout: the
# diff against <ref> plus the whole content of untracked text files. <locfile> gets "path:line" for
# each text line, in the same order (/dev/null when the caller does not need it). The path shown is the
# display form: C-quoted as git prints it with core.quotePath=false, on both sides. Files are opened by
# their raw path, never the display form. Exit 1 when an untracked file could not be read.
added_lines_since() {
  local ref="$1" loc="$2" prog f
  : > "$loc"
  git -c core.quotePath=false diff -U0 --no-color --no-ext-diff --dst-prefix=b/ "$ref" | awk -v loc="$loc" '
    /^diff --git / { path = ""; inhunk = 0; next }
    # A line that starts with "+++" is added text once inside a hunk, so headers count only before it.
    !inhunk && /^\+\+\+ / {
      p = substr($0, 5)
      if (p == "/dev/null") path = ""
      else if (p ~ /^"b\//) path = "\"" substr(p, 4)
      else { sub(/\t$/, "", p); path = substr(p, 3) }
      next
    }
    /^@@ / { inhunk = 1; match($0, /\+[0-9]+/); n = substr($0, RSTART + 1, RLENGTH - 1) + 0; next }
    inhunk && /^\+/ { print substr($0, 2); print path ":" n >> loc; n++ }
  '
  # The awk program is kept in a variable because a read failure reruns it with HYG_UNREADABLE=1.
  # LC_ALL=C makes substr walk bytes; the file is on stdin and the path comes through ENVIRON, because an
  # operand like k=v.txt would be taken as an assignment and -v would process backslashes in the name.
  prog='function cquote(p,   i, n, c, out, need) {
      out = ""; need = 0; n = length(p)
      for (i = 1; i <= n; i++) { c = substr(p, i, 1); if (c in Q) { out = out Q[c]; need = 1 } else out = out c }
      return need ? "\"" out "\"" : p
    }
    BEGIN {
      for (i = 1; i <= 31; i++) Q[sprintf("%c", i)] = sprintf("\\%03o", i)
      Q[sprintf("%c", 127)] = "\\177"
      Q[sprintf("%c", 7)] = "\\a"; Q[sprintf("%c", 8)] = "\\b"; Q["\t"] = "\\t"; Q["\n"] = "\\n"
      Q[sprintf("%c", 11)] = "\\v"; Q["\f"] = "\\f"; Q["\r"] = "\\r"; Q["\""] = "\\\""; Q["\\"] = "\\\\"
      disp = cquote(ENVIRON["HYG_PATH"])
      if (ENVIRON["HYG_UNREADABLE"] == "1") { print "   could not read " disp; exit }
    }
    { print; print disp ":" FNR >> ENVIRON["HYG_LOC"] }'
  git ls-files -z --others --exclude-standard | (
    rc=0
    while IFS= read -r -d '' f; do
      [ -f "$f" ] || continue
      grep -Iq -e . -- "./$f" 2>/dev/null
      case $? in
        0) LC_ALL=C HYG_PATH="$f" HYG_LOC="$loc" awk "$prog" < "$f" && continue ;;
        1) continue ;;
      esac
      LC_ALL=C HYG_PATH="$f" HYG_UNREADABLE=1 awk "$prog" < /dev/null >&2
      rc=1
    done
    exit "$rc"
  )
}

# Lines that came in with the base branch (a merge of it) are not ours: MERGE_HEAD during a merge,
# else the merge base with the remote base branch; empty when there is no remote.
added_base_ref() {
  git rev-parse -q --verify MERGE_HEAD || git merge-base HEAD "$REMOTE/$BASE_BRANCH" 2>/dev/null
}

# --- forbidden text -----------------------------------------------------------------------------
# No line this change ADDS may match FORBID_TEXT_RE (project.conf). Files may already hold such lines
# that are not ours to fix. text-check.sh does the matching; a check it could not make is a failure.
# Usage: forbidden_added_since <ref> <tmp>
forbidden_added_since() {
  added_lines_since "$1" /dev/null > "$2" || return 1
  bash "$PL_SCRIPTS/text-check.sh" added "$2" > "$2.hits" || return 1
  LC_ALL=C sort -u "$2.hits"
}
no_forbidden_text_in_added_lines() {
  local dir base_ref added rc=0
  dir=$(mktemp -d 2>/dev/null) || { echo "   could not scan the diff"; return 1; }
  base_ref=$(added_base_ref)
  forbidden_added_since "$BASE" "$dir/now" > "$dir/found" || rc=1
  if [ "$rc" -eq 0 ] && [ -s "$dir/found" ] && [ -n "$base_ref" ]; then
    forbidden_added_since "$base_ref" "$dir/base" > "$dir/old" || rc=1
    [ "$rc" -ne 0 ] || { LC_ALL=C comm -12 "$dir/found" "$dir/old" > "$dir/kept" && mv "$dir/kept" "$dir/found"; }
  fi
  if [ "$rc" -eq 0 ] && [ -s "$dir/found" ]; then cat "$dir/found"; rc=1; fi
  rm -rf "$dir"
  return "$rc"
}

# --- diff hygiene -------------------------------------------------------------------------------
# Runs for every project. A finding prints only "<check>: <path>:<line>", never the line, so a secret
# is not copied into output. No pattern below matches its own source line.
HYGIENE_DEBUG_RE='console\.(log|debug|trace)\(|^[[:space:]]*debugger[[:space:]]*;?[[:space:]]*$|(^|[^A-Za-z0-9_.])breakpoint\(\)|pdb\.set_trace\(|System\.(out|err)\.print|\.printStackTrace\(\)|^[[:space:]]*set[[:space:]]+-x[[:space:]]*$'
HYGIENE_DISABLED_TEST_RE='(^|[^A-Za-z0-9_.])(it|describe|test|context)\.(skip|only)\(|(^|[^A-Za-z0-9_.])(xit|xdescribe|xtest|fit|fdescribe)\(|@pytest\.mark\.skip([^A-Za-z0-9_]|$)|@unittest\.skip([^A-Za-z0-9_]|$)|@(Disabled|Ignore|IgnoreRest)([^A-Za-z0-9_]|$)'
HYGIENE_CODE_COMMENT_RE='^[[:space:]]*(#|//)[[:space:]]*([A-Za-z_$][A-Za-z0-9_.$]*[[:space:]]*(=[^=]|\(.*\)[[:space:]]*;?[[:space:]]*$)|(return|import|def|function|const|let|var|local|echo)[[:space:]].*[;:{)]$|[{}][[:space:]]*;?$)'
HYGIENE_TASK_MARKER_RE='(^|[^A-Za-z0-9_])(TO[D]O|FIX[M]E)([^A-Za-z0-9_]|$)'

# Usage: hygiene_join <check> <locfile>  - stdin "N:text" from grep -n becomes "check TAB path:line TAB text".
hygiene_join() {
  awk -v check="$1" 'FILENAME == ARGV[1] { loc[FNR] = $0; next }
    { i = index($0, ":"); printf "%s\t%s\t%s\n", check, loc[substr($0, 1, i - 1) + 0], substr($0, i + 1) }' "$2" -
}

# Keeps a record only when an adjacent added line of the same file is a record too: one commented-out
# line is usually prose, a block of them is code.
hygiene_blocks_only() {
  awk -F'\t' '{ rec[NR] = $0; has[$2] = 1; p = $2; sub(/:[0-9]+$/, "", p); P[NR] = p; L[NR] = substr($2, length(p) + 2) + 0 }
    END { for (i = 1; i <= NR; i++) if (((P[i] ":" (L[i] - 1)) in has) || ((P[i] ":" (L[i] + 1)) in has)) print rec[i] }'
}

# Usage: hygiene_findings_since <ref> <dir>  - "check TAB path:line TAB text" records on stdout. The text
# is there only for the base-ref comparison and the waiver match; it is never shown.
hygiene_findings_since() {
  local dir="$2"
  added_lines_since "$1" "$dir/loc" > "$dir/text" || return 1
  { pipeline_secret_lines "$dir/text" | hygiene_join secret "$dir/loc"
    LC_ALL=C grep -anE -e "$HYGIENE_DEBUG_RE" "$dir/text" | hygiene_join debug-output "$dir/loc"
    LC_ALL=C grep -anE -e "$HYGIENE_DISABLED_TEST_RE" "$dir/text" | hygiene_join disabled-test "$dir/loc"
    LC_ALL=C grep -anE -e "$HYGIENE_CODE_COMMENT_RE" "$dir/text" | hygiene_join commented-out-code "$dir/loc" | hygiene_blocks_only
    LC_ALL=C grep -anE -e "$HYGIENE_TASK_MARKER_RE" "$dir/text" | hygiene_join task-marker "$dir/loc"
  }
  return 0
}

# Usage: hygiene_intersect <base records> <records>  - the records whose (check, text) is also in the base scan.
hygiene_intersect() {
  awk -F'\t' 'function key(r) { return $1 SUBSEP substr(r, length($1) + length($2) + 3) }
    FILENAME == ARGV[1] { seen[key($0)] = 1; next }
    (key($0) in seen)' "$1" "$2"
}

# Waivers: lines "- <path> :: <text the line contains> :: <reason>" in the ticket's hygiene-waivers.md.
# Reads findings on stdin, prints the unwaived ones, writes the report note to $HYG_NOTE and exits 1 on
# any unwaived finding or malformed waiver line (fail closed).
hygiene_apply_waivers() {
  awk -F'\t' '
    BEGIN {
      wfile = ENVIRON["HYG_WAIVERS"]; notefile = ENVIRON["HYG_NOTE"]; bad = 0; nw = 0; lineno = 0
      while ((getline line < wfile) > 0) {
        lineno++
        if (substr(line, 1, 2) != "- ") continue
        s = substr(line, 3); i = index(s, " :: ")
        rest = substr(s, i + 4); j = index(rest, " :: ")
        if (i == 0 || j == 0) { wpath = ""; wtext = ""; wreason = "" }
        else { wpath = substr(s, 1, i - 1); wtext = substr(rest, 1, j - 1); wreason = substr(rest, j + 4) }
        if (wpath == "" || wtext == "" || wreason == "") {
          printf "   malformed waiver at %s:%d\n", wfile, lineno
          if (!bad) firstbad = lineno
          bad = 1; continue
        }
        nw++; Wp[nw] = wpath; Wt[nw] = wtext; Wr[nw] = wreason
      }
      close(wfile)
    }
    {
      text = substr($0, length($1) + length($2) + 3); waived = ""
      p = $2; sub(/:[0-9]+$/, "", p)
      for (k = 1; k <= nw; k++) if (Wp[k] == p && index(text, Wt[k]) > 0) { waived = Wr[k]; break }
      if (waived != "") { if (!(waived in seenr)) { seenr[waived] = 1; reasons = reasons (reasons == "" ? "" : "; ") waived } next }
      printf "   %s: %s\n", $1, $2
      count++
      if (!($1 in seenc)) { seenc[$1] = 1; checks = checks (checks == "" ? "" : ", ") $1 }
    }
    END {
      if (bad) note = "malformed waiver at line " firstbad
      else if (count > 0) note = count " finding(s): " checks
      else if (reasons != "") note = "waived: " reasons
      print note > notefile
      exit (bad || count > 0) ? 1 : 0
    }'
}

diff_hygiene() {
  local dir base_ref waivers rc
  dir=$(mktemp -d 2>/dev/null) || { echo "   could not scan the diff"; return 1; }
  waivers="${TICKET_DIR:+$TICKET_DIR/hygiene-waivers.md}"
  mkdir "$dir/now" "$dir/base"
  base_ref=$(added_base_ref)
  if ! hygiene_findings_since "$BASE" "$dir/now" > "$dir/findings"; then
    STEP_NOTE="could not read an untracked file"; rm -rf "$dir"; return 1
  fi
  if [ -n "$base_ref" ]; then
    if ! hygiene_findings_since "$base_ref" "$dir/base" > "$dir/base.records"; then
      STEP_NOTE="could not read an untracked file"; rm -rf "$dir"; return 1
    fi
    hygiene_intersect "$dir/base.records" "$dir/findings" > "$dir/kept" && mv "$dir/kept" "$dir/findings"
  fi
  HYG_WAIVERS="${waivers:-/dev/null}" HYG_NOTE="$dir/note" hygiene_apply_waivers < "$dir/findings"
  rc=$?
  STEP_NOTE=$(cat "$dir/note" 2>/dev/null)
  if [ "$rc" -ne 0 ] && [ -n "$waivers" ]; then
    echo "   An intended finding is waived in $waivers, one line each:"
    echo "   - <path> :: <text the line contains> :: <reason>"
  fi
  rm -rf "$dir"
  return "$rc"
}

# --- the verify report --------------------------------------------------------------------------
# One short table the user can paste into the PR. The handoff gate reads only Result: and Tree:.
write_verify_report() {
  local report result commit
  report="$TICKET_DIR/verify-report.md"
  result=PASSED
  [ -n "$FAILED" ] && result="FAILED - not for the PR, fix and run again"
  commit=$(git rev-parse --short HEAD 2>/dev/null || echo none)
  [ -n "$(git status --porcelain 2>/dev/null)" ] && commit="$commit plus uncommitted changes"
  if mkdir -p "$TICKET_DIR" && {
    printf '## Verification\n\nResult: %s\nCommit: %s\nTree: %s\nDate: %s\n\n' "$result" "$commit" "$TREE_AT_START" "$(date -u '+%Y-%m-%d %H:%M UTC')"
    printf '| Check | Result | Note |\n|---|---|---|\n%s' "$REPORT_ROWS"
  } > "$report" 2>/dev/null; then
    echo "Report: $report"
  else
    echo "(report not written: $report)"
  fi
}

# --- the project's checks -----------------------------------------------------------------------
CONF="$PL_DATA/verify.conf.sh"
# Its exit status says nothing: the last line is often a path test that did not match.
if [ ! -f "$CONF" ] || ! bash -n "$CONF"; then
  echo "VERIFY FAILED: $CONF is missing or does not load. /pipelings:setup writes it."
  exit 1
fi
# shellcheck source=/dev/null
source "$CONF"

echo
echo "Ran:$RAN"
if [ -z "$RAN" ]; then
  echo "VERIFY FAILED: no check ran for this diff. $CONF must have a check for every path the diff touches."
  FAILED=" none-ran"
  report_row none-ran FAILED "no check covers the changed files"
fi
# The built-in checks run last, so that they never count as a check that covers the diff.
if [ -n "$FORBID_TEXT_RE" ]; then step no-forbidden-text no_forbidden_text_in_added_lines
else report_row no-forbidden-text SKIPPED "no forbidden pattern is configured"; fi
step diff-hygiene diff_hygiene
[ "$IS_BASELINE" -eq 1 ] || [ -z "$TICKET_DIR" ] || write_verify_report
if [ -n "$FAILED" ]; then
  echo "VERIFY FAILED:$FAILED"
  exit 1
fi
echo "VERIFY PASSED"

[ "$IS_BASELINE" -eq 1 ] && exit 0
[ ! -f "$STATE_FILE" ] && exit 0
pipeline_state_lock "$STATE_FILE" || { echo "(not recorded: the pipeline state is locked by another writer)"; exit 0; }
trap 'pipeline_state_unlock "$STATE_FILE"' EXIT
python3 -I - "$STATE_FILE" <<'PYEOF'
import json, os, sys, time
f = sys.argv[1]
d = json.load(open(f))
if d.get('phase') != 'verify':
    print('(not recorded: current phase is %s, not verify)' % d.get('phase'))
    sys.exit(0)
d.setdefault('artifacts', {})['verify_ts'] = time.time()
d['artifacts'].pop('verify_waiver', None)   # a real pass replaces an earlier waiver
with open(f + '.tmp', 'w') as out:
    json.dump(d, out, indent=2)
os.replace(f + '.tmp', f)
print('(recorded in pipeline state)')
PYEOF
