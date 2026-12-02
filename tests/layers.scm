;;; Method layers (before/around/after), combiners, and non-local exits.

(suite "layers")

(define layer-log '())

(define (layer-log! x)
  (set! layer-log (append layer-log (list x))))

;; --- ordering --------------------------------------------------------------
(def-gf test-layer-order)
(def-mt test-layer-order ((number? x)) ()
  (layer-log! 'primary)
  'result)
(def-mt test-layer-order ((number? x)) (:layer 'before :pr 1)
  (layer-log! 'before1))
(def-mt test-layer-order ((number? x)) (:layer 'before :pr 2)
  (layer-log! 'before2))
(def-mt test-layer-order ((number? x)) (:layer 'around :pr 1)
  (layer-log! 'around1-in)
  (let ((r (next-mt)))
    (layer-log! 'around1-out)
    r))
(def-mt test-layer-order ((number? x)) (:layer 'around :pr 2)
  (layer-log! 'around2-in)
  (let ((r (next-mt)))
    (layer-log! 'around2-out)
    r))
(def-mt test-layer-order ((number? x)) (:layer 'after :pr 1)
  (layer-log! 'after1))
(def-mt test-layer-order ((number? x)) (:layer 'after :pr 2)
  (layer-log! 'after2))

(set! layer-log '())
(check-equal "layered result" 'result (call-gf 'test-layer-order 1))
(check-equal "layer order"
             '(before2 before1
               around2-in around1-in primary around1-out around2-out
               after1 after2)
             layer-log)

;; --- around can modify the result and the arguments -----------------------
(def-gf test-around-mod)
(def-mt test-around-mod ((number? x)) (:layer 'around) (* (next-mt) 10))
(def-mt test-around-mod ((number? x)) () x)
(check-equal "around modifies result" 50 (call-gf 'test-around-mod 5))

(def-gf test-around-args)
(def-mt test-around-args ((number? x)) (:layer 'around) (next-mt (+ x 1)))
(def-mt test-around-args ((number? x)) () x)
(check-equal "around changes arguments" 6 (call-gf 'test-around-args 5))

(def-gf test-around-short)
(def-mt test-around-short ((number? x)) (:layer 'around) 42)
(def-mt test-around-short ((number? x)) () (error "primary should not run"))
(check-equal "around short-circuits" 42 (call-gf 'test-around-short 1))

;; --- before/after return values are not the result ------------------------
(def-gf test-layer-values)
(def-mt test-layer-values ((number? x)) (:layer 'before) 111)
(def-mt test-layer-values ((number? x)) (:layer 'after) 222)
(def-mt test-layer-values ((number? x)) () 'primary-result)
(check-equal "before/after values ignored" 'primary-result
             (call-gf 'test-layer-values 1))

;; --- combiners -------------------------------------------------------------
(def-gf test-combine-plus (:combine +))
(def-mt test-combine-plus ((number? x)) () 1)
(def-mt test-combine-plus ((integer? x)) () 10)
(check-equal "combiner +" 11 (call-gf 'test-combine-plus 5))

(def-gf test-combine-all (:combine all))
(def-mt test-combine-all ((number? x)) () 'num)
(def-mt test-combine-all ((integer? x)) () 'int)
(define all-results (call-gf 'test-combine-all 5))
(check-equal "combiner all length" 2 (length all-results))
(check-true  "combiner all contains num" (memq 'num all-results))
(check-true  "combiner all contains int" (memq 'int all-results))

(def-gf test-combine-max (:combine max))
(def-mt test-combine-max ((number? x)) () 1)
(def-mt test-combine-max ((integer? x)) () 10)
(check-equal "combiner max" 10 (call-gf 'test-combine-max 5))

(def-gf test-combine-min (:combine min))
(def-mt test-combine-min ((number? x)) () 1)
(def-mt test-combine-min ((integer? x)) () 10)
(check-equal "combiner min" 1 (call-gf 'test-combine-min 5))

(def-gf test-combine-custom (:combine (lambda (xs) (apply * xs))))
(def-mt test-combine-custom ((number? x)) () 2)
(def-mt test-combine-custom ((integer? x)) () 3)
(check-equal "custom combiner" 6 (call-gf 'test-combine-custom 5))

(def-gf test-combine-around (:combine +))
(def-mt test-combine-around ((number? x)) () 1)
(def-mt test-combine-around ((integer? x)) () 10)
(def-mt test-combine-around ((integer? x)) (:layer 'around) (* (next-mt) 2))
(check-equal "combiner with around" 22 (call-gf 'test-combine-around 5))

;; --- layer-abort -----------------------------------------------------------
(def-gf test-abort-before)
(def-mt test-abort-before ((integer? x)) (:layer 'before)
  (layer-log! 'before)
  (layer-abort 999))
(def-mt test-abort-before ((integer? x)) (:layer 'around)
  (layer-log! 'around)
  (next-mt))
(def-mt test-abort-before ((integer? x)) (:layer 'after)
  (layer-log! 'after))
(def-mt test-abort-before ((integer? x)) ()
  (layer-log! 'primary)
  x)

(set! layer-log '())
(check-equal "layer-abort result" 999 (call-gf 'test-abort-before 1))
(check-equal "layer-abort skips layers" '(before) layer-log)

(def-gf test-abort-after)
(def-mt test-abort-after ((integer? x)) () 'primary)
(def-mt test-abort-after ((integer? x)) (:layer 'after)
  (layer-abort 'after-abort))
(check-equal "layer-abort from after" 'after-abort
             (call-gf 'test-abort-after 1))

;; --- skip-next -------------------------------------------------------------
(def-gf test-skip-next)
(def-mt test-skip-next ((integer? x)) (:layer 'around :pr 30)
  (layer-log! 'A)
  (skip-next))
(def-mt test-skip-next ((integer? x)) (:layer 'around :pr 20)
  (layer-log! 'B)
  (next-mt))
(def-mt test-skip-next ((integer? x)) (:layer 'around :pr 10)
  (layer-log! 'C)
  (next-mt))
(def-mt test-skip-next ((integer? x)) ()
  (layer-log! 'P)
  x)

(set! layer-log '())
(check-equal "skip-next result" 1 (call-gf 'test-skip-next 1))
(check-equal "skip-next log" '(A C P) layer-log)

;; --- skip-layer ------------------------------------------------------------
(def-gf test-skip-layer)
(def-mt test-skip-layer ((integer? x)) (:layer 'around :pr 30)
  (layer-log! 'A)
  (skip-layer))
(def-mt test-skip-layer ((integer? x)) (:layer 'around :pr 20)
  (layer-log! 'B)
  (next-mt))
(def-mt test-skip-layer ((integer? x)) (:layer 'around :pr 10)
  (layer-log! 'C)
  (next-mt))
(def-mt test-skip-layer ((integer? x)) ()
  (layer-log! 'P)
  x)

(set! layer-log '())
(check-equal "skip-layer result" 1 (call-gf 'test-skip-layer 1))
(check-equal "skip-layer log" '(A P) layer-log)

;; --- skip-all --------------------------------------------------------------
(def-gf test-skip-all)
(def-mt test-skip-all ((integer? x)) (:layer 'before)
  (layer-log! 'B)
  (skip-all))
(def-mt test-skip-all ((integer? x)) (:layer 'around)
  (layer-log! 'A))
(def-mt test-skip-all ((integer? x)) (:layer 'after)
  (layer-log! 'E))
(def-mt test-skip-all ((integer? x)) ()
  (layer-log! 'P)
  x)

(set! layer-log '())
(check-equal "skip-all result" #f (call-gf 'test-skip-all 1))
(check-equal "skip-all log" '(B) layer-log)

(def-gf test-skip-all-around)
(def-mt test-skip-all-around ((integer? x)) (:layer 'around)
  (layer-log! 'A)
  (skip-all))
(def-mt test-skip-all-around ((integer? x)) (:layer 'after)
  (layer-log! 'E))
(def-mt test-skip-all-around ((integer? x)) ()
  (layer-log! 'P)
  x)

(set! layer-log '())
(check-equal "skip-all from around result" #f
             (call-gf 'test-skip-all-around 1))
(check-equal "skip-all from around log" '(A) layer-log)
