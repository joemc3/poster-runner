#!/bin/bash
# Start a long-running command for this session and record its process ID,
# so `make tidy` can stop exactly what this session started and nothing else.
#
#   tool/session-run.sh <command> [args...]
#
# The command runs in the background (nohup, stdin from /dev/null) in the
# caller's working directory. Its output goes to a log file under the logs
# directory next to the PID file. One line is appended to the PID file:
#
#   <pid> TAB <start time, as ps -o lstart= gives it> TAB <command>
#
# The start time lets tool/session-tidy.sh tell this process from a later,
# unrelated process that got the same PID.
#
# PID file: $SESSION_PID_FILE, default .session/pids at the repository root.
# Logs:     <directory of the PID file>/logs/
#
# bash 3.2 compatible (macOS).
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PID_FILE=${SESSION_PID_FILE:-$ROOT/.session/pids}
case $PID_FILE in
  /*) ;;
  *) PID_FILE=$ROOT/$PID_FILE ;;
esac
LOG_DIR=$(dirname "$PID_FILE")/logs

if [ $# -eq 0 ]; then
  echo "usage: tool/session-run.sh <command> [args...]" >&2
  exit 2
fi

mkdir -p "$LOG_DIR" || exit 1

name=$(printf '%s' "$(basename "$1")" | tr -c 'A-Za-z0-9._-' '_')
log=$LOG_DIR/$(date +%Y%m%d-%H%M%S)-$name-$$.log

nohup "$@" >"$log" 2>&1 </dev/null &
pid=$!

# The start time, with runs of spaces collapsed so it compares reliably.
start=$(ps -o lstart= -p "$pid" 2>/dev/null | awk '{$1=$1; print}')
if [ -z "$start" ]; then
  echo "session-run: $* exited at once; nothing recorded. Log: $log" >&2
  exit 1
fi

# Newlines and tabs in the command would break the one-line record.
printf '%s\t%s\t%s\n' "$pid" "$start" "$(printf '%s ' "$@" | tr '\t\n' '  ' | sed 's/ $//')" >>"$PID_FILE"

echo "session-run: started PID $pid: $*"
echo "session-run: log $log"
echo "session-run: recorded in $PID_FILE; make tidy stops it"
