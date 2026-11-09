#!/bin/zsh
# Renders the app screens into $TMPDIR/holo-screens/app-shots (or $HOLO_SHOTS_DIR).
# Picks a time zone where the local hour is 19:xx so Home greets "Good
# evening" (the app reads the wall clock).
set -e
cd "$(dirname "$0")/../.."
utc_hour=$(date -u +%H)
offset=$(( (19 - 10#$utc_hour + 24) % 24 ))
if (( offset > 12 )); then offset=$(( offset - 24 )); fi
# POSIX TZ strings invert the sign: "UTC-5" means UTC+5.
if (( offset >= 0 )); then tz="UTC-$offset"; else tz="UTC$(( -offset ))"; fi
echo "TZ=$tz (local hour 19)"
if (( $# == 0 )); then set -- test/screens; fi
# HOLO_SHOTS_DIR=/some/dir ./test/screens/run_screens.sh … writes elsewhere.
extra=()
if [[ -n "$HOLO_SHOTS_DIR" ]]; then extra=(--dart-define=HOLO_SHOTS_DIR="$HOLO_SHOTS_DIR"); fi

# One render at a time: concurrent `flutter test` runs contend for the tool
# cache and sit at 0 % CPU for minutes. mkdir is atomic, so it is the lock;
# a lock whose owner process is gone is stale and gets removed.
tmp="${TMPDIR:-/tmp}"
mkdir -p "$tmp"
lock="$tmp/holo-screens.lock"
until mkdir "$lock" 2>/dev/null; do
  owner=$(cat "$lock/pid" 2>/dev/null || true)
  if [[ -n "$owner" ]] && ! kill -0 "$owner" 2>/dev/null; then
    echo "stale lock (pid $owner is gone), removing"
    rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null || true
    continue
  fi
  echo "$(date +%H:%M:%S) waiting for the render lock (held by pid ${owner:-?})…"
  sleep 10
done
echo $$ > "$lock/pid"
trap 'rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null' EXIT INT TERM

TZ="$tz" flutter test --tags screens --dart-define=HOLO_SCREENS=1 "${extra[@]}" "$@"
