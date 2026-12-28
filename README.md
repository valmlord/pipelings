# Pipelings

A small team that keeps your AI coder honest. The idea is to turn one coding agent into a pipeline: someone plans, someone builds, someone tests, and strict judges decide if the work ships. It installs into Claude Code as a plugin.

The landing page's address is <https://pipelings.korshukovstepan.dev>.

## Status

Early days. Version 0.1.0 of the plugin handles one kind of task, a small fix:

1. A coder (backend, front end or both) makes the change.
2. Two judges, one for behaviour and one for security, both have to pass it. A "no" sends the work back to the coder with the reason.
3. The project's own checks run.
4. A committer writes a commit script, and you get the PR text. You run the script and push. The team never does.

Not there yet: the bug and feature flows, and the architect and tester roles. They come next. The cabinet does not exist yet either.

## Installing the plugin

You need macOS or Linux, Claude Code, bash 3.2 or newer, git 2.31 or newer and Python 3.9 or newer. The repository you set up needs at least one commit and an ordinary `.git` folder. CI tests the plugin with Claude Code 2.1.358.

In a Claude Code session:

```
/plugin marketplace add valmlord/pipelings
/plugin install pipelings@pipelings
```

Run `/reload-plugins` if Claude Code asks. Then, once in each repository:

```
/pipelings:setup
```

Setup studies the repository, asks a few short questions and writes its files to `~/.pipelings/<project>`. It changes nothing in the repository. A repository where setup was not run is not affected.

Then ask for a small fix in your own words.

## Settings

Everything about a project is in `~/.pipelings/<project>`: settings, your checks, notes about the project, lessons, plans and state. The settings are in `project.conf`; the checks are in `verify.conf.sh`. Both are run as code.

| Setting | Meaning | When empty or `0` |
| --- | --- | --- |
| `USER_NAME` | what the team calls you | "the user" |
| `CHAT_LANGUAGE` | language of the chat | the language you write in |
| `FORBID_TEXT_RE` | Python regex no added line, commit or PR text may match | off |
| `REFUSE_AI_ATTRIBUTION` | `1` refuses commit, PR and handoff texts with AI attribution | off |
| `PLAIN_PUNCTUATION` | `1` refuses long dashes, curly quotes, emoji and the like | off |
| `REMOTE`, `BASE_BRANCH` | base of branches and PRs | detected |
| `TICKET_RE` | ticket id in branch names | the branch name is used |
| `TITLE_RE` | format of commit subjects and PR titles | not checked |
| `GUARD_DENY_RE` | commands only you run | nothing extra |

## Updating and removing

```sh
claude plugin marketplace update pipelings
claude plugin update pipelings@pipelings
```

Start a new session after an update. Project data stays as it is.

To delete a project's data, run `/pipelings:remove` in that repository. It shows what will go and asks first. `claude plugin uninstall pipelings@pipelings` removes the plugin and leaves `~/.pipelings` in place.

If you move a repository, setup tells you how to reconnect its data. If you also renamed its folder, or its data folder ends in a hash, first rename the data folder to match and put the new path into its `repo` file.

## What the guards do not catch

The guards read the text of a command before it runs. They stop ordinary mistakes. They are not a sandbox: a command written to get around them can do so.

- A history write that is not in the plain text of the command: a script the model wrote or a copy of `commit.sh`; text piped, redirected or sent as a heredoc into a shell; `$( )` or backticks inside double quotes; a string given to another program (`ssh`, `python -c`); a git alias; `git` or the verb held in a variable.
- Rare syntax the reader does not follow: a redirect between `git` and its verb, nested backticks, ` #` inside `${ }`, an unquoted `$( )` or backticks between `git` and its verb (`git -C $(pwd) commit`), `$( )` in the body of an unquoted heredoc, quotes nested inside `"$( )"`.
- A `.env` file reached by an `@` mention, by code that opens it, or by a search over its folder.
- A session started in a repository without setup can run `cd /path/to/set-up-repo && git commit`: the repository the session is in decides.
- A syntax error in `project.conf` turns `GUARD_DENY_RE` off until it is fixed. Every script names the error.

Also: the checks in `verify.conf.sh` run without asking, and they can run code that was just edited.

## What is in this repository

- `plugin/` and `.claude-plugin/`: the plugin and the marketplace entry.
- `tests/`: the plugin's tests.
- `web/`: the landing page, a single static page built with React, TypeScript, Vite, Tailwind CSS and shadcn/ui. It explains the five steps (Plan, Build, Test, Review, Ship) and the team sizes. The install commands and cabinet buttons on it are marked "Coming soon".
- `deploy/`: the container that serves the page, and the scripts that ship it.
- `.github/workflows/`: `web.yml` lints, type checks and builds `web/`; `plugin.yml` tests the plugin on Linux and macOS. Both run on pull requests and pushes to `main`.

## Checking the plugin

The first script needs no Claude Code. The second needs the `claude` command and no account.

```sh
bash tests/plugin.test.sh
bash tests/plugin-install.test.sh
```

## Running the page

You need the Node version in [`web/.nvmrc`](web/.nvmrc) (24) and npm.

```sh
cd web
npm ci
npm run dev
```

Vite prints the local address.

## Checking a change to the page

Run these in `web/`, the same steps CI runs after `npm ci`:

```sh
npm run lint
npm run typecheck
npm run build
```

To look at the production build, run `npm run preview` after `npm run build`.

The page has no automated tests, so check visual changes in the browser, including at phone width and with reduced motion turned on.

The script that accepts uploads on the server has a spec. It needs Docker:

```sh
bash deploy/receive-release.test.sh
```

## Deploying

For the maintainer. You need an SSH host alias `pipelings-release` in `~/.ssh/config`, a clean git tree and the Node version above.

Build the current commit and publish it:

```sh
deploy/deploy.sh
```

Return to an earlier release:

```sh
deploy/deploy.sh activate <id>
```

A release id is printed on every publish. The server keeps the active release and a few of the newest others.

## License

MIT, see [`LICENSE`](LICENSE).
