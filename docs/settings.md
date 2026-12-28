# Settings

Everything about a project is in `~/.pipelings/<project>`: settings, your checks, notes about the project, lessons, plans and state. The settings are in `project.conf`; the checks are in `verify.conf.sh`. Both are run as code.

| Setting | Meaning | When empty or `0` |
| --- | --- | --- |
| `USER_NAME` | what the team calls you | "the user" |
| `CHAT_LANGUAGE` | language of the chat | the language you write in |
| `FORBID_TEXT_RE` | Python regex no added line, commit or PR text may match | off |
| `REFUSE_AI_ATTRIBUTION` | `1` refuses commit, PR and handoff texts with AI attribution | off |
| `PLAIN_PUNCTUATION` | `1` refuses long dashes, curly quotes, emoji and the like in commit and PR texts | off |
| `REMOTE`, `BASE_BRANCH` | base of branches and PRs | detected, but setup itself needs `BASE_BRANCH` filled in |
| `TICKET_RE` | ticket id in branch names | the branch name is used |
| `TITLE_RE` | format of commit subjects and PR titles | not checked |
| `GUARD_DENY_RE` | commands only you run | nothing extra |
| `TEST_COMMAND` | command that runs the one test file given after it | every bug and every feature asks you once to go on without a failing test |
| `TEST_PATH_RE` | paths of test files, a POSIX ERE | a default for common layouts is used |
