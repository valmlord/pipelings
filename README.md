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

Then ask for a small fix in your own words.

The guards that stop history writes and `.env` reads are not a sandbox: see [what they do not catch](docs/guard-limits.md).

## Documentation

- [Settings](docs/settings.md)
- [Updating, removing and moving a repository](docs/updating-and-removing.md)
- [What the guards do not catch](docs/guard-limits.md)
- [Development: checking the plugin, the landing page, deploying](docs/development.md)

## In this repository

- `plugin/` and `.claude-plugin/`: the plugin and the marketplace entry.
- `tests/`: the plugin's tests.
- `web/`: the landing page.
- `deploy/`: serving and shipping the page.
- `.github/workflows/`: CI.

## License

MIT, see [`LICENSE`](LICENSE).
