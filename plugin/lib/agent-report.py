#!/usr/bin/env python3
"""Takes what a role reported out of a SubagentStop hook input, given on stdin.

Usage: agent-report.py <verdict|plan> <out file>

verdict: writes the report to the file and prints PASS or FAIL; prints nothing without a verdict line.
plan: writes the plan in the report to the file and prints DONE; prints nothing without a finished plan.
"""
import json
import re
import sys
import time

TITLE = re.compile(r'# Plan\b')
STATUS_LINE = re.compile(r'\s*\**STATUS:\**\s*\**\[?(\w+)\]?\**\s*')


def read_verdict(text):
    lines = [line for line in text.split('\n') if line.strip()]
    match = re.fullmatch(r'VERDICT: (PASS|FAIL)', lines[-1].strip().strip('*').strip()) if lines else None
    return match.group(1) if match else ''


def read_plan(text):
    """From the title up to the last status line, which would count as content of an empty last section.
    Empty unless that line says DONE."""
    lines = text.split('\n')
    start = next((index for index, line in enumerate(lines) if TITLE.match(line)), len(lines))
    statuses = [(index, match.group(1)) for index, match in enumerate(map(STATUS_LINE.fullmatch, lines)) if match]
    end, status = statuses[-1] if statuses else (0, '')
    plan = lines[start:end] if status == 'DONE' else []
    while plan and not plan[-1].strip():
        plan.pop()
    return '\n'.join(plan) + '\n' if plan else ''


def assistant_parts(path):
    with open(path, encoding='utf-8') as handle:
        for line in handle:
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if record.get('type') == 'assistant':
                yield from record.get('message', {}).get('content') or []


def handback_message(part):
    if not isinstance(part, dict) or part.get('type') != 'tool_use':
        return ''
    message = (part.get('input') or {}).get('message')
    return message if isinstance(message, str) and message.strip() else ''


# Some harness versions deliver the report through a hand-back tool call, so the final assistant
# message carries no text: the last `message` of a tool call in the agent's own transcript.
def last_handback(path):
    try:
        messages = [handback_message(part) for part in assistant_parts(path)]
    except OSError:
        return ''
    return next((message for message in reversed(messages) if message), '')


def find_report(data, read):
    """The report and what read() finds in it, from the final message, else from the hand-back."""
    report = data.get('last_assistant_message') or ''
    result = read(report)
    transcript = data.get('agent_transcript_path') or ''
    if not result and transcript:
        # SubagentStop can fire before the hand-back record reaches the transcript.
        for _ in range(20):
            report = last_handback(transcript)
            result = read(report)
            if result:
                break
            time.sleep(0.5)
    return report, result


def main(mode, out):
    data = json.loads(sys.stdin.buffer.read())
    if mode == 'plan':
        _, content = find_report(data, read_plan)
        found = 'DONE' if content else ''
    else:
        content, found = find_report(data, read_verdict)
    with open(out, 'w', encoding='utf-8', errors='replace') as handle:
        handle.write(content)
    print(found)


if __name__ == '__main__':
    main(*sys.argv[1:])
