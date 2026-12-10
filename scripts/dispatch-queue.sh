#!/usr/bin/env bash
# dispatch-queue.sh — run several release.yml dispatches one after another.
#
# GitHub concurrency groups keep at most ONE pending run: release.yml's `services-release`
# group (shared with cdn-sync.yml) silently cancels every queued dispatch except the newest.
# This script waits until nothing in that group is active, dispatches the next job, waits
# for it to appear and finish, then moves on.
#
# Usage: scripts/dispatch-queue.sh <queue-file>
#   queue file: one dispatch per line, as the `-f key=value` args to `gh workflow run release.yml`.
#   Blank lines and lines starting with # are ignored. Example line:
#     -f action=build -f service=postgres -f version=17.12 -f upstream=17.12
set -euo pipefail

queue="${1:?usage: $0 <queue-file>}"
poll="${POLL_SECONDS:-60}"

active_runs() {
  # Any run of either workflow sharing the services-release group that hasn't completed.
  for wf in release.yml cdn-sync.yml; do
    gh run list -w "$wf" -L 20 --json databaseId,status \
      -q '.[] | select(.status != "completed") | .databaseId'
  done
}

wait_idle() {
  while [[ -n "$(active_runs)" ]]; do
    echo "   … group busy ($(active_runs | tr '\n' ' ')), waiting ${poll}s"
    sleep "$poll"
  done
}

latest_id() { gh run list -w release.yml -L 1 --json databaseId -q '.[0].databaseId'; }

results=()
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ -z "${line// }" || "$line" =~ ^[[:space:]]*# ]] && continue
  echo ">> waiting for an idle group before: $line"
  wait_idle

  before="$(latest_id)"
  # shellcheck disable=SC2086  # the line is intentionally word-split into -f args
  gh workflow run release.yml $line
  # Wait for the new run to register.
  id="$before"
  while [[ "$id" == "$before" ]]; do sleep 5; id="$(latest_id)"; done
  echo "   dispatched run $id"

  gh run watch "$id" --interval "$poll" --exit-status >/dev/null 2>&1 || true
  concl="$(gh run view "$id" --json conclusion -q .conclusion)"
  echo "   run $id: $concl"
  results+=("$concl  run $id  $line")
done < "$queue"

echo
echo "== summary"
printf '%s\n' "${results[@]}"
