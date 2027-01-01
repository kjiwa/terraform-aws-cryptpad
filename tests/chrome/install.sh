#!/bin/sh
# Builds a local CryptPad whose brand is installed the way an instance installs
# it: the module's delivery objects for tests/chrome/fixture.tfvars.json, run
# through the real cryptpad-converge.sh with stub aws, systemctl and runuser.
# CRYPTPAD_WORK names the directory it builds in (default tests/chrome/.work).
#
#   ./install.sh
set -eu

readonly LOG_PREFIX="chrome-install"
readonly SOURCE_URL="https://github.com/cryptpad/cryptpad.git"
readonly KIT_URL="https://raw.githubusercontent.com/kjiwa/terraform-aws-passkey-portal"
readonly RELEASE_ID="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

HERE="$(
  unset CDPATH
  cd -- "$(dirname -- "$0")" && pwd
)"
readonly HERE
readonly REPO_ROOT="$HERE/../.."
# shellcheck source=../../scripts/common.sh
. "$REPO_ROOT/scripts/common.sh"

WORK="${CRYPTPAD_WORK:-$HERE/.work}"
mkdir -p "$WORK"
WORK="$(cd -- "$WORK" && pwd)"
readonly WORK

pinned_version() {
  _pinned="$(sed -n '/^variable "cryptpad_version"/,/^}/s/.*default *= *"\(.*\)"/\1/p' "$REPO_ROOT/variables.tf")"
  [ -n "$_pinned" ] || die "variables.tf has no default cryptpad_version"
  printf '%s\n' "$_pinned"
}

# Upstream's documented install: the tagged source, its dependencies, then the
# front-end components.
fetch_cryptpad() {
  _fetch_app="$WORK/opt/$RELEASE_ID/app"
  if [ -f "$_fetch_app/.installed-$1" ]; then
    return 0
  fi
  rm -rf "${WORK:?}/opt"
  mkdir -p "$WORK/opt/$RELEASE_ID/node"
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$1" "$SOURCE_URL" "$_fetch_app" ||
    die "could not fetch CryptPad $1"
  (cd "$_fetch_app" && npm ci --no-audit --no-fund --loglevel=error && npm run --silent install:components) ||
    die "could not install CryptPad $1"
  : >"$_fetch_app/.installed-$1"
}

fetch_kit() {
  _fetch_kit_ref="$(cat "$HERE/suite-kit.ref")"
  curl -fsSL --connect-timeout 10 --max-time 60 -o "$WORK/suite.css" \
    "$KIT_URL/$_fetch_kit_ref/web/suite.css" || die "could not fetch the suite kit at $_fetch_kit_ref"
  [ "$(head -n 1 "$WORK/suite.css")" = "/* suite-kit 1 */" ] || die "the fetched kit has no version line"
}

# Only the variables and locals are evaluated, so no provider is configured.
render_objects() {
  _render_dir="$WORK/tf"
  rm -rf "$_render_dir"
  mkdir -p "$_render_dir"
  for _render_name in locals.tf variables.tf templates build scripts; do
    ln -s "$REPO_ROOT/$_render_name" "$_render_dir/$_render_name"
  done
  jq --rawfile css "$WORK/suite.css" '. + {suite_css: $css}' "$HERE/fixture.tfvars.json" >"$_render_dir/terraform.tfvars.json"
  _render_out="$(cd "$_render_dir" && printf 'jsonencode(local.delivery_objects)\n' | terraform console -no-color 2>"$WORK/console.log")" ||
    die "terraform console could not render the delivery objects: $(cat "$WORK/console.log")"
  # Warnings share stdout with the result, which is the last line.
  printf '%s\n' "$_render_out" | tail -n 1 | jq -r 'fromjson' >"$WORK/objects.json"
}

# Instance files go where boot stages them; the rest where the converge script
# reads delivered files.
write_objects() {
  rm -rf "${WORK:?}/etc" "${WORK:?}/lib"
  _write_keys="$(jq -r 'keys[]' "$WORK/objects.json")"
  while IFS= read -r _write_key; do
    case "$_write_key" in
    *..*) die "unsafe object name $_write_key" ;;
    instance/*) _write_path="$WORK/lib/${_write_key#instance/}" ;;
    app/*) _write_path="$WORK/etc/${_write_key#app/}" ;;
    *) _write_path="$WORK/etc/$_write_key" ;;
    esac
    mkdir -p "$(dirname "$_write_path")"
    jq -r --arg key "$_write_key" '.[$key]' "$WORK/objects.json" | base64 -d >"$_write_path"
  done <<EOF
$_write_keys
EOF
}

write_stubs() {
  mkdir -p "$WORK/bin"
  cat >"$WORK/bin/aws" <<EOF
#!/bin/sh
case "\$1 \$2" in
"s3 cp") printf '{"artifact_key":"artifacts/x","sha256":"%s"}' "$RELEASE_ID" ;;
*) echo secret ;;
esac
EOF
  printf '#!/bin/sh\necho "systemctl $*"\n' >"$WORK/bin/systemctl"
  printf '#!/bin/sh\nexit 0\n' >"$WORK/bin/flock"
  printf '#!/bin/sh\nexit 0\n' >"$WORK/bin/chown"
  printf '#!/bin/sh\nshift 3\nexec "$@"\n' >"$WORK/bin/runuser"
  # The platform's mv has no -T.
  cat >"$WORK/bin/mv" <<'EOF'
#!/bin/sh
[ "$1" = "-T" ] || exec /bin/mv "$@"
[ -L "$3" ] && rm -f "$3"
exec /bin/mv "$2" "$3"
EOF
  chmod 0755 "$WORK"/bin/*
  printf 'REGION=r\nBUCKET=b\nUSER_POOL_ID=p\nDATA_DIR=%s\n' "$WORK/data" >"$WORK/instance.env"
}

# The pointer names the release directory fetch_cryptpad made, so nothing is
# downloaded.
converge() {
  mkdir -p "$WORK/data"
  PATH="$WORK/bin:$PATH" INSTANCE_ENV="$WORK/instance.env" CONFIG_DIR="$WORK/etc" \
    OPT_DIR="$WORK/opt" LOCK_FILE="$WORK/lock" DRAIN_MARKER="$WORK/drained" LIB_DIR="$WORK/lib" \
    sh "$REPO_ROOT/build/app/instance/cryptpad-converge.sh" >"$WORK/converge.log" 2>&1 ||
    die "the converge script failed: $(tail -n 5 "$WORK/converge.log")"
}

# Both origins stay on the local ports. The switcher marks the app on the
# server's own host, so every app there moves with it.
configure_server() {
  sed "s|/var/lib/cryptpad|$WORK/data|" "$WORK/etc/config.js" >"$WORK/opt/$RELEASE_ID/app/config/config.js"
  jq '.apps[].url |= sub("^https://docs[.]example[.]com"; "http://localhost:3000")' "$WORK/etc/customize/suite.json" >"$WORK/suite.json.new"
  mv -f "$WORK/suite.json.new" "$WORK/data/customize/suite.json"
}

main() {
  require git node npm terraform jq curl base64 sed
  fetch_cryptpad "$(pinned_version)"
  fetch_kit
  render_objects
  write_objects
  write_stubs
  converge
  configure_server
  log "CryptPad is built in $WORK; start it with: node tests/chrome/serve.mjs"
}

main "$@"
