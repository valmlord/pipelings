# Development

## Checking the plugin

The first script needs no Claude Code. The second needs the `claude` command and no account.

```sh
bash tests/plugin.test.sh
bash tests/plugin-install.test.sh
```

## The API

`api/` is a FastAPI service. Running and checking it, its settings and sign-in with GitHub are in [The API](api.md).

## The landing page

`web/` is a single static page built with React, TypeScript, Vite, Tailwind CSS and shadcn/ui. It shows how to install the plugin and explains the five steps (Plan, Test, Build, Review, Ship) and the team sizes. The cabinet, the statistics and the Quick and Enterprise sizes do not exist yet and are marked "Coming soon".

`deploy/` holds the container that serves the page, and the scripts that ship it.

In `.github/workflows/`, `web.yml` lints, type checks and builds `web/`; `plugin.yml` tests the plugin on Linux and macOS; `receive-release.yml` runs the upload script's spec when the script, the spec or the workflow itself changes. All three run on pull requests and pushes to `main`.

## Running the page

You need the Node version in [`web/.nvmrc`](../web/.nvmrc) (24) and npm.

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
