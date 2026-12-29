---
description: Set up Pipelings for this repository
---

Set up Pipelings for the current repository. In the files you read from the plugin, `<plugin>` means
`${CLAUDE_PLUGIN_ROOT}`, and `<data>` is the folder that the first step prints.

1. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/setup.sh" start`.
   - It fails: show the user what it said. If the data folder belongs to a path that no longer exists,
     ask which is true. The same repository, moved: write the new path into the `repo` file of that
     folder and run `start` again. A different repository: run `setup.sh start --new`, which leaves the
     old data where it is.
   - The folder it prints already holds `project.conf`: this repository is set up. Tell the user where
     the folder is, change nothing and stop.
2. Read `${CLAUDE_PLUGIN_ROOT}/docs/setup.md` and study the repository as it says.
3. Ask the user, one short question each, and wait for every answer. An empty answer leaves a setting
   off.
   - What should the team call you? (`USER_NAME`)
   - Which language should the chat be in? (`CHAT_LANGUAGE`, empty: the language you write in)
   - Is there text that added lines, commits and PR texts must never contain? For example, a ban on
     Cyrillic is `[\u0400-\u04ff]`. (`FORBID_TEXT_RE`, a Python regular expression)
   - Should commit, PR and handoff texts with AI attribution be refused? (`REFUSE_AI_ATTRIBUTION`, `1`
     or `0`)
   - Should long dashes, curly quotes and emoji be refused in commit and PR texts? (`PLAIN_PUNCTUATION`,
     `1` or `0`)
4. Fill the three files in the data folder, then run
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/setup.sh" finish`. Fix each problem it lists and run it again.
   This turns the hooks on.
5. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/verify.sh" --baseline` and report failures as they are.
6. Read `${CLAUDE_PLUGIN_ROOT}/rules/pipeline.md`; it says how to run a task from now on.
