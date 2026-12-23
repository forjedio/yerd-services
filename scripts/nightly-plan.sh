#!/usr/bin/env bash
#
# nightly-plan.sh — decide which newest-upstream patches the nightly must build. NO
# NETWORK: it reads the patches resolved this run and the live services.json, and writes
# a scripts/dispatch-queue.sh queue file to stdout, so it is unit-tested offline in
# scripts/test.sh.
#
# Usage:
#   nightly-plan.sh --latest <file> --listing <services.json> [--force]
#
#   --latest   one `<service> <line> <patch>` row per release line resolved this run
#              (whitespace-separated; blank lines and `#` comments ignored).
#   --listing  the live services.json from the `services` release.
#   --force    build every row, even when its label is already published.
#
# A row needs a build when the label <patch> is absent from
# `.services[<canonical service>].versions[].version`. Labels are exact upstream patches,
# so the label and the upstream are the same value. Each build is printed as one line:
#   -f action=build -f service=<svc> -f version=<patch> -f upstream=<patch> -f targets=all
# sorted and de-duplicated (`valkey` and `redis` are the same slot) for determinism.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$here/lib.sh"

latest="" listing="" force=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --latest)  latest="${2:?--latest needs a value}"; shift 2 ;;
    --listing) listing="${2:?--listing needs a value}"; shift 2 ;;
    --force)   force=true; shift ;;
    *) echo "nightly-plan.sh: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

[[ -n "$latest" ]]  || { echo "nightly-plan.sh: --latest is required" >&2; exit 2; }
[[ -n "$listing" ]] || { echo "nightly-plan.sh: --listing is required" >&2; exit 2; }
[[ -f "$latest" ]]  || { echo "nightly-plan.sh: no such file: $latest" >&2; exit 2; }
[[ -f "$listing" ]] || { echo "nightly-plan.sh: no such file: $listing" >&2; exit 2; }
jq -e '.services | type == "object"' "$listing" >/dev/null \
  || { echo "nightly-plan.sh: $listing is not a services.json listing" >&2; exit 1; }

published() {
  jq -e --arg s "$1" --arg v "$2" \
    'any(.services[$s].versions[]?; .version == $v)' "$listing" >/dev/null
}

queue=()
while read -r svc _line patch _rest || [[ -n "${svc:-}" ]]; do
  [[ -z "${svc:-}" || "$svc" == \#* ]] && continue
  [[ -n "${patch:-}" ]] || { echo "nightly-plan.sh: malformed row for '$svc'" >&2; exit 1; }
  svc="$(canonical_service "$svc")"
  if [[ "$force" == true ]] || ! published "$svc" "$patch"; then
    queue+=("-f action=build -f service=$svc -f version=$patch -f upstream=$patch -f targets=all")
  fi
done < "$latest"

if [[ ${#queue[@]} -gt 0 ]]; then
  printf '%s\n' "${queue[@]}" | LC_ALL=C sort -u
fi
