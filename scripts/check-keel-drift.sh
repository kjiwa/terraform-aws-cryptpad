#!/bin/sh
# Fails when a vendored file under scripts/keel differs from the same file at
# the terraform-aws-keel tag it names. Needs network access to fetch the tag.
#
#   ./check-keel-drift.sh
set -eu

readonly KEEL_URL="https://github.com/kjiwa/terraform-aws-keel.git"
readonly VENDOR_MARKER='^# (Vendored from terraform-aws-keel |keel and re-vendor\.)'

SCRIPT_DIR="$(
  unset CDPATH
  cd -- "$(dirname -- "$0")" && pwd
)"
readonly SCRIPT_DIR
readonly LOG_PREFIX="check-keel-drift"
# shellcheck source=keel/common.sh
. "$SCRIPT_DIR/keel/common.sh"

# $1 = vendored file. Prints the keel tag the file names.
vendored_tag() {
  _vendored_tag="$(sed -n 's/^# Vendored from terraform-aws-keel \(v[0-9][0-9.]*\),.*/\1/p' "$1")"
  [ -n "$_vendored_tag" ] || die "$1 names no keel tag"
  [ "$(printf '%s\n' "$_vendored_tag" | wc -l)" -eq 1 ] || die "$1 names more than one keel tag"
  printf '%s\n' "$_vendored_tag"
}

# $1 = tag, $2 = directory holding the checkouts. Clones the tag once.
fetch_keel_scripts() {
  [ -d "$2/$1" ] && return 0
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$1" "$KEEL_URL" "$2/$1" ||
    die "could not fetch $KEEL_URL at $1"
}

# $1 = directory holding the checkouts. Each file is compared with the tag it
# names, so files vendored at different tags can sit side by side.
compare_files() {
  _compare_status=0
  for _compare_file in "$SCRIPT_DIR"/keel/*.sh; do
    _compare_name="$(basename "$_compare_file")"
    _compare_tag="$(vendored_tag "$_compare_file")"
    fetch_keel_scripts "$_compare_tag" "$1"
    if ! grep -Ev -e "$VENDOR_MARKER" "$_compare_file" | diff -u "$1/$_compare_tag/scripts/$_compare_name" - >&2; then
      log "scripts/keel/$_compare_name differs from keel $_compare_tag scripts/$_compare_name"
      _compare_status=1
    fi
  done
  return "$_compare_status"
}

main() {
  require git diff
  _main_work="$(mktemp -d "${TMPDIR:-/tmp}/keel-drift.XXXXXX")"
  trap 'rm -rf "$_main_work"' EXIT
  compare_files "$_main_work" || die "vendored keel scripts have drifted; re-vendor them from the tag each names"
  log "scripts/keel matches the keel tags it names"
}

main "$@"
