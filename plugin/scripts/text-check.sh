#!/bin/bash
# Checks a text before it is published under the user's name. Read-only.
# Also checks that the architect's plan is complete.
# Usage: text-check.sh <pr|commit|handoff|plan|added> <file>
#   pr        line 1 is the title, line 2 is blank, the body starts at line 3
#   commit    a commit script: only the messages between <<'MSG' and MSG are read
#   handoff   attribution only
#   plan      every section of templates/plan.md is filled; a plan is never published, so no text rule
#   added     prints the lines of the file that match FORBID_TEXT_RE and exits 0
# Which rules apply is set in project.conf. Findings go to stderr as <file>:<line>: <problem>.
# Exit 0: clean. Exit 1: findings, or the text could not be checked. Exit 2: wrong usage.

set -euo pipefail
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd -P)/pipeline-root.sh"
usage() { echo "usage: text-check.sh <pr|commit|handoff|plan|added> <file>" >&2; exit 2; }
[ $# -eq 2 ] || usage
case "$1" in pr|commit|handoff|plan|added) ;; *) usage ;; esac
pipeline_load "${PIPELINE_CHECKOUT:-$PWD}" || exit 1
OWN_TEMPLATES=""
[ "$1" != "pr" ] || OWN_TEMPLATES="$(pipeline_pr_templates "$PL_ROOT")"

# -I keeps the repository's own files off the module path.
OWN_TEMPLATES="$OWN_TEMPLATES" TITLE_RE="$TITLE_RE" FORBID_TEXT_RE="$FORBID_TEXT_RE" TICKET_RE="$TICKET_RE" \
  REFUSE_AI_ATTRIBUTION="$REFUSE_AI_ATTRIBUTION" PLAIN_PUNCTUATION="$PLAIN_PUNCTUATION" \
  python3 -I -X utf8 - "$1" "$2" <<'PYEOF'
"""Exit 0: clean. Exit 1: findings on stderr, or the file cannot be used."""
import os
import re
import subprocess
import sys

# Whole words only: "regenerated with" is not an attribution.
ATTRIBUTION = re.compile(r'(?i)\bco-authored-by\b|\bgenerated with\b|\banthropic\b|\U0001F916|\bclaude (code|opus|sonnet|fable|haiku)\b')
PLAIN = re.compile('[\u00a0\u00ab\u00bb\u2010-\u2015\u2018-\u201f\u2022\u2026\u2190-\u21ff'
                   '\u2212\u2600-\u27bf\ufffd\U0001f000-\U0001faff]')
SUBJECT_LIMIT = 72
FENCE = re.compile(r'^\s*(`{3,}|~{3,})(.*)$')
# A comment opener inside a code span is text.
CODE_OR_COMMENT = re.compile(r'(`+)(?:(?!\1).)+\1|<!--')
HEADING = re.compile(r'^ {0,3}(#{1,6})\s+(.*)$')
BLOCK_START = re.compile(r'^\s*([-*+] |\d+\. |#|\||>|<|```|~~~)')
ISSUE_LINK = re.compile(r'(?i)\b(clos(e[sd]?|ing)|fix(e[sd]|ing)?|resolv(e[sd]?|ing)|implement(s|ed|ing)?|refs?)\b:?\s+'
                        r'(([\w.-]+(/[\w.-]+)+)?#\d+|https?://\S+/issues/\d+)')

mode, path = sys.argv[1:]
findings = []


def read_lines(name):
    with open(name, encoding='utf-8-sig', errors='replace') as handle:
        lines = handle.read().split('\n')
    return lines[:-1] if lines[-1] == '' else lines


def strip_comments(line, in_comment):
    """Returns the line without its comments, and whether a comment is still open at its end."""
    kept, position = '', 0
    while position < len(line):
        if in_comment:
            end = line.find('-->', position)
            if end < 0:
                break
            position, in_comment = end + 3, False
            continue
        token = CODE_OR_COMMENT.search(line, position)
        if not token:
            kept += line[position:]
            break
        in_comment = token.group() == '<!--'
        kept += line[position:token.start() if in_comment else token.end()]
        position = token.end()
    return kept, in_comment


def parse(lines):
    """Returns the lines with comments and fenced blocks blanked, and which lines are fenced."""
    shown, fenced = [], []
    fence, in_comment = '', False
    for line in lines:
        mark = None if in_comment else FENCE.match(line)
        if fence:
            if mark and mark.group(1).startswith(fence) and not mark.group(2).strip():
                fence = ''
            shown.append('')
            fenced.append(True)
            continue
        if mark and not (mark.group(1)[0] == '`' and '`' in mark.group(2)):
            fence = mark.group(1)
            shown.append('')
            fenced.append(True)
            continue
        kept, in_comment = strip_comments(line, in_comment)
        shown.append(kept)
        fenced.append(False)
    return shown, fenced


def headings(shown):
    scanned = ((index, HEADING.match(line)) for index, line in enumerate(shown))
    return [(index, len(m.group(1)), re.sub(r'(^|\s)#+\s*$', '', m.group(2)).strip()) for index, m in scanned if m]


def sections_of(template):
    found = [text for _, _, text in headings(parse(read_lines(template))[0])]
    return list(dict.fromkeys(section for section in found if section))


def candidates():
    """The section lists of the repository's own templates, else of the plugin's."""
    own = [os.path.join(os.environ['PL_ROOT'], name) for name in os.environ['OWN_TEMPLATES'].splitlines()]
    found = [sections for sections in map(sections_of, own) if sections]
    if found:
        return found
    default = os.path.join(os.environ['PL_PLUGIN'], 'templates', 'pull_request.md')
    if not os.path.isfile(default) or not sections_of(default):
        findings.append((1, 'no sections found in: %s' % default))
        return []
    return [sections_of(default)]


def matches(heading, section):
    return heading == section or heading.startswith(section + ' - ')


def is_filled(start, level, shown, fenced, raw, found):
    end = next((index for index, depth, _ in found if index > start and depth <= level), len(shown))
    subheadings = {index for index, _, _ in found}
    return any((raw[i] if fenced[i] else shown[i]).strip() and i not in subheadings for i in range(start + 1, end))


def section_problems(sections, shown, fenced, raw, found, offset):
    problems = []
    for section in sections:
        hits = [(index, level) for index, level, text in found if matches(text, section)]
        if not hits:
            problems.append((1, 'missing section: %s' % section))
        elif not any(is_filled(index, level, shown, fenced, raw, found) for index, level in hits):
            problems.append((hits[0][0] + offset, 'empty section: %s' % section))
    return problems


def check_title(number, title):
    pattern = os.environ['TITLE_RE']
    # grep, not re: TITLE_RE is a POSIX ERE, and an invalid one must block.
    if pattern and subprocess.run(['grep', '-qE', '-e', pattern], input=(title + '\n').encode('utf-8')).returncode != 0:
        findings.append((number, 'title does not match TITLE_RE (project.conf)'))


def cut_owned_headings(lines, found, templates):
    """Returns the numbered lines without the section names a template owns: they are not ours to reword."""
    checked = list(lines)
    for index, _, text in found:
        owned = [s for sections in templates for s in sections if matches(text, s)]
        if owned:
            # found indexes the body, which starts one line below the title.
            checked[index + 1] = checked[index + 1].replace(max(owned, key=len), '', 1)
    return list(enumerate(checked, 1))


def check_document(lines):
    """Checks a PR text; returns its lines with the headings a template owns cut out."""
    check_title(1, lines[0])
    if len(lines) > 1 and lines[1].strip():
        findings.append((2, 'line 2 must be blank, the body starts at line 3'))
    raw, offset = lines[1:], 2
    shown, fenced = parse(raw)
    found = headings(shown)
    templates = candidates()
    if templates:
        findings.extend(min((section_problems(s, shown, fenced, raw, found, offset) for s in templates), key=len))

    for index in range(1, len(shown)):
        line, previous = shown[index], shown[index - 1].strip()
        if (line.strip() and not BLOCK_START.match(line) and previous
                and not HEADING.match(shown[index - 1]) and not previous.startswith('<')):
            findings.append((index + offset, 'hard-wrapped line: one paragraph or bullet per line'))

    if not os.environ['TICKET_RE'] and not ISSUE_LINK.search('\n'.join(shown)):
        sys.stderr.write('NOTE: the PR links no issue (Closes #N or Refs #N)\n')

    return cut_owned_headings(lines, found, templates)


def commit_messages(lines):
    """Returns the numbered lines of the script's commit messages and checks every subject."""
    messages, is_inside, is_subject = [], False, False
    for number, line in enumerate(lines, 1):
        if not is_inside:
            is_inside = is_subject = "<<'MSG'" in line
            continue
        if line == 'MSG':
            is_inside = False
            continue
        if is_subject:
            is_subject = False
            check_title(number, line)
            if len(line) > SUBJECT_LIMIT:
                findings.append((number, 'subject is longer than %d characters' % SUBJECT_LIMIT))
        messages.append((number, line))
    if not messages:
        findings.append((1, "no commit message between <<'MSG' and MSG"))
    return messages


def forbidden_pattern():
    """The compiled FORBID_TEXT_RE, or None when no pattern is set."""
    pattern = os.environ['FORBID_TEXT_RE']
    try:
        return re.compile(pattern) if pattern else None
    except re.error as error:
        sys.exit('FORBID_TEXT_RE (project.conf) does not compile: %s' % error)


def plan_problems(lines):
    shown, fenced = parse(lines)
    sections = sections_of(os.path.join(os.environ['PL_PLUGIN'], 'templates', 'plan.md'))
    return section_problems(sections, shown, fenced, lines, headings(shown), 1)


forbidden = None if mode == 'plan' else forbidden_pattern()
if mode == 'added':
    try:
        with open(path, 'rb') as handle:
            added = handle.readlines()
    except OSError as error:
        sys.exit('%s: cannot read: %s' % (path, error.strerror))
    sys.stdout.buffer.writelines(
        line for line in added if forbidden and forbidden.search(line.decode('utf-8', 'replace').rstrip('\n')))
    sys.exit(0)

try:
    text_lines = read_lines(path)
except OSError as error:
    sys.exit('%s: cannot read: %s' % (path, error.strerror))
if not any(line.strip() for line in text_lines):
    sys.exit('%s: the file is empty' % path)

if mode == 'plan':
    findings.extend(plan_problems(text_lines))
    numbered = []
elif mode == 'commit':
    numbered = commit_messages(text_lines)
elif mode == 'pr':
    numbered = check_document(text_lines)
else:
    numbered = list(enumerate(text_lines, 1))

for number, line in numbered:
    if os.environ['REFUSE_AI_ATTRIBUTION'] == '1' and ATTRIBUTION.search(line):
        findings.append((number, 'AI attribution; the commit belongs to the user'))
    if mode == 'handoff':
        continue
    hit = forbidden.search(line) if forbidden else None
    if hit:
        findings.append((number, 'matches FORBID_TEXT_RE (project.conf)'))
    hit = PLAIN.search(line) if os.environ['PLAIN_PUNCTUATION'] == '1' else None
    if hit:
        findings.append((number, 'not plain punctuation (U+%04X)' % ord(hit.group())))

for number, problem in findings:
    sys.stderr.write('%s:%d: %s\n' % (path, number, problem))
sys.exit(1 if findings else 0)
PYEOF
