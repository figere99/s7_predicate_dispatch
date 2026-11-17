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

SCENARIOS=${*:-"simple layered combiner guard"}

tmp=${TMPDIR:-/tmp}/predicate-dispatch-bench.$$
trap 'rm -f "$tmp".out "$tmp".err' EXIT

run_one () {
  PD_BENCH=$1 LC_ALL=C /usr/bin/time -p s7-repl bench/bench.scm \
    </dev/null >"$tmp".out 2>"$tmp".err || {
      cat "$tmp".err >&2
      exit 1
    }
  ev=$(awk '/^real/ {print $2}' "$tmp".err)
  calls=$(awk '/^calls:/ {print $2}' "$tmp".out)
  echo "$ev $calls"
}

set -- $(run_one load)
baseline=$1

printf '%-10s %10s %10s %12s %14s\n' \
       scenario calls total_s us/call calls/s
printf '%-10s %10s %10s %12s %14s\n' \
       '--------' '---------' '--------' '----------' '--------------'

for scenario in $SCENARIOS; do
  set -- $(run_one "$scenario")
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
