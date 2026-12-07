#!/bin/sh
# Fails when a suite patch or the translation renaming no longer applies to the
# CryptPad release cryptpad_version defaults to. Needs network access to fetch
# the release's files.
#
#   ./check-brand-anchors.sh
set -eu

readonly LOG_PREFIX="check-brand-anchors"
readonly SOURCE_URL="https://raw.githubusercontent.com/cryptpad/cryptpad"
readonly MESSAGES="www/common/translations/messages.json"

SCRIPT_DIR="$(
  unset CDPATH
  cd -- "$(dirname -- "$0")" && pwd
)"
readonly SCRIPT_DIR
readonly REPO_ROOT="$SCRIPT_DIR/.."
readonly LIB="$REPO_ROOT/build/app/instance"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

pinned_version() {
  _pinned="$(sed -n '/^variable "cryptpad_version"/,/^}/s/.*default *= *"\(.*\)"/\1/p' "$REPO_ROOT/variables.tf")"
  [ -n "$_pinned" ] || die "variables.tf has no default cryptpad_version"
  printf '%s\n' "$_pinned"
}

# $1 = version, $2 = path in the release, $3 = destination.
fetch() {
  curl -fsSL --connect-timeout 10 --max-time 60 -o "$3" "$SOURCE_URL/$1/$2" ||
    die "could not fetch $2 at $1"
}

# $1 = version, $2 = work directory.
check_patches() {
  _check_list="$(jq -r '.[] | "\(.target) \(.source)"' "$LIB/brand-patches.json")" ||
    die "could not read brand-patches.json"
  _check_status=0
  while read -r _check_target _check_source; do
    fetch "$1" "$_check_source" "$2/source"
    jq -j --arg target "$_check_target" --arg title Docs --rawfile source "$2/source" \
      -f "$LIB/brand-patch.jq" "$LIB/brand-patches.json" >/dev/null || _check_status=1
  done <<EOF
$_check_list
EOF
  return "$_check_status"
}

# $1 = version, $2 = work directory.
check_messages() {
  fetch "$1" "$MESSAGES" "$2/messages.json"
  printf 'function (Messages) {\n' >"$2/override"
  jq -j --arg title Docs --rawfile source "$2/override" \
    -f "$LIB/brand-messages.jq" "$2/messages.json" >"$2/renamed" || return 1
  grep -q 'Messages\["type"\]\["drive"\]' "$2/renamed"
}

main() {
  require curl jq sed grep
  _main_work="$(mktemp -d "${TMPDIR:-/tmp}/brand-anchors.XXXXXX")"
  trap 'rm -rf "$_main_work"' EXIT
  _main_version="$(pinned_version)"
  check_patches "$_main_version" "$_main_work" ||
    die "a patch no longer applies to $_main_version; update build/app/instance/brand-patches.json"
  check_messages "$_main_version" "$_main_work" ||
    die "the translation renaming no longer applies to $_main_version"
  log "every patch applies to CryptPad $_main_version"
}

main "$@"
