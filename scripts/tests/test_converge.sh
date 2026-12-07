#!/bin/sh
# Tests for cryptpad-converge.sh. Stub aws serves the pointer, bundles and the
# client secret from $STUB; stub systemctl, flock and chown record or no-op.
# DATA_DIR, /opt, /etc and the lock live in a scratch tree.
# shellcheck disable=SC2016 # code strings are expanded by the shell under test
set -eu

TESTS_DIR="$(
  unset CDPATH
  cd -- "$(dirname -- "$0")" && pwd
)"
readonly TESTS_DIR
readonly SCRIPT="$TESTS_DIR/../../build/app/instance/cryptpad-converge.sh"
# shellcheck source=lib.sh
. "$TESTS_DIR/lib.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cryptpad-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
STUB="$WORK/stub"
CALLS="$WORK/calls"
export STUB CALLS
readonly OPT="$WORK/opt"
readonly CONFIG="$WORK/etc"
readonly DATA="$WORK/data"

cat >"$WORK/bin/aws" <<'STUB'
#!/bin/sh
# aws s3 cp s3://BUCKET/KEY DEST ... copies $STUB/get/KEY to DEST ("-" is
# stdout); aws cognito-idp describe-user-pool-client prints $STUB/secret.
case "$1 $2" in
"s3 cp")
  key="${3#s3://*/}"
  [ -f "$STUB/get/$key" ] || exit 1
  if [ "$4" = "-" ]; then cat "$STUB/get/$key"; else cp "$STUB/get/$key" "$4"; fi
  ;;
"cognito-idp describe-user-pool-client")
  echo "aws $1 $2" >>"$CALLS"
  [ -z "${AWS_SECRET_FAILS:-}" ] || exit 1
  cat "$STUB/secret"
  ;;
*) exit 1 ;;
esac
STUB
cat >"$WORK/bin/systemctl" <<'STUB'
#!/bin/sh
echo "systemctl $*" >>"$CALLS"
if [ "$1" = is-active ]; then [ -z "${UNIT_INACTIVE:-}" ] || exit 3; fi
STUB
cat >"$WORK/bin/flock" <<'STUB'
#!/bin/sh
exit 0
STUB
cat >"$WORK/bin/runuser" <<'STUB'
#!/bin/sh
shift 3
exec "$@"
STUB
chmod +x "$WORK/bin/runuser"
cat >"$WORK/bin/chown" <<'STUB'
#!/bin/sh
exit 0
STUB
# GNU mv -T is what the instance runs; where mv lacks it (macOS), this shim
# stands in so the rest of the flow is still exercised.
if ! (cd "$WORK" && : >probe_a && mv -T probe_a probe_b) >/dev/null 2>&1; then
  cat >"$WORK/bin/mv" <<'STUB'
#!/bin/sh
[ "$1" = "-T" ] || exec /bin/mv "$@"
[ -L "$3" ] && rm -f "$3"
exec /bin/mv "$2" "$3"
STUB
fi
chmod +x "$WORK"/bin/*

reset() {
  rm -rf "$OPT" "$CONFIG" "$DATA" "$STUB" "$WORK/instance.env" "$WORK/drained"
  mkdir -p "$CONFIG" "$DATA" "$STUB/get/artifacts"
  : >"$CALLS"
  printf 'REGION=eu-west-1\nBUCKET=bucket\nASG_NAME=asg\nUSER_POOL_ID=pool\nDATA_DIR=%s\nAPP_PORT=3000\nRIGHTSIZE_MIN_UPTIME_HOURS=3\n' \
    "$DATA" >"$WORK/instance.env"
  printf '{"enabled":true,"list":[{"name":"cognito","client_id":"cid","client_secret":""}]}\n' \
    >"$CONFIG/sso.base.json"
  printf 'secret-one\n' >"$STUB/secret"
  printf 'messages-one\n' >"$CONFIG/messages.js"
}

# publish_dist NAME DIR: the customize.dist files a brand overrides.
publish_dist() {
  mkdir -p "$2/src/less2/include" "$2/favicon"
  printf 'light-%s\n' "$1" >"$2/src/less2/include/colortheme.less"
  printf 'dark-%s\n' "$1" >"$2/src/less2/include/colortheme-dark.less"
  for _publish_dist_f in favicon/main-favicon.png favicon/main-favicon.ico \
    favicon/alt-favicon-pad.png favicon/other.png main-favicon.png favicon.ico; do
    printf 'upstream\n' >"$2/$_publish_dist_f"
  done
}

# deliver_brand: what boot fetches into the config directory.
deliver_brand() {
  mkdir -p "$CONFIG/customize/src/less2/include"
  printf 'light-brand\n' >"$CONFIG/customize/src/less2/include/colortheme.less.append"
  printf 'dark-brand\n' >"$CONFIG/customize/src/less2/include/colortheme-dark.less.append"
  for _deliver_brand_f in CryptPad_logo.svg CryptPad_logo_grey.svg CryptPad_logo_hero.svg; do
    printf 'logo\n' >"$CONFIG/customize/$_deliver_brand_f"
  done
  printf 'png\n' >"$CONFIG/customize/favicon.png"
  printf 'ico\n' >"$CONFIG/customize/favicon.ico"
}

# Files under the data volume's customize directory, sorted.
customize_files() {
  (cd "$DATA/customize" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
}

# publish NAME: serves a bundle (node/ and app/) and points current.json at
# it; prints the bundle's sha256.
publish() {
  rm -rf "$WORK/src"
  mkdir -p "$WORK/src/node/bin" "$WORK/src/app/customize.dist" "$WORK/src/app/datastore"
  echo "$1" >"$WORK/src/app/version.txt"
  cat >"$WORK/src/app/customize.dist/application_config.js" <<'JS'
(() => {
const factory = (AppConfig) => {
    // AppConfig.surveyURL = "";
    return AppConfig;
};
})();
JS
  publish_dist "$1" "$WORK/src/app/customize.dist"
  tar -czf "$STUB/get/artifacts/$1.tar.gz" -C "$WORK/src" node app
  _publish_out="$(sha256sum "$STUB/get/artifacts/$1.tar.gz")"
  _publish_sha="${_publish_out%% *}"
  printf '{"artifact_key":"artifacts/%s.tar.gz","sha256":"%s"}' "$1" "$_publish_sha" \
    >"$STUB/get/artifacts/current.json"
  echo "$_publish_sha"
}

# converge: runs one tick; prints "exit=N". Calls land in $CALLS.
converge() {
  : >"$CALLS"
  _converge_status=0
  PATH="$WORK/bin:$PATH" INSTANCE_ENV="$WORK/instance.env" CONFIG_DIR="$CONFIG" \
    OPT_DIR="$OPT" LOCK_FILE="$WORK/lock" DRAIN_MARKER="$WORK/drained" \
    sh "$SCRIPT" >"$WORK/out" 2>&1 || _converge_status=$?
  echo "exit=$_converge_status"
}

# Release directories under /opt, one per line, sorted; the current link and
# dotfiles are not releases.
releases() {
  for _releases_dir in "$OPT"/*; do
    [ -d "$_releases_dir" ] && [ ! -L "$_releases_dir" ] || continue
    basename "$_releases_dir"
  done
}

systemctl_calls() {
  grep '^systemctl' "$CALLS" | grep -v is-active || true
}

test_fresh_install() {
  reset
  _sha="$(publish one)"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "current points at the release" "$OPT/$_sha" "$(readlink "$OPT/current")"
  assert_eq "release content" "one" "$(cat "$OPT/current/app/version.txt")"
  assert_eq ".release" "$_sha" "$(cat "$DATA/.release")"
  for _d in datastore data block blob customize; do
    assert_eq "data dir $_d" "$DATA/$_d" "$(readlink "$OPT/current/app/$_d")"
  done
  assert_eq "service enabled then restarted" "systemctl enable cryptpad.service
systemctl restart cryptpad.service" "$(systemctl_calls)"
  assert_eq "no staging leftovers" "$_sha" "$(releases)"
}

test_sso_js_carries_the_secret() {
  reset
  publish one >/dev/null
  converge >/dev/null
  assert_eq "module wrapper" "module.exports = " "$(head -c 17 "$CONFIG/sso.js")"
  _json="$(sed 's/^module.exports = //; s/;$//' "$CONFIG/sso.js")"
  assert_eq "client_secret" "secret-one" "$(printf '%s' "$_json" | jq -r '.list[0].client_secret')"
  assert_eq "rest of base kept" "cid" "$(printf '%s' "$_json" | jq -r '.list[0].client_id')"
  assert_eq "file mode" "$CONFIG/sso.js" "$(find "$CONFIG" -name sso.js -perm 640)"
  assert_eq "secret not logged" "0" "$(cat "$WORK/out" "$CALLS" | grep -c 'secret-one' || true)"
}

test_unchanged_tick_is_a_no_op() {
  reset
  _sha="$(publish one)"
  converge >/dev/null
  _sso_before="$(cat "$CONFIG/sso.js")"
  _salt_before="$(cat "$DATA/customize/application_config.js")"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "no restart or start" "" "$(systemctl_calls)"
  assert_eq "sso.js unchanged" "$_sso_before" "$(cat "$CONFIG/sso.js")"
  assert_eq "application_config unchanged" "$_salt_before" "$(cat "$DATA/customize/application_config.js")"
  assert_eq "release unchanged" "$OPT/$_sha" "$(readlink "$OPT/current")"
}

test_inactive_unit_is_started() {
  reset
  publish one >/dev/null
  converge >/dev/null
  assert_eq "exit status" "exit=0" "$(UNIT_INACTIVE=1 converge)"
  assert_eq "enabled and started, not restarted" "systemctl enable cryptpad.service
systemctl start cryptpad.service" "$(systemctl_calls)"
}

test_checksum_mismatch_keeps_the_previous_release() {
  reset
  _one="$(publish one)"
  converge >/dev/null
  publish two >/dev/null
  printf '{"artifact_key":"artifacts/two.tar.gz","sha256":"%064d"}' 7 >"$STUB/get/artifacts/current.json"
  assert_eq "exit status" "exit=1" "$(converge)"
  assert_eq "previous release live" "$OPT/$_one" "$(readlink "$OPT/current")"
  assert_eq ".release" "$_one" "$(cat "$DATA/.release")"
  assert_eq "no restart" "" "$(systemctl_calls)"
  assert_eq "nothing left behind" "$_one" "$(releases)"
}

test_empty_secret_fails_without_writing_sso_js() {
  for _secret in "" None; do
    reset
    publish one >/dev/null
    printf '%s\n' "$_secret" >"$STUB/secret"
    assert_eq "exit status for '$_secret'" "exit=1" "$(converge)"
    assert_eq "no sso.js for '$_secret'" "no" "$([ -e "$CONFIG/sso.js" ] && echo yes || echo no)"
    assert_eq "no release switched for '$_secret'" "no" "$([ -e "$OPT/current" ] && echo yes || echo no)"
    assert_eq "no restart for '$_secret'" "" "$(systemctl_calls)"
  done
}

test_failed_secret_lookup_fails() {
  reset
  publish one >/dev/null
  assert_eq "exit status" "exit=1" "$(AWS_SECRET_FAILS=1 converge)"
  assert_eq "no sso.js" "no" "$([ -e "$CONFIG/sso.js" ] && echo yes || echo no)"
}

test_application_config_is_created_once() {
  reset
  publish one >/dev/null
  converge >/dev/null
  _file="$DATA/customize/application_config.js"
  _salt="$(sed -n 's/.*AppConfig.loginSalt = "\([0-9a-f]*\)";/\1/p' "$_file")"
  assert_eq "salt is 32 bytes of hex" "64" "${#_salt}"
  assert_eq "anonymous creation off" "1" "$(grep -c 'AppConfig.disableAnonymousPadCreation = true;' "$_file")"
  assert_eq "registered only types" "1" "$(grep -c 'AppConfig.registeredOnlyTypes = AppConfig.availablePadTypes;' "$_file")"
  assert_eq "derived from the release file" "1" "$(grep -c 'surveyURL' "$_file")"
  publish two >/dev/null
  converge >/dev/null
  assert_eq "salt stable across releases" "$_salt" "$(sed -n 's/.*AppConfig.loginSalt = "\([0-9a-f]*\)";/\1/p' "$_file")"
}

test_restart_only_on_change() {
  reset
  publish one >/dev/null
  converge >/dev/null
  converge >/dev/null
  assert_eq "same release and secret" "" "$(systemctl_calls)"
  printf 'secret-two\n' >"$STUB/secret"
  converge >/dev/null
  assert_eq "rotated secret restarts" "systemctl enable cryptpad.service
systemctl restart cryptpad.service" "$(systemctl_calls)"
  publish two >/dev/null
  converge >/dev/null
  assert_eq "new release restarts" "systemctl enable cryptpad.service
systemctl restart cryptpad.service" "$(systemctl_calls)"
}

test_previous_release_is_kept() {
  reset
  _one="$(publish one)"
  converge >/dev/null
  _two="$(publish two)"
  converge >/dev/null
  assert_eq "both releases present" "$(printf '%s\n%s' "$_one" "$_two" | sort)" "$(releases)"
  _three="$(publish three)"
  converge >/dev/null
  assert_eq "oldest pruned" "$(printf '%s\n%s' "$_two" "$_three" | sort)" "$(releases)"
  assert_eq "data survives pruning" "yes" "$([ -d "$DATA/datastore" ] && echo yes || echo no)"
}

test_drain_marker_leaves_the_unit_alone() {
  reset
  publish one >/dev/null
  : >"$WORK/drained"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "no systemctl" "" "$(systemctl_calls)"
  assert_eq ".release not recorded" "no" "$([ -e "$DATA/.release" ] && echo yes || echo no)"
}

test_translations_are_installed() {
  reset
  publish one >/dev/null
  assert_eq "exit status" "exit=0" "$(converge)"
  _file="$DATA/customize/translations/messages.js"
  assert_eq "content" "messages-one" "$(cat "$_file")"
  assert_eq "file mode" "$_file" "$(find "$DATA/customize/translations" -name messages.js -perm 644)"
}

test_translations_unchanged_keep_the_file() {
  reset
  publish one >/dev/null
  converge >/dev/null
  _file="$DATA/customize/translations/messages.js"
  _inode="$(ls -i "$_file")"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "same file" "$_inode" "$(ls -i "$_file")"
  assert_eq "no restart" "" "$(systemctl_calls)"
}

test_translations_follow_the_source_without_a_restart() {
  reset
  publish one >/dev/null
  converge >/dev/null
  printf 'messages-two\n' >"$CONFIG/messages.js"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "content" "messages-two" "$(cat "$DATA/customize/translations/messages.js")"
  assert_eq "no restart" "" "$(systemctl_calls)"
  assert_eq "no leftovers" "messages.js" "$(ls "$DATA/customize/translations")"
}

test_missing_translations_source_fails() {
  reset
  publish one >/dev/null
  rm -f "$CONFIG/messages.js"
  assert_eq "exit status" "exit=1" "$(converge)"
  assert_eq "no restart" "" "$(systemctl_calls)"
}

test_brand_is_installed() {
  reset
  publish one >/dev/null
  deliver_brand
  assert_eq "exit status" "exit=0" "$(converge)"
  _dir="$DATA/customize"
  assert_eq "light theme appends to the bundle's" "light-one

light-brand" "$(cat "$_dir/src/less2/include/colortheme.less")"
  assert_eq "dark theme appends to the bundle's" "dark-one

dark-brand" "$(cat "$_dir/src/less2/include/colortheme-dark.less")"
  assert_eq "files written" ".brand-files
CryptPad_logo.svg
CryptPad_logo_grey.svg
CryptPad_logo_hero.svg
application_config.js
favicon.ico
favicon/alt-favicon-pad.png
favicon/main-favicon.ico
favicon/main-favicon.png
main-favicon.png
src/less2/include/colortheme-dark.less
src/less2/include/colortheme.less
translations/messages.js" "$(customize_files)"
  assert_eq "png favicon" "png" "$(cat "$_dir/favicon/alt-favicon-pad.png")"
  assert_eq "ico favicon" "ico" "$(cat "$_dir/favicon.ico")"
  assert_eq "file mode" "$_dir/CryptPad_logo.svg" "$(find "$_dir" -name CryptPad_logo.svg -perm 644)"
}

test_brand_unchanged_keeps_the_files() {
  reset
  publish one >/dev/null
  deliver_brand
  converge >/dev/null
  _file="$DATA/customize/src/less2/include/colortheme.less"
  _inode="$(ls -i "$_file")"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "same file" "$_inode" "$(ls -i "$_file")"
  assert_eq "no restart" "" "$(systemctl_calls)"
}

test_brand_follows_a_new_release() {
  reset
  publish one >/dev/null
  deliver_brand
  converge >/dev/null
  publish two >/dev/null
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "re-appended to the new bundle" "light-two

light-brand" "$(cat "$DATA/customize/src/less2/include/colortheme.less")"
}

test_missing_upstream_theme_does_not_block_the_service() {
  reset
  publish one >/dev/null
  deliver_brand
  printf 'extra\n' >"$CONFIG/customize/src/less2/include/gone.less.append"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "the other theme files are written" "light-one

light-brand" "$(cat "$DATA/customize/src/less2/include/colortheme.less")"
  assert_eq "nothing for the missing one" "no" "$([ -e "$DATA/customize/src/less2/include/gone.less" ] && echo yes || echo no)"
}

test_withdrawn_brand_is_removed() {
  reset
  publish one >/dev/null
  deliver_brand
  converge >/dev/null
  rm -rf "$CONFIG/customize/favicon.png" "$CONFIG/customize/favicon.ico" "$CONFIG/customize/src"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "only the logos stay" ".brand-files
CryptPad_logo.svg
CryptPad_logo_grey.svg
CryptPad_logo_hero.svg
application_config.js
translations/messages.js" "$(customize_files)"
  rm -rf "$CONFIG/customize"
  assert_eq "exit status without a brand" "exit=0" "$(converge)"
  assert_eq "nothing of the brand stays" "application_config.js
translations/messages.js" "$(customize_files)"
}

test_brand_manifest_cannot_remove_other_files() {
  reset
  publish one >/dev/null
  converge >/dev/null
  : >"$DATA/keep"
  printf '../keep\n%s\napplication_config.js\ntranslations/messages.js\n' "$DATA/keep" \
    >"$DATA/customize/.brand-files"
  assert_eq "exit status" "exit=0" "$(converge)"
  assert_eq "outside file kept" "yes" "$([ -e "$DATA/keep" ] && echo yes || echo no)"
  assert_eq "own files kept" "application_config.js
translations/messages.js" "$(customize_files)"
}

test_missing_pointer_fails() {
  reset
  assert_eq "exit status" "exit=1" "$(converge)"
}

main() {
  test_fresh_install
  test_sso_js_carries_the_secret
  test_unchanged_tick_is_a_no_op
  test_inactive_unit_is_started
  test_checksum_mismatch_keeps_the_previous_release
  test_empty_secret_fails_without_writing_sso_js
  test_failed_secret_lookup_fails
  test_application_config_is_created_once
  test_restart_only_on_change
  test_previous_release_is_kept
  test_drain_marker_leaves_the_unit_alone
  test_translations_are_installed
  test_translations_unchanged_keep_the_file
  test_translations_follow_the_source_without_a_restart
  test_missing_translations_source_fails
  test_brand_is_installed
  test_brand_unchanged_keeps_the_files
  test_brand_follows_a_new_release
  test_missing_upstream_theme_does_not_block_the_service
  test_withdrawn_brand_is_removed
  test_brand_manifest_cannot_remove_other_files
  test_missing_pointer_fails
  finish
}

main "$@"
