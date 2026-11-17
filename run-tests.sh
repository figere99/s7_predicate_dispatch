#!/bin/sh
# Run the predicate-dispatch test suite.
set -e
cd "$(dirname "$0")"
exec s7-repl tests/run-tests.scm < /dev/null
