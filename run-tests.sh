#!/bin/sh
# Run the predicate-dispatch test suite.
set -e
cd "$(dirname "$0")"

if [ -z "${S7:-}" ]; then
  if command -v s7-repl >/dev/null 2>&1; then
    S7=s7-repl
  elif command -v s7 >/dev/null 2>&1; then
    S7=s7
  else
    echo "run-tests.sh: neither s7-repl nor s7 found; set S7=/path/to/s7" >&2
    exit 127
  fi
fi

if ! command -v "$S7" >/dev/null 2>&1; then
  echo "run-tests.sh: $S7 not found; set S7=/path/to/s7" >&2
  exit 127
fi

exec "$S7" tests/run-tests.scm < /dev/null
