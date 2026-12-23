#!/usr/bin/env bash
#
# latest-upstream.sh — print the newest upstream patch of one release line.
#
# Usage: scripts/latest-upstream.sh <service> <line>
#   e.g. `latest-upstream.sh postgres 17` -> 17.12, `latest-upstream.sh mysql 8.4` -> 8.4.13.1
#
# Prints the exact upstream version without a leading `v` (the value nightly.yml passes as
# both the label and `upstream` to release.yml), or exits non-zero when nothing matches.
# The rows it is called for live in supported-lines.txt. Discovery per service:
#
#   redis      Valkey GitHub releases, non-prerelease tags `<line>.<n>`
#   mysql      mysql/mysql-server tags `mysql-<line>.<n>[.<n>]` (mysql-cluster-* never match)
#   postgres   https://ftp.postgresql.org/pub/source/ dirs `v<line>.<n>/` (betas never match)
#   mariadb    https://archive.mariadb.org/ dirs `mariadb-<line>.<n>/`
#   versitygw  versity/versitygw GitHub releases, non-prerelease tags `v<line>.<n>`
#
# The selection itself is pick_latest, which reads candidate names on stdin and does no
# network, so scripts/test.sh sources this file and tests it offline.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$here/lib.sh"

# pick_latest <line> <prefix>: from candidate names on stdin, keep `<prefix><line>.<n>[.<n>…]`
# (an optional trailing `/` allowed, for directory listings), strip the prefix and slash, and
# print the highest by version sort. Fails when nothing matches, or when the pick is not
# within <line> (the same guard as yerd-php's latest-patches.sh).
pick_latest() {
  local line="${1:?pick_latest needs a line}" prefix="${2:-}" re latest
  re="^${prefix}${line//./\\.}(\\.[0-9]+)+/?\$"
  latest="$(grep -E "$re" | sed -e "s|^${prefix}||" -e 's|/$||' | sort -V | tail -n 1 || true)"
  if [[ -z "$latest" ]]; then
    echo "latest-upstream.sh: no upstream patch found for line '$line'" >&2
    return 1
  fi
  case "$latest" in
    "$line".*) printf '%s\n' "$latest" ;;
    *) echo "latest-upstream.sh: picked '$latest' outside line '$line'" >&2; return 1 ;;
  esac
}

gh_release_tags() {
  gh api --paginate "repos/$1/releases" --jq '.[] | select(.prerelease | not) | .tag_name'
}

dir_listing() {
  curl -fsSL --retry 5 --connect-timeout 20 --max-time 120 "$1" | grep -oE 'href="[^"]+/"' | sed -e 's|^href="||' -e 's|"$||'
}

latest_upstream() {
  local svc line="${2:?usage: latest-upstream.sh <service> <line>}"
  svc="$(canonical_service "${1:?usage: latest-upstream.sh <service> <line>}")"
  case "$svc" in
    redis)     gh_release_tags valkey-io/valkey | pick_latest "$line" "" ;;
    mysql)     gh api --paginate repos/mysql/mysql-server/tags --jq '.[].name' | pick_latest "$line" "mysql-" ;;
    postgres)  dir_listing https://ftp.postgresql.org/pub/source/ | pick_latest "$line" "v" ;;
    mariadb)   dir_listing https://archive.mariadb.org/ | pick_latest "$line" "mariadb-" ;;
    versitygw) gh_release_tags versity/versitygw | pick_latest "$line" "v" ;;
    *) echo "latest-upstream.sh: no upstream discovery for '$svc'" >&2; return 1 ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  latest_upstream "$@"
fi
