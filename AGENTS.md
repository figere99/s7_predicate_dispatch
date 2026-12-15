# Predicate Dispatch for s7 Scheme

A CLOS-like predicate-dispatch system and named-template prototype system for s7 Scheme, implemented in one file, `predicate-dispatch.scm`. There is no build step, package manager, linter, or CI; the test suite is the gate.

## Setup

- Requires s7 Scheme: the scripts use `s7-repl` when present and otherwise fall back to `s7`.
- The library uses s7-only forms and is not portable to R7RS without a compatibility layer.

## Commands

Run from the repository root; the runner and benchmark load files by relative path.

- Test: `./run-tests.sh` (set `S7=/path/to/s7` to choose a specific interpreter).
- Direct test: `s7 tests/run-tests.scm < /dev/null`.
- Benchmark: `./bench/run.sh [simple|layered|combiner|guard]` (default: all four).
- Load the library in a REPL: `(load "predicate-dispatch.scm")`.

## Gotchas

- A wrong-cwd run can fail to load `predicate-dispatch.scm` while plain `s7` still exits 0. Run from the root and confirm the final `0 failures` line.
- `s7` reads `'x` as `(#_quote x)`, not `(quote x)`. Quoted method parameters such as `(has-slot? 'id)` must go through `resolve-param`/`ensure-symbol`.
- Do not name a `call-with-exit` binder `exit`; binding s7's global `exit` in `get-mt`/`get-mt-by-name` hangs. Use `return`.
- Redefining a method with the same signature appends another method instead of replacing it; manage versions with `:name` plus `mt-off!`/`mt-on!`.
- `def-gf` only recognizes `(:method ...)` clauses in its body; other body forms are silently ignored.
- Loading the library defines helpers such as `filter`, `identity`, `plist-ref`, `inc!`, `push!`, and `reset!` in s7's global environment; avoid collisions.
- All test suites load into one global environment. Use unique `test-*` generic-function names, and add each new suite to `tests/run-tests.scm`.

## Conventions

- Keep the s7-specific implementation forms: `define*`, `define-macro*`, `lambda*`, `dilambda`, `inlet`/`let?`, `varlet`, `+signature+`, and `#_quote`. Do not replace them with R7RS equivalents.
- Test files use `(suite "...")` and `check-equal`/`check-not-equal`/`check-true`/`check-false`/`check-error`/`check-no-error` from `tests/framework.scm`.
- When changing the public API, update both the README API sections and the public-API comment at the top of `predicate-dispatch.scm`.
- Keep the SSPL-1.0 header in `predicate-dispatch.scm`; contributions are accepted under `CLA.md`.

## References

- `README.md` — API, attributes, layers, introspection, design notes, limitations
- `predicate-dispatch.scm` — implementation and top-of-file public API list
- `tests/framework.scm` — assertion helpers and exit behavior
- `bench/bench.scm` — benchmark scenarios and `PD_BENCH` selection
