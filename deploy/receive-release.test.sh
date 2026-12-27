#!/usr/bin/env bash
# Spec of deploy/receive-release.sh. Run it from anywhere: bash deploy/receive-release.test.sh
# Needs Docker: the receiver relies on GNU tools, so the cases run in an ubuntu:24.04 container.
set -uo pipefail

readonly IMAGE='ubuntu:24.04'
readonly INSIDE_FLAG='--inside-container'

run_in_container() {
  local spec_dir
  spec_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  container="receive-release-spec-$$"  # global: the exit trap reads it

  if ! docker info >/dev/null 2>&1; then
    echo "Docker is not running (or is not installed): start it and run the spec again." >&2
    exit 1
  fi
  trap 'docker rm -f "$container" >/dev/null 2>&1' EXIT
  trap 'exit 130' INT TERM
  docker run --name "$container" --network none -v "$spec_dir:/spec:ro" \
    "$IMAGE" bash "/spec/$(basename "${BASH_SOURCE[0]}")" "$INSIDE_FLAG"
}

if [[ ${1:-} != "$INSIDE_FLAG" ]]; then
  run_in_container
  exit
fi

# Everything below runs as root inside the container; the receiver itself never does.

readonly RECEIVER='/opt/receive-release.sh'
readonly RECEIVER_UID=10700
# The uid of the site container in compose.yaml: it has to read what the receiver wrote.
readonly READER_UID=10800
readonly ARCHIVE_LIMIT_BYTES=$((20 * 1024 * 1024))
# Only stops a hung receiver from hanging the spec.
readonly RECEIVER_TIMEOUT_SECONDS=60

readonly R1='20260101T000001Z-000000000001'
readonly R2='20260101T000002Z-000000000002'
readonly R3='20260101T000003Z-000000000003'
readonly R4='20260101T000004Z-000000000004'
readonly R5='20260101T000005Z-000000000005'
readonly R6='20260101T000006Z-000000000006'
readonly R7='20260101T000007Z-000000000007'

fail() {
  echo "  $*"
  if [[ -n ${status:-} ]]; then
    echo "  receiver exit: $status"
    echo "  receiver stdout: ${out:-<empty>}"
    echo "  receiver stderr: ${err:-<empty>}"
  fi
  exit 1
}

# A fresh site folder per case. Its parent belongs to the receiver's user too, so that an
# escaping path is stopped by the receiver and not by file permissions.
new_site() {
  sandbox=$(mktemp -d /tmp/case.XXXXXX)
  work=$(mktemp -d /tmp/work.XXXXXX)
  site="$sandbox/parent/site"
  mkdir -p "$site"
  chmod 755 "$sandbox"
  chown -R "$RECEIVER_UID:$RECEIVER_UID" "$sandbox/parent"
}

new_page() {
  local page
  page=$(mktemp -d "$work/page.XXXXXX")
  echo '<!doctype html><title>page</title>' >"$page/index.html"
  echo "$page"
}

pack() {
  local folder=$1 archive
  archive=$(mktemp "$work/archive.XXXXXX")
  tar -C "$folder" -cf "$archive" .
  echo "$archive"
}

checksum() {
  sha256sum "$1" | cut -d ' ' -f 1
}

# Sets status, out and err.
send() {
  local request=$1 stdin=${2:-/dev/null}
  status=0
  setpriv --reuid="$RECEIVER_UID" --regid="$RECEIVER_UID" --clear-groups \
    env -i PATH=/usr/local/bin:/usr/bin:/bin SSH_ORIGINAL_COMMAND="$request" \
    timeout "$RECEIVER_TIMEOUT_SECONDS" "$RECEIVER" "$site" \
    <"$stdin" >"$work/stdout" 2>"$work/stderr" || status=$?
  out=$(<"$work/stdout")
  err=$(<"$work/stderr")
}

release() {
  local id=$1 archive=$2
  send "release $id $(checksum "$archive")" "$archive"
}

assert_switched() {
  local id=$1 previous=$2
  [[ $status -eq 0 ]] || fail "expected success for $id"
  [[ $out == "active: $id"$'\n'"previous: $previous" ]] ||
    fail "expected 'active: $id' and 'previous: $previous'"
  assert_current "$id"
}

release_good() {
  local id=$1 previous=$2
  release "$id" "$(pack "$(new_page)")"
  assert_switched "$id" "$previous"
}

assert_refused() {
  [[ $status -eq 1 ]] || fail "expected a refusal with exit 1"
  [[ -n $err ]] || fail "expected a message on stderr"
}

assert_current() {
  local target
  target=$(readlink "$site/current") || fail "there is no 'current' link"
  [[ $target == "releases/$1" ]] || fail "current points to '$target', expected 'releases/$1'"
}

assert_not_stored() {
  [[ ! -e $site/releases/$1 ]] || fail "the refused release $1 is stored"
}

assert_stored_releases() {
  local expected actual
  expected=$(printf '%s\n' "$@")
  actual=$(ls -A "$site/releases")
  [[ $actual == "$expected" ]] ||
    fail "releases folder holds: ${actual//$'\n'/ }; expected: ${expected//$'\n'/ }"
}

# The common shape of a refused archive: an earlier release stays active.
assert_archive_refused() {
  local archive=$1
  release_good "$R1" none
  release "$R2" "$archive"
  assert_refused
  assert_current "$R1"
  assert_not_stored "$R2"
}

snapshot() {
  find "$sandbox" -printf '%p %y %m %s %l\n' | sort
}

refuses_a_malformed_request_and_writes_nothing() {
  new_site
  release_good "$R1" none
  local archive sha before request
  archive=$(pack "$(new_page)")
  sha=$(checksum "$archive")
  before=$(snapshot)

  for request in "release ../../x $sha" "release $R2 $sha"$'\n'"touch $sandbox/injected"; do
    send "$request" "$archive"

    assert_refused
    [[ $(snapshot) == "$before" ]] ||
      fail "files changed after request ${request@Q}: $(diff <(echo "$before") <(snapshot))"
  done
}

wrong_checksum_keeps_the_previous_release_and_leaves_no_temporary_folder() {
  new_site
  release_good "$R1" none
  local page archive
  page=$(new_page)
  archive=$(pack "$page")

  send "release $R2 $(checksum "$page/index.html")" "$archive"

  assert_refused
  assert_current "$R1"
  assert_stored_releases "$R1"
}

refuses_an_archive_one_byte_over_20_mib() {
  new_site
  local archive
  # tar ignores the zeros after its end marker, so only the size is wrong with this archive.
  archive=$(pack "$(new_page)")
  truncate -s $((ARCHIVE_LIMIT_BYTES + 1)) "$archive"

  assert_archive_refused "$archive"

  [[ $err == *'20 MiB'* ]] || fail "expected the message to name the 20 MiB limit"
}

private_modes_in_the_archive_do_not_hide_files_from_another_user() {
  new_site
  local page
  page=$(new_page)
  mkdir "$page/private"
  echo 'secret-free asset' >"$page/private/asset.txt"
  chmod 700 "$page/private"
  chmod 600 "$page/private/asset.txt"
  # A restrictive umask of the calling session must not leak into what gets published.
  umask 077

  release "$R1" "$(pack "$page")"

  assert_switched "$R1" none
  local read_back
  read_back=$(setpriv --reuid="$READER_UID" --regid="$READER_UID" --clear-groups \
    cat "$site/current/index.html" "$site/current/private/asset.txt" 2>&1) ||
    fail "another user cannot read the release: $read_back"
  [[ $read_back == *'secret-free asset'* ]] || fail "unexpected content: $read_back"
}

activate_returns_to_an_earlier_release_and_refuses_an_unknown_id() {
  new_site
  release_good "$R1" none
  release_good "$R2" "$R1"

  send "activate $R1"

  assert_switched "$R1" "$R2"

  send "activate $R3"

  assert_refused
  [[ $err == *"$R3"* ]] || fail "expected the message to name the unknown id $R3"
  assert_current "$R1"
}

pruning_keeps_the_active_release_and_the_four_newest_others() {
  new_site
  release_good "$R1" none
  release_good "$R2" "$R1"
  release_good "$R3" "$R2"
  release_good "$R4" "$R3"
  release_good "$R5" "$R4"
  release_good "$R6" "$R5"
  send "activate $R1"
  assert_switched "$R1" "$R6"

  release_good "$R7" "$R1"

  assert_stored_releases "$R1" "$R3" "$R4" "$R5" "$R6" "$R7"
  send "activate $R1"
  assert_switched "$R1" "$R7"
}

refuses_a_compressed_archive() {
  new_site
  local archive
  archive=$(pack "$(new_page)")
  gzip "$archive"

  assert_archive_refused "$archive.gz"
}

refuses_an_archive_with_a_symlink() {
  new_site
  local page
  page=$(new_page)
  ln -s /etc/passwd "$page/leak"

  assert_archive_refused "$(pack "$page")"
}

refuses_a_path_that_is_deep_through_doubled_slashes() {
  new_site
  local page archive
  local -r deep='a//b//c//d//e//f//g'
  page=$(new_page)
  mkdir -p "$page/a/b/c/d/e/f"
  : >"$page/a/b/c/d/e/f/g"
  archive="$work/deep.tar"
  tar -C "$page" --no-recursion -cf "$archive" index.html "$deep"
  tar -tf "$archive" | grep -qxF "$deep" || fail "fixture: tar did not keep the doubled slashes"

  assert_archive_refused "$archive"
}

refuses_an_archive_with_too_many_entries() {
  new_site
  local page
  page=$(new_page)
  (cd "$page" && touch $(seq -f 'empty-%g' 1001))

  assert_archive_refused "$(pack "$page")"
}

refuses_a_small_archive_that_takes_over_64_mib_on_disk() {
  new_site
  local page archive size
  page=$(new_page)
  # 20,000 single bytes 4 KB apart: each costs a whole disk block. The hole at the end
  # is what makes tar store the file as sparse.
  perl -e 'open my $f, ">", $ARGV[0] or die; for (0 .. 19999) { seek $f, $_ * 4096, 0; print $f "x" }' \
    "$page/sparse.bin"
  truncate -s +8M "$page/sparse.bin"
  archive="$work/sparse.tar"
  tar -C "$page" -S --hole-detection=raw -cf "$archive" .
  size=$(stat -c %s "$archive")
  ((size < ARCHIVE_LIMIT_BYTES)) || fail "fixture: the archive is $size bytes, over the size limit"

  assert_archive_refused "$archive"

  [[ $err == *'64 MiB on disk'* ]] || fail "expected the '64 MiB on disk' message"
}

readonly CASES=(
  refuses_a_malformed_request_and_writes_nothing
  wrong_checksum_keeps_the_previous_release_and_leaves_no_temporary_folder
  refuses_an_archive_one_byte_over_20_mib
  private_modes_in_the_archive_do_not_hide_files_from_another_user
  activate_returns_to_an_earlier_release_and_refuses_an_unknown_id
  pruning_keeps_the_active_release_and_the_four_newest_others
  refuses_a_compressed_archive
  refuses_an_archive_with_a_symlink
  refuses_a_path_that_is_deep_through_doubled_slashes
  refuses_an_archive_with_too_many_entries
  refuses_a_small_archive_that_takes_over_64_mib_on_disk
)

if [[ -f /spec/receive-release.sh ]]; then
  install -m 755 /spec/receive-release.sh "$RECEIVER"
else
  echo "deploy/receive-release.sh is missing"
fi

failed=0
for name in "${CASES[@]}"; do
  # A plain subshell, not an 'if' condition, so that 'set -e' stays in force inside the case.
  (
    set -e
    "$name"
  ) >/tmp/case.log 2>&1
  if [[ $? -eq 0 ]]; then
    echo "ok   ${name//_/ }"
  else
    echo "FAIL ${name//_/ }"
    cat /tmp/case.log
    failed=$((failed + 1))
  fi
done

echo "$((${#CASES[@]} - failed)) passed, $failed failed"
((failed == 0))
