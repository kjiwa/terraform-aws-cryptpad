#!/bin/sh
# App-level self-healing. The ASG's EC2 health check only catches a broken
# instance; a dead app on a healthy instance (node wedged, cryptpad.service
# crash-looped past its Restart= budget) is invisible to it. Runs every minute
# from cryptpad-health-watchdog.timer. Any HTTP status below 500 counts as up:
# CryptPad answers by Host header, and a bare localhost request is enough to
# prove the HTTP worker is serving. After THRESHOLD consecutive failures it
# terminates the instance so the ASG replaces it; the replacement reattaches
# the data volume and converge redeploys the last release.
#
# THRESHOLD=10 (~10 min) is deliberately generous: first boot reaches healthy
# within a few minutes, and a Spot drain stops cryptpad well before that.
#
# Stops the app before terminating so the data volume is quiescent, same as
# cryptpad-rightsize-watchdog. cryptpad.service's stop timeout caps the cost
# when the app is wedged.
#
# Terminates directly rather than marking Unhealthy: one EC2 call needs no Auto
# Scaling grant, and the ASG notices the loss and replaces the instance. EC2 is
# reached over IPv6 via AWS_USE_DUALSTACK_ENDPOINT=true.
#
# Installed by boot as /usr/local/bin/cryptpad-health-watchdog.
set -eu

readonly COUNT_FILE="${COUNT_FILE:-/run/cryptpad-health-failcount}"
readonly INSTANCE_ENV="${INSTANCE_ENV:-/etc/cryptpad/instance.env}"
readonly CURRENT_RELEASE="${CURRENT_RELEASE:-/opt/cryptpad/current}"
readonly UPTIME_FILE="${UPTIME_FILE:-/proc/uptime}"
readonly IMDS="http://169.254.169.254/latest"
readonly THRESHOLD=10
readonly NO_RELEASE_GRACE_SECONDS=1200

AWS_USE_DUALSTACK_ENDPOINT=true
export AWS_USE_DUALSTACK_ENDPOINT

log() {
  echo "[health-watchdog] $*"
}

# Well past the first converge tick plus a normal first-boot install.
past_release_grace() {
  read -r _past_release_grace_up _ <"$UPTIME_FILE"
  [ "${_past_release_grace_up%%.*}" -ge "$NO_RELEASE_GRACE_SECONDS" ]
}

# Boot not finished: the app legitimately isn't up yet; don't count.
load_env() {
  [ -f "$INSTANCE_ENV" ] || exit 0
  # shellcheck disable=SC1090
  . "$INSTANCE_ENV"
  if [ -z "${APP_PORT:-}" ] || [ -z "${REGION:-}" ]; then
    log "APP_PORT or REGION not in $INSTANCE_ENV; skipping."
    exit 0
  fi
}

app_healthy() {
  _app_healthy_code="$(curl -s -m 5 -o /dev/null -w '%{http_code}' \
    -H 'Host: localhost' "http://[::1]:$APP_PORT/")" || _app_healthy_code=000
  case "$_app_healthy_code" in
  [1-4][0-9][0-9]) return 0 ;;
  esac
  log "Local health check failed (HTTP $_app_healthy_code)."
  return 1
}

# Consecutive-failure count, in /run so a reboot starts clean. Echoes the new
# count.
bump_failures() {
  _bump_failures_count="$(cat "$COUNT_FILE" 2>/dev/null || echo 0)"
  _bump_failures_count=$((_bump_failures_count + 1))
  echo "$_bump_failures_count" >"$COUNT_FILE"
  echo "$_bump_failures_count"
}

drain() {
  log "Stopping cryptpad before termination..."
  systemctl stop cryptpad || log "systemctl stop failed; syncing anyway"
  sync
}

terminate_self() {
  _terminate_self_token="$(curl -sf -m 2 -X PUT "$IMDS/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 60")"
  _terminate_self_instance_id="$(curl -sf -m 2 -H "X-aws-ec2-metadata-token: $_terminate_self_token" \
    "$IMDS/meta-data/instance-id")"
  drain
  log "Terminating $_terminate_self_instance_id..."
  aws ec2 terminate-instances \
    --instance-ids "$_terminate_self_instance_id" \
    --region "$REGION"
}

main() {
  # Converge has not installed a release yet: quiet exit while the instance is
  # young. Past NO_RELEASE_GRACE_SECONDS a release that never landed (converge
  # failing on every tick) is a dead app like any other, so fall through and
  # count it.
  if [ ! -e "$CURRENT_RELEASE" ] && ! past_release_grace; then
    exit 0
  fi

  load_env

  if app_healthy; then
    rm -f "$COUNT_FILE"
    return 0
  fi

  _main_count="$(bump_failures)"
  log "$_main_count/$THRESHOLD consecutive failures."
  if [ "$_main_count" -ge "$THRESHOLD" ]; then
    terminate_self
    rm -f "$COUNT_FILE"
  fi
}

main "$@"
