#!/bin/bash
# Runs a Gradle build again when a library would not download, up to three
# times more. Maven Central turns away some of CI's runners for a while, and
# Gradle gives up on the first answer it takes for final. A build that fails
# for any other reason fails at once.
#
#   Scripts/retry-downloads.sh ./gradlew lint
set -uo pipefail

LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

for wait in 30 60 120 0; do
    "$@" 2>&1 | tee "$LOG"
    status=${PIPESTATUS[0]}
    [ "$status" = 0 ] && exit 0
    [ "$wait" = 0 ] && break
    grep -qE "was not found in any of the following sources|Could not (GET|HEAD|download) |Received status code (429|5[0-9][0-9])" "$LOG" || break
    echo "A library would not download; trying again in $wait seconds." >&2
    sleep "$wait"
done
exit "$status"
