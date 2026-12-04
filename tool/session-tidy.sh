#!/bin/bash
# Stop what this session started: the processes recorded in the PID file by
# tool/session-run.sh, and their descendants. Nothing else.
#
# For each recorded line:
#   - skip it if the PID is gone, or if the process now holding that PID
#     started at a different time (the PID was reused by someone else);
#   - otherwise collect the process and its descendants (recursive
#     pgrep -P, which selects by parent ID), send TERM to each by PID, wait,
#     then send KILL by PID to any still alive (each checked against its
#     start time again first).
# Processes are only ever signalled by PID with `kill <pid>`; never by name,
# command line or process group.
#
# The PID file is moved aside before it is read, so a line appended while
# this runs is kept for the next tidy. A line whose processes could not be
# stopped is put back, and the script exits 1.
#
# PID file: $SESSION_PID_FILE, default .session/pids at the repository root.
#
# bash 3.2 compatible (macOS).
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PID_FILE=${SESSION_PID_FILE:-$ROOT/.session/pids}
case $PID_FILE in
  /*) ;;
  *) PID_FILE=$ROOT/$PID_FILE ;;
esac
WAIT_SECONDS=${SESSION_TIDY_WAIT:-5}

start_time() {
  ps -o lstart= -p "$1" 2>/dev/null | awk '{$1=$1; print}'
}

# Print the PID's descendants, deepest first, one per line.
descendants() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do
    descendants "$child"
    echo "$child"
  done
}

if [ ! -s "$PID_FILE" ]; then
  rm -f "$PID_FILE"
  echo "make tidy: nothing recorded in $PID_FILE; nothing to stop."
  exit 0
fi

work=$PID_FILE.tidy.$$
mv "$PID_FILE" "$work" || exit 1

failed=0
stopped_any=0
tab=$(printf '\t')

while IFS= read -r line || [ -n "$line" ]; do
  [ -z "$line" ] && continue
  pid=${line%%"$tab"*}
  rest=${line#*"$tab"}
  recorded_start=${rest%%"$tab"*}
  command=${rest#*"$tab"}

  case $pid in
    ''|*[!0-9]*)
      echo "make tidy: skipped a malformed line: $line"
      continue ;;
  esac

  now_start=$(start_time "$pid")
  if [ -z "$now_start" ]; then
    echo "make tidy: PID $pid ($command) has already exited; skipped."
    echo "make tidy:   anything it launched that outlived it (an app whose flutter run died) cannot be found by PID; check with: ps -o pid,ppid,lstart,command -ax | grep '$ROOT'"
    continue
  fi
  if [ "$now_start" != "$recorded_start" ]; then
    echo "make tidy: PID $pid now belongs to another process (started $now_start, recorded $recorded_start); skipped, not stopped."
    continue
  fi

  # Collect the whole tree before signalling anything, with start times.
  targets=""
  for p in $(descendants "$pid") "$pid"; do
    s=$(start_time "$p")
    [ -n "$s" ] && targets="$targets$p$tab$s
"
  done

  # TERM each, by PID, deepest first.
  list=""
  while IFS="$tab" read -r p s; do
    [ -z "$p" ] && continue
    kill "$p" 2>/dev/null
    list="$list $p"
  done <<EOT
$targets
EOT
  echo "make tidy: PID $pid ($command): sent TERM to it and its descendants, by PID:$list"

  # Wait for them to go.
  waited=0
  limit=$((WAIT_SECONDS * 10))
  while [ $waited -lt $limit ]; do
    alive=0
    while IFS="$tab" read -r p s; do
      [ -z "$p" ] && continue
      [ "$(start_time "$p")" = "$s" ] && alive=1
    done <<EOT
$targets
EOT
    [ $alive -eq 0 ] && break
    sleep 0.1
    waited=$((waited + 1))
  done

  # KILL, by PID, any still alive (same process: start time unchanged).
  left=""
  while IFS="$tab" read -r p s; do
    [ -z "$p" ] && continue
    if [ "$(start_time "$p")" = "$s" ]; then
      kill -KILL "$p" 2>/dev/null
      left="$left $p"
    fi
  done <<EOT
$targets
EOT
  if [ -n "$left" ]; then
    echo "make tidy: still running after ${WAIT_SECONDS}s, sent KILL to:$left"
    sleep 0.5
    still=""
    while IFS="$tab" read -r p s; do
      [ -z "$p" ] && continue
      [ "$(start_time "$p")" = "$s" ] && still="$still $p"
    done <<EOT
$targets
EOT
    if [ -n "$still" ]; then
      echo "make tidy: could not stop:$still; kept the line for the next tidy."
      printf '%s\n' "$line" >>"$PID_FILE"
      failed=1
      continue
    fi
  fi
  echo "make tidy: stopped PID $pid ($command)."
  stopped_any=1
done <"$work"

rm -f "$work"
[ $stopped_any -eq 0 ] && [ $failed -eq 0 ] && echo "make tidy: nothing recorded was still running; nothing stopped."
exit $failed
