;;; predicate-dispatch.scm
;;;
;;; Copyright (C) 2026 Soma Laszlo
;;;
;;; This program is free software: you can redistribute it and/or modify it
;;; under the terms of the Server Side Public License, version 1, as
;;; published by MongoDB, Inc.
;;;
;;; This program is distributed in the hope that it will be useful, but
;;; WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the Server
;;; Side Public License for more details.
;;;
;;; You should have received a copy of the Server Side Public License along
;;; with this program.  If not, see
;;; <https://www.mongodb.com/licensing/server-side-public-license>.
;;;
;;; A CLOS-like predicate dispatch system for s7 Scheme, plus a small
;;; prototype system based on named templates.
;;;
;;; Public API (informal):
;;;
;;;   Predicates and combinators
;;;     (defpred name args body ...)
;;;     (defcombi name args body ...)         ; predicate constructor
;;;     (defpredcombo name body ...)          ; prototype object, not dispatch
;;;     (register-predicate pred score)       ; alias: reg-pred
;;;     pred-and, pred-or, pred-not, seq-of?
;;;     has-slot?, slot-type?
;;;
;;;   Named templates (prototype system)
;;;     (deftemplate name slot ...)           ; alias: def-t
;;;     (make-NAME 'slot value ...)
;;;     NAME?, instance?, template-of, template-eq?
;;;
;;;   Generic functions and methods
;;;     (defgeneric name [attrs] (:method args attrs body ...) ...)
;;;     (def-gf name [attrs] (:method args attrs body ...) ...)
;;;     (defmethod name args attrs body ...)  ; alias: def-mt
;;;     (call-gf name arg ...)                ; alias: gf
;;;     (redispatch name arg ...)
;;;     (hard-redispatch name arg ...)
;;;     (force-mt name arglist guard cont arg ...)
;;;
;;;   Method layers and control transfers
;;;     :layer 'before / 'around / 'after
;;;     layer-abort, skip-next, skip-layer, skip-all, next-mt
;;;     restart-primary, restart-no-combine
;;;     (define-restart-point gf label body ...)
;;;     (restart-point gf label args)
;;;
;;;   Introspection
;;;     gf-methods, gf-trace-preds, gf-trace-guards, gf-dispatch-trace
;;;     filter-methods, filter-guards, filter-conts
;;;     get-gf, get-mt, get-mt-by-name, gf-cacheable?
;;;     mt-name, mt-layer, mt-score, mt-pr, mt-off?, mt-off!, mt-on!
;;;     redispatch-method, call-gf/reuse-k
;;;
;;;   Environments
;;;     (defgenenv [gf-list priority-table pred-combos])
;;;     generics                              ; the current environment object
;;;
;;; The system uses s7-specific features: define*, define-macro*, lambda*,
;;; dilambda, inlet/let?, varlet, +signature+, and #_quote.  It is not
;;; portable to R7RS without a compatibility layer.

;;; ---------------------------------------------------------------------------
;;; Utilities
;;; ---------------------------------------------------------------------------

(define (identity x)
  x)

(define (every? f sequence)
  (call-with-exit
   (lambda (return)
     (for-each (lambda (arg)
                 (if (not (f arg)) (return #f)))
               sequence)
     #t)))

;; s7 does not provide filter by default.
(define (filter fn x)
  (map (lambda (v)
         (if (fn v)
             v
             (values)))
       x))

(define (remove-equal x lst)
  (cond ((null? lst) '())
        ((equal? x (car lst)) (remove-equal x (cdr lst)))
        (else (cons (car lst) (remove-equal x (cdr lst))))))

(define-macro* (inc! x (dx 1))
  `(set! ,x (+ ,x ,dx)))

(define-macro (push! x seq)
  `(if (list? ,seq)
       (set! ,seq (cons ,x ,seq))
       (set! ,seq (append (vector ,x) ,seq))))

;; Add x to a list or vector place, removing an equal old value first.
(define-macro (reset! x place)
  `(if (list? ,place)
       (set! ,place (cons ,x (remove-equal ,x ,place)))
       (set! ,place (append (vector ,x) ,place))))

;; Property lists.  plist-ref is a getter; plist-put returns a new plist.
(define (plist-ref plist key . default)
  (let ((p (memq key plist)))
    (if p
        (cadr p)
        (if (null? default) #f (car default)))))

(define (plist-put plist key value)
  (let loop ((p plist))
    (cond ((null? p)
           (list key value))
          ((eq? (car p) key)
           (cons key (cons value (cddr p))))
          (else
           (cons (car p) (cons (cadr p) (loop (cddr p))))))))

;; s7 uses #_quote for '.  These helpers make quoted method parameters and
;; attribute values work regardless of whether *s7*'s symbol-quote? is set.
(define (quoted-form? x)
  (and (pair? x)
       (syntax? (car x))
       (pair? (cdr x))))

(define (unwrap-quote x)
  (cond ((quoted-form? x) (cadr x))
        ((and (pair? x)
              (eq? (car x) 'quote)
              (pair? (cdr x)))
         (cadr x))
        (else x)))

;; Turn a parameter form from a predicate/method spec into a value.
;;   bare symbols are looked up (integer? -> procedure)
;;   quoted symbols stay symbols ('id -> id)
;;   literals are returned unchanged
(define (resolve-param p)
  (cond ((quoted-form? p) (cadr p))
        ((and (pair? p)
              (eq? (car p) 'quote)
              (pair? (cdr p)))
         (cadr p))
        ((symbol? p) (symbol->value p))
        (else p)))

(define* (ensure-symbol x (else-val #f))
  (let ((x (unwrap-quote x)))
    (cond ((symbol? x) x)
          ((and (pair? x) (symbol? (car x))) (car x))
          (else else-val))))

;;; ---------------------------------------------------------------------------
;;; Predicate infrastructure
;;; ---------------------------------------------------------------------------

(define-macro (defpred name args . body)
  `(define ,name
     (let ((+signature+ '(boolean? #t)))
       (lambda ,args
         ,@body))))

(define (predicate? f)
  (let ((sig (signature f)))
    (and sig
         (eq? (car sig) 'boolean?))))

(define-macro* (defcombi name args . body)
  `(define ,name
     (let ((+signature+ '(predicate? #t)))
       (lambda* ,args
         (let ((+signature+ '(boolean? #t)))
           ,@body)))))

(define (combinator? f)
  (let ((sig (signature f)))
    (and sig
         (eq? (car sig) 'predicate?))))

(define (pred-constr? f)
  (let ((sig (signature f)))
    (and sig
         (eq? (car sig) 'pred-constr?))))

(defpred fixnum? (num)
  (and (integer? num)
       (not (bignum? num))))

(defpred seq? (x)
  (or (list? x)
      (vector? x)
      (string? x)))

(defpred unspecified? (x)
  (eq? x #<unspecified>))

(defpred undefined? (x)
  (eq? x #<undefined>))

;;; ---------------------------------------------------------------------------
;;; Named templates (the simpler prototype system)
;;; ---------------------------------------------------------------------------

(defpred instance? (x)
  (if (let? x)
      (not (undefined? (x 'template)))
      #f))

(define (template-of x)
  (if (instance? x)
      (x 'template)
      #f))

(define (template-eq? template x)
  (eq? (template-of x) template))

(define-macro (deftemplate name . slots)
  `(begin
     (defpred ,(symbol (symbol->string name) "?") (x)
       (template-eq? ',name x))
     (define (,(symbol "make-" (symbol->string name)) . args)
       (let ((env (inlet)))
         ,@(map (lambda (slot)
                  `(varlet env ',slot #f))
                (reverse slots))
         (varlet env 'template ',name)
         (let loop ((args args))
           (unless (null? args)
             (set! (env (car args)) (cadr args))
             (loop (cddr args))))
         env))))

;; Short alias for deftemplate, also used by the rest of this file.
(define def-t deftemplate)

;;; ---------------------------------------------------------------------------
;;; Predicate priorities
;;; ---------------------------------------------------------------------------

(define default-priority-table
  (hash-table
   'number? 1
   'complex? 2
   'real? 3
   'positive? 3.5
   'negative? 3.5
   'rational? 4
   'integer? 5
   'even? 5.5
   'odd? 5.5
   'fixnum? 6
   'bignum? 7
   'exact? 6
   'inexact? 6
   'nan? 11
   'infinite? 11
   'zero? 11
   'boolean? 1
   'symbol? 1
   'keyword? 1
   'gensym? 1
   'char? 1
   'seq? 1
   'string? 2
   'vector? 2
   'int-vector? 3
   'float-vector? 3
   'byte-vector? 3
   'pair? 2
   'list? 3
   'proper-list? 4
   'null? 11
   'hash-table? 1
   'random-state? 4
   'input-port? 3
   'output-port? 3
   'eof-object? 11
   'procedure? 2
   'predicate? 3
   'combinator? 4
   'macro? 3
   'dilambda? 3
   'let? 6
   'instance? 7
   'gf? 8
   'method? 9
   'genenv? 10
   'iterator? 4
   'continuation? 6
   'c-object? 3
   'c-pointer? 4
   'unspecified? 11
   'undefined? 11
   'has-slot? (lambda (x) 1)
   'slot-type? (lambda (x y)
                 ((generics 'priority-table) x))
   'seq-of? (lambda (x y)
              (+ ((generics 'priority-table) x)
                 ((generics 'priority-table) y)))
   'pred-not (lambda (x)
               ((generics 'priority-table) x))
   'pred-and (lambda* (:rest x)
               (apply + (map (generics 'priority-table) x)))
   'pred-or (lambda* (:rest x)
              (apply max (map (generics 'priority-table) x)))))

;;; ---------------------------------------------------------------------------
;;; The global generic-function environment
;;; ---------------------------------------------------------------------------

(def-t genenv gf priority-table pred-combos index)

(define generics
  (make-genenv 'gf (list)
               'priority-table default-priority-table
               'pred-combos ()
               'index (make-hash-table)))

(define-macro* (defgenenv (gf-list (list))
                          (priority-table default-priority-table)
                          (pred-combos ()))
  `(let ((env-obj (make-genenv 'gf ,gf-list
                               'priority-table ,priority-table
                               'pred-combos ,pred-combos
                               'index (make-hash-table))))
     (set! generics env-obj)
     env-obj))

(def-t pred-combo name proc)

(define-macro* (defpredcombo name . body)
  ;; Prototype helper: stores a named object in the environment for
  ;; introspection.  The dispatcher does not consult these objects; use
  ;; defcombi for a predicate constructor usable in method specs.
  `(let ((combo-obj
          (make-pred-combo
           'name ',name
           'proc (lambda (x)
                   (lambda* (:rest y)
                     ,@body)))))
     (reset! combo-obj (generics 'pred-combos))
     combo-obj))

;;; ---------------------------------------------------------------------------
;;; Predicate combinators
;;; ---------------------------------------------------------------------------

(defcombi pred-and (:rest preds)
  (lambda (x)
    (let loop ((ps preds))
      (cond ((null? ps) #t)
            (((car ps) x) (loop (cdr ps)))
            (else #f)))))

(defcombi pred-or (:rest preds)
  (lambda (x)
    (let loop ((ps preds))
      (cond ((null? ps) #f)
            (((car ps) x) #t)
            (else (loop (cdr ps)))))))

(defcombi pred-not (pred)
  (lambda (x)
    (not (pred x))))

(defcombi has-slot? (slot-name)
  (lambda (x)
    (if (instance? x)
        (let ((slot (ensure-symbol slot-name)))
          (and slot
               (not (undefined? (x slot)))))
        #f)))

(defcombi slot-type? (pred slot-name)
  (lambda (x)
    (let ((slot (ensure-symbol slot-name)))
      (if (and slot
               (instance? x)
               (not (undefined? (x slot))))
          (pred (x slot))
          #f))))

(defcombi seq-of? (pred seq-pred)
  (lambda (x)
    (and (seq-pred x)
         (every? pred x))))

;;; ---------------------------------------------------------------------------
;;; Predicate constructors and priority registration
;;; ---------------------------------------------------------------------------

(define-macro (register-predicate pred score)
  (let* ((max-arity (cdr (arity (symbol->value pred))))
         (wrapper-name
          (string->symbol
           (string-append "pred-" (symbol->string pred)))))
    `(begin
       ,(if (= max-arity 1)
            `(set! ((generics 'priority-table) ',pred) ,score)
            `(begin
               (set! ((generics 'priority-table) ',pred) ,score)
               (set! ((generics 'priority-table) ',wrapper-name)
                     (lambda (x) ,score))))

       ,(if (= max-arity 1)
            pred
            `(define ,wrapper-name
               (let ((+signature+ '(pred-constr? #t)))
                 (lambda (fixed)
                   (let ((u (lambda (x) (,pred x fixed))))
                     (let ((+signature+ '(boolean? #t)))
                       u))))))

       ,(if (= max-arity 1)
            pred
            wrapper-name))))

(define reg-pred register-predicate)

(register-predicate equivalent? 9)
(register-predicate equal? 10)
(register-predicate eqv? 11)
(register-predicate eq? 12)
(reg-pred = 12)

;;; ---------------------------------------------------------------------------
;;; Predicate compilation
;;; ---------------------------------------------------------------------------

(def-t compred name params proc score)

(define *method-id-counter* 0)

(define (make-compred-new name params proc score)
  (make-compred 'name name
                'params params
                'proc proc
                'score score))

(define (extract-name+params pred-form)
  (cond ((symbol? pred-form)
         (values pred-form '()))
        ((pair? pred-form)
         (values (car pred-form) (cdr pred-form)))
        (else
         (error "Bad predicate form" pred-form))))

(define (compile-plain-predicate f params)
  (let ((a (arity f)))
    (cond ((= (cdr a) 1)
           (lambda (x) (f x)))
          ((= (cdr a) 2)
           (let ((p (resolve-param (car params))))
             (lambda (x) (f p x))))
          (else
           (lambda (x)
             (apply f (append (map resolve-param params) (list x))))))))

(define (lookup-score name params)
  (let ((v ((generics 'priority-table) name)))
    (cond ((number? v) v)
          ((procedure? v) (apply v params))
          (else (error "Unregistered predicate score:" name)))))

(define (normalize-one-arg arg-spec)
  (let* ((pred-form (car arg-spec))
         (var       (cadr arg-spec)))
    (call-with-values
        (lambda ()
          (extract-name+params pred-form))
      (lambda (name params)
        (let* ((raw-f (symbol->value name))
               (proc
                (cond ((predicate? raw-f)
                       (compile-plain-predicate raw-f params))
                      ((pred-constr? raw-f)
                       (apply raw-f (map resolve-param params)))
                      ((combinator? raw-f)
                       (apply raw-f (map resolve-param params)))
                      (else
                       (error "Unknown predicate type" raw-f))))
               (score (lookup-score name params)))
          (make-compred-new name params proc score))))))

(define (normalize-arglist args)
  (map normalize-one-arg args))

;;; ---------------------------------------------------------------------------
;;; Method and generic-function objects
;;; ---------------------------------------------------------------------------

(def-t method args attrs proc base-score layer-score arg-count
      id matcher guard-fn cont-fn off?)
(def-t gf name attrs methods cache cacheable? restart-table
      primaries befores afters arounds combiner)

;; Attribute accessors.  attrs-ref is a dilambda so
;; (set! (attrs-ref obj key) value) works.
(define attrs-ref
  (dilambda
   (lambda (obj prop)
     (plist-ref (obj 'attrs) prop))
   (lambda (obj prop val)
     (set! (obj 'attrs) (plist-put (obj 'attrs) prop val))
     val)))

(define (attrs-set! obj prop val)
  (set! (attrs-ref obj prop) val)
  ;; Keep the direct method slots in sync, so that mutating an attribute
  ;; through the attrs plist still affects dispatch.
  (if (method? obj)
      (cond ((eq? prop :guard) (set! (obj 'guard-fn) val))
            ((eq? prop :cont)  (set! (obj 'cont-fn) val))
            ((eq? prop :off)   (set! (obj 'off?) val))))
  val)

(define (mt-pr mt)     (attrs-ref mt :pr))
(define (mt-guard mt)  (mt 'guard-fn))
(define (mt-cont mt)   (mt 'cont-fn))
(define (mt-name mt)   (ensure-symbol (attrs-ref mt :name)))
(define (mt-score mt)  (mt 'base-score))

(defpred mt-off? (mt)
  (mt 'off?))

(define (mt-off! mt)
  (attrs-set! mt :off #t))

(define (mt-on! mt)
  (attrs-set! mt :off #f))

(defpred gf-cacheable? (gf)
  (gf 'cacheable?))

(define (layer-base-pr layer)
  (cond ((eq? layer 'before) 100)
        ((eq? layer 'around) 200)
        ((eq? layer 'after) 300)
        (else 0)))

(define (compute-layer-score layer attrs)
  (let ((user-pr (plist-ref attrs :pr))
        (base    (layer-base-pr layer)))
    (+ base (or user-pr 0))))

(define (mt-layer mt)
  (let ((raw (attrs-ref mt :layer)))
    (cond ((symbol? raw) raw)
          ((and (pair? raw) (symbol? (cadr raw))) (cadr raw))
          (else 'primary))))

;;; ---------------------------------------------------------------------------
;;; Method definition
;;; ---------------------------------------------------------------------------

(define-macro* (defmethod name args attrs :rest body)
  (let* ((arg-names (map (lambda (x) (cadr x)) args))
         (raw-layer (plist-ref attrs :layer))
         (layer-sym (cond ((symbol? raw-layer) raw-layer)
                          ((and (pair? raw-layer)
                                (symbol? (cadr raw-layer)))
                           (cadr raw-layer))
                          (else 'primary)))
         (guard-form (plist-ref attrs :guard))
         (cont-form  (plist-ref attrs :cont))
         (proc-form
          (if (eq? layer-sym 'around)
              `(lambda (,@arg-names next-mt)
                 ,@body)
              `(lambda ,arg-names
                 ,@body))))
    `(let* ((norm-args (normalize-arglist ',args))
            (pred-procs (list->vector
                         (map (lambda (cp) (cp 'proc)) norm-args)))
            (guard (if ',guard-form
                       (lambda ,arg-names ,guard-form)
                       #f))
            (cont (if ',cont-form
                      (lambda (,@arg-names k) ,cont-form)
                      #f))
            (matcher
             (lambda (argsv n)
               (and (= n ,(length args))
                    ,@(let loop ((i 0) (checks '()))
                        (if (= i (length args))
                            (reverse checks)
                            (loop (+ i 1)
                                  (cons `((pred-procs ,i) (argsv ,i))
                                        checks)))))))
            (method-object
             (make-method
              'args       (list->vector norm-args)
              'attrs      ',attrs
              'proc       ,proc-form
              'base-score (+ (or (plist-ref ',attrs :pr) 0)
                             (apply + (map (lambda (cp) (cp 'score))
                                           norm-args))
                             (if guard 1 0)
                             (if cont 1 0))
              'layer-score (compute-layer-score ',layer-sym ',attrs)
              'arg-count  ,(length args)
              'id         (inc! *method-id-counter*)
              'matcher    matcher
              'guard-fn   guard
              'cont-fn    cont
              'off?       (plist-ref ',attrs :off)))
            (gf (get-gf ',name)))
       (attrs-set! method-object :guard guard)
       (attrs-set! method-object :cont cont)
       (attrs-set! method-object :layer ',layer-sym)
       (cond
        ((eq? ',layer-sym 'primary)
         (push! method-object (gf 'primaries)))
        ((eq? ',layer-sym 'before)
         (push! method-object (gf 'befores))
         (set! (gf 'befores)
               (sort! (gf 'befores)
                      (lambda (a b)
                        (< (a 'layer-score) (b 'layer-score))))))
        ((eq? ',layer-sym 'around)
         (push! method-object (gf 'arounds))
         (set! (gf 'arounds)
               (sort! (gf 'arounds)
                      (lambda (a b)
                        (> (a 'layer-score) (b 'layer-score))))))
        ((eq? ',layer-sym 'after)
         (push! method-object (gf 'afters))
         (set! (gf 'afters)
               (sort! (gf 'afters)
                      (lambda (a b)
                        (> (a 'layer-score) (b 'layer-score))))))
        (else
         (error "Unknown method layer" ',layer-sym)))
       (push! method-object (gf 'methods))
       (set! (gf 'cacheable?)
             (every? (lambda (m)
                       (and (not (mt-guard m))
                            (not (mt-cont m))))
                     (vector->list (gf 'methods))))
       ;; Applicable sets can change when a method is added.
       (set! (gf 'cache) (make-hash-table 8 equal?))
       method-object)))

(define def-mt defmethod)

;;; ---------------------------------------------------------------------------
;;; Generic-function definition
;;; ---------------------------------------------------------------------------

(define-macro* (defgeneric gf-name (attrs ()) :rest body)
  (let ((method-clauses
         (filter (lambda (x)
                   (and (pair? x)
                        (eq? (car x) ':method)))
                 body)))
    (let ((method-exprs
           (map (lambda (clause)
                  (let ((args   (cadr clause))
                        (mattrs (caddr clause))
                        (mbody  (cdddr clause)))
                    `(defmethod ,gf-name ,args ,mattrs ,@mbody)))
                method-clauses))
          (combine-form (plist-ref attrs :combine)))
      `(begin
         (let ((gf-obj
                (make-gf
                 'name ',gf-name
                 'attrs ',attrs
                 'methods (vector)
                 'cache (make-hash-table 8 equal?)
                 'cacheable? #f
                 'restart-table (make-hash-table)
                 'primaries (vector)
                 'befores (vector)
                 'arounds (vector)
                 'afters (vector)
                 'combiner 'best)))
           (attrs-set! gf-obj :combine
                       (if ',combine-form
                           (normalize-combiner ',combine-form)
                           'best))
           (set! (gf-obj 'combiner) (attrs-ref gf-obj :combine))
           (reset! gf-obj (generics 'gf))
           (let ((idx (generics 'index)))
             (if idx (set! (idx ',gf-name) gf-obj)))
           gf-obj)
         ,@method-exprs))))

(define def-gf defgeneric)

(define (get-gf gf-name)
  (if (gf? gf-name)
      gf-name
      (let* ((idx (generics 'index))
             (hit (and idx (idx gf-name))))
        (if hit
            hit
            (let ((lst (filter (lambda (x)
                                 (eqv? gf-name (x 'name)))
                               (generics 'gf))))
              (if (null? lst)
                  (error "Generic function not found:" gf-name)
                  (let ((gf (car lst)))
                    (if idx (set! (idx gf-name) gf))
                    gf)))))))

(define (normalize-combiner comb)
  (let ((comb (unwrap-quote comb)))
    (cond ((eq? comb 'best) 'best)
          ((eq? comb 'all) (lambda (xs) xs))
          ((eq? comb '+) (lambda (xs) (apply + xs)))
          ((eq? comb 'max) (lambda (xs) (apply max xs)))
          ((eq? comb 'min) (lambda (xs) (apply min xs)))
          ((procedure? comb) comb)
          ;; defgeneric attrs are unevaluated, so allow a literal lambda
          ;; form as a custom combiner.
          ((and (pair? comb) (eq? (car comb) 'lambda))
           (eval comb))
          (else (error "Unknown combiner" comb)))))

(define (gf-combiner gf)
  ;; The :combine attribute is normalized once, when the GF is defined.
  (let ((comb (gf 'combiner)))
    (if (eq? comb 'best) #f comb)))

;;; ---------------------------------------------------------------------------
;;; Control-transfer markers
;;; ---------------------------------------------------------------------------

(define *layer-abort-marker* (gensym "layer-abort"))
(define *hard-redispatch-marker* (gensym "hard-redispatch"))
(define *skip-next-marker* (gensym "skip-next"))
(define *skip-layer-marker* (gensym "skip-layer"))
(define *skip-all-marker* (gensym "skip-all"))
(define *restart-primary-marker* (gensym "restart-primary"))
(define *restart-no-combine-marker* (gensym "restart-no-combine"))
(define *restart-point-marker* (gensym "restart-point"))

(define (layer-abort . vals)
  (cond ((null? vals)
         (list *layer-abort-marker* #f))
        ((null? (cdr vals))
         (list *layer-abort-marker* (car vals)))
        (else
         (list *layer-abort-marker* vals))))

(define (hard-redispatch gf-name . args)
  (list *hard-redispatch-marker* gf-name args))

(define (skip-next)  (list *skip-next-marker*))
(define (skip-layer) (list *skip-layer-marker*))
(define (skip-all)   (list *skip-all-marker*))

(define (restart-primary gf-name . args)
  (list *restart-primary-marker* gf-name args))

(define (restart-no-combine gf-name . args)
  (list *restart-no-combine-marker* gf-name args))

(define (restart-point gf-name label args)
  (list *restart-point-marker* gf-name label args))

(define-macro (define-restart-point gf-name label . body)
  `(let* ((gf-obj (get-gf ',gf-name))
          (table  (gf-obj 'restart-table)))
     (set! (table ',label)
           (lambda (args)
             ,@body))
     table))

(define (escape-marker? x)
  (and (pair? x)
       (memq (car x)
             (list *layer-abort-marker*
                   *hard-redispatch-marker*
                   *skip-next-marker*
                   *skip-layer-marker*
                   *skip-all-marker*
                   *restart-primary-marker*
                   *restart-no-combine-marker*
                   *restart-point-marker*))))

(define (hard-redispatch-result? x)
  (and (pair? x)
       (eq? (car x) *hard-redispatch-marker*)))

(define (first-escape results)
  (cond ((null? results) #f)
        ((escape-marker? (car results)) (car results))
        (else (first-escape (cdr results)))))

;;; ---------------------------------------------------------------------------
;;; Layered method execution
;;; ---------------------------------------------------------------------------

(define *wrapper-cache-limit* 64)

(define (method-ids methods)
  (map (lambda (m) (m 'id)) methods))

(define (wrap-with-layers gf-obj primary before around after combiner best-primary)
  (let* ((cache   (gf-obj 'cache))
         (key     (list (method-ids primary)
                        (method-ids before)
                        (method-ids around)
                        (method-ids after)
                        (best-primary 'id)))
         (cached  (and cache (cache key)))
         (primary-proc (best-primary 'proc)))

    (if cached
        cached
        (let ((built
               (letrec
                       (;; Run a result through the universal escape handler.
                        (handle-escape
                         (lambda (result current-args)
                           (cond
                            ((and (pair? result)
                                  (eq? (car result) *layer-abort-marker*))
                             result)

                            ((and (pair? result)
                                  (eq? (car result) *hard-redispatch-marker*))
                             result)

                            ((and (pair? result)
                                  (eq? (car result) *skip-all-marker*))
                             (layer-abort #f))

                            ((and (pair? result)
                                  (eq? (car result) *restart-primary-marker*))
                             (let ((new-args (caddr result)))
                               (apply next-mt (if (null? new-args)
                                                  current-args
                                                  new-args))))

                            ((and (pair? result)
                                  (eq? (car result) *restart-no-combine-marker*))
                             (let ((call-args (caddr result)))
                               (map (lambda (mt)
                                      (apply (mt 'proc)
                                             (if (null? call-args)
                                                 current-args
                                                 call-args)))
                                    primary)))

                            ((and (pair? result)
                                  (eq? (car result) *restart-point-marker*))
                             (let* ((gf-name   (cadr result))
                                    (label     (caddr result))
                                    (call-args (cadddr result))
                                    (target    (get-gf gf-name)))
                               (restart-dispatch target label call-args current-args)))

                            (else result))))

                        ;; Process a method result from a before or after layer.
                        ;; Ordinary return values are ignored, while control transfers
                        ;; stop the layer and return their value.
                        (process-layer-result
                         (lambda (raw current-args continue)
                           (cond
                            ((and (pair? raw)
                                  (eq? (car raw) *layer-abort-marker*))
                             (cadr raw))

                            ((and (pair? raw)
                                  (eq? (car raw) *hard-redispatch-marker*))
                             raw)

                            ((and (pair? raw)
                                  (eq? (car raw) *skip-all-marker*))
                             (cadr (handle-escape raw current-args)))

                            ((and (pair? raw)
                                  (memq (car raw)
                                        (list *restart-primary-marker*
                                              *restart-no-combine-marker*
                                              *restart-point-marker*)))
                             (handle-escape raw current-args))

                            (else
                             (continue)))))

                        ;; Named restart dispatcher.
                        (restart-dispatch
                         (lambda (gf-object label call-args default-args)
                           (cond
                            ((eq? label 'before)
                             (let loop ((mts (reverse before))
                                        (args call-args))
                               (if (null? mts)
                                   (apply next-mt (if (null? args) default-args args))
                                   (let ((mt (car mts)))
                                     (process-layer-result
                                      (apply (mt 'proc) args)
                                      args
                                      (lambda ()
                                        (loop (cdr mts) args)))))))

                            ((eq? label 'around)
                             (let ((args (if (null? call-args) default-args call-args)))
                               (if (null? around)
                                   (apply next-mt args)
                                   (let ((chain (make-around-chain around)))
                                     (apply chain args)))))

                            ((eq? label 'primary)
                             (apply next-mt (if (null? call-args)
                                                default-args
                                                call-args)))

                            ((eq? label 'after)
                             (let loop ((mts (reverse after))
                                        (result #f))
                               (if (null? mts)
                                   result
                                   (let ((mt (car mts)))
                                     (process-layer-result
                                      (apply (mt 'proc) call-args)
                                      call-args
                                      (lambda ()
                                        (loop (cdr mts) result)))))))

                            ;; Custom restart points.
                            (else
                             (let* ((table (gf-object 'restart-table))
                                    (thunk (and table (table label))))
                               (if thunk
                                   (thunk call-args)
                                   (error "Unknown restart point" label)))))))

                        ;; Call the primary method(s), with or without a combiner.
                        (next-mt
                         (lambda args*
                           (let* ((call-args args*)
                                  (raw-result
                                   (if (and combiner (pair? primary))
                                       (let* ((results
                                               (map (lambda (mt)
                                                      (apply (mt 'proc) call-args))
                                                    primary))
                                              (escape (first-escape results)))
                                         (if escape
                                             escape
                                             (combiner results)))
                                       (apply primary-proc call-args))))
                             (handle-escape raw-result call-args))))

                        ;; Multi-around chain.  Each around receives args + next-mt.
                        (make-around-chain
                         (lambda (mts)
                           (lambda* (:rest args0)
                             (letrec ((chain
                                       (lambda (mts current-args)
                                         (if (null? mts)
                                             (apply next-mt current-args)
                                             (let* ((mt      (car mts))
                                                    (mt-proc (mt 'proc))
                                                    (rest    (cdr mts))
                                                    (next
                                                     (lambda* (:rest next-args)
                                                       (if (null? next-args)
                                                           (chain rest current-args)
                                                           (chain rest next-args)))))
                                               (let ((result
                                                      (apply mt-proc
                                                             (append current-args
                                                                     (list next)))))
                                                 (cond
                                                  ((and (pair? result)
                                                        (eq? (car result) *skip-next-marker*))
                                                   (chain (cdr rest) current-args))

                                                  ((and (pair? result)
                                                        (eq? (car result) *skip-layer-marker*))
                                                   (apply next-mt current-args))

                                                  (else
                                                   (handle-escape result current-args)))))))))
                               (chain mts args0)))))

                        ;; Final synthetic method: BEFORE -> AROUND/PRIMARY -> AFTER.
                        (proc
                         (lambda args
                           (let loop ((mts (reverse before))
                                      (current-args args))
                             (if (null? mts)
                                 (let ((result
                                        (if (null? around)
                                            (apply next-mt current-args)
                                            (let ((chain (make-around-chain around)))
                                              (apply chain current-args)))))
                                   (cond
                                    ((and (pair? result)
                                          (eq? (car result) *layer-abort-marker*))
                                     (cadr result))

                                    ((and (pair? result)
                                          (eq? (car result) *hard-redispatch-marker*))
                                     result)

                                    ((and (pair? result)
                                          (eq? (car result) *skip-all-marker*))
                                     #f)

                                    ((and (pair? result)
                                          (or (eq? (car result) *restart-primary-marker*)
                                              (eq? (car result) *restart-no-combine-marker*)))
                                     result)

                                    ((and (pair? result)
                                          (eq? (car result) *restart-point-marker*))
                                     (let* ((gf-name   (cadr result))
                                            (label     (caddr result))
                                            (call-args (cadddr result))
                                            (target    (get-gf gf-name)))
                                       (restart-dispatch target label call-args current-args)))

                                    (else
                                     ;; Run AFTER methods, honoring escapes from them.
                                     (let after-loop ((mts (reverse after))
                                                      (final result))
                                       (if (null? mts)
                                           final
                                           (let ((mt (car mts)))
                                             (process-layer-result
                                              (apply (mt 'proc) current-args)
                                              current-args
                                              (lambda ()
                                                (after-loop (cdr mts) final)))))))))

                                 ;; Still have BEFORE methods.
                                 (let ((mt (car mts)))
                                   (process-layer-result
                                    (apply (mt 'proc) current-args)
                                    current-args
                                    (lambda ()
                                      (loop (cdr mts) current-args)))))))))

                 (make-method
                  'args       (best-primary 'args)
                  'attrs      (best-primary 'attrs)
                  'proc       proc
                  'base-score (best-primary 'base-score)
                  'arg-count  (best-primary 'arg-count)
                  'id         -2
                  'matcher    #f
                  'guard-fn   #f
                  'cont-fn    #f
                  'off?       #f))))
          (when cache
            (when (>= (hash-table-entries cache) *wrapper-cache-limit*)
              (set! cache (make-hash-table 8 equal?))
              (set! (gf-obj 'cache) cache))
            (set! (cache key) built))
          built))))

;;; ---------------------------------------------------------------------------
;;; Dispatch
;;; ---------------------------------------------------------------------------

(define (matches-guard? mt args)
  (let ((g (mt-guard mt)))
    (if g (apply g args) #t)))

(define (matches-cont? mt args k)
  (let ((c (mt-cont mt)))
    (if c (apply c (append args (list k))) #t)))

(define no-primary-sentinel
  (make-method
   'args       (vector)
   'attrs      ()
   'proc       (lambda args
                 (error "next-mt invoked but no primary method exists"))
   'base-score -inf.0
   'arg-count  0
   'id         -1
   'matcher    (lambda (argsv n) #f)
   'guard-fn   #f
   'cont-fn    #f
   'off?       #f))

(define (resolve-primary app-primary arounds)
  (cond ((null? app-primary)
         (if (null? arounds)
             (error "No applicable primary or around method")
             no-primary-sentinel))
        (else #f)))

;; Return the applicable methods of one layer, in dispatch order.
(define (scan-applicable methods argsv args-length simple? args k)
  (let loop ((i 0) (acc '()))
    (if (= i (vector-length methods))
        (reverse acc)
        (let ((mt (methods i)))
          (loop (+ i 1)
                (if (and (not (mt 'off?))
                         ((mt 'matcher) argsv args-length)
                         (or simple?
                             (and (matches-guard? mt args)
                                  (matches-cont? mt args k))))
                    (cons mt acc)
                    acc))))))

(define (best-method methods)
  (if (null? methods)
      #f
      (let loop ((ms (cdr methods))
                 (best (car methods))
                 (best-score ((car methods) 'base-score)))
        (cond ((null? ms) best)
              (else
               (let ((score ((car ms) 'base-score)))
                 (if (> score best-score)
                     (loop (cdr ms) (car ms) score)
                     (loop (cdr ms) best best-score))))))))

(define* (pick-method-internal gf args (k #f) (simple? #f))
  (let* ((gf-obj      (get-gf gf))
         (primaries   (gf-obj 'primaries))
         (befores     (gf-obj 'befores))
         (arounds     (gf-obj 'arounds))
         (afters      (gf-obj 'afters))
         (argsv       (list->vector args))
         (args-length (length args))
         (app-primary (scan-applicable primaries argsv args-length
                                       simple? args k))
         (app-befores (scan-applicable befores argsv args-length
                                       simple? args k))
         (app-arounds (scan-applicable arounds argsv args-length
                                       simple? args k))
         (app-afters  (scan-applicable afters argsv args-length
                                       simple? args k))
         (primary-override (resolve-primary app-primary app-arounds))
         (chosen (if primary-override
                     (list primary-override)
                     app-primary))
         (best-mt (if primary-override
                      primary-override
                      (best-method app-primary))))
    (let ((combiner (gf-combiner gf-obj)))
      (wrap-with-layers gf-obj
                        chosen
                        app-befores
                        app-arounds
                        app-afters
                        combiner
                        best-mt))))

(define* (pick-method gf args (k #f))
  (pick-method-internal gf args k #f))

(define (pick-method-simple gf args)
  (pick-method-internal gf args #f #t))

;;; ---------------------------------------------------------------------------
;;; Calling generic functions
;;; ---------------------------------------------------------------------------

(define* (call-gf name :rest args)
  (let loop ((current-name name)
             (current-args args))
    (let ((gf (get-gf current-name)))
      (if (gf 'cacheable?)
          (let* ((mt     (pick-method-simple gf current-args))
                 (proc   (mt 'proc))
                 (result (apply proc current-args)))
            (if (hard-redispatch-result? result)
                (loop (cadr result) (caddr result))
                result))
          (call/cc
           (lambda (k)
             (let* ((mt     (pick-method gf current-args k))
                    (proc   (mt 'proc))
                    (result (apply proc current-args)))
               (if (hard-redispatch-result? result)
                   (loop (cadr result) (caddr result))
                   result))))))))

(define gf call-gf)

(define (redispatch gf-name . new-args)
  (apply call-gf gf-name new-args))

(define (redispatch-method gf-name . new-args)
  (pick-method gf-name new-args #f))

(define (call-gf/reuse-k name k args)
  (let loop ((current-name name)
             (current-args args))
    (let ((gf (get-gf current-name)))
      (if (gf 'cacheable?)
          (let* ((mt     (pick-method-simple gf current-args))
                 (proc   (mt 'proc))
                 (result (apply proc current-args)))
            (if (hard-redispatch-result? result)
                (loop (cadr result) (caddr result))
                result))
          (let* ((mt     (pick-method gf current-args k))
                 (proc   (mt 'proc))
                 (result (apply proc current-args)))
            (if (hard-redispatch-result? result)
                (loop (cadr result) (caddr result))
                result))))))

(define (redispatch-reuse-k gf-name k . new-args)
  (call-gf/reuse-k gf-name k new-args))

;;; ---------------------------------------------------------------------------
;;; Method lookup / forced dispatch
;;; ---------------------------------------------------------------------------

(define (get-mt gf arglist guard cont)
  (let* ((mts (vector->list ((get-gf gf) 'methods)))
         (norm-args (normalize-arglist arglist)))
    (call-with-exit
     (lambda (return)
       (for-each
        (lambda (mt)
          (let ((mt-args (mt 'args)))
            (when (and (equal? (map (lambda (sig) (sig 'name)) norm-args)
                               (map (lambda (sig) (sig 'name)) mt-args))
                       (equal? (map (lambda (sig) (sig 'params)) norm-args)
                               (map (lambda (sig) (sig 'params)) mt-args))
                       (equal? guard (mt-guard mt))
                       (equal? cont (mt-cont mt)))
              (return mt))))
        mts)
       #f))))

(define (get-mt-by-name gf name)
  (let ((mts (vector->list ((get-gf gf) 'methods))))
    (call-with-exit
     (lambda (return)
       (for-each
        (lambda (mt)
          (when (eq? name (mt-name mt))
            (return mt)))
        mts)
       #f))))

(define* (force-mt gf arglist guard cont :rest args)
  (let* ((mt (get-mt gf arglist guard cont))
         (proc (mt 'proc)))
    (apply proc args)))

;;; ---------------------------------------------------------------------------
;;; Introspection
;;; ---------------------------------------------------------------------------

(define (safe-apply proc args)
  (cond ((aritable? proc (length args))
         (apply proc args))
        ((aritable? proc 1)
         (proc args))
        (else
         'arity-mismatch)))

(define (safe-apply-cont proc args k)
  (let ((full (append args (list k))))
    (cond ((aritable? proc (length full))
           (apply proc full))
          ((aritable? proc (length args))
           (apply proc args))
          ((aritable? proc 1)
           (proc full))
          ((aritable? proc 2)
           (proc args k))
          (else
           'arity-mismatch))))

(define (gf-methods gf)
  (let ((ms (vector->list ((get-gf gf) 'methods)))
        (i 0))
    (map (lambda (m)
           (inc! i)
           (list (cons 'index      i)
                 (cons 'score      (m 'base-score))
                 (cons 'args       (m 'args))
                 (cons 'arg-count  (m 'arg-count))
                 (cons 'guard?     (not (boolean? (mt-guard m))))
                 (cons 'cont?      (not (boolean? (mt-cont m))))
                 (cons 'off?       (mt-off? m))))
         ms)))

(define (gf-trace-preds gf args)
  (let ((ms (vector->list ((get-gf gf) 'methods)))
        (i 0))
    (map (lambda (m)
           (inc! i)
           (let ((arglist (m 'args)))
             (list (cons 'index i)
                   (cons 'pred-results
                         (map (lambda (cp arg)
                                (let ((proc (cp 'proc)))
                                  (cons (cp 'name) (proc arg))))
                              arglist
                              args)))))
         ms)))

(define* (gf-trace-guards gf args (k #f))
  (let ((ms (vector->list ((get-gf gf) 'methods)))
        (i 0))
    (map (lambda (m)
           (inc! i)
           (let* ((g (mt-guard m))
                  (c (mt-cont m))
                  (guard-result
                   (if g (safe-apply g args) 'none))
                  (cont-result
                   (cond ((not c) 'none)
                         ((aritable? c (+ (length args) 1))
                          (apply c (append args (list k))))
                         ((aritable? c (length args))
                          (apply c args))
                         ((aritable? c 1) (c (append args (list k))))
                         ((aritable? c 2) (c args k))
                         (else 'arity-mismatch))))
             (list (cons 'index i)
                   (cons 'guard guard-result)
                   (cons 'cont  cont-result))))
         ms)))

(define* (gf-dispatch-trace gf args (k #f))
  (let ((ms (vector->list ((get-gf gf) 'methods)))
        (i 0))
    (map (lambda (m)
           (inc! i)
           (let* ((arglist (m 'args))
                  (preds
                   (map (lambda (cp arg)
                          (let ((proc (cp 'proc)))
                            (cons (cp 'name) (proc arg))))
                        arglist args))
                  (guard
                   (let ((g (mt-guard m)))
                     (if g (safe-apply g args) 'none)))
                  (cont
                   (let ((c (mt-cont m)))
                     (if c (safe-apply-cont c args k) 'none)))
                  (score (m 'base-score)))
             (list (cons 'index i)
                   (cons 'preds preds)
                   (cons 'guard guard)
                   (cons 'cont  cont)
                   (cons 'score score))))
         ms)))

;;; ---------------------------------------------------------------------------
;;; Method filtering helpers (introspection / debugging)
;;; ---------------------------------------------------------------------------

;; Accept a generic function, its name, or a list of method objects.
(define (methods-of x)
  (cond ((gf? x) (vector->list (x 'methods)))
        ((symbol? x) (vector->list ((get-gf x) 'methods)))
        (else x)))

(define (test-method method args)
  (let ((mt-arglist (method 'args))
        (mtarg-length (method 'arg-count)))
    (if (= mtarg-length (length args))
        (map (lambda (cp arg)
               ((cp 'proc) arg))
             mt-arglist args)
        '(#f))))

(define (filter-methods gf args)
  (let loop ((methods (methods-of gf))
             (result '()))
    (cond ((null? methods) (reverse result))
          ((mt-off? (car methods)) (loop (cdr methods) result))
          ((every? identity (test-method (car methods) args))
           (loop (cdr methods) (cons (car methods) result)))
          (else (loop (cdr methods) result)))))

(define (filter-guards methods args)
  (filter (lambda (x)
            (and (not (mt-off? x))
                 (let ((g (mt-guard x)))
                   (if g (apply g args) #f))))
          (methods-of methods)))

(define* (filter-conts methods args (k #f))
  (filter (lambda (x)
            (and (not (mt-off? x))
                 (let ((c (mt-cont x)))
                   (if c (apply c (append args (list k))) #f))))
          (methods-of methods)))
