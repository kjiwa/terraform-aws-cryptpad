#!/bin/sh
# Tests for cryptpad-health-watchdog.sh with stub curl, systemctl, aws and sync
# on PATH, a stub instance.env and scratch release, uptime and count files.
set -eu

TESTS_DIR="$(
  unset CDPATH
  cd -- "$(dirname -- "$0")" && pwd
)"
readonly TESTS_DIR
readonly SCRIPT="$TESTS_DIR/../../build/app/instance/cryptpad-health-watchdog.sh"
# shellcheck source=lib.sh
. "$TESTS_DIR/lib.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cryptpad-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
CALLS="$WORK/calls"
export CALLS

for _stub in systemctl aws sync; do
  cat >"$WORK/bin/$_stub" <<'STUB'
#!/bin/sh
echo "$(basename "$0")${*:+ $*}" >>"$CALLS"
STUB
  chmod +x "$WORK/bin/$_stub"
done
# The health request answers $HTTP_CODE, or fails like a refused connection
# when it is 000; IMDS requests answer a token and an instance id.
cat >"$WORK/bin/curl" <<'STUB'
#!/bin/sh
case "$*" in
*api/token*) echo token ;;
*meta-data/instance-id*) echo i-0123456789abcdef0 ;;
*)
  echo "curl $*" >>"$CALLS"
  [ "${HTTP_CODE:-200}" != 000 ] || exit 7
  printf '%s' "${HTTP_CODE:-200}"
  ;;
esac
STUB
chmod +x "$WORK/bin/curl"

printf 'REGION=eu-west-1\nAPP_PORT=3000\n' >"$WORK/instance.env"
mkdir -p "$WORK/release"

# run_script HTTP_CODE: prints "exit=N"; calls land in $CALLS. Honors
# RELEASE_DIR (default present) and UPTIME (default 5000 seconds).
run_script() {
  : >"$CALLS"
  echo "${UPTIME:-5000}.00 100.00" >"$WORK/uptime"
  _run_script_status=0
  HTTP_CODE="$1" PATH="$WORK/bin:$PATH" INSTANCE_ENV="$WORK/instance.env" \
    COUNT_FILE="$WORK/count" UPTIME_FILE="$WORK/uptime" \
    CURRENT_RELEASE="${RELEASE_DIR:-$WORK/release}" \
    sh "$SCRIPT" >/dev/null 2>&1 || _run_script_status=$?
  echo "exit=$_run_script_status"
}

count() {
  cat "$WORK/count" 2>/dev/null || echo none
}

test_healthy_clears_the_count() {
  echo 4 >"$WORK/count"
  assert_eq "exit status" "exit=0" "$(run_script 200)"
  assert_eq "count cleared" "none" "$(count)"
}

test_health_request_shape() {
  run_script 200 >/dev/null
  assert_eq "request" "curl -s -m 5 -o /dev/null -w %{http_code} -H Host: localhost http://[::1]:3000/" "$(cat "$CALLS")"
}

test_client_error_counts_as_up() {
  rm -f "$WORK/count"
  assert_eq "exit status" "exit=0" "$(run_script 404)"
  assert_eq "no failure counted" "none" "$(count)"
}

test_server_error_counts_as_failure() {
  rm -f "$WORK/count"
  assert_eq "exit status" "exit=0" "$(run_script 503)"
  assert_eq "count" "1" "$(count)"
  assert_eq "no restart or terminate" "0" "$(grep -c '^systemctl\|^aws' "$CALLS" || true)"
}

test_refused_connection_counts_as_failure() {
  rm -f "$WORK/count"
  assert_eq "exit status" "exit=0" "$(run_script 000)"
  assert_eq "count" "1" "$(count)"
}

test_persistent_failure_stops_then_terminates() {
  echo 9 >"$WORK/count"
  assert_eq "exit status" "exit=0" "$(run_script 503)"
  assert_eq "call order" "systemctl stop cryptpad
sync
aws ec2 terminate-instances --instance-ids i-0123456789abcdef0 --region eu-west-1" "$(grep -v '^curl' "$CALLS")"
  assert_eq "count reset" "none" "$(count)"
}

test_below_threshold_does_not_terminate() {
  echo 8 >"$WORK/count"
  run_script 503 >/dev/null
  assert_eq "count" "9" "$(count)"
  assert_eq "no terminate" "0" "$(grep -c 'terminate' "$CALLS" || true)"
}

test_young_instance_without_release_is_left_alone() {
  rm -f "$WORK/count"
  assert_eq "exit status" "exit=0" "$(UPTIME=300 RELEASE_DIR="$WORK/none" run_script 503)"
  assert_eq "no request made" "0" "$(wc -l <"$CALLS" | tr -d ' ')"
  assert_eq "nothing counted" "none" "$(count)"
}

test_old_instance_without_release_counts() {
  rm -f "$WORK/count"
  UPTIME=1300 RELEASE_DIR="$WORK/none" run_script 000 >/dev/null
  assert_eq "counted" "1" "$(count)"
}

main() {
  test_healthy_clears_the_count
  test_health_request_shape
  test_client_error_counts_as_up
  test_server_error_counts_as_failure
  test_refused_connection_counts_as_failure
  test_persistent_failure_stops_then_terminates
  test_below_threshold_does_not_terminate
  test_young_instance_without_release_is_left_alone
  test_old_instance_without_release_counts
  finish
}

main "$@"
