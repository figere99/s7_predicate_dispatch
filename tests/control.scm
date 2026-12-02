;;; Restarts, hard redispatch, and named restart points.

(suite "control")

;; --- restart-primary -------------------------------------------------------
(def-gf test-restart-primary)
(def-mt test-restart-primary ((integer? x)) (:layer 'around)
  (if (< x 10)
      (restart-primary 'test-restart-primary (+ x 10))
      (next-mt)))
(def-mt test-restart-primary ((number? x)) () (* x 2))
(check-equal "restart-primary from around" 22
             (call-gf 'test-restart-primary 1))

(def-gf test-restart-primary-bare)
(def-mt test-restart-primary-bare ((integer? x)) ()
  (if (< x 5)
      (restart-primary 'test-restart-primary-bare (* x 2))
      x))
(check-equal "restart-primary from primary" 8
             (call-gf 'test-restart-primary-bare 1))

;; --- restart-no-combine ----------------------------------------------------
(def-gf test-restart-nc (:combine +))
(def-mt test-restart-nc ((integer? x)) (:layer 'around)
  (if (= x 1)
      (restart-no-combine 'test-restart-nc 5)
      (next-mt)))
(def-mt test-restart-nc ((number? x)) () x)
(def-mt test-restart-nc ((number? x)) () (* x 2))

(define nc-results (call-gf 'test-restart-nc 1))
(check-equal "restart-no-combine result count" 2 (length nc-results))
(check-true  "restart-no-combine has x"     (memq 5 nc-results))
(check-true  "restart-no-combine has 2x"    (memq 10 nc-results))

(def-gf test-restart-nc-bare (:combine +))
(def-mt test-restart-nc-bare ((integer? x)) ()
  (if (= x 1)
      (restart-no-combine 'test-restart-nc-bare 2)
      x))
(check-equal "restart-no-combine from primary" '(2)
             (call-gf 'test-restart-nc-bare 1))

;; A zero-argument restart-no-combine reuses the current arguments.
(define nc-reuse-done #f)
(def-gf test-restart-nc-reuse (:combine +))
(def-mt test-restart-nc-reuse ((integer? x)) ()
  (if nc-reuse-done
      x
      (begin
        (set! nc-reuse-done #t)
        (restart-no-combine 'test-restart-nc-reuse))))
(check-equal "restart-no-combine reuses arguments" '(5)
             (call-gf 'test-restart-nc-reuse 5))

;; --- hard redispatch -------------------------------------------------------
(def-gf test-hard-primary)
(def-mt test-hard-primary ((integer? x)) ()
  (if (< x 10)
      (hard-redispatch 'test-hard-primary (+ x 10))
      x))
(def-mt test-hard-primary ((number? x)) () 'number)
(check-equal "hard redispatch from primary" 11
             (call-gf 'test-hard-primary 1))

(def-gf test-hard-around)
(def-mt test-hard-around ((integer? x)) (:layer 'around)
  (if (< x 10)
      (hard-redispatch 'test-hard-around (+ x 10))
      (next-mt)))
(def-mt test-hard-around ((integer? x)) () x)
(check-equal "hard redispatch from around" 11
             (call-gf 'test-hard-around 1))

(def-gf test-hard-after)
(def-mt test-hard-after ((integer? x)) () x)
(def-mt test-hard-after ((integer? x)) (:layer 'after)
  (if (< x 10)
      (hard-redispatch 'test-hard-after (+ x 20))
      #f))
(check-equal "hard redispatch from after" 21
             (call-gf 'test-hard-after 1))

;; --- named restart points --------------------------------------------------
(def-gf test-named-restart)
(define-restart-point test-named-restart retry
  (apply call-gf 'test-named-restart args))
(def-mt test-named-restart ((integer? x)) ()
  (if (= x 1)
      (restart-point 'test-named-restart 'retry (list 2))
      x))
(check-equal "named restart point" 2
             (call-gf 'test-named-restart 1))

(def-gf test-named-restart-2)
(define-restart-point test-named-restart-2 done
  (list 'done args))
(def-mt test-named-restart-2 ((integer? x)) ()
  (if (= x 3)
      (restart-point 'test-named-restart-2 'done (list x))
      x))
(check-equal "named restart return value" '(done (3))
             (call-gf 'test-named-restart-2 3))

;; --- built-in restart locations -------------------------------------------
(def-gf test-restart-before)
(def-mt test-restart-before ((integer? x)) (:layer 'before)
  (if (= x 1)
      (restart-point 'test-restart-before 'before (list 2))
      #f))
(def-mt test-restart-before ((integer? x)) () x)
(check-equal "restart at before layer" 2
             (call-gf 'test-restart-before 1))

(def-gf test-restart-around)
(def-mt test-restart-around ((integer? x)) (:layer 'around)
  (if (= x 1)
      (restart-point 'test-restart-around 'around (list 2))
      (next-mt)))
(def-mt test-restart-around ((integer? x)) () x)
(check-equal "restart at around layer" 2
             (call-gf 'test-restart-around 1))

(def-gf test-restart-primary-point)
(def-mt test-restart-primary-point ((integer? x)) (:layer 'around)
  (if (= x 1)
      (restart-point 'test-restart-primary-point 'primary (list 2))
      (next-mt)))
(def-mt test-restart-primary-point ((integer? x)) () x)
(check-equal "restart at primary layer" 2
             (call-gf 'test-restart-primary-point 1))

(def-gf test-restart-after-point)
(def-mt test-restart-after-point ((integer? x)) () x)
(def-mt test-restart-after-point ((integer? x)) (:layer 'after)
  (if (= x 1)
      (restart-point 'test-restart-after-point 'after (list 2))
      #f))
(check-equal "restart at after layer" #f
             (call-gf 'test-restart-after-point 1))

;; --- error cases -----------------------------------------------------------
(def-gf test-bad-restart)
(def-mt test-bad-restart ((integer? x)) ()
  (restart-point 'test-bad-restart 'no-such-restart (list x)))
(check-error "unknown restart point"
             (lambda () (call-gf 'test-bad-restart 1)))

(def-gf test-no-method)
(def-mt test-no-method ((string? x)) () x)
(check-error "no applicable method"
             (lambda () (call-gf 'test-no-method 1)))

(def-gf test-around-only)
(def-mt test-around-only ((integer? x)) (:layer 'around) (next-mt))
(check-error "around with no primary"
             (lambda () (call-gf 'test-around-only 1)))
