;;; bench/bench.scm -- micro-benchmarks for predicate-dispatch.scm
;;;
;;; Run via bench/run.sh.  Each scenario runs in a fresh process and prints
;;; the number of dispatches performed; bench/run.sh subtracts the load-only
;;; scenario so the reported cost is dispatch cost, not startup.

(load "predicate-dispatch.scm")

(define (run n thunk)
  (do ((i 0 (+ i 1))) ((= i n)) (thunk)))

;; Populate the environment so get-gf has to work a little, as it would in
;; a real program.
(define (make-extra-gfs n)
  (do ((i 0 (+ i 1))) ((= i n))
    (eval (list 'def-gf
                (string->symbol (string-append "extra-"
                                               (number->string i)))))))

(make-extra-gfs 40)

(define scenario (or (getenv "PD_BENCH") "simple"))

(define calls
  (cond
   ((string=? scenario "load")
    (run 0 (lambda () #f))
    0)

   ((string=? scenario "simple")
    (def-gf bench-simple)
    (def-mt bench-simple ((number? x)) () (+ x 1))
    (def-mt bench-simple ((string? x)) () x)
    (run 150000
         (lambda ()
           (call-gf 'bench-simple 3)
           (call-gf 'bench-simple "s")))
    300000)

   ((string=? scenario "layered")
    (def-gf bench-layered)
    (def-mt bench-layered ((number? x)) () (+ x 1))
    (def-mt bench-layered ((number? x)) (:layer 'before :pr 10) #f)
    (def-mt bench-layered ((number? x)) (:layer 'after :pr 10) #f)
    (def-mt bench-layered ((number? x)) (:layer 'around :pr 10) (next-mt))
    (run 100000 (lambda () (call-gf 'bench-layered 3)))
    100000)

   ((string=? scenario "combiner")
    (def-gf bench-combiner (:combine +))
    (def-mt bench-combiner ((number? x)) () x)
    (def-mt bench-combiner ((integer? x)) () (* 2 x))
    (run 100000 (lambda () (call-gf 'bench-combiner 3)))
    100000)

   ((string=? scenario "guard")
    (def-gf bench-guard)
    (def-mt bench-guard ((number? x)) (:guard (positive? x)) () x)
    (def-mt bench-guard ((number? x)) () (- x))
    (run 100000 (lambda () (call-gf 'bench-guard 3)))
    100000)

   (else
    (error "Unknown benchmark scenario:" scenario))))

(newline)
(display "calls: ")
(display calls)
(newline)
