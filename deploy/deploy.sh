#!/bin/bash
# deploy/deploy.sh                 build the current commit and release it
# deploy/deploy.sh activate <id>   return to a kept release
# Runs on macOS, whose /bin/bash is 3.2. The server's address, user and key are known only to the
# SSH host alias in ~/.ssh/config.
set -euo pipefail

readonly SSH_ALIAS='pipelings-release'
readonly SITE_URL='https://pipelings.korshukovstepan.dev'
readonly CURL_TIMEOUT_SECONDS=30

repo_root=$(cd "$(dirname "$0")/.." && pwd)

die() {
  echo "deploy: $*" >&2
  exit 1
}

require_clean_tree() {
  local changes
  changes=$(git -C "$repo_root" status --porcelain)
  [[ -z $changes ]] || die "the git tree is dirty, commit or remove these first:"$'\n'"$changes"
}

require_node_version() {
  local wanted actual
  wanted=$(<"$repo_root/web/.nvmrc")
  wanted=${wanted#v}
  wanted=${wanted%%.*}
  actual=$(node -p 'process.versions.node.split(".")[0]')
  [[ $actual == "$wanted" ]] || die "Node $wanted is required (web/.nvmrc), found Node $actual"
}

release() {
  require_clean_tree
  require_node_version

  local commit id sha reply previous
  commit=$(git -C "$repo_root" rev-parse HEAD)
  id="$(date -u +%Y%m%dT%H%M%SZ)-${commit:0:12}"

  cd "$repo_root/web"
  npm ci
  npm run build

  work=$(mktemp -d) # global: the exit trap reads it
  trap 'rm -rf "$work"' EXIT
  # Without these two, macOS adds '._*' files that would be published.
  COPYFILE_DISABLE=1 tar --no-xattrs -C dist -cf "$work/release.tar" .
  sha=$(shasum -a 256 "$work/release.tar" | cut -d ' ' -f 1)

  reply=$(ssh "$SSH_ALIAS" "release $id $sha" <"$work/release.tar")
  echo "$reply"
  previous=$(sed -n 's/^previous: //p' <<<"$reply")

  if curl -fsS --max-time "$CURL_TIMEOUT_SECONDS" -o "$work/live.html" "$SITE_URL/" &&
    cmp -s "$work/live.html" dist/index.html; then
    echo "live: $SITE_URL"
    return
  fi
  if [[ $previous == none ]]; then
    die "$SITE_URL does not serve the new build, and there is no earlier release to return to"
  fi
  die "$SITE_URL does not serve the new build. To return: deploy/deploy.sh activate $previous"
}

activate() {
  local id=$1 status
  ssh "$SSH_ALIAS" "activate $id"
  status=$(curl -sS --max-time "$CURL_TIMEOUT_SECONDS" -o /dev/null -w '%{http_code}' "$SITE_URL/")
  [[ $status == 200 ]] || die "$SITE_URL answers $status after activating $id"
  echo "live: $SITE_URL"
}

if [[ $# -eq 0 ]]; then
  release
elif [[ $# -eq 2 && $1 == activate ]]; then
  activate "$2"
else
  die "usage: deploy/deploy.sh [activate <id>]"
fi
