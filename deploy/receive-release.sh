#!/usr/bin/env bash
# receive-release.sh <site-dir>: the forced command of the deploy key. SSH_ORIGINAL_COMMAND is
# untrusted and is one of
#   release <id> <sha256>    with an uncompressed tar of the site on stdin
#   activate <id>            to return to a kept release
set -euo pipefail
export LC_ALL=C
# The site is read by another user, whatever umask the SSH session brought.
umask 022

readonly ID_PATTERN='[0-9]{8}T[0-9]{6}Z-[0-9a-f]{12}'
readonly RELEASE_PATTERN="^release ($ID_PATTERN) ([0-9a-f]{64})\$"
readonly ACTIVATE_PATTERN="^activate ($ID_PATTERN)\$"

# Together these bound the disk a holder of the key can fill.
readonly ARCHIVE_LIMIT_BYTES=$((20 * 1024 * 1024))
readonly ENTRY_LIMIT=1000
readonly SLASH_LIMIT=5
readonly RELEASE_LIMIT_KIB=$((64 * 1024))
# Kept besides the active one, before the new release joins them.
readonly KEPT_INACTIVE_RELEASES=4

readonly TOO_DEEP_STATUS=10
readonly TOO_MANY_STATUS=11

die() {
  echo "receive-release: $*" >&2
  exit 1
}

# An archive can carry folders that even their owner cannot delete.
discard() {
  chmod -R u+rwX -- "$1"
  rm -rf -- "$1"
}

lock_site() {
  exec 9>"$site/.lock"
  flock -n 9 || die "another request is running, refused: $request"
  mkdir -p "$releases"
  local leftover
  # Under the lock these can only be the remains of a killed run.
  for leftover in "$releases"/.incoming.*; do
    [[ ! -e $leftover ]] || discard "$leftover"
  done
}

active_release() {
  [[ -L $site/current ]] || return 0
  local target
  target=$(readlink "$site/current")
  echo "${target#releases/}"
}

switch_to() {
  local id=$1 previous
  previous=$(active_release)
  # A rename replaces the link in one step, so there is no moment without a 'current'.
  ln -sfn "releases/$id" "$site/.current.next"
  mv -T "$site/.current.next" "$site/current"
  printf 'active: %s\nprevious: %s\n' "$id" "${previous:-none}"
}

receive_archive() {
  local id=$1 expected_sha=$2 archive=$3 size actual_sha
  head -c $((ARCHIVE_LIMIT_BYTES + 1)) >"$archive"
  size=$(stat -c %s "$archive")
  ((size <= ARCHIVE_LIMIT_BYTES)) || die "release $id: the archive is over the $((ARCHIVE_LIMIT_BYTES / 1024 / 1024)) MiB limit"
  actual_sha=$(sha256sum <"$archive")
  actual_sha=${actual_sha%% *}
  [[ $actual_sha == "$expected_sha" ]] ||
    die "release $id: checksum mismatch, expected $expected_sha, received $actual_sha"
}

# Runs before anything is extracted. The list is piped and never stored: it can be far larger
# than the archive. Slashes are counted, not path parts, because 'a//b' also creates folders.
check_listing() {
  local id=$1 archive=$2 status=0
  # tar reads stdin here and on extraction: given a file name it would decompress by itself.
  tar -t <"$archive" | awk -F/ \
    -v max_fields=$((SLASH_LIMIT + 1)) -v max_entries="$ENTRY_LIMIT" \
    -v too_deep="$TOO_DEEP_STATUS" -v too_many="$TOO_MANY_STATUS" \
    'NF > max_fields { exit too_deep } NR > max_entries { exit too_many }' || status=$?
  case $status in
    0) ;;
    "$TOO_DEEP_STATUS") die "release $id: a path has more than $SLASH_LIMIT slashes" ;;
    "$TOO_MANY_STATUS") die "release $id: the archive has over $ENTRY_LIMIT entries" ;;
    *) die "release $id: the archive is compressed or unreadable" ;;
  esac
}

extract_site() {
  local id=$1 archive=$2 folder=$3 special kib
  mkdir "$folder"
  tar -x --no-same-owner --no-same-permissions -C "$folder" <"$archive" ||
    die "release $id: the archive cannot be extracted"
  chmod -R u=rwX,go=rX "$folder"
  # The web server follows a symlink out of its root.
  special=$(find "$folder" ! -type f ! -type d -print -quit)
  [[ -z $special ]] ||
    die "release $id: not a regular file or directory: ${special#"$folder"/}"
  [[ -f $folder/index.html ]] || die "release $id: there is no index.html"
  # Measured after extraction, so that sparse files count with the blocks they really take.
  kib=$(du -sk "$folder" | cut -f 1)
  ((kib <= RELEASE_LIMIT_KIB)) || die "release $id: over $((RELEASE_LIMIT_KIB / 1024)) MiB on disk ($kib KiB)"
}

# Runs before the switch: a run cut off later still leaves a bounded number of releases.
prune_releases() {
  local active name index kept=0
  local -a entries
  active=$(active_release)
  entries=("$releases"/*)
  # The ids start with the UTC time, so the reverse of the glob order is newest first.
  for ((index = ${#entries[@]} - 1; index >= 0; index--)); do
    name=${entries[index]##*/}
    [[ $name =~ ^$ID_PATTERN$ && $name != "$active" ]] || continue
    ((++kept > KEPT_INACTIVE_RELEASES)) || continue
    # Renamed first: a removal cut off half-way must not leave a release that looks complete.
    mv -- "$releases/$name" "$releases/.incoming.$name"
    discard "$releases/.incoming.$name"
  done
}

release() {
  local id=$1 expected_sha=$2
  [[ ! -e $releases/$id ]] || die "release $id already exists"
  incoming=$(mktemp -d "$releases/.incoming.XXXXXX") # global: the exit trap reads it
  trap 'discard "$incoming"' EXIT
  receive_archive "$id" "$expected_sha" "$incoming/archive.tar"
  check_listing "$id" "$incoming/archive.tar"
  extract_site "$id" "$incoming/archive.tar" "$incoming/site"
  prune_releases
  mv -T "$incoming/site" "$releases/$id"
  switch_to "$id"
}

activate() {
  local id=$1
  [[ -d $releases/$id ]] || die "there is no release $id"
  switch_to "$id"
}

site=${1:?usage: receive-release.sh <site-dir>}
readonly releases="$site/releases"
request=${SSH_ORIGINAL_COMMAND:-}

# Matched by bash against the whole string: a line-based match would let a second line through.
if [[ $request =~ $RELEASE_PATTERN ]]; then
  id=${BASH_REMATCH[1]}
  expected_sha=${BASH_REMATCH[2]}
  lock_site
  release "$id" "$expected_sha"
elif [[ $request =~ $ACTIVATE_PATTERN ]]; then
  id=${BASH_REMATCH[1]}
  lock_site
  activate "$id"
else
  die "malformed request: ${request@Q}"
fi
