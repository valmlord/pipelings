# Pipelings

A small team that keeps your AI coder honest. The idea is to turn one coding agent into a pipeline: someone plans, someone builds, someone tests, and strict judges decide if the work ships. It installs into Claude Code as a plugin.

The landing page's address is <https://pipelings.korshukovstepan.dev>.

## Status

Early days. Version 0.2.0 takes three kinds of task:

- A small fix: a coder makes the change.
- A bug: a tester first writes a test that fails, then a coder fixes the cause.
- A feature: an architect writes a plan and the judges check it. Only then come the tests and the code.

When a project has no tests, a bug or a feature asks you once to go on without a failing test.

After the code every task goes the same way. Two judges, one for behaviour and one for security, both have to pass it; a "no" sends it back with the reason. The project's own checks run. A committer writes a commit script, and you get the PR text. You run the script and push. The team never does.

The cabinet does not exist yet.

## Install and start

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

Then describe a task in your own words.

The guards that stop history writes and `.env` reads are not a sandbox: see [what they do not catch](docs/guard-limits.md).

## Documentation

- [Settings](docs/settings.md)
- [Updating, removing and moving a repository](docs/updating-and-removing.md)
- [What the guards do not catch](docs/guard-limits.md)
- [The API: running it, settings, sign-in with GitHub](docs/api.md)
- [Development: checking the plugin, the landing page, deploying](docs/development.md)

## In this repository

- `plugin/` and `.claude-plugin/`: the plugin and the marketplace entry.
- `tests/`: the plugin's tests.
- `api/` and `compose.yaml`: the API.
- `web/`: the landing page.
- `deploy/`: serving and shipping the page.
- `.github/workflows/`: CI.

## License

MIT, see [`LICENSE`](LICENSE).
