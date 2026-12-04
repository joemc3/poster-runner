#!/bin/bash
# Test for tool/session-run.sh and `make tidy` (tool/session-tidy.sh), with
# stand-in processes (sleep) and a temporary PID file. Never touches
# .session/pids and never starts the app.
#
# Shows that make tidy stops a recorded process and its child, leaves alone a
# process somebody else started, and skips a line whose PID was reused.
#
# bash 3.2 compatible (macOS).
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
tmpbase=${TMPDIR:-/tmp}
TMP=$(mktemp -d "${tmpbase%/}/poster-runner-tidy-test.XXXXXX") || exit 1
export SESSION_PID_FILE=$TMP/pids

other=""
parent=""
child=""
failures=0

alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }
gone() { ! alive "$1"; }

cleanup() {
  local p
  for p in $child $parent $other; do
    alive "$p" && kill "$p" 2>/dev/null
  done
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

check() {
  # check <description> <command...>
  local what=$1
  shift
  if "$@"; then
    echo "PASS: $what"
  else
    echo "FAIL: $what"
    failures=$((failures + 1))
  fi
}

# 1. Somebody else's app: started directly, not through the script.
sleep 300 &
other=$!

# 2. The session's app, through the script: a parent with a child.
out=$("$ROOT/tool/session-run.sh" sh -c 'sleep 300 & wait')
parent=$(printf '%s\n' "$out" | sed -n 's/^session-run: started PID \([0-9]*\):.*/\1/p')
i=0
while [ -z "$child" ] && [ $i -lt 50 ]; do
  child=$(pgrep -P "$parent" 2>/dev/null | head -1)
  [ -z "$child" ] && sleep 0.1
  i=$((i + 1))
done
check "session-run.sh recorded the parent PID" [ -n "$parent" ]
check "the session parent has a child" [ -n "$child" ]
check "session-run.sh wrote one line to the PID file" [ "$(wc -l <"$SESSION_PID_FILE" | tr -d ' ')" = 1 ]

# 3. A reused PID: a line naming the other process with a wrong start time.
printf '%s\t%s\t%s\n' "$other" "Mon Jan 1 00:00:00 2001" "stand-in for a reused PID" >>"$SESSION_PID_FILE"

# 4. Tidy, through the Makefile.
tidy_out=$(make -C "$ROOT" --no-print-directory tidy 2>&1)
tidy_status=$?
printf '%s\n' "$tidy_out" | sed 's/^/  | /'

# 5. Assertions.
check "make tidy exited 0" [ $tidy_status -eq 0 ]
check "the session parent ($parent) is gone" gone "$parent"
check "the session child ($child) is gone" gone "$child"
check "somebody else's process ($other) is still running" alive "$other"
check "the reused-PID line was skipped" eval 'printf "%s\n" "$tidy_out" | grep -q "PID $other now belongs to another process"'
check "the PID file is empty or gone" [ ! -s "$SESSION_PID_FILE" ]
second=$(make -C "$ROOT" --no-print-directory tidy 2>&1)
printf '%s\n' "$second" | sed 's/^/  | /'
check "a second tidy says nothing is recorded" eval 'printf "%s\n" "$second" | grep -q "nothing recorded"'

if [ $failures -eq 0 ]; then
  echo "test-tidy: all passed"
  exit 0
fi
echo "test-tidy: $failures failed"
exit 1
