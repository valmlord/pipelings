# Pipelings

A small team that keeps your AI coder honest. The idea is to turn one coding agent into a pipeline: someone plans, someone builds, someone tests, and strict judges decide if the work ships. It is meant to install into Claude Code as a plugin.

The landing page's address is <https://pipelings.korshukovstepan.dev>.

## Status

Early days. The plugin and the cabinet do not exist yet, so there is nothing to install.

What is here today:

- `web/`: the landing page, a single static page built with React, TypeScript, Vite, Tailwind CSS and shadcn/ui. It explains the five steps (Plan, Build, Test, Review, Ship) and the team sizes. The install commands and cabinet buttons on it are marked "Coming soon".
- `deploy/`: the container that serves the page, and the scripts that ship it.
- `.github/workflows/web.yml`: lint, type check and build for `web/`, on pull requests and pushes to `main`.

## Running the page

You need the Node version in [`web/.nvmrc`](web/.nvmrc) (24) and npm.

```sh
cd web
npm ci
npm run dev
```

Vite prints the local address.

## Checking a change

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
