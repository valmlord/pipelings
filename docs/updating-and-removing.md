# Updating, removing and moving a repository

## Updating

```sh
claude plugin marketplace update pipelings
claude plugin update pipelings@pipelings
```

Start a new session after an update. Project data stays as it is.

Bug and feature tasks need `TEST_COMMAND`, new in 0.2.0. Claude proposes it the first time. A project without tests is asked once per bug or feature instead.

## Removing

To delete a project's data, run `/pipelings:remove` in that repository. It shows what will go and asks first. `claude plugin uninstall pipelings@pipelings` removes the plugin and leaves `~/.pipelings` in place.

## Moving a repository

If you move a repository, setup tells you how to reconnect its data. If you also renamed its folder, or its data folder ends in a hash, first rename the data folder to match the repository's folder name and put the new path into its `repo` file.
