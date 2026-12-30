# Development

## Checking the plugin

The first script needs no Claude Code. The second needs the `claude` command and no account.

```sh
bash tests/plugin.test.sh
bash tests/plugin-install.test.sh
```

## The API

`api/` is a FastAPI service backed by PostgreSQL. You only need Docker. `api.yml` checks it on pull requests and pushes to `main`.

Start it, then ask for its health from a second terminal:

```sh
docker compose up
curl -i http://127.0.0.1:8000/api/health
```

It answers 200, or 503 without the database. To see that, run `docker compose stop db`, and `docker compose start db` afterwards.

After a code change or a new migration, run `docker compose up --build`: plain `up` does not rebuild.

The four checks CI runs:

```sh
docker compose run --rm checks ruff check
docker compose run --rm checks ruff format --check
docker compose run --rm checks mypy
docker compose run --rm checks pytest
```

To add a dependency:

```sh
docker compose run --rm checks uv add <package>
docker compose build checks
```

To create a migration:

```sh
docker compose run --rm checks alembic revision -m "<what changes>"
```

An empty migration has no imports: add `import sqlalchemy as sa` and `from alembic import op` when filling it in. On Linux, files created through `checks` belong to root, so `chown` them.

Models live in `api/app/models.py`. A test fails when they differ from what the migrations build.

### Settings

The API reads these from the environment. `compose.yaml` sets local values; [`api/.env.example`](../api/.env.example) shows the production shape.

| Variable | Rule | Default |
|---|---|---|
| `DATABASE_URL` | starts with `postgresql+asyncpg://` | required |
| `PUBLIC_URL` | scheme, host and optional port, nothing more | required |
| `GITHUB_CLIENT_ID` | not empty | required |
| `GITHUB_CLIENT_SECRET` | not empty | required |
| `SESSION_COOKIE_NAME` | letters, digits, `-`, `_` | `__Host-session` |
| `COOKIE_SECURE` | `true` or `false` | `true` |

The app refuses to start if a required value is missing or a rule is broken, and also if:

- the `PUBLIC_URL` host is not `127.0.0.1` or `localhost`, and the URL is not https or the cookie name does not start with `__Host-`;
- the cookie name starts with `__Host-` and `COOKIE_SECURE` is false.

Migrations need only `DATABASE_URL`.

### Signing in with GitHub

The stack starts without GitHub credentials, but sign-in needs your own OAuth App.

1. On GitHub, click your profile picture, then Settings, Developer settings, OAuth apps, New OAuth App (the first time: Register a new application).
2. Fill in "Application name" and "Homepage URL" (`http://127.0.0.1:8000` will do). Set "Authorization callback URL" to `http://127.0.0.1:8000/api/auth/github/callback`, then click "Register application".
3. Copy the client ID and generate a client secret.
4. Put both into `.env` beside `compose.yaml`. Git ignores it.

   ```
   GITHUB_CLIENT_ID=<client id>
   GITHUB_CLIENT_SECRET=<client secret>
   ```

5. Run `docker compose up --build` and open <http://127.0.0.1:8000/api/auth/github/start?return_to=/api/me>. You end on your email address.

Use `127.0.0.1`, not `localhost`: the cookie and the callback belong to that host.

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
