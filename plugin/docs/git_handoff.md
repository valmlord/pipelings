# Commits, PR text and handoff (main session at handoff, committer)

A convention of the repository (a contributing guide, a PR template, a commit style visible in
`git log`), as recorded in `<data>/docs/project.md`, wins over the defaults below.

## Who commits
Only the user commits, pushes, merges, rebases, tags and opens the PR. At handoff the committer writes
`<ticket>/commit.sh`; the user runs it and then pushes. Commit dates are never altered. The next
pipeline starts on a clean working tree.

## Branch
Cut from a fresh remote base branch (`PR target` in the context note); the PR targets the same branch.
Name it by the repository's convention, else `<type>/<kebab-slug>`, with the ticket id in it when the
project has one.

## Commit text
- Default format: Conventional Commits, `<type>(<scope>): <imperative summary>`, lower case except
  proper names, at most 72 characters, no full stop. The scope is the product area as `git log` uses it;
  a history without scopes gives the module or folder.
- A body says what changed and why, wrapped at about 72 columns. A trivial commit has none.
- Describe the change, never how it was produced: no roles, judges, phases or paths of the plugin and
  its data.
- When AI attribution is refused: no mention of AI or of a tool that wrote the change, no
  `Co-Authored-By`, no footers.
- A commit holds one reason to change, together with its tests and any regenerated file. Every commit
  builds and passes on its own.

## PR title and body
`<ticket>/pr.md`: line 1 is the title, line 2 is blank, then the body, with no fence around it.

- Title: the repository's convention, else `<type>(<scope>): <summary>`.
- Body: the sections of the repository's PR template when it has one, else those of
  `<plugin>/templates/pull_request.md`. Headings are copied exactly, template comments are not. A heading
  that holds a placeholder cannot be matched once filled in: tell the user.
- Every section is filled; "None" when there is nothing to say. An extra section only when the change
  needs one.
- The issue link goes where the template puts it, else on its own line at the end of the summary:
  `Closes #N`, or `Refs #N` when the issue stays open. Skip it when there is no issue.
- One paragraph or bullet per line, never hard-wrapped. Code goes in a fence.
- Testing lists only what was really run, and says what was not. It takes the table of
  `<ticket>/verify-report.md`, not its header lines, and only when the report reads `Result: PASSED`.
- Describe the final state, never the way there.

## Checking the texts
`bash <plugin>/scripts/text-check.sh <pr|commit|handoff> <file>` applies the project's text rules (its
`project.conf`): the title format, the required sections, forbidden text, AI attribution and plain
punctuation. Fix every finding. With plain punctuation on, use a hyphen, straight quotes and three dots:
no long dashes, arrows, curly quotes or emoji.

## The handoff file
`<ticket>/handoff.md`, in this order:
1. the commits of `commit.sh`, each with its subject and files;
2. the branch name and the line "PR text: pr.md";
3. "Found along the way" (problems outside the task), the judges' "Security checks before merge", any
   new environment variable, and any waiver of a check with its reason;
4. a short summary for the user in their chat language: what was done and how to check it by hand.

`done` is refused unless `handoff.md`, `pr.md` and, with a dirty tree, `commit.sh` were written in the
`handoff` phase and pass their checks, and the verify report matches the current tree and passed (or
verify was waived).

## In chat at done
- The line to run: `bash <ticket>/commit.sh`, with the full path, and each commit message in a `text`
  block with its files.
- The push line the script prints.
- The PR title and body from `pr.md` in one `markdown` block.
- Optionally, to open the PR from the checkout, where `F` is the path of `pr.md` and `BASE` the base
  branch: `gh pr create --base BASE --title "$(head -1 F)" --body "$(tail -n +3 F)"`, or for GitLab
  `glab mr create --target-branch BASE --title "$(head -1 F)" --description "$(tail -n +3 F)"`.
