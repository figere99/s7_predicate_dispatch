#!/bin/sh
# Run the predicate-dispatch benchmarks.
#
# Usage:
#   bench/run.sh              # every scenario
#   bench/run.sh simple       # one or more named scenarios
#
# The load-only scenario is always run first and subtracted from the
# others, so the "us/call" column is dispatch cost rather than s7 startup
# and library load time.

set -e
cd "$(dirname "$0")/.."

if [ -z "${S7:-}" ]; then
  if command -v s7-repl >/dev/null 2>&1; then
    S7=s7-repl
  elif command -v s7 >/dev/null 2>&1; then
    S7=s7
  else
    echo "bench/run.sh: neither s7-repl nor s7 found; set S7=/path/to/s7" >&2
    exit 127
  fi
fi

if ! command -v "$S7" >/dev/null 2>&1; then
  echo "bench/run.sh: $S7 not found; set S7=/path/to/s7" >&2
  exit 127
fi

SCENARIOS=${*:-"simple layered combiner guard"}

tmp=${TMPDIR:-/tmp}/predicate-dispatch-bench.$$
trap 'rm -f "$tmp".out "$tmp".err' EXIT

run_one () {
  PD_BENCH=$1 LC_ALL=C /usr/bin/time -p "$S7" bench/bench.scm \
    </dev/null >"$tmp".out 2>"$tmp".err || {
      cat "$tmp".err >&2
      return 1
    }
  ev=$(awk '/^real/ {print $2}' "$tmp".err)
  calls=$(awk '/^calls:/ {print $2}' "$tmp".out)
  if [ -z "$ev" ] || [ -z "$calls" ]; then
    cat "$tmp".err >&2
    return 1
  fi
  echo "$ev $calls"
}

if ! load_result=$(run_one load); then
  exit 1
fi
set -- $load_result
baseline=$1

printf '%-10s %10s %10s %12s %14s\n' \
       scenario calls total_s us/call calls/s
printf '%-10s %10s %10s %12s %14s\n' \
       '--------' '---------' '--------' '----------' '--------------'

for scenario in $SCENARIOS; do
  if ! scenario_result=$(run_one "$scenario"); then
    exit 1
  fi
  set -- $scenario_result
  elapsed=$1
  calls=$2
  awk -v s="$scenario" -v t="$elapsed" -v b="$baseline" -v n="$calls" '
    BEGIN {
      d = t - b
      if (n > 0 && d > 0)
        printf "%-10s %10d %10.2f %12.2f %14.0f\n", s, n, t, d * 1000000 / n, n / d
      else if (n > 0)
        printf "%-10s %10d %10.2f %12s %14s\n", s, n, t, "-", "-"
      else
        printf "%-10s %10d %10.2f %12s %14s\n", s, n, t, "-", "-"
    }'
done
