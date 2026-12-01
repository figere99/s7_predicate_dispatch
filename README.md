# Predicate Dispatch for s7 Scheme

A CLOS-like predicate-dispatch system for s7 Scheme, together with a small
named-template prototype system.

This repository contains:

| File | Purpose |
| --- | --- |
| `predicate-dispatch.scm` | The library. |
| `tests/` | Test framework, suites, and runner. |
| `bench/` | Benchmark scenarios and timing runner. |
| `run-tests.sh` | Convenience wrapper around the test runner. |

Requirements: [s7 Scheme](https://github.com/okmij/s7) and the `s7-repl`
command.  The library uses s7-specific features (`define*`, `define-macro*`,
`lambda*`, `dilambda`, `inlet`/`let?`, `varlet`, `+signature+`, `#_quote`), so
it is not portable to R7RS without a compatibility layer.

## Quick start

```scheme
(load "predicate-dispatch.scm")

(def-gf area)
(def-mt area ((number? r)) ()
  (* 3.14159 r r))
(def-mt area ((list? dims)) ()
  (* (car dims) (cadr dims)))

(call-gf 'area 2)        ; => 12.56636
(call-gf 'area '(3 4))   ; => 12
```

`def-gf` is an alias for `defgeneric`, `def-mt` for `defmethod`, and `gf` for
`call-gf`.

## Named templates

Named templates are a simple prototype system: a template declares slots, and
`make-NAME` creates an instance (an s7 `inlet` with a `template` slot).

```scheme
(def-t point x y)                 ; alias for deftemplate
(define p (make-point 'x 3 'y 4))

(point? p)        ; => #t
(instance? p)     ; => #t
(template-of p)   ; => point
(p 'x)            ; => 3
(set! (p 'x) 10)
(p 'x)            ; => 10
```

Templates compose with predicate dispatch through `has-slot?` and
`slot-type?`:

```scheme
(def-gf describe)
(def-mt describe (((has-slot? 'x) p)) ()
  (list 'point (p 'x) (p 'y)))
(def-mt describe (((slot-type? integer? 'x) p)) (:pr 10) ()
  (list 'integer-point (p 'x) (p 'y)))

(call-gf 'describe p)   ; the slot-type? method has higher priority
```

## Methods and attributes

The third element of `def-mt` is an attribute plist:

```scheme
(def-mt area ((number? r))
  (:pr 5                                  ; extra priority
   :guard (positive? r)                   ; only if this is true
   :cont (and (continuation? k) #t)       ; only if continuation is usable
   :name 'circle-area                     ; lookup by name
   :layer 'before)                        ; before / around / after
  ...)
```

Available attributes:

- `:pr` — extra method priority.  The base score is the sum of predicate
  priorities, plus 1 for a guard and 1 for a continuation.
- `:guard` — an expression evaluated with the method arguments; if false the
  method is skipped.
- `:cont` — an expression evaluated with the method arguments plus `k`; if
  false the method is skipped.  This lets a method inspect the continuation.
- `:name` — a symbol for `get-mt-by-name`.
- `:off` — if true, the method is disabled.
- `:layer` — `'before`, `'around`, `'after`, or `'primary` (default).

`def-gf` also accepts inline methods:

```scheme
(def-gf twice ()
  (:method ((number? x)) () (* 2 x))
  (:method ((string? x)) () (string-append x x)))
```

## Layering

`before`, `around`, and `after` methods run around the primary method:

```scheme
(def-gf thing)
(def-mt thing ((number? x)) () (list 'primary x))
(def-mt thing ((number? x)) (:layer 'before :pr 10) (log 'before))
(def-mt thing ((number? x)) (:layer 'around :pr 10)
  (let ((result (next-mt)))
    (log 'around-out)
    result))
(def-mt thing ((number? x)) (:layer 'after :pr 10) (log 'after))
```

Around methods receive `next-mt`; calling it with new arguments redispatches
the rest of the chain with those arguments.  Not calling it short-circuits the
primary method.

## Combiners

By default the highest-scoring primary method is called.  A generic function
can combine all applicable primaries instead:

```scheme
(def-gf total (:combine +))
(def-mt total ((number? x)) () 1)
(def-mt total ((integer? x)) () 10)
(call-gf 'total 5)       ; => 11
```

Built-in combiner names: `best` (default), `+`, `all`, `max`, `min`.
`all` returns the list of primary results.  A literal lambda form also works:

```scheme
(def-gf product (:combine (lambda (xs) (apply * xs))))
```

## Non-local control

Inside methods:

- `(layer-abort value)` — stop the current layer and return `value`.
- `(skip-next)` — skip the next around method.
- `(skip-layer)` — skip all remaining around methods and go to the primary.
- `(skip-all)` — abort the whole call and return `#f`.
- `(restart-primary 'gf arg ...)` — rerun the primary methods with new args.
- `(restart-no-combine 'gf arg ...)` — rerun all primaries without a combiner
  and return their results as a list.
- `(hard-redispatch 'gf arg ...)` — restart dispatch at the top level.

Named restart points:

```scheme
(define-restart-point total retry
  (apply call-gf 'total args))

;; inside a method:
(restart-point 'total 'retry (list new-x new-y))
```

Built-in restart labels are `'before`, `'around`, `'primary`, and `'after`.

## Introspection

```scheme
(gf-methods 'area)
(gf-trace-preds 'area (list 2))
(gf-trace-guards 'area (list 2))
(gf-dispatch-trace 'area (list 2))

(get-mt 'area '((number? x)) #f #f)
(get-mt-by-name 'area 'circle-area)
(force-mt 'area '((number? x)) #f #f 5)

(mt-off! mt)
(mt-on! mt)

(redispatch 'area 2)
(redispatch-method 'area 2)
(call-gf/reuse-k 'area k (list 2))
```

`gf-methods` returns one association list per method with `index`, `score`,
`args`, `arg-count`, `guard?`, `cont?`, and `off?`.  `guard?` and `cont?` are
true when the method has a guard or continuation.

## Tests

Run from the project root:

```sh
s7-repl tests/run-tests.scm < /dev/null
```

or:

```sh
./run-tests.sh
```

The runner prints one line per check and exits with status 0 on success, 1 on
failure.  The suite covers templates, basic and multi-argument dispatch,
specificity, predicate constructors/combinators, slot predicates, guards,
continuations, layers, combiners, aborts, skips, restarts, hard redispatch,
named restart points, introspection, environment replacement, and wrapper
cache behaviour (argument-type changes, adding or disabling methods, arities,
layered applicability, errors, and stateful predicates/guards/continuations).

## Benchmarks

Run from the project root:

```sh
./bench/run.sh
```

The harness times separate s7 processes for each scenario, subtracts a
load-only baseline, and reports microseconds per call:

- `simple` — one applicable primary method.
- `layered` — primary plus before/around/after methods.
- `combiner` — several applicable primaries combined with `+`.
- `guard` — guarded methods, exercising the non-cacheable path.

On the development machine the Phase 1–3 optimizations reduced a baseline of
86.7 / 116.1 / 101.5 / 93.0 µs/call (simple / layered / combiner / guard) to
roughly 28 / 40 / 33 / 33 µs/call, about a 3× improvement overall.  Absolute
numbers vary by machine and s7 build.

## Design notes

The library keeps the advanced features of the dispatch system and the named
templates.  A few implementation details are worth knowing:

- s7 reads `'x` as `(#_quote x)`, not `(quote x)`.  Method parameters such as
  `(has-slot? 'id)` and `(slot-type? integer? 'id)` now work through
  `resolve-param` and `ensure-symbol`.
- `call-with-exit` binders are named `return`, not `exit`; using s7's global
  `exit` name in `get-mt`/`get-mt-by-name` caused hangs.
- Property-list updates use `plist-put`/`attrs-set!`; the old `plist-ref`
  setter could not add a key to an empty list.
- The synthetic layered method is always constructed, so escape markers
  returned by a bare primary are handled consistently.
- `next-mt` checks each primary result for an escape before applying a
  combiner, so a restart from one primary is not fed to `+` or `max`.
- Before/after layer processing distinguishes ordinary return values (ignored)
  from restarts/aborts (which stop the layer), so named restarts work at the
  before and after layers.
- Custom combiners accept symbols, procedures, and literal `lambda` forms.
- `fixnum?` is defined as an integer that is not a bignum, so floats are not
  treated as fixnums.
- The `#[` (hash-table reader) and `#.` (eval reader) reader macros are
  intentionally omitted: they globally modify s7's reader and are unrelated
  to dispatch.

### Performance and caching

- Generic-function names are looked up through the current environment's
  `index` hash table.  `defgenenv` creates a fresh environment and index;
  `set! generics` restores an earlier environment.  `get-gf` still falls back
  to a linear scan when the index misses.
- Each method object stores a compiled `matcher`, its `id`, and its
  `guard-fn`, `cont-fn`, and `off?` slots.  Arity checks and argument
  predicates are unrolled at definition time.
- Each generic function caches the synthetic wrapper method keyed by the ids
  of the applicable primary, before, around, and after methods plus the best
  primary.  Adding a method clears the cache.  Disabling or enabling a method
  changes its applicable-set key, so `mt-off!`/`mt-on!` need no explicit
  invalidation.  The cache is capped at 64 entries and rebuilt on overflow.
- The cache stores only wrapper *structure*.  Predicates, guards, and
  continuation tests are still evaluated on every dispatch, so stateful or
  value-dependent predicates keep working.
- A zero-argument `next-mt` or `restart-primary` reuses the current call
  arguments.  The wrapper therefore depends only on the applicable method
  set, never on argument values.
- Combiners are normalized at generic-function definition time; the wrapper
  calls the stored procedure directly instead of re-normalizing it on every
  primary invocation.

Limitations: redefining a method with the same signature adds another method
rather than replacing the old one; use `:name` and `mt-off!` to manage
versions.  `def-gf` recognizes `(:method ...)` clauses in its body; other body
forms are ignored.  Named templates have no inheritance beyond slots.

## License

Copyright (C) 2026 Soma Laszlo.

This project is licensed under the [Server Side Public License, version 1
(SSPL-1.0)](https://www.mongodb.com/licensing/server-side-public-license), as
published by MongoDB, Inc.  The full license text is in [`LICENSE`](LICENSE).

SSPL is a source-available (copyleft) license, not an OSI-approved open source
license.  In addition to the GPLv3-style terms, section 13 requires that anyone
who makes the functionality of the program available to third parties as a
service must publish the "Service Source Code" for the whole service.
