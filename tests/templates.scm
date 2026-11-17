;;; Named-template / prototype-system tests.

(suite "named templates")

(def-t test-point x y)
(def-t test-box value)

(define tp (make-test-point 'x 3 'y 4))

(check-true  "generated predicate"        (test-point? tp))
(check-true  "instance? on template"      (instance? tp))
(check-false "instance? on plain inlet"   (instance? (inlet 'a 1)))
(check-equal "template-of"                'test-point (template-of tp))
(check-true  "template-eq? matching"      (template-eq? 'test-point tp))
(check-false "template-eq? different"     (template-eq? 'test-box tp))
(check-equal "slot x"                     3 (tp 'x))
(check-equal "slot y"                     4 (tp 'y))
(check-equal "slot read via accessor"     'v ((make-test-box 'value 'v) 'value))

(set! (tp 'x) 10)
(check-equal "slot set!"                  10 (tp 'x))

(check-equal "default slot value"         #f ((make-test-point) 'x))
(check-true  "default slot exists"        ((has-slot? 'x) (make-test-point)))
(check-false "undeclared slot missing"    ((has-slot? 'never-defined) tp))

(check-true  "has-slot? existing"         ((has-slot? 'x) tp))
(check-true  "has-slot? quoted slot name" ((has-slot? 'x) tp))
(check-false "has-slot? non-instance"     ((has-slot? 'x) 5))

(check-true  "slot-type? integer"         ((slot-type? integer? 'x) tp))
(check-false "slot-type? wrong type"      ((slot-type? string? 'x) tp))
(check-false "slot-type? missing slot"    ((slot-type? integer? 'never-defined) tp))
(check-true  "slot-type? quoted name"     ((slot-type? integer? 'x) tp))

;; A false slot value still counts as an existing slot.
(define tf (make-test-point 'x #f 'y 0))
(check-true  "false slot exists"          ((has-slot? 'x) tf))
(check-false "slot-type? false value"     ((slot-type? integer? 'x) tf))
