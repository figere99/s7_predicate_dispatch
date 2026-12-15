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
| `LICENSE` | The SSPL-1.0 license text. |
| `CLA.md` | Contributor License Agreement. |

Requirements: [s7 Scheme](https://github.com/okmij/s7).  The scripts use
`s7-repl` when it is available and otherwise fall back to `s7`; set `S7` to
choose a specific interpreter.  The library uses s7-specific features
(`define*`, `define-macro*`, `lambda*`, `dilambda`, `inlet`/`let?`, `varlet`,
`+signature+`, `#_quote`), so it is not portable to R7RS without a
compatibility layer.

Loading the file defines its helpers (for example `filter`, `identity`,
`plist-ref`, `inc!`, `push!`, and `reset!`) in s7's global environment.  s7
has no module system, so avoid name collisions with application code.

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

## Predicates

A method argument is a predicate over that argument.

`defpred` defines an ordinary predicate and marks it as one:

```scheme
(defpred small-integer? (x)
  (and (integer? x) (<= -10 x 10)))
```

Every predicate used in a method spec needs a priority score.
`register-predicate` (alias `reg-pred`) adds one; built-in predicates are
already registered.

```scheme
(reg-pred small-integer? 6)
```

`defcombi` defines a predicate *constructor*: it takes parameters and returns
the predicate for one argument.  Register a constructor with a numeric score:

```scheme
(defcombi between? (lo hi)
  (lambda (x) (and (< lo x) (< x hi))))
(reg-pred between? 5)
```

`pred-and`, `pred-or`, `pred-not`, `seq-of?`, `has-slot?`, and `slot-type?`
are the built-in constructors.  A constructor call, or a plain predicate with
its leading arguments fixed, can be used directly in a method spec once
registered.  For a plain predicate the method argument is appended last:

```scheme
(def-gf note)
(def-mt note (((pred-and number? integer?) x)) () 'integer)
(def-mt note (((pred-eq? 'a) x)) () 'a)    ; (eq? x 'a)
(def-mt note (((eq? 'b) x)) () 'b)         ; (eq? 'b x)
```

For a predicate of more than one argument, `register-predicate` also defines a
partially applied `pred-NAME` (`pred-eq?` is `eq?` with one argument fixed).
That partial application is only meaningful for an ordinary predicate; for a
`defcombi` constructor the numeric score is all that is used.  Scores live in
the environment's priority table (seeded from `default-priority-table`);
higher scores win.  `defpredcombo` records a named prototype object in the
current environment; it is not consulted by the dispatcher, so `defcombi` is
the supported constructor form.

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

- `:pr` — extra priority (default 0).  A method's score is `:pr` plus the sum
  of its argument predicate priorities, plus 1 when it has a guard and 1 when
  it has a continuation.  The highest score wins.
- `:guard` — an expression evaluated with the method arguments; if false the
  method is skipped.
- `:cont` — an expression evaluated with the method arguments plus `k`; if
  false the method is skipped.  This lets a method inspect the continuation.
- `:name` — a symbol for `get-mt-by-name`.
- `:off` — if true, the method is disabled.
- `:layer` — `'before`, `'around`, `'after`, or `'primary` (default).

Within a layer, `:pr` also orders the methods: higher scores run first for
`before`, wrap outermost for `around`, and run last for `after`.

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

- `(layer-abort value)` — abort the whole call and return `value`.
- `(skip-next)` — skip the next around method (around methods only).
- `(skip-layer)` — skip all remaining around methods and go to the primary
  (around methods only).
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

The restart point must be defined after `def-gf`, which creates the
per-generic-function restart table.

Built-in restart labels are `'before`, `'around`, `'primary`, and `'after`.
A restart abandons the current layer processing and resumes at the named
point with the supplied arguments.  These labels restart part of the pipeline
rather than the whole call: `'before` reruns the before methods and then calls
the primary methods, while `'after` runs the after methods only.

## Introspection

```scheme
(gf-methods 'area)
(gf-trace-preds 'area (list 2))
(gf-trace-guards 'area (list 2))
(gf-dispatch-trace 'area (list 2))
(filter-methods 'area (list 2))
(filter-guards 'area (list 2))
(filter-conts 'area (list 2) k)

(get-mt 'area '((number? x)) #f #f)
(get-mt-by-name 'area 'circle-area)
(force-mt 'area '((number? x)) #f #f 5)

;; on a method object:
(mt-name mt)
(mt-layer mt)
(mt-score mt)
(mt-pr mt)
(mt-off? mt)
(mt-off! mt)
(mt-on! mt)
(gf-cacheable? (get-gf 'area))

(redispatch 'area 2)
(redispatch-method 'area 2)
(call-gf/reuse-k 'area k (list 2))
```

`gf-methods` returns one association list per method with `index`, `score`,
`args`, `arg-count`, `guard?`, `cont?`, and `off?`.  `args` is the vector of
compiled argument predicates; `guard?` and `cont?` are true when the method
has a guard or continuation.

On a method object, `mt-score` is the computed base score (the value used to
choose the best primary), while `mt-pr` returns just the `:pr` attribute.

`redispatch` is another name for `call-gf`.  `redispatch-method` returns the
synthetic wrapper method dispatch would use, without calling it, which is
useful for inspecting the wrapper cache.  `force-mt` calls the method matched
by a signature, guard, and continuation directly, bypassing dispatch.

`filter-methods` returns the methods of a generic function whose argument
predicates match; `filter-guards` and `filter-conts` filter a generic function
or a list of methods by their guard or continuation.  All three skip disabled
methods.

## Tests

Run from the project root:

```sh
./run-tests.sh
```

The wrapper uses `s7-repl` when available and otherwise falls back to `s7`.
Set `S7` to choose a specific interpreter:

```sh
S7=/path/to/s7 ./run-tests.sh
```

The direct form also works:

```sh
s7 tests/run-tests.scm < /dev/null
```

The runner prints a line per passing check (plus details for failures) and
exits with status 0 on success, 1 on failure.  The suite covers templates,
basic and multi-argument dispatch,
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

Pass scenario names to run a subset, or set `S7` to choose the interpreter:

```sh
./bench/run.sh simple layered
S7=/path/to/s7 ./bench/run.sh
```

The harness times separate s7 processes for each scenario, subtracts a
load-only baseline, and reports microseconds per call:

- `simple` — one applicable primary method.
- `layered` — primary plus before/around/after methods.
- `combiner` — several applicable primaries combined with `+`.
- `guard` — guarded methods, exercising the non-cacheable path.

Absolute numbers vary by machine and s7 build; run the harness on your own
system for representative figures.

## Design notes

Dispatch is layered and cached.  A few implementation details are worth
knowing:

- s7 reads `'x` as `(#_quote x)`, not `(quote x)`.  Quoted method parameters
  such as `(has-slot? 'id)` and `(slot-type? integer? 'id)` are resolved
  through `resolve-param` and `ensure-symbol`.
- `call-with-exit` binders are named `return`, not `exit`; binding s7's global
  `exit` name in `get-mt`/`get-mt-by-name` hangs.
- Property lists are read with `plist-ref` and updated with `plist-put` /
  `attrs-set!`; `plist-ref` is a getter only.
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

### Performance and caching

- Generic-function names are looked up through the current environment's
  `index` hash table.  `defgenenv` creates a fresh environment and index;
  `set! generics` restores an earlier environment.  `get-gf` still falls back
  to a linear scan when the index misses.  The default priority table is
  shared, so `register-predicate` registrations persist across `defgenenv`
  calls; pass an explicit table to isolate them.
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
- A zero-argument `next-mt`, `restart-primary`, or `restart-no-combine` reuses
  the current call arguments.  The wrapper therefore depends only on the
  applicable method set, never on argument values.
- Combiners are normalized once, when the generic function is defined; the
  wrapper calls the stored procedure directly.

Limitations: redefining a method with the same signature adds another method
rather than replacing the old one; use `:name` and `mt-off!` to manage
versions.  `def-gf` recognizes `(:method ...)` clauses in its body; other body
forms are ignored.  Named templates support no inheritance.

## License

Copyright (C) 2026 Soma Laszlo.

As the copyright owner, Soma Laszlo reserves the right to distribute the
library in a proprietary program.

This project is licensed under the [Server Side Public License, version 1
(SSPL-1.0)](https://www.mongodb.com/licensing/server-side-public-license), as
published by MongoDB, Inc.  Copies distributed under SSPL-1.0 remain governed
by its terms; the full license text is in [`LICENSE`](LICENSE).

Contributions are accepted under the [Contributor License
Agreement](CLA.md).  Contributors keep copyright in their contributions and
grant the Maintainer the rights needed to distribute the Project, including
those contributions, under SSPL-1.0 or other terms, including proprietary
terms.

SSPL is a source-available (copyleft) license, not an OSI-approved open source
license.  In addition to the GPLv3-style terms, section 13 requires that anyone
who makes the functionality of the program available to third parties as a
service must publish the "Service Source Code" for the whole service.
