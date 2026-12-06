#!/bin/sh
# Tests for cryptpad-spot-drain.sh with stub curl, systemctl, sync and sleep on
# PATH.
set -eu

TESTS_DIR="$(
  unset CDPATH
  cd -- "$(dirname -- "$0")" && pwd
)"
readonly TESTS_DIR
readonly SCRIPT="$TESTS_DIR/../../build/app/instance/cryptpad-spot-drain.sh"
# shellcheck source=lib.sh
. "$TESTS_DIR/lib.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cryptpad-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
CALLS="$WORK/calls"
export CALLS WORK

for _stub in systemctl sync sleep; do
  cat >"$WORK/bin/$_stub" <<'STUB'
#!/bin/sh
echo "$(basename "$0")${*:+ $*}" >>"$CALLS"
case "$(basename "$0") $*" in
"systemctl stop cryptpad") [ -z "${STOP_FAILS:-}" ] || exit 1 ;;
esac
STUB
  chmod +x "$WORK/bin/$_stub"
done

# Answers the interruption notice with 404 for the first $QUIET_POLLS polls,
# then 200.
cat >"$WORK/bin/curl" <<'STUB'
#!/bin/sh
case "$*" in
*api/token*) echo token ;;
*instance-action*)
  _n="$(cat "$WORK/polls" 2>/dev/null || echo 0)"
  echo $((_n + 1)) >"$WORK/polls"
  if [ "$_n" -ge "${QUIET_POLLS:-0}" ]; then printf 200; else printf 404; fi
  ;;
esac
STUB
chmod +x "$WORK/bin/curl"

# run_script: prints "exit=N"; calls land in $CALLS.
run_script() {
  : >"$CALLS"
  rm -f "$WORK/polls" "$WORK/drained"
  _run_script_status=0
  PATH="$WORK/bin:$PATH" DRAIN_MARKER="$WORK/drained" sh "$SCRIPT" >/dev/null 2>&1 ||
    _run_script_status=$?
  echo "exit=$_run_script_status"
}

readonly DRAIN_CALLS='systemctl stop cryptpad
sync'

test_notice_stops_the_app_and_syncs() {
  assert_eq "exit status" "exit=0" "$(QUIET_POLLS=0 run_script)"
  assert_eq "call order" "$DRAIN_CALLS" "$(grep -v '^sleep' "$CALLS")"
  assert_eq "drain marker" "yes" "$([ -e "$WORK/drained" ] && echo yes || echo no)"
}

test_polls_until_the_notice() {
  assert_eq "exit status" "exit=0" "$(QUIET_POLLS=3 run_script)"
  assert_eq "slept between polls" "3" "$(grep -c '^sleep' "$CALLS")"
  assert_eq "call order" "$DRAIN_CALLS" "$(grep -v '^sleep' "$CALLS")"
}

test_no_notice_touches_nothing() {
  : >"$CALLS"
  rm -f "$WORK/polls" "$WORK/drained"
  # Four quiet polls, then the stub sleep fails the loop out.
  cat >"$WORK/bin/sleep" <<'STUB'
#!/bin/sh
echo "sleep $*" >>"$CALLS"
[ "$(grep -c '^sleep' "$CALLS")" -lt 4 ] || exit 99
STUB
  _status=0
  QUIET_POLLS=100 PATH="$WORK/bin:$PATH" DRAIN_MARKER="$WORK/drained" \
    sh "$SCRIPT" >/dev/null 2>&1 || _status=$?
  assert_eq "loop ended by the sleep stub" "99" "$_status"
  assert_eq "no drain action" "0" "$(grep -vc '^sleep' "$CALLS" || true)"
  assert_eq "no drain marker" "no" "$([ -e "$WORK/drained" ] && echo yes || echo no)"
  cat >"$WORK/bin/sleep" <<'STUB'
#!/bin/sh
echo "$(basename "$0")${*:+ $*}" >>"$CALLS"
STUB
}

test_failed_stop_still_syncs() {
  assert_eq "exit status" "exit=0" "$(STOP_FAILS=1 QUIET_POLLS=0 run_script)"
  assert_eq "call order" "$DRAIN_CALLS" "$(grep -v '^sleep' "$CALLS")"
}

main() {
  test_notice_stops_the_app_and_syncs
  test_polls_until_the_notice
  test_no_notice_touches_nothing
  test_failed_stop_still_syncs
  finish
}

main "$@"
