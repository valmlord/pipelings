# Studying a repository at setup (main session)

The goal is to turn an unknown repository into the three files of `<data>` that every later run depends
on. Change **no file in the repository**. Do not install, build, migrate or publish anything, and do not
read `.env` files (`.env.example` and the like are fine).

## What to find out
Facts only, each with a path or a command that shows it.

1. What the product does, its deployable parts and their folders, how they talk to each other.
2. Languages, runtimes, frameworks and versions, from the manifests and lockfiles.
3. Layout and layering: where a new endpoint, component or job goes.
4. Checks: every CI workflow and what it runs, in order (`.github/workflows`, `.gitlab-ci.yml`,
   Makefile, package scripts, pre-commit hooks), and what has no check at all.
5. Tests: the framework, where they live, how to run one file and the whole suite, what they need.
6. Data: the database, where the schema lives, how migrations run.
7. Contracts with the outside: APIs, webhooks, queues, scheduled jobs. Where each shape is defined.
8. Environment variables the code reads (names only).
9. Git conventions: base branch, branch names, commit style (`git log`), PR templates, a ticket id format.
10. Commands an assistant must never run: migrations, seeds, resets, deploys, publishing.
11. Traps: generated or vendored folders, legacy areas, anything the README warns about.
12. The repository's own assistant instructions (`CLAUDE.md`, `AGENTS.md`, `.claude/`). Follow them.

## What to write
| File | Content |
|---|---|
| `<data>/docs/project.md` | every placeholder replaced by a fact from the list above; what the repository cannot answer stays as a question for the user, never a guess |
| `<data>/verify.conf.sh` | one `step` per check that CI runs, selected by the changed paths |
| `<data>/project.conf.new` | the answers of the user and the settings below |

`project.conf.new`: confirm `REMOTE` and `BASE_BRANCH` against what `setup.sh start` printed. Set
`TICKET_RE` if branch names carry a ticket id. Propose `TITLE_RE` from `git log` and leave it empty when
the history follows no format. Set `GUARD_DENY_RE` to cover the commands of item 10.

Set `TEST_COMMAND` from item 5. When there is no test suite, leave it empty and tell the user that every
bug and every feature will ask them once to go on without a failing test. When the default of
`TEST_PATH_RE` in `<plugin>/lib/pipeline-root.sh` misses the repository's test files, set it.

A placeholder left in any of the three files makes `setup.sh finish` fail, so replace each one, with
"none" or an empty value when there is nothing to say.

## verify.conf.sh
The file is bash, sourced from the top of the checkout. It can use `step <name> <command...>`,
`has_change <regex>`, `existing_changed <regex>`, `need_dir <dir> <hint>`, `$IS_BASELINE`, `$BASE`,
`$CHANGED` and `$REPO_DIR`. For example, a Node backend with a front end in `web/`:

```bash
BACKEND_RE='^(src|test)/|^package(-lock)?\.json$'
backend_unit() { need_dir node_modules "npm ci" || return 1; npm test --silent; }
web_lint()     { need_dir web/node_modules "npm --prefix web ci" || return 1; npm --prefix web run lint; }
if [ "$IS_BASELINE" -eq 1 ] || has_change "$BACKEND_RE"; then step backend-unit backend_unit; fi
has_change '^web/' && step web-lint web_lint
```

- Mirror CI: the same commands in the same order. A missing dependency fails through `need_dir`, never
  a silent skip.
- A change that no check covers fails verify, so cover every top-level folder, documentation included.
  A repository with no checks gets the cheapest real ones (a syntax or build check), and you tell the
  user.
- A check writes nothing outside `.gitignore`, or the verify report is out of date at once.

## After finish
Run `bash <plugin>/scripts/verify.sh --baseline` once. A red that is the repository's own state is
reported as it is; do not fix repository code.

Then tell the user, in a few lines: what the project is, how it is checked, the baseline result and the
open questions. If `git status` shows personal files that the repository does not ignore (such as
`.claude/settings.local.json` or `CLAUDE.local.md`), advise adding them to `.git/info/exclude`: untracked
files count as part of the change.
