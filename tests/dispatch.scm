;;; Basic predicate dispatch, predicate constructors, and combinators.

(suite "predicate dispatch")

;; --- basic multi-argument dispatch -----------------------------------------
(def-gf test-add)
(def-mt test-add ((number? x) (number? y)) () (+ x y))
(def-mt test-add ((list? x) (list? y)) () (append x y))
(def-mt test-add ((string? x) (string? y)) () (string-append x y))

(check-equal "numbers"        3 (call-gf 'test-add 1 2))
(check-equal "lists"          '(1 2) (call-gf 'test-add '(1) '(2)))
(check-equal "strings"        "ab" (call-gf 'test-add "a" "b"))
(check-equal "gf alias"       3 (gf 'test-add 1 2))

;; --- specificity ordering --------------------------------------------------
(def-gf test-num)
(def-mt test-num ((number? x))  () 'number)
(def-mt test-num ((integer? x)) () 'integer)
(def-mt test-num ((fixnum? x))  () 'fixnum)

(check-equal "fixnum is most specific" 'fixnum (call-gf 'test-num 5))
(check-equal "float falls back to number" 'number (call-gf 'test-num 5.5))

;; --- arity and multi-argument specificity ---------------------------------
(def-gf test-arity)
(def-mt test-arity ((number? x) (list? y) (number? z)) () (list x y z))
(def-mt test-arity ((integer? x) (list? y) (number? z)) () 'int-list-num)

(check-equal "three arguments" '(1.5 (2) 3) (call-gf 'test-arity 1.5 '(2) 3))
(check-equal "three-argument specificity" 'int-list-num (call-gf 'test-arity 1 '(2) 3))

;; --- predicate constructors ------------------------------------------------
(def-gf test-singleton)
(def-mt test-singleton (((pred-eq? 'a) x)) () 'a)
(def-mt test-singleton (((pred-eq? 'b) x)) () 'b)

(check-equal "pred-eq? a" 'a (call-gf 'test-singleton 'a))
(check-equal "pred-eq? b" 'b (call-gf 'test-singleton 'b))

;; A binary predicate used directly with a fixed argument also works.
(def-gf test-eq-literal)
(def-mt test-eq-literal (((eq? 'a) x)) () 'a)
(def-mt test-eq-literal (((eq? 'b) x)) () 'b)
(check-equal "quoted binary predicate" 'a (call-gf 'test-eq-literal 'a))

;; --- combinators -----------------------------------------------------------
(def-gf test-combi)
(def-mt test-combi (((pred-and number? integer?) x)) () 'int)
(def-mt test-combi (((pred-or string? symbol?) x)) () 'string-or-symbol)
(def-mt test-combi (((pred-not number?) x)) () 'not-number)

(check-equal "pred-and"       'int (call-gf 'test-combi 5))
(check-equal "pred-or string" 'string-or-symbol (call-gf 'test-combi "x"))
(check-equal "pred-or symbol" 'string-or-symbol (call-gf 'test-combi 'x))
(check-equal "pred-not"       'not-number (call-gf 'test-combi #\x))

;; --- seq-of? ---------------------------------------------------------------
(def-gf test-seq-of)
(def-mt test-seq-of (((seq-of? integer? seq?) x)) () 'integers)
(def-mt test-seq-of (((seq-of? symbol? seq?) x)) () 'symbols)

(check-equal "seq-of? list"   'integers (call-gf 'test-seq-of '(1 2 3)))
(check-equal "seq-of? vector" 'integers (call-gf 'test-seq-of #(1 2 3)))
(check-equal "seq-of? symbols" 'symbols (call-gf 'test-seq-of '(a b c)))

;; --- template slot predicates in method specs ------------------------------
(def-t test-cell value)
(define tc-int (make-test-cell 'value 5))
(define tc-str (make-test-cell 'value "five"))

(def-gf test-cell-gf)
(def-mt test-cell-gf (((slot-type? integer? 'value) x)) (:pr 10) 'integer-slot)
(def-mt test-cell-gf (((has-slot? 'value) x)) () 'has-value)

(check-equal "slot-type? dispatch" 'integer-slot (call-gf 'test-cell-gf tc-int))
(check-equal "has-slot? fallback"  'has-value (call-gf 'test-cell-gf tc-str))
(check-false "slot predicate on non-instance"
             ((has-slot? 'value) 5))

;; --- defpred + reg-pred ----------------------------------------------------
(defpred test-axis? (x) (eq? x 'x))
(reg-pred test-axis? 12)

(def-gf test-axis-gf)
(def-mt test-axis-gf ((test-axis? x)) () 'axis)

(check-equal "defpred and reg-pred" 'axis (call-gf 'test-axis-gf 'x))

;; --- defgeneric with inline methods ---------------------------------------
(def-gf test-inline ()
  (:method ((number? x)) () (* x 2))
  (:method ((string? x)) () (string-append x "!")))

(check-equal "inline number method" 6 (call-gf 'test-inline 3))
(check-equal "inline string method" "hi!" (call-gf 'test-inline "hi"))

;; --- zero-argument generic functions --------------------------------------
(def-gf test-zero)
(def-mt test-zero () () 42)
(check-equal "zero-argument method" 42 (call-gf 'test-zero))

;; --- predicate introspection ----------------------------------------------
(check-true "predicate? built-in" (predicate? number?))
(check-true "predicate? defpred"  (predicate? test-axis?))
(check-true "combinator? pred-and" (combinator? pred-and))
(check-true "pred-constr? pred-eq?" (pred-constr? pred-eq?))
