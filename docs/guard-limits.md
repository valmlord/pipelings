# What the guards do not catch

The guards read the text of a command before it runs. They stop ordinary mistakes. They are not a sandbox: a command written to get around them can do so.

- A history write that is not in the plain text of the command: a script the model wrote or a copy of `commit.sh`; text piped, redirected or sent as a heredoc into a shell; `$( )` or backticks inside double quotes; a string given to another program (`ssh`, `python -c`); a git alias; `git` or the verb held in a variable.
- Rare syntax the reader does not follow: a redirect between `git` and its verb, nested backticks, ` #` inside `${ }`, an unquoted `$( )` or backticks between `git` and its verb (`git -C $(pwd) commit`), `$( )` in the body of an unquoted heredoc, quotes nested inside `"$( )"`.
- A `.env` file reached by an `@` mention, by code that opens it, or by a search over its folder.
- `.envrc` and names like `prod.env` are not treated as env files.
- `GUARD_DENY_RE` matches bytes: write non-ASCII words out, not as `.` or `[...]`.
- Another project's data folder, and a plugin reached through a link, get the normal prompt.
- Verify matches checks by path: a name with a double quote, a backslash or a control character matches none.
- On a disk that ignores letter case, a path typed in other case is not recognised by the edit and data-folder rules.
- A session started in a repository without setup can run `cd /path/to/set-up-repo && git commit`: the repository the session is in decides.
- A syntax error in `project.conf` turns `GUARD_DENY_RE` off until it is fixed. The session is told when it starts, and the pipeline's scripts stop and name the error.

- The edit rules cover Claude's edit tools, not a file written by a shell command. The judges see such a file in the diff.
- A recorded failing test shows that it fails on the old code, not why. The behaviour judge reads the reason.
- "FAIL wins" holds per judge agent. A second agent of the same judge in one round replaces the vote; only the rules forbid that.

Also: the checks in `verify.conf.sh` and `TEST_COMMAND` run without asking, and they can run code that was just edited.
