#!/bin/sh
# Tests the CloudFront function that sends browsers from the root to the suite
# home, under Node.
set -eu

main() {
  _main_dir="$(
    unset CDPATH
    cd -- "$(dirname -- "$0")" && pwd
  )"
  node --test "$_main_dir/home_redirect.test.mjs"
}

main "$@"
