;;; Introspection, forced dispatch, and environment manipulation.

(suite "introspection")

;; --- method listing and lookup --------------------------------------------
(def-gf test-intro)
(def-mt test-intro ((number? x)) (:name 'num) 'num)
(def-mt test-intro ((integer? x)) (:name 'int) 'int)

(define intro-methods (gf-methods 'test-intro))
(check-equal "gf-methods count" 2 (length intro-methods))
(check-true  "gf-methods index present" (assq 'index (car intro-methods)))
(check-true  "plain method has no guard"
             (not (cdr (assq 'guard? (car intro-methods)))))
(check-true  "plain method has no cont"
             (not (cdr (assq 'cont? (car intro-methods)))))

(define intro-num (get-mt-by-name 'test-intro 'num))
(define intro-int (get-mt-by-name 'test-intro 'int))
(check-equal "get-mt-by-name num" 'num (mt-name intro-num))
(check-equal "get-mt-by-name int" 'int (mt-name intro-int))
(check-equal "method score" 5 (mt-score intro-int))
(check-equal "method layer" 'primary (mt-layer intro-int))

(def-gf test-intro-pr)
(def-mt test-intro-pr ((number? x)) (:pr 3) 'pr)
(check-equal "method :pr" 3
             (mt-pr (get-mt 'test-intro-pr '((number? x)) #f #f)))
(check-equal "method score includes :pr" 4
             (mt-score (get-mt 'test-intro-pr '((number? x)) #f #f)))

(define intro-num-2 (get-mt 'test-intro '((number? x)) #f #f))
(check-equal "get-mt number?" 'num (mt-name intro-num-2))
(define intro-int-2 (get-mt 'test-intro '((integer? x)) #f #f))
(check-equal "get-mt integer?" 'int (mt-name intro-int-2))

(check-equal "force-mt number?" 'num
             (force-mt 'test-intro '((number? x)) #f #f 5))
(check-equal "force-mt integer?" 'int
             (force-mt 'test-intro '((integer? x)) #f #f 5))

;; --- disabling and re-enabling a method -----------------------------------
(mt-off! intro-int)
(check-true  "method is off" (mt-off? intro-int))
(check-equal "off method skipped" 'num (call-gf 'test-intro 5))
(mt-on! intro-int)
(check-false "method is on" (mt-off? intro-int))
(check-equal "on method restored" 'int (call-gf 'test-intro 5))

;; --- predicate traces ------------------------------------------------------
(define pred-trace (gf-trace-preds 'test-intro (list 5)))
(check-equal "predicate trace count" 2 (length pred-trace))
(check-true  "predicate trace integer? true"
             (any (lambda (entry)
                    (member '(integer? . #t)
                            (cdr (assq 'pred-results entry))))
                  pred-trace))

(define pred-trace-float (gf-trace-preds 'test-intro (list 5.5)))
(check-true  "predicate trace integer? false"
             (any (lambda (entry)
                    (member '(integer? . #f)
                            (cdr (assq 'pred-results entry))))
                  pred-trace-float))

;; --- guard and continuation traces ----------------------------------------
(def-gf test-intro-guard)
(def-mt test-intro-guard ((number? x)) (:guard (positive? x)) 'pos)
(def-mt test-intro-guard ((number? x)) () 'num)

(define guard-trace (gf-trace-guards 'test-intro-guard (list 5)))
(check-equal "guard trace count" 2 (length guard-trace))
(check-true  "guard trace true"
             (any (lambda (entry)
                    (equal? #t (cdr (assq 'guard entry))))
                  guard-trace))
(check-true  "guard trace none"
             (any (lambda (entry)
                    (eq? 'none (cdr (assq 'guard entry))))
                  guard-trace))

(define dispatch-trace (gf-dispatch-trace 'test-intro-guard (list 5)))
(check-equal "dispatch trace count" 2 (length dispatch-trace))
(check-true  "dispatch trace guard"
             (any (lambda (entry)
                    (equal? #t (cdr (assq 'guard entry))))
                  dispatch-trace))

;; --- filtering helpers -----------------------------------------------------
(check-equal "filter-methods count" 2
             (length (filter-methods 'test-intro (list 5))))

(check-equal "filter-guards count" 1
             (length (filter-guards 'test-intro-guard (list 5))))

;; --- redispatch ------------------------------------------------------------
(def-gf test-redispatch)
(def-mt test-redispatch ((number? x)) () x)
(check-equal "redispatch" 5 (redispatch 'test-redispatch 5))
(check-true  "redispatch-method"
             (method? (redispatch-method 'test-redispatch 5)))

;; --- reusing a continuation ------------------------------------------------
(def-gf test-reuse-k)
(def-mt test-reuse-k ((number? x))
  (:cont (and (continuation? k) #t))
  x)
(check-equal "call-gf/reuse-k" 7
             (call/cc (lambda (k)
                        (call-gf/reuse-k 'test-reuse-k k (list 7)))))
(check-equal "redispatch-reuse-k" 8
             (call/cc (lambda (k)
                        (redispatch-reuse-k 'test-reuse-k k 8))))

(call/cc
 (lambda (k)
   (check-equal "filter-conts count" 1
                (length (filter-conts 'test-reuse-k (list 7) k)))))

;; --- cacheability ----------------------------------------------------------
(def-gf test-cache)
(def-mt test-cache ((number? x)) () x)
(check-true "plain GF is cacheable"
            (gf-cacheable? (get-gf 'test-cache)))

(def-gf test-cache-guard)
(def-mt test-cache-guard ((number? x)) (:guard (positive? x)) x)
(check-false "guarded GF is not cacheable"
             (gf-cacheable? (get-gf 'test-cache-guard)))

;; --- predicate combiners (pred-combo objects) ------------------------------
(defpredcombo test-predcombo
  (if (null? y) x (car y)))
(define combo (car (generics 'pred-combos)))
(check-true  "pred-combo?" (pred-combo? combo))
(check-equal "pred-combo proc" 2 (((combo 'proc) 1) 2 3))

;; --- replace the environment (and restore it) ------------------------------
(define saved-generics generics)
(defgenenv)
(check-true  "defgenenv makes a genenv" (genenv? generics))
(check-false "defgenenv replaces the env" (eq? saved-generics generics))
(check-equal "new env has default priorities" 1
             ((generics 'priority-table) 'number?))
(set! generics saved-generics)
(check-true  "restored env" (eq? saved-generics generics))
