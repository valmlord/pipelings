#!/usr/bin/env python3
"""Prints `allow` or `ask` for a command that only runs one of the plugin's own scripts, else nothing.

Usage: own-command.py <plugin scripts dir>, the command on stdin.

The whole command has to match a narrow grammar: shell tokenizers disagree with bash, so anything
that is not plainly one script with literal arguments gets the normal permission prompt.
"""
import re
import sys

OWN = ('pipeline-advance', 'verify', 'ticket-base', 'text-check', 'remove', 'red-test')
# The ways past a gate.
ASKING_VERBS = ('waive-verify', 'waive-test', 'abort')

WORD = r'[A-Za-z0-9_./:=,@%+-]+'
# Inside double quotes the only backslash let through is the one of an escaped quote.
ARGUMENT = r'(?:%s|"(?:[^"$`\\!\n]|\\")*"|\'[^\'\n]*\')' % WORD


def decide(command, scripts_dir):
    path = r'%s/(%s)\.sh' % (re.escape(scripts_dir), '|'.join(OWN))
    # Unquoted, a folder with a space in it would be split by the shell into another command.
    forms = ['"%s"' % path] + ([path] if re.fullmatch(WORD, scripts_dir) else [])
    match = re.fullmatch(r'bash (?:%s)((?: +%s)*)' % ('|'.join(forms), ARGUMENT), command.strip())
    if not match:
        return ''
    *names, arguments = match.groups()
    name = next(filter(None, names))
    found = re.findall(ARGUMENT, arguments)
    verb = found[0].strip('"\'') if found else ''
    if name == 'remove' and found:
        return 'ask'
    if name == 'pipeline-advance' and verb in ASKING_VERBS:
        return 'ask'
    return 'allow'


if __name__ == '__main__':
    print(decide(sys.stdin.buffer.read().decode('utf-8', 'surrogateescape'), sys.argv[1]))
