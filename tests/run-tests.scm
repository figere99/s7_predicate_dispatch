;;; Test runner for predicate-dispatch.scm.
;;;
;;; Run from the project root:
;;;   s7-repl tests/run-tests.scm < /dev/null
;;;
;;; The runner exits with status 0 when every check passes and 1 otherwise.

(load "predicate-dispatch.scm")
(load "tests/framework.scm")

(display "predicate-dispatch test suite")
(newline)

(load "tests/templates.scm")
(load "tests/dispatch.scm")
(load "tests/layers.scm")
(load "tests/control.scm")
(load "tests/cache.scm")
(load "tests/introspection.scm")

(report-tests)
