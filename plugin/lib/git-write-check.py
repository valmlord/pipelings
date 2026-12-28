#!/usr/bin/env python3
"""Exit 10 when a shell command neither writes git history nor runs a commit script; block on any other status.

A crash ends with 1, so "clean" needs a status of its own.

Usage: git-write-check.py <plugin scripts dir>, the command on stdin.

One left-to-right reader yields the words of each command. Two readers (a cleaning pass, then shlex)
disagree about quotes and escapes, and text that one of them misreads hides a command from the other.
A command that cannot be read counts as a write, so a doubt still blocks.
"""
import os
import re
import sys

VERBS = frozenset(('commit', 'push', 'merge', 'rebase', 'tag', 'cherry-pick'))
VALUE_OPTIONS = frozenset(('-C', '-c', '--git-dir', '--work-tree', '--namespace'))
SHELLS = frozenset(('bash', 'sh', 'zsh'))
SHELL_COMMAND_OPTION = re.compile(r'-[A-Za-z]*c[A-Za-z]*')
SCRIPT_NAME = 'commit.sh'
# Listing what may name the script, not what runs it, covers `then`, `timeout`, `source` and `bash <`.
READERS = frozenset(('cat', 'ls', 'head', 'tail', 'wc', 'grep', 'diff', 'cmp', 'chmod', 'rm', 'test', '[', '[[',
                     'stat', 'echo', 'printf', 'git'))
MAX_DEPTH = 3
CLEAN = 10

OPERATORS = '\n;&|()`'
REDIRECT = re.compile(r'<<<|>&|<&|&>|<|>')
HEREDOC = re.compile(r'''<<(-?)[ \t]*((?:'[^']*'|"[^"]*"|\\.|[^\s;&|()<>'"\\`])+)''')


class Unreadable(ValueError):
    pass


def quoted(text, start, quote):
    """Reads a double-quoted or $'...' string; returns its content and the position after it."""
    content, position = '', start
    while position < len(text):
        char = text[position]
        if char == quote:
            return content, position + 1
        if char == '\\':
            escaped = text[position + 1:position + 2]
            if quote == "'" or escaped in ('"', '\\', '$', '`'):
                content += escaped
                position += 2
                continue
            if escaped == '\n':
                position += 2
                continue
        content += char
        position += 1
    raise Unreadable


def skip_bodies(text, position, heredocs):
    """Returns the position after the heredoc bodies; a body without its closing line is not skipped."""
    for strips_tabs, delimiter in heredocs:
        start = position
        while start < len(text):
            end = text.find('\n', start)
            end = len(text) if end < 0 else end
            line = text[start:end]
            if (line.lstrip('\t') if strips_tabs else line) == delimiter:
                position = end + 1
                break
            start = end + 1
    return position


def end_command(commands, words):
    """Closes the current command and returns the word list of the next one."""
    if words:
        commands.append(words)
    return []


def read_commands(text):
    """Returns the words of each command, quotes and escapes resolved, comments and heredocs dropped."""
    commands, words, heredocs = [], [], []
    word = None
    in_backticks = False
    position = 0
    while position < len(text):
        char = text[position]
        heredoc = None if text.startswith('<<<', position) else HEREDOC.match(text, position)
        redirect = REDIRECT.match(text, position)
        if char == '\\':
            if text[position + 1:position + 2] != '\n':
                word = (word or '') + text[position + 1:position + 2]
            position += 2
        elif char == "'":
            end = text.find("'", position + 1)
            if end < 0:
                raise Unreadable
            word = (word or '') + text[position + 1:end]
            position = end + 1
        elif char == '"':
            content, position = quoted(text, position + 1, '"')
            word = (word or '') + content
        elif text.startswith("$'", position):
            content, position = quoted(text, position + 2, "'")
            word = (word or '') + content
        elif char == '#' and word is None:
            while position < len(text) and text[position] != '\n' and not (in_backticks and text[position] == '`'):
                position += 1
        elif char in ' \t' or heredoc or redirect or char in OPERATORS:
            if word is not None:
                words.append(word)
                word = None
            if heredoc:
                heredocs.append((bool(heredoc.group(1)), re.sub(r'[\'"\\]', '', heredoc.group(2))))
                position = heredoc.end()
            elif redirect:
                position = redirect.end()
            elif char == '`':
                words = end_command(commands, words)
                in_backticks = not in_backticks
                position += 1
            elif char == '\n':
                words = end_command(commands, words)
                position = skip_bodies(text, position + 1, heredocs)
                heredocs = []
            elif char in OPERATORS:
                words = end_command(commands, words)
                position += 1
            else:
                position += 1
        else:
            word = (word or '') + char
            position += 1
    if word is not None:
        words.append(word)
    end_command(commands, words)
    return commands


def writes_history(words):
    """True when `git <a writing verb>` stands anywhere in the command."""
    for start, word in enumerate(words):
        if os.path.basename(word) != 'git':
            continue
        position = start + 1
        while position < len(words) and words[position].startswith('-'):
            position += 2 if words[position] in VALUE_OPTIONS else 1
        verb = words[position] if position < len(words) else ''
        if verb in VERBS or (verb == 'reset' and '--hard' in words[position + 1:]):
            return True
    return False


def runs_commit_script(words, scripts_dir):
    if not any(os.path.basename(word) == SCRIPT_NAME for word in words) or words[0] in READERS:
        return False
    # The plugin's own scripts take the commit script as data.
    return not (words[0] == 'bash' and len(words) > 1 and os.path.dirname(words[1]) == scripts_dir)


def nested_commands(words):
    """The strings a shell or eval in this command would run."""
    for start, word in enumerate(words):
        name = os.path.basename(word)
        if name == 'eval':
            return [' '.join(words[start + 1:])]
        if name not in SHELLS:
            continue
        options = range(start + 1, len(words))
        position = next((index for index in options if SHELL_COMMAND_OPTION.fullmatch(words[index])), None)
        if position is not None:
            return words[position + 1:]
    return []


def is_forbidden(command, scripts_dir, depth=0):
    if depth > MAX_DEPTH:
        return True
    return any(writes_history(words) or runs_commit_script(words, scripts_dir)
               or any(is_forbidden(nested, scripts_dir, depth + 1) for nested in nested_commands(words))
               for words in read_commands(command))


if __name__ == '__main__':
    try:
        found = is_forbidden(sys.stdin.buffer.read().decode('utf-8', 'surrogateescape'), sys.argv[1])
    except Unreadable:
        found = True
    sys.exit(0 if found else CLEAN)
