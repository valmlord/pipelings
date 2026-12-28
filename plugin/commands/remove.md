---
description: Delete the data Pipelings keeps for this repository
---

Delete what Pipelings keeps for the current repository: its settings, lessons, plans and state. The
repository itself is not touched.

1. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/remove.sh"`. It deletes nothing and prints the data folder
   and what is in it. If there is nothing to remove, or it fails, tell the user what it said and stop.
2. Show the user that summary, point out any unfinished pipeline, and ask in chat whether to delete the
   folder. It cannot be undone.
3. Only after a clear yes, run
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/remove.sh" --confirm <folder name>`, where the folder name is the
   last part of the path printed in step 1.
4. The plugin itself stays installed. `claude plugin uninstall pipelings@pipelings` removes it.
