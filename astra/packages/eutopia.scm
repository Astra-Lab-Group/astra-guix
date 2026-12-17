;;; The Eutopia harness and its components.
;;;
;;; The channel says what a release contains. One module for the official set, because the
;;; project owns all of it; a plugin's definition lives with its plugin and is added here as a
;;; row when there is one.
;;;
;;; Each definition names the commit and the hash, so two machines evaluating this channel
;;; produce the same store path. A component repository's own `guix.scm` is a development
;;; environment and installs no program; the package a deployment installs is the one below.

(define-module (astra packages eutopia)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix build-system guile)
  #:use-module (guix build-system trivial)
  #:use-module (gnu packages guile)
  #:use-module ((guix licenses) #:prefix license:)
  #:export (eutopia
            eutopia-protocol
            eutopia-delegation
            eutopia-extensions
            eutopia-cordis
            eutopia-context
            eutopia-execution
            eutopia-tools
            eutopia-security
            eutopia-norma
            eutopia-rsi
            eutopia-agency
            eutopia-storage
            eutopia-cli))

(define %eutopia-release "0.5.0")

;; assembly.md §Resolution: a tag or commit row is checked against "evidence recorded with
;; the package when it was built — the commit it came from, and the tags that point at
;; it". The generator reads every module the package ships, takes `component-provides` and
;; `component-version` from the source, and writes one `(eutopia evidence <component>)`
;; module per component. A checkout is not a package build and has no evidence; a tag or
;; commit row against it is refused before anything starts.
(define %write-evidence
  '((use-modules (ice-9 ftw) (srfi srfi-1) (ice-9 format))

     (define (scheme-files dir)
       (append-map (lambda (name)
                     (let ((path (string-append dir "/" name)))
                       (cond ((or (string=? name ".") (string=? name "..")) '())
                             ((string-suffix? ".scm" name) (list path))
                             ((file-is-directory? path) (scheme-files path))
                             (else '()))))
                   (scandir dir)))

     (define (forms-of path)
       (call-with-input-file path
         (lambda (port)
           (let loop ((acc '()))
             (let ((form (read port)))
               (if (eof-object? form) (reverse acc) (loop (cons form acc))))))))

     (define (definition-name form)
       (and (pair? form) (eq? (car form) 'define)
            (pair? (cadr form)) (car (cadr form))))

     (define (provided-of forms)
       (let ((f (find (lambda (f) (eq? (definition-name f) 'component-provides)) forms)))
         (and f (let ((body (caddr f)))
                  (and (pair? body) (eq? (car body) 'quote) (cadr body))))))

     (define (version-of forms)
       (let ((f (find (lambda (f) (eq? (definition-name f) 'component-version)) forms)))
         (and f (caddr f))))

     (define (module-name-of path)
       (map string->symbol
            (string-split (string-drop-right path (string-length ".scm")) #\/)))

     (define (tag-name component version)
       (let* ((s (symbol->string component))
              (rest (if (string-prefix? "eutopia-" s)
                        (substring s (string-length "eutopia-"))
                        s)))
         (string-append rest "-v" version)))

     (define (write-component! dir module component version commit)
       (let ((path (string-append dir "/" (symbol->string component) ".scm")))
         (call-with-output-file path
           (lambda (port)
             (format port "(define-module (eutopia evidence ~a)~%  #:export (component-evidence))~%~a"
                     component
                     (format #f "(define component-evidence~%  '((module ~s)~%    (commit ~s)~%    (tags (~s))))~%"
                             module commit (tag-name component version)))))))

     (let ((commit (cadr (command-line))))
       (unless (file-exists? "eutopia/evidence") (mkdir "eutopia/evidence"))
       (for-each
        (lambda (path)
          (let* ((forms (forms-of path))
                 (components (provided-of forms))
                 (version (version-of forms)))
            (when components
              (for-each (lambda (component)
                          (write-component! "eutopia/evidence" (module-name-of path)
                                            component version commit))
                        components))))
        (sort (scheme-files "eutopia") string<?)))))

(define %write-evidence-text
  (call-with-output-string
    (lambda (port)
      (for-each (lambda (form) (write form port) (newline port)) %write-evidence))))

;; A component's source is the commit the release pins. `url-fetch` of the archive is used
;; rather than `git-fetch` because the hash below was computed from the archive — a repository
;; tree and its archive are not the same bytes, and one hash cannot check both.
(define (eutopia-source repo commit hash)
  (origin
    (method url-fetch)
    (uri (string-append "https://github.com/Astra-Lab-Group/" repo
                        "/archive/" commit ".tar.gz"))
    (sha256 (base32 hash))))

;; Every component is a Guile library: modules under `(eutopia …)`, compiled by
;; `guile-build-system`, which is what makes a broken module a build failure rather than
;; something a user discovers when the component is loaded.
;;
;; The checkout keeps its modules under `src/`; the build system looks at the top level, so
;; that one level is moved up before the standard phases run.
(define* (eutopia-package #:key name version repo commit hash synopsis description
                     (inputs '()) (script-inputs '()))
  (package
    (name name)
    (version version)
    (source (eutopia-source repo commit hash))
    (build-system guile-build-system)
    (arguments
     (list #:phases
           #~(modify-phases %standard-phases
               (add-after 'unpack 'flatten-src
                 (lambda _
                   (when (file-exists? "src")
                     (copy-recursively "src" "src-tmp")
                     (delete-file-recursively "src")
                     (copy-recursively "src-tmp" ".")
                     (delete-file-recursively "src-tmp"))
                   ;; The checkout carries files that are not part of the
                   ;; library: the development environment's `guix.scm`, the
                   ;; test suites, and the scripts the document gate runs. The
                   ;; build system compiles every `.scm` it finds, so they are
                   ;; removed here rather than left to fail on an import that
                   ;; only a contributor's environment provides.
                   (for-each (lambda (path)
                               (when (file-exists? path)
                                 (delete-file-recursively path)))
                             '("guix.scm" "test" "tests" "scripts"))))
               (add-after 'flatten-src 'write-evidence
                 (lambda _
                   ;; The commit this package was built from and the tag each
                   ;; component's version carries, recorded with the package: the
                   ;; evidence a tag or commit row is checked against.
                   (let ((program (string-append (or (getenv "TMPDIR") "/tmp")
                                                 "/write-evidence-program")))
                     (call-with-output-file program
                       (lambda (port) (display #$%write-evidence-text port)))
                     (invoke "guile" "--no-auto-compile" "-s" program
                             #$commit)))))))
    ;; The paths the script embeds are build-time dependencies: they must
    ;; exist wherever the program runs. They are not propagated, so
    ;; installing the shell does not install the product.
    (native-inputs (append script-inputs (list guile-3.0)))
    ;; A Guile library is useful only if its consumer can reach its
    ;; modules, so the dependencies travel with it: a profile that
    ;; installs a component gets the modules that component imports,
    ;; without the user naming them.
    (propagated-inputs (append inputs (list guile-3.0)))
    (synopsis synopsis)
    (description description)
    (home-page (string-append "https://github.com/Astra-Lab-Group/" repo))
    (license license:agpl3+)))

(define-public eutopia-cordis
  (eutopia-package
   #:name "eutopia-cordis"
   #:version "0.1.0"
   #:repo "eutopia-cordis"
   #:commit "2369fd261652083fb3535e46cc1e3a7576a894af"
   #:hash "0jbn6jyyszl94mm2z41jn36w8s3qzxxvz4bfwaal5agnhqh9s94x"
   #:synopsis "The composition kernel of the Eutopia harness"
   #:description
   "Contexts, effects, dependencies and lifecycle: what a component is, how one is activated,
and the rules a write to a context obeys.  It knows nothing about any application domain."))

;; The library is not the product.  `eutopia` names what a user installs; this is what the
;; components are built from, and it takes the name the product would otherwise have.
(define-public eutopia-core
  (package
    (inherit (eutopia-package
              #:name "eutopia-core"
   #:version "0.1.0"
              #:repo "eutopia"
              #:commit "f60f1bd669acad868d01a02d55434d5f311cdef9"
              #:hash "0hx4w6aspqk1f5gcqgxb1lrpq1rpja8zcaa0d5kc8vxwafda39rx"
              #:inputs (list eutopia-cordis guile-json-4)
              #:synopsis "The core library of the Eutopia harness"
              #:description
              "The components that turn an instance document into a running harness:
loader, composition, assembly, agent, model, session and the rest of the core."))
    (license license:agpl3+)))

(define-public eutopia-context
  (eutopia-package
   #:name "eutopia-context"
   #:version "0.1.0"
   #:repo "eutopia-context"
   #:commit "08d31031cf43ecb4cde070eeb2eaacdde5863110"
   #:hash "17g2d4r1b1869wixn7pa39jdadzm1x0a3xp8kfwdnvqcyrn66mi0"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Keeping a conversation inside the model's window"
   #:description
   "A meter that measures the pressure a conversation puts on the model's window, and a
compaction that replaces a range of the surface with something readable back."))

(define-public eutopia-execution
  (eutopia-package
   #:name "eutopia-execution"
   #:version "0.1.0"
   #:repo "eutopia-execution"
   #:commit "b77732edad1d865b9802cd4cf78ca3a2335ec21f"
   #:hash "0n2mmh6jl8hc0lymzd4acllc6nwjbycziln22iynnnnksryvcyi3"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Starting a program, confining it, and deciding whether it may run"
   #:description
   "The execution layer: launching a subprocess, confining it to a workspace, deciding whether
an operation is permitted at all, and owning what the harness carries out with."))

(define-public eutopia-tools
  (eutopia-package
   #:name "eutopia-tools"
   #:version "0.1.0"
   #:repo "eutopia-tools"
   #:commit "5043c705bd743b180c8475e9b6be8298ad918a18"
   #:hash "1k5nsg72xwcdqff0c5db5qhc103yx5adifh545v9brca18yz8qcq"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "What a model can call, and how a call reaches a capability"
   #:description
   "The tool surface: the registry a capability is declared to, and the tools a complete agent
has — each declared, offered, called and returned through one vocabulary."))

(define-public eutopia-security
  (eutopia-package
   #:name "eutopia-security"
   #:version "0.1.0"
   #:repo "eutopia-security"
   #:commit "aebb31b25291f17deec46e36f8cc175007f304af"
   #:hash "1j0iq31w1mkvj001pkanggcbjyqh21fpc6l7y32ihz29jfpmg7kd"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Who reaches an instance, and what the harness carries out with"
   #:description
   "Two components and two directions: whether a peer may reach this instance, and the
credentials the harness itself holds.  Neither is a policy about what an agent may do."))

(define-public eutopia-norma
  (eutopia-package
   #:name "eutopia-norma"
   #:version "0.1.0"
   #:repo "astra-norma"
   #:commit "097ddebf5d02e1ff134ad36cf54b0950cbb9fc0a"
   #:hash "00s0fj3ndpgfslaqvc3fh7831781zhcj1mylxvn0w7cg215z8n4m"
   #:synopsis "Working principles, delivered in layers"
   #:description
   "The principles a session's declared scopes select, contributed to the context rather
than assembled into a prompt.  The scope tree and the matching live in the shared norma
core, which serves the other harnesses too; this package ships the component Eutopia
names, so a principle written for one host is one the others can deliver."))

(define-public eutopia-rsi
  (eutopia-package
   #:name "eutopia-rsi"
   #:version "0.1.0"
   #:repo "eutopia-rsi"
   #:commit "2efc6403c5dd0acd88c57bf1fe4d4b104734319c"
   #:hash "17k0pap893xlmfaa3b8h2b5ryvhdfg9jrmga20czd8apn0pwwhx6"
   #:synopsis "Observation, thresholds and a verdict, with the judge outside"
   #:description
   "What an instance records about its own failures, when a signature has crossed enough to
warrant a change, and what a change was judged to have done.  The judge that decides is a
separate process with its own source, credentials and namespace; this package ships the
machinery and the rule, not the judge's program, which the deployer installs."))

(define-public eutopia-agency
  (eutopia-package
   #:name "eutopia-agency"
   #:version "0.1.0"
   #:repo "eutopia-agency"
   #:commit "36a52b7c5b6e0eaa8b30a0a876c5414554242486"
   #:hash "1dbg3ndmpc3fklp7f6fgidvhp1y97l6bxdv9xxkpsngdy3pz076i"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "The peripheral capabilities a complete agent carries"
   #:description
   "A goal that advances across rounds, recorded in its session.  The harness runs without it:
an instance that names no goal tracks none."))

(define-public eutopia-storage
  (eutopia-package
   #:name "eutopia-storage"
   #:version "0.1.0"
   #:repo "eutopia-storage"
   #:commit "675c3bdea35524c45ae28839f553e1734cb8de70"
   #:hash "1s3301xf7qw4ds46w72kbl9ab762zr9biyh5lgfl4w0i1ka8cs1g"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Where state outlives the call that made it"
   #:description
   "A named root a session operates in, a value too large for the context spilled to a
locator, an attachment carried as a reference, and the registry those are stored through."))

(define-public eutopia-protocol
  (eutopia-package
   #:name "eutopia-protocol"
   #:version "0.1.0"
   #:repo "eutopia-protocol"
   #:commit "d49f4331998ce83c783fd9a997959a0bbb471981"
   #:hash "1isggj0cp9nqsin4d4ixyav7q0br8vq7w9aahsh6kvsr1a37c2vx"
   #:inputs (list eutopia-core eutopia-cordis guile-json-4)
   #:synopsis "The harness's outward interface: a host, and the adapters that speak protocols"
   #:description
   "A mapping from an external identifier to a session, kept outside the upstream session
schema, with the operations a protocol needs; the ACP and A2A adapters that translate onto
those operations; and the bundle an ACP deployment assembles."))

(define-public eutopia-extensions
  (eutopia-package
   #:name "eutopia-extensions"
   #:version "0.1.0"
   #:repo "eutopia-extensions"
   #:commit "ce57f2c208c6e746b2e8f72211cdf3d6793e29b1"
   #:hash "1ymah8y2hp8fbhsqz3bpdahfa1ninhj4ankrpx4qx3x1rky67vfp"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "The Eutopia harness's capability layer"
   #:description
   "The seven components a complete agent has \u2014 ptc, workflow, mcp, lsp, schedule, command and
telemetry. The layer is necessary rather than optional; what is genuinely optional arrives as a
plugin, published by whoever wrote it."))

(define-public eutopia-delegation
  (eutopia-package
   #:name "eutopia-delegation"
   #:version "0.1.0"
   #:repo "eutopia-delegation"
   #:commit "393ef4c70dd4e058348c174f4d6da39765b6de40"
   #:hash "1z039p928dqqjbnjmrhxsm9fnj30gzq0sgwgzynxn8pmx0bcj2pm"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Which instances exist, and what each is for"
   #:description
   "A registry of instances carrying a name, an endpoint and a role. It answers lookups and
nothing else: reaching an endpoint is the protocol's work and permission is another component's."))

;; The packages that ship the harness's component modules. One list: the product's
;; propagated inputs and the program's build-time inputs are both this list, so a component
;; added to the release is added once, and the executable cannot fall behind the product.
(define %eutopia-component-packages
  (list eutopia-core eutopia-cordis eutopia-context eutopia-execution eutopia-tools
        eutopia-security eutopia-norma eutopia-rsi eutopia-agency eutopia-storage
        eutopia-protocol eutopia-extensions eutopia-delegation))

(define-public eutopia-cli
  (package
    (inherit
     (eutopia-package
      #:name "eutopia-cli"
   #:version "0.1.0"
      #:repo "eutopia-cli"
      #:commit "69ad358d60527df3e7890831093fca50df66d6cc"
      #:hash "0gxgiddxq65crz5i5cqya2602s2j437i8imfc1m1g65aay36yydr"
      #:inputs (list eutopia-core eutopia-cordis guile-json-4)
      #:script-inputs %eutopia-component-packages
      #:synopsis "One task, one run, one output"
      #:description
      "The command-line shell for the Eutopia harness: it takes a task, runs it against an
instance, and writes the answer to standard output.  The executable ships with
this package, because the shell is what a command line is; `boot` is the core's,
and this wires it to a terminal."))
    (arguments
     (list #:phases
           #~(modify-phases %standard-phases
               (add-after 'unpack 'flatten-src
                 (lambda _
                   (when (file-exists? "src")
                     (copy-recursively "src" "src-tmp")
                     (delete-file-recursively "src")
                     (copy-recursively "src-tmp" ".")
                     (delete-file-recursively "src-tmp"))
                   (for-each (lambda (path)
                               (when (file-exists? path)
                                 (delete-file-recursively path)))
                             '("guix.scm" "test" "tests" "scripts"))))
               (add-after 'flatten-src 'write-evidence
                 (lambda _
                   (let ((program (string-append (or (getenv "TMPDIR") "/tmp")
                                                 "/write-evidence-program")))
                     (call-with-output-file program
                       (lambda (port) (display #$%write-evidence-text port)))
                     (invoke "guile" "--no-auto-compile" "-s" program
                             "a799c5f095b5725dc078da8a8d8a652fccd4c21f"))))
               (add-after 'install-documentation 'install-program
                 (lambda* (#:key inputs outputs #:allow-other-keys)
                   ;; The one thing a user runs. It is not a component: no
                   ;; document names it, and nothing reaches it through a
                   ;; service key.
                   ;;
                   ;; The module paths are written into the script. A profile's
                   ;; environment would supply them too, but the program is
                   ;; often run from a store path or a shell that has not
                   ;; sourced one, and a command that works only under a
                   ;; particular shell configuration is not a command.
                   (let* ((out (assoc-ref outputs "out"))
                          (guile (assoc-ref inputs "guile"))
                          (bin (string-append out "/bin"))
                          (program (string-append bin "/eutopia"))
                          ;; Every input that ships Guile modules: the directories come
                          ;; from the inputs the build was given, not from a name list
                          ;; that can fall behind the product.
                          (dirs (let loop ((inputs (acons "out" out inputs))
                                           (acc '()))
                                  (cond ((null? inputs) (reverse acc))
                                        ((let ((dir (cdar inputs)))
                                           (and dir
                                                (file-exists?
                                                 (string-append dir "/share/guile/site/3.0"))))
                                         (loop (cdr inputs) (cons (cdar inputs) acc)))
                                        (else (loop (cdr inputs) acc))))))
                     ;; The build environment carries neither srfi-1 nor ice-9 string-fun;
                     ;; joining a list is three lines, so it is written here rather than
                     ;; imported.
                     (define (join items sep)
                       (cond ((null? items) "")
                             ((null? (cdr items)) (car items))
                             (else (string-append (car items) sep
                                                  (join (cdr items) sep)))))
                     (mkdir-p bin)
                     (call-with-output-file program
                       (lambda (port)
                         (format port "#!~a/bin/guile --no-auto-compile~%!#~%" guile)
                         ;; `GUILE_LOAD_PATH` is read once at startup into
                         ;; `%load-path`; setting the variable now would
                         ;; change nothing. The list itself is what the
                         ;; module system consults.
                         (format port "(set! %load-path (append '~s %load-path))~%"
                                 (map (lambda (dir)
                                        (string-append dir "/share/guile/site/3.0"))
                                      dirs))
                         (format port
                                 (string-append
                                  "(set! %load-compiled-path"
                                  " (append '~s %load-compiled-path))~%")
                                 (map (lambda (dir)
                                        (string-append
                                         dir "/lib/guile/3.0/site-ccache"))
                                      dirs))
                         (display
                          (string-append
                           "(use-modules (ice-9 match) (srfi srfi-1)"
                           " (eutopia program) (eutopia cli))\n"
                           ";; The arguments are the shell's to read: a task is a one-shot run,\n"
                           ";; and no task asks the deployment which surface it declares.\n"
                           "(catch #t\n"
                           "  (lambda () (exit (cli-main (cdr (command-line))\n"
                           "                             #:boot boot #:serve boot-serve)))\n"
                           "  (lambda (key . args)\n"
                           "    (cond\n"
                           "      ((eq? key 'quit) (apply values args))\n"
                           "      ((memq key '(cli-no-instance cli-unknown-argument))\n"
                           "       (format (current-error-port)\n"
                           "               \"usage: eutopia --instance PATH [TASK ...]\\n\")\n"
                           "       (exit 2))\n"
                           "      (else\n"
                           "       (format (current-error-port) \"eutopia: ~a ~s\\n\" key args)\n"
                           "       (exit 1)))))\n")
                          port)))
                     (chmod program #o755)))))))))

;; distribution.md §Packages: "`eutopia` is what a user installs and `eutopia-cli` is what
;; runs."  A product has no source of its own — it is the set of pins rather than a part of
;; it — so installing it installs the shell, the tool surface, the execution layer, the
;; credentials and the context machinery together, each at the commit this channel pins.


(define-public eutopia
  (package
    (name "eutopia")
    (version %eutopia-release)
    (source #f)
    (build-system trivial-build-system)
    (arguments '(#:builder (begin (mkdir %output) #t)))
    ;; The program, and every package that ships a component module: the same list the
    ;; program's build-time inputs come from.
    (propagated-inputs (cons eutopia-cli %eutopia-component-packages))
    (synopsis "The Eutopia agent harness")
    (description
      "The Eutopia agent harness, installed as one: the command-line shell,
the tool surface, the execution layer, the credentials the harness holds,
context management, the principles a session's scopes select, and the
improvement machinery whose judge runs outside the harness.  Every part is a
package of its own, so a deployment may replace one; installing this one
installs them all at the commits this channel pins.")
    (home-page "https://github.com/Astra-Lab-Group/eutopia")
    (license license:agpl3+)))
