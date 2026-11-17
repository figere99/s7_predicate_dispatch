;;; Wrapper cache: keying, invalidation, and per-call predicate evaluation.

(suite "wrapper cache")

;; --- alternating argument types -------------------------------------------
(def-gf test-cache-types)
(def-mt test-cache-types ((integer? x)) () 'integer)
(def-mt test-cache-types ((string? x)) () 'string)
(def-mt test-cache-types ((symbol? x)) () 'symbol)

(check-equal "cache: first type"        'integer (call-gf 'test-cache-types 1))
(check-equal "cache: second type"       'string  (call-gf 'test-cache-types "x"))
(check-equal "cache: third type"        'symbol  (call-gf 'test-cache-types 'x))
(check-equal "cache: first type again"  'integer (call-gf 'test-cache-types 2))

(check-true "cache: same applicable set reuses wrapper"
            (eq? (redispatch-method 'test-cache-types 1)
                 (redispatch-method 'test-cache-types 2)))
(check-false "cache: different applicable sets differ"
             (eq? (redispatch-method 'test-cache-types 1)
                  (redispatch-method 'test-cache-types "x")))

;; --- adding a more specific method after dispatch -------------------------
(def-gf test-cache-add)
(def-mt test-cache-add ((number? x)) () 'number)
(check-equal "cache: before adding method" 'number (call-gf 'test-cache-add 5))

(def-mt test-cache-add ((integer? x)) () 'integer)
(check-equal "cache: added method wins" 'integer (call-gf 'test-cache-add 5))
(check-equal "cache: added method not used for float" 'number
             (call-gf 'test-cache-add 5.5))

;; --- mt-off! / mt-on! after dispatch --------------------------------------
(def-gf test-cache-off)
(def-mt test-cache-off ((number? x)) () 'number)
(define cache-off-int (def-mt test-cache-off ((integer? x)) () 'integer))

(check-equal "cache: off initial" 'integer (call-gf 'test-cache-off 5))
(mt-off! cache-off-int)
(check-equal "cache: off falls back" 'number (call-gf 'test-cache-off 5))
(mt-on! cache-off-int)
(check-equal "cache: on restores" 'integer (call-gf 'test-cache-off 5))
(check-equal "cache: on reuses wrapper" 'integer (call-gf 'test-cache-off 6))

(def-gf test-cache-off-initial)
(def-mt test-cache-off-initial ((number? x)) () 'number)
(define cache-off-initial-int
  (def-mt test-cache-off-initial ((integer? x)) (:off #t) () 'integer))

(check-equal "cache: initially off method is skipped" 'number
             (call-gf 'test-cache-off-initial 5))
(mt-on! cache-off-initial-int)
(check-equal "cache: initially off method can be enabled" 'integer
             (call-gf 'test-cache-off-initial 5))

;; --- differing arities ----------------------------------------------------
(def-gf test-cache-arity)
(def-mt test-cache-arity ((number? x)) () (list 'one x))
(def-mt test-cache-arity ((number? x) (number? y)) () (list 'two (+ x y)))

(check-equal "cache: one argument" '(one 1) (call-gf 'test-cache-arity 1))
(check-equal "cache: two arguments" '(two 3) (call-gf 'test-cache-arity 1 2))
(check-equal "cache: one argument again" '(one 2) (call-gf 'test-cache-arity 2))
(check-error "cache: no method for arity"
             (lambda () (call-gf 'test-cache-arity 1 2 3)))

;; --- layered per-method applicability -------------------------------------
(define cache-layer-log '())

(define (cache-layer-log! x)
  (set! cache-layer-log (append cache-layer-log (list x))))

(def-gf test-cache-layers)
(def-mt test-cache-layers ((number? x)) ()
  (cache-layer-log! 'primary)
  'num)
(def-mt test-cache-layers ((integer? x)) (:layer 'before)
  (cache-layer-log! 'before))
(def-mt test-cache-layers ((integer? x)) (:layer 'around)
  (cache-layer-log! 'around-in)
  (let ((r (next-mt)))
    (cache-layer-log! 'around-out)
    r))
(def-mt test-cache-layers ((integer? x)) (:layer 'after)
  (cache-layer-log! 'after))

(set! cache-layer-log '())
(check-equal "cache: non-integer skips layers" 'num
             (call-gf 'test-cache-layers 5.5))
(check-equal "cache: non-integer layer log" '(primary) cache-layer-log)

(set! cache-layer-log '())
(check-equal "cache: integer runs layers" 'num (call-gf 'test-cache-layers 5))
(check-equal "cache: integer layer log"
             '(before around-in primary around-out after)
             cache-layer-log)

(set! cache-layer-log '())
(check-equal "cache: non-integer cached wrapper" 'num
             (call-gf 'test-cache-layers 6.5))
(check-equal "cache: non-integer cached layer log" '(primary) cache-layer-log)

(set! cache-layer-log '())
(check-equal "cache: integer cached wrapper" 'num (call-gf 'test-cache-layers 6))
(check-equal "cache: integer cached layer log"
             '(before around-in primary around-out after)
             cache-layer-log)

;; --- combiners ------------------------------------------------------------
(def-gf test-cache-combine (:combine +))
(def-mt test-cache-combine ((number? x)) () 1)
(def-mt test-cache-combine ((integer? x)) () 10)

(check-equal "cache: combiner integer" 11 (call-gf 'test-cache-combine 5))
(check-equal "cache: combiner float" 1 (call-gf 'test-cache-combine 5.5))
(check-equal "cache: combiner integer again" 11
             (call-gf 'test-cache-combine 6))

(def-gf test-cache-combine-around (:combine +))
(def-mt test-cache-combine-around ((number? x)) () 1)
(def-mt test-cache-combine-around ((integer? x)) () 10)
(def-mt test-cache-combine-around ((integer? x)) (:layer 'around)
  (* (next-mt) 2))

(check-equal "cache: combiner with around" 22
             (call-gf 'test-cache-combine-around 5))
(check-equal "cache: combiner around falls back" 1
             (call-gf 'test-cache-combine-around 5.5))
(check-equal "cache: combiner with around again" 22
             (call-gf 'test-cache-combine-around 6))

;; --- around-only and no applicable method errors --------------------------
(def-gf test-cache-around-only)
(def-mt test-cache-around-only ((integer? x)) (:layer 'around) (next-mt))

(check-error "cache: around with no primary (first)"
             (lambda () (call-gf 'test-cache-around-only 1)))
(check-error "cache: around with no primary (cached)"
             (lambda () (call-gf 'test-cache-around-only 2)))

(def-gf test-cache-no-method)
(def-mt test-cache-no-method ((string? x)) () x)

(check-equal "cache: string dispatch" "a" (call-gf 'test-cache-no-method "a"))
(check-error "cache: no applicable method"
             (lambda () (call-gf 'test-cache-no-method 1)))
(check-equal "cache: string dispatch after error" "b"
             (call-gf 'test-cache-no-method "b"))
(check-error "cache: no applicable method again"
             (lambda () (call-gf 'test-cache-no-method 2)))

;; --- restart markers from a bare primary ----------------------------------
(def-gf test-cache-restart-bare)
(def-mt test-cache-restart-bare ((integer? x)) ()
  (if (< x 5)
      (restart-primary 'test-cache-restart-bare (* x 2))
      x))

(check-equal "cache: restart from bare primary first" 8
             (call-gf 'test-cache-restart-bare 1))
(check-equal "cache: restart from bare primary second" 8
             (call-gf 'test-cache-restart-bare 2))
(check-equal "cache: restart from bare primary finished" 20
             (call-gf 'test-cache-restart-bare 20))

(def-gf test-cache-restart-nc (:combine +))
(def-mt test-cache-restart-nc ((integer? x)) ()
  (if (= x 1)
      (restart-no-combine 'test-cache-restart-nc 2)
      x))

(check-equal "cache: restart-no-combine first" '(2)
             (call-gf 'test-cache-restart-nc 1))
(check-equal "cache: restart-no-combine cached" '(2)
             (call-gf 'test-cache-restart-nc 1))
(check-equal "cache: restart-no-combine normal" 3
             (call-gf 'test-cache-restart-nc 3))

;; --- stateful predicate is evaluated on every dispatch --------------------
(define cache-toggle #f)

(defpred cache-take-a? (x)
  (let ((old cache-toggle))
    (set! cache-toggle (not cache-toggle))
    old))

(defpred cache-take-b? (x)
  (not cache-toggle))

(reg-pred cache-take-a? 1)
(reg-pred cache-take-b? 1)

(def-gf test-cache-stateful-pred)
(def-mt test-cache-stateful-pred ((cache-take-a? x)) () 'a)
(def-mt test-cache-stateful-pred ((cache-take-b? x)) () 'b)

(check-equal "cache: stateful predicate call 1" 'b
             (call-gf 'test-cache-stateful-pred 'ignored))
(check-equal "cache: stateful predicate call 2" 'a
             (call-gf 'test-cache-stateful-pred 'ignored))
(check-equal "cache: stateful predicate call 3" 'b
             (call-gf 'test-cache-stateful-pred 'ignored))
(check-equal "cache: stateful predicate call 4" 'a
             (call-gf 'test-cache-stateful-pred 'ignored))

;; --- guards are evaluated on every dispatch -------------------------------
(define cache-guard-count 0)

(def-gf test-cache-guard-eval)
(def-mt test-cache-guard-eval ((number? x)) () 'fallback)
(def-mt test-cache-guard-eval ((integer? x))
  (:guard (begin
            (set! cache-guard-count (+ cache-guard-count 1))
            (odd? cache-guard-count)))
  'guarded)

(check-equal "cache: guard call 1 (passes)" 'guarded
             (call-gf 'test-cache-guard-eval 5))
(check-equal "cache: guard count after call 1" 1 cache-guard-count)
(check-equal "cache: guard call 2 (fails)" 'fallback
             (call-gf 'test-cache-guard-eval 5))
(check-equal "cache: guard count after call 2" 2 cache-guard-count)
(check-equal "cache: guard call 3 (passes again)" 'guarded
             (call-gf 'test-cache-guard-eval 5))
(check-equal "cache: guard count after call 3" 3 cache-guard-count)

;; --- continuations are evaluated on every dispatch ------------------------
(define cache-cont-count 0)

(def-gf test-cache-cont-eval)
(def-mt test-cache-cont-eval ((number? x)) () 'fallback)
(def-mt test-cache-cont-eval ((integer? x))
  (:cont (begin
           (set! cache-cont-count (+ cache-cont-count 1))
           (odd? cache-cont-count)))
  'cont-method)

(check-equal "cache: cont call 1 (passes)" 'cont-method
             (call-gf 'test-cache-cont-eval 5))
(check-equal "cache: cont count after call 1" 1 cache-cont-count)
(check-equal "cache: cont call 2 (fails)" 'fallback
             (call-gf 'test-cache-cont-eval 5))
(check-equal "cache: cont count after call 2" 2 cache-cont-count)
(check-equal "cache: cont call 3 (passes again)" 'cont-method
             (call-gf 'test-cache-cont-eval 5))
(check-equal "cache: cont count after call 3" 3 cache-cont-count)

;; --- redefinition through def-gf ------------------------------------------
(def-gf test-cache-redef)
(def-mt test-cache-redef ((number? x)) () 'old)
(check-equal "cache: before redefinition" 'old (call-gf 'test-cache-redef 5))

(def-gf test-cache-redef)
(def-mt test-cache-redef ((number? x)) () 'new)
(check-equal "cache: after redefinition" 'new (call-gf 'test-cache-redef 5))
(check-equal "cache: after redefinition again" 'new
             (call-gf 'test-cache-redef 6))
