#!/bin/sh
# The deploy mechanism: a pull timer needs no agent or inbound path, and a
# Spot replacement converges itself. Every tick, under an exclusive lock:
# fetch the release pointer (current.json); if it names a release that is not
# installed, download, verify and extract it beside the previous one; prepare
# the app (persistent data links, application_config.js, translations, brand,
# instance name, sso.js); switch
# /opt/cryptpad/current atomically; restart cryptpad.service only when the
# release, the instance name or the rendered sso.js changed, or start it if it
# is not running (cryptpad.service is never enabled by boot). Any failure exits non-zero with
# the previous release still live; DATA_DIR/.release is written last, so a
# half-applied tick is retried whole.
#
# Fires on cryptpad-converge.timer. Sources /etc/cryptpad/instance.env,
# written by boot.
set -eu

readonly INSTANCE_ENV="${INSTANCE_ENV:-/etc/cryptpad/instance.env}"
readonly CONFIG_DIR="${CONFIG_DIR:-/etc/cryptpad}"
readonly OPT_DIR="${OPT_DIR:-/opt/cryptpad}"
# Where boot stages the delivered instance files.
readonly LIB_DIR="${LIB_DIR:-/usr/local/lib/cryptpad}"
readonly LOCK_FILE="${LOCK_FILE:-/run/cryptpad-converge.lock}"
readonly ARTIFACT_PREFIX="artifacts"
readonly CRYPTPAD_USER="cryptpad"
readonly DRAIN_MARKER="${DRAIN_MARKER:-/run/cryptpad-drained}"
readonly SERVICE="cryptpad.service"
readonly DATA_SUBDIRS="datastore data block blob customize"
readonly CURRENT_LINK="$OPT_DIR/current"
readonly SSO_FILE="$CONFIG_DIR/sso.js"
readonly SUITE_FILE="$CONFIG_DIR/customize/suite.json"

# Set when the release, sso.js or the instance name changed in this tick;
# drives the restart.
RELEASE_CHANGED=0
SSO_CHANGED=0
NAME_CHANGED=0

AWS_USE_DUALSTACK_ENDPOINT=true
export AWS_USE_DUALSTACK_ENDPOINT

log() {
  echo "[converge] $*"
}

fail() {
  echo "[converge] ERROR: $*" >&2
  exit 1
}

load_env() {
  [ -f "$INSTANCE_ENV" ] || fail "$INSTANCE_ENV not found; boot incomplete"
  # shellcheck disable=SC1090
  . "$INSTANCE_ENV"
  [ -n "${REGION:-}" ] || fail "REGION missing from $INSTANCE_ENV"
  [ -n "${BUCKET:-}" ] || fail "BUCKET missing from $INSTANCE_ENV"
  [ -n "${USER_POOL_ID:-}" ] || fail "USER_POOL_ID missing from $INSTANCE_ENV"
  [ -n "${DATA_DIR:-}" ] || fail "DATA_DIR missing from $INSTANCE_ENV"
}

# Raising data_volume_size_gib grows the volume in place, but not the filesystem
# on it. resize2fs changes nothing on a filesystem that already fills its volume,
# and a failure must not hold back a release.
grow_data_filesystem() {
  if ! _grow_data_filesystem_dev="$(findmnt -n -o SOURCE "$DATA_DIR")" ||
    ! resize2fs "$_grow_data_filesystem_dev" >/dev/null 2>&1; then
    log "WARNING: could not grow the filesystem on $DATA_DIR"
  fi
}

# Not part of the AL2023 base image.
ensure_jq() {
  command -v jq >/dev/null 2>&1 && return 0
  log "Installing jq..."
  dnf install -y jq
}

# ---- release ----

# Prints the pointer JSON after validating its fields.
fetch_pointer() {
  _fetch_pointer_json="$(aws s3 cp "s3://$BUCKET/$ARTIFACT_PREFIX/current.json" - \
    --region "$REGION")" || fail "could not fetch $ARTIFACT_PREFIX/current.json"
  _fetch_pointer_key="$(printf '%s' "$_fetch_pointer_json" | jq -r '.artifact_key // empty')"
  _fetch_pointer_sha="$(printf '%s' "$_fetch_pointer_json" | jq -r '.sha256 // empty')"
  [ -n "$_fetch_pointer_key" ] || fail "current.json has no artifact_key"
  case "$_fetch_pointer_sha" in
  *[!0-9a-f]* | "") fail "current.json sha256 is not a hex digest" ;;
  esac
  [ "${#_fetch_pointer_sha}" -eq 64 ] || fail "current.json sha256 is not 64 characters"
  printf '%s\n' "$_fetch_pointer_json"
}

file_sha256() {
  _file_sha256_out="$(sha256sum "$1")"
  printf '%s\n' "${_file_sha256_out%% *}"
}

# $1 = artifact key, $2 = expected sha256, $3 = destination release dir.
# Extracts into a staging directory and renames it into place, so a failed
# download, checksum or extraction never leaves a partial release.
install_release() {
  _install_release_work="$OPT_DIR/.incoming-$2"
  rm -rf "$_install_release_work"
  mkdir -p "$_install_release_work"
  log "Downloading $1..."
  aws s3 cp "s3://$BUCKET/$1" "$_install_release_work/bundle.tar.gz" --region "$REGION" ||
    fail "could not download $1"
  _install_release_got="$(file_sha256 "$_install_release_work/bundle.tar.gz")"
  [ "$_install_release_got" = "$2" ] || fail "checksum mismatch for $1; discarding"
  mkdir "$_install_release_work/release"
  tar -xzf "$_install_release_work/bundle.tar.gz" -C "$_install_release_work/release" ||
    fail "could not extract $1"
  [ -d "$_install_release_work/release/app" ] && [ -d "$_install_release_work/release/node" ] ||
    fail "$1 lacks node/ or app/"
  rm -rf "$3"
  mv "$_install_release_work/release" "$3"
  rm -rf "$_install_release_work"
}

# Repoints the link with a rename, which replaces it atomically; an in-place
# `ln -sfn` unlinks first and leaves a window with no current release.
activate_release() {
  rm -f "$CURRENT_LINK.new"
  ln -s "$1" "$CURRENT_LINK.new"
  mv -T "$CURRENT_LINK.new" "$CURRENT_LINK"
}

# Keeps the new release and the one it replaced.
prune_releases() {
  for _prune_releases_dir in "$OPT_DIR"/*; do
    [ -d "$_prune_releases_dir" ] && [ ! -L "$_prune_releases_dir" ] || continue
    [ "$_prune_releases_dir" = "$1" ] && continue
    [ "$_prune_releases_dir" = "$2" ] && continue
    log "Pruning old release $_prune_releases_dir"
    rm -rf "$_prune_releases_dir"
  done
}

# ---- app preparation ----

# The customize directory is writable by the service, so everything inside it is
# written as that user: a planted symlink then reaches nothing root-only.
as_app() {
  runuser -u "$CRYPTPAD_USER" -- "$@"
}

# $1 = destination, $2 = label; content on stdin. Replaces the file atomically
# and only when it differs.
install_app_file() {
  _install_app_tmp="$1.tmp.$$"
  as_app mkdir -p "$(dirname "$1")"
  as_app tee "$_install_app_tmp" >/dev/null
  if as_app cmp -s "$_install_app_tmp" "$1"; then
    as_app rm -f "$_install_app_tmp"
    return 0
  fi
  as_app chmod 0644 "$_install_app_tmp"
  as_app mv -f "$_install_app_tmp" "$1"
  log "Installed $2"
}

# $1 = release dir. Persistent state lives under DATA_DIR; the release only
# carries symlinks to it.
link_data() {
  for _link_data_name in $DATA_SUBDIRS; do
    mkdir -p "$DATA_DIR/$_link_data_name"
    chown "$CRYPTPAD_USER:$CRYPTPAD_USER" "$DATA_DIR/$_link_data_name"
    if [ ! -L "$1/app/$_link_data_name" ]; then
      rm -rf "${1:?}/app/$_link_data_name"
      ln -s "$DATA_DIR/$_link_data_name" "$1/app/$_link_data_name"
    fi
  done
}

random_hex() {
  _random_hex_out="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
  [ "${#_random_hex_out}" -eq 64 ] || fail "could not generate a random value"
  printf '%s\n' "$_random_hex_out"
}

# $1 = release dir. Created once from the release's own file, so later
# upstream defaults stay visible; the file is never rewritten, because the
# login salt cannot change without invalidating every account.
ensure_application_config() {
  _ensure_ac_dest="$DATA_DIR/customize/application_config.js"
  [ -f "$_ensure_ac_dest" ] && return 0
  _ensure_ac_src="$1/app/customize.dist/application_config.js"
  [ -f "$_ensure_ac_src" ] || fail "$_ensure_ac_src not found"
  _ensure_ac_salt="$(random_hex)"
  _ensure_ac_staged="$OPT_DIR/.application_config.$$"
  awk -v salt="$_ensure_ac_salt" '/^[[:space:]]*return AppConfig;/ { print "    AppConfig.loginSalt = \"" salt "\";"; print "    AppConfig.disableAnonymousPadCreation = true;"; print "    AppConfig.registeredOnlyTypes = AppConfig.availablePadTypes;" } { print }' \
    "$_ensure_ac_src" >"$_ensure_ac_staged"
  grep -q 'AppConfig.loginSalt' "$_ensure_ac_staged" || {
    rm -f "$_ensure_ac_staged"
    fail "$_ensure_ac_src has no 'return AppConfig;' to extend"
  }
  install_app_file "$_ensure_ac_dest" application_config.js <"$_ensure_ac_staged"
  rm -f "$_ensure_ac_staged"
}

suite_title() {
  jq -er '.title' "$SUITE_FILE"
}

# $1 = the translation file to extend, $2 = the release's strings for it.
# Prints the file with those strings renamed to the suite's.
renamed_translations() {
  _renamed_title="$(suite_title)" || return 1
  jq -j --arg title "$_renamed_title" --rawfile source "$1" \
    -f "$LIB_DIR/brand-messages.jq" "$2"
}

# $1 = release dir, $2 = language. A person's chosen language loads its own
# override, so each one carries the suite's names.
renamed_language() {
  renamed_translations "$1/app/customize.dist/translations/messages.$2.js" \
    "$1/app/www/common/translations/messages.$2.json"
}

# $1 = release dir. Prints the override of each language the release offers.
language_targets() {
  [ -f "$SUITE_FILE" ] || return 0
  _language_targets_names="$(sed -n "/^var map = {/,/^};/s/^[[:space:]]*'\([^']*\)':.*/\1/p" \
    "$1/app/customize.dist/messages.js")" || {
    log "WARNING: cannot read the release's languages; they keep CryptPad's names" >&2
    return 0
  }
  while IFS= read -r _language_targets_name; do
    case "$_language_targets_name" in
    "" | *[!A-Za-z0-9_-]*) continue ;;
    esac
    if renamed_language "$1" "$_language_targets_name" >/dev/null 2>&1; then
      printf 'translations/messages.%s.js\n' "$_language_targets_name"
    else
      log "WARNING: cannot rename the $_language_targets_name translations; the release's own stay" >&2
    fi
  done <<EOF
$_language_targets_names
EOF
}

# $1 = release dir. Writes the translation override into the data volume's
# customize directory. The browser fetches it, so a change needs no restart.
install_translations() {
  _install_tr_src="$CONFIG_DIR/messages.js"
  [ -f "$_install_tr_src" ] || fail "$_install_tr_src not found"
  _install_tr_staged="$OPT_DIR/.messages.$$"
  if [ -f "$SUITE_FILE" ]; then
    if renamed_translations "$CONFIG_DIR/messages.js" "$1/app/www/common/translations/messages.json" >"$_install_tr_staged"; then
      _install_tr_src="$_install_tr_staged"
    else
      log "WARNING: could not rename the release's translations; they keep CryptPad's names"
    fi
  fi
  install_app_file "$DATA_DIR/customize/translations/messages.js" translations <"$_install_tr_src"
  rm -f "$_install_tr_staged"
}

# $1 = release dir, $2 = target. Prints the release's file with the edits the
# patch list holds for the target; fails when an anchor is gone.
patched_content() {
  _patched_source="$(jq -er --arg target "$2" '.[] | select(.target == $target) | .source' \
    "$LIB_DIR/brand-patches.json")" || return 1
  _patched_title="$(suite_title)" || return 1
  jq -j --arg target "$2" --arg title "$_patched_title" --rawfile source "$1/app/$_patched_source" \
    -f "$LIB_DIR/brand-patch.jq" "$LIB_DIR/brand-patches.json"
}

# $1 = release dir. Prints the suite's files and each release file that still
# takes its patch.
suite_targets() {
  [ -f "$SUITE_FILE" ] || return 0
  for _suite_targets_own in "$CONFIG_DIR/customize"/suite*; do
    printf '%s\n' "${_suite_targets_own##*/}"
  done
  _suite_targets_names="$(jq -r '.[].target' "$LIB_DIR/brand-patches.json")" ||
    fail "could not read brand-patches.json"
  while IFS= read -r _suite_targets_name; do
    if patched_content "$1" "$_suite_targets_name" >/dev/null; then
      printf '%s\n' "$_suite_targets_name"
    else
      log "WARNING: cannot patch $_suite_targets_name; the release's own file stays" >&2
    fi
  done <<EOF
$_suite_targets_names
EOF
}

# $1 = release dir. Prints, relative to the customize directory, each file the
# delivered brand overrides. Favicons take the names the release ships.
brand_targets() {
  _brand_targets_src="$CONFIG_DIR/customize"
  _brand_targets_dist="$1/app/customize.dist"
  [ -d "$_brand_targets_src" ] || return 0
  _brand_targets_less="$(cd "$_brand_targets_src" && find . -type f -name '*.less.append')"
  while IFS= read -r _brand_targets_name; do
    [ -n "$_brand_targets_name" ] || continue
    _brand_targets_name="${_brand_targets_name#./}"
    _brand_targets_name="${_brand_targets_name%.append}"
    if [ -f "$_brand_targets_dist/$_brand_targets_name" ]; then
      printf '%s\n' "$_brand_targets_name"
    else
      log "WARNING: the release has no $_brand_targets_name; theme not applied to it" >&2
    fi
  done <<EOF
$_brand_targets_less
EOF
  suite_targets "$1"
  language_targets "$1"
  for _brand_targets_file in "$_brand_targets_src"/fonts/*.woff2; do
    if [ -f "$_brand_targets_file" ]; then
      printf '%s\n' "${_brand_targets_file#"$_brand_targets_src"/}"
    fi
  done
  for _brand_targets_name in CryptPad_logo.svg CryptPad_logo_grey.svg CryptPad_logo_hero.svg; do
    if [ -f "$_brand_targets_src/$_brand_targets_name" ]; then
      printf '%s\n' "$_brand_targets_name"
    fi
  done
  if [ -f "$_brand_targets_src/favicon.png" ]; then
    for _brand_targets_file in "$_brand_targets_dist"/favicon/main-favicon*.png \
      "$_brand_targets_dist"/favicon/alt-favicon*.png "$_brand_targets_dist"/main-favicon.png; do
      if [ -f "$_brand_targets_file" ]; then
        printf '%s\n' "${_brand_targets_file#"$_brand_targets_dist"/}"
      fi
    done
  fi
  if [ -f "$_brand_targets_src/favicon.ico" ]; then
    for _brand_targets_file in "$_brand_targets_dist"/favicon/*.ico "$_brand_targets_dist"/favicon.ico; do
      if [ -f "$_brand_targets_file" ]; then
        printf '%s\n' "${_brand_targets_file#"$_brand_targets_dist"/}"
      fi
    done
  fi
}

# $1 = the current targets. Deletes what an earlier tick wrote and this one
# does not. The service user can write the list, so it is not trusted to name
# anything outside the brand.
remove_stale_brand_files() {
  _remove_stale_list="$DATA_DIR/customize/.brand-files"
  [ -f "$_remove_stale_list" ] || return 0
  _remove_stale_names="$(as_app cat "$_remove_stale_list")"
  while IFS= read -r _remove_stale_name; do
    case "$_remove_stale_name" in
    "" | /* | *..* | application_config.js | translations/messages.js) continue ;;
    translations/messages.*.js) ;;
    translations/*) continue ;;
    esac
    printf '%s\n' "$1" | grep -qxF -- "$_remove_stale_name" && continue
    as_app rm -f "$DATA_DIR/customize/$_remove_stale_name"
    log "Removed $_remove_stale_name"
  done <<EOF
$_remove_stale_names
EOF
}

# $1 = the current targets.
record_brand_files() {
  _record_brand_list="$DATA_DIR/customize/.brand-files"
  if [ -z "$1" ]; then
    as_app rm -f "$_record_brand_list"
    return 0
  fi
  printf '%s\n' "$1" | as_app tee "$_record_brand_list.tmp.$$" >/dev/null
  as_app mv -f "$_record_brand_list.tmp.$$" "$_record_brand_list"
}

# $1 = release dir, $2 = target. A stylesheet with additions is the release's
# file followed by them; then come delivered files, favicons under the
# release's names and patched release files.
brand_content() {
  if [ -f "$CONFIG_DIR/customize/$2.append" ]; then
    cat "$1/app/customize.dist/$2"
    echo
    cat "$CONFIG_DIR/customize/$2.append"
  elif [ -f "$CONFIG_DIR/customize/$2" ]; then
    cat "$CONFIG_DIR/customize/$2"
  else
    case "$2" in
    *.png) cat "$CONFIG_DIR/customize/favicon.png" ;;
    *.ico) cat "$CONFIG_DIR/customize/favicon.ico" ;;
    translations/messages.*.js)
      _brand_content_lang="${2#translations/messages.}"
      renamed_language "$1" "${_brand_content_lang%.js}"
      ;;
    *) patched_content "$1" "$2" ;;
    esac
  fi
}

# $1 = release dir, $2 = target.
write_brand_file() {
  _write_brand_staged="$OPT_DIR/.brand.$$"
  brand_content "$1" "$2" >"$_write_brand_staged"
  install_app_file "$DATA_DIR/customize/$2" "$2" <"$_write_brand_staged"
  rm -f "$_write_brand_staged"
}

# $1 = release dir. Runs every tick, so a new release's theme files get the
# additions again. The list is recorded before the writes, so a failed tick
# leaves no file that a later one cannot remove.
install_brand() {
  _install_brand_targets="$(brand_targets "$1")"
  remove_stale_brand_files "$_install_brand_targets"
  record_brand_files "$_install_brand_targets"
  while IFS= read -r _install_brand_name; do
    [ -n "$_install_brand_name" ] || continue
    write_brand_file "$1" "$_install_brand_name"
  done <<EOF
$_install_brand_targets
EOF
}

# Names the instance after the suite with the decree the admin panel writes,
# which the server reads when it starts.
set_instance_name() {
  [ -f "$SUITE_FILE" ] || return 0
  _set_name="$(jq -er '.name' "$SUITE_FILE")" || fail "suite.json has no name"
  _set_name_file="$DATA_DIR/decrees/decree.ndjson"
  _set_name_all=""
  if [ -f "$_set_name_file" ]; then
    _set_name_all="$(jq -Rr 'fromjson? | select(.[0] == "SET_INSTANCE_NAME") | .[1][0]' \
      "$_set_name_file")" || fail "could not read $_set_name_file"
  fi
  _set_name_last="$(printf '%s\n' "$_set_name_all" | tail -n 1)"
  [ "$_set_name_last" = "$_set_name" ] && return 0
  _set_name_line="$(jq -cn --arg name "$_set_name" \
    '["SET_INSTANCE_NAME", [$name], "", (now * 1000 | floor)]')" || fail "could not build the decree"
  as_app mkdir -p "$DATA_DIR/decrees"
  printf '%s\n' "$_set_name_line" | as_app tee -a "$_set_name_file" >/dev/null
  NAME_CHANGED=1
  log "Set the instance name"
}

# Fetches the app client's secret. Stdout only; never logged.
client_secret() {
  _client_secret_id="$(jq -r '.list[0].client_id // empty' "$CONFIG_DIR/sso.base.json")"
  [ -n "$_client_secret_id" ] || fail "sso.base.json has no list[0].client_id"
  _client_secret_out="$(aws cognito-idp describe-user-pool-client \
    --user-pool-id "$USER_POOL_ID" --client-id "$_client_secret_id" \
    --query UserPoolClient.ClientSecret --output text --region "$REGION")" ||
    fail "could not describe the user pool client"
  case "$_client_secret_out" in
  "" | None | null) fail "the user pool client has no secret" ;;
  esac
  printf '%s' "$_client_secret_out"
}

# Writes sso.js (base config plus the client secret) atomically, root:cryptpad
# 0640, and flags SSO_CHANGED when the content differs. The secret reaches jq
# on stdin, so it is in no argument list.
render_sso() {
  _render_sso_secret="$(client_secret)"
  _render_sso_tmp="$SSO_FILE.tmp.$$"
  _render_sso_json="$(printf '%s' "$_render_sso_secret" |
    jq --rawfile secret /dev/stdin '.list[0].client_secret = $secret' "$CONFIG_DIR/sso.base.json")" || {
    rm -f "$_render_sso_tmp"
    fail "could not render sso.js"
  }
  (umask 077 && printf 'module.exports = %s;\n' "$_render_sso_json" >"$_render_sso_tmp")
  chmod 0640 "$_render_sso_tmp"
  chown "root:$CRYPTPAD_USER" "$_render_sso_tmp"
  if [ -f "$SSO_FILE" ] && cmp -s "$_render_sso_tmp" "$SSO_FILE"; then
    rm -f "$_render_sso_tmp"
    return 0
  fi
  mv -f "$_render_sso_tmp" "$SSO_FILE"
  SSO_CHANGED=1
  log "Rendered sso.js"
}

# ---- service ----

apply_service_state() {
  if [ "$RELEASE_CHANGED" -eq 1 ] || [ "$SSO_CHANGED" -eq 1 ] || [ "$NAME_CHANGED" -eq 1 ]; then
    log "Changes applied; restarting $SERVICE."
    systemctl enable "$SERVICE"
    systemctl restart "$SERVICE"
  elif ! systemctl is-active --quiet "$SERVICE"; then
    log "$SERVICE not running; starting it."
    systemctl enable "$SERVICE"
    systemctl start "$SERVICE"
  else
    log "No changes; $SERVICE already running."
  fi
}

record_release() {
  printf '%s\n' "$1" >"$DATA_DIR/.release.tmp.$$"
  mv -f "$DATA_DIR/.release.tmp.$$" "$DATA_DIR/.release"
}

# $1 = pointer JSON.
converge_release() {
  _converge_sha="$(printf '%s' "$1" | jq -r '.sha256')"
  _converge_key="$(printf '%s' "$1" | jq -r '.artifact_key')"
  _converge_dir="$OPT_DIR/$_converge_sha"
  _converge_prev=""
  [ -L "$CURRENT_LINK" ] && _converge_prev="$(readlink "$CURRENT_LINK")"
  _converge_recorded=""
  [ -f "$DATA_DIR/.release" ] && _converge_recorded="$(cat "$DATA_DIR/.release")"

  mkdir -p "$OPT_DIR"
  rm -rf "$OPT_DIR"/.incoming-*
  if [ ! -d "$_converge_dir" ]; then
    install_release "$_converge_key" "$_converge_sha" "$_converge_dir"
  fi
  link_data "$_converge_dir"
  ensure_application_config "$_converge_dir"
  # render_sso calls AWS and can fail, so it runs before anything that changes
  # what the running release serves.
  render_sso
  install_translations "$_converge_dir"
  install_brand "$_converge_dir"
  set_instance_name

  if [ "$_converge_prev" != "$_converge_dir" ]; then
    activate_release "$_converge_dir"
    log "Release $_converge_sha is now current."
    RELEASE_CHANGED=1
    prune_releases "$_converge_dir" "$_converge_prev"
  elif [ "$_converge_recorded" != "$_converge_sha" ]; then
    RELEASE_CHANGED=1
  fi
  # A drained instance is about to be reclaimed: a restart would reopen the
  # data volume the Spot drain just quiesced.
  if [ -e "$DRAIN_MARKER" ]; then
    log "Spot drain in progress; leaving $SERVICE alone."
    return 0
  fi
  apply_service_state
  record_release "$_converge_sha"
}

main() {
  trap 'rm -rf "$OPT_DIR"/.incoming-*' EXIT
  load_env
  grow_data_filesystem
  ensure_jq
  _main_pointer="$(fetch_pointer)"
  converge_release "$_main_pointer"
}

# Exclusive, non-blocking lock: an overlapping invocation skips rather than
# queues behind an in-flight run. CRYPTPAD_CONVERGE_SOURCE_ONLY lets tests load
# the functions without running a tick.
if [ "${CRYPTPAD_CONVERGE_SOURCE_ONLY:-0}" != 1 ]; then
  (
    flock -n 9 || {
      log "another run is already in progress; exiting"
      exit 0
    }
    main "$@"
  ) 9>"$LOCK_FILE"
fi
