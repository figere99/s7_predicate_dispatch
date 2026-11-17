;;; A tiny test framework for the predicate-dispatch test suite.

(define *tests-run* 0)
(define *tests-failed* 0)
(define *current-suite* "")
(define *quiet* #f)

(define (suite name)
  (set! *current-suite* name)
  (unless *quiet*
    (newline)
    (display "== ")
    (display name)
    (display " ==")
    (newline)))

(define (record-pass name)
  (set! *tests-run* (+ *tests-run* 1))
  (unless *quiet*
    (display "  ok   ")
    (display name)
    (newline)))

(define (record-fail name expected actual)
  (set! *tests-run* (+ *tests-run* 1))
  (set! *tests-failed* (+ *tests-failed* 1))
  (display "  FAIL ")
  (display name)
  (newline)
  (display "       expected: ")
  (write expected)
  (newline)
  (display "       actual:   ")
  (write actual)
  (newline))

(define (check-equal name expected actual)
  (if (equal? expected actual)
      (record-pass name)
      (record-fail name expected actual)))

(define (check-not-equal name unexpected actual)
  (if (not (equal? unexpected actual))
      (record-pass name)
      (record-fail name (list 'not unexpected) actual)))

(define (check-true name actual)
  (check-equal name #t (if actual #t #f)))

(define (check-false name actual)
  (check-equal name #f (if actual #t #f)))

(define (check-error name thunk)
  (let ((tag (gensym "expected-error")))
    (let ((result (catch #t
                         (lambda ()
                           (thunk)
                           tag)
                         (lambda args
                           'error))))
      (if (eq? result 'error)
          (record-pass name)
          (record-fail name 'error result)))))

(define (check-no-error name thunk)
  (let ((result (catch #t
                       thunk
                       (lambda args
                         (cons 'error args)))))
    (if (and (pair? result) (eq? (car result) 'error))
        (record-fail name 'no-error result)
        (record-pass name))))

(define (any pred sequence)
  (call-with-exit
   (lambda (return)
     (for-each (lambda (x)
                 (if (pred x) (return #t)))
               sequence)
     #f)))

(define (report-tests)
  (newline)
  (display *tests-run*)
  (display " checks, ")
  (display *tests-failed*)
  (display " failures")
  (newline)
  (if (> *tests-failed* 0)
      (exit 1)
      (exit 0)))
