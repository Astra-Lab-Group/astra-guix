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
            eutopia-cordis
            eutopia-context
            eutopia-execution
            eutopia-tools
            eutopia-security
            eutopia-cli))

(define %eutopia-version "0.1.0")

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
(define* (eutopia-package #:key name repo commit hash synopsis description
                     (inputs '()) (script-inputs '()))
  (package
    (name name)
    (version %eutopia-version)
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
                             '("guix.scm" "test" "tests" "scripts")))))))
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
   #:repo "eutopia-cordis"
   #:commit "17abb92713d101221d4a66dc792594cf1e5755d8"
   #:hash "0isar76ha3cm2kfq96sgcsqcvmgjf50x41q47z854vjlizjhay5x"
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
              #:repo "eutopia"
              #:commit "9566d93a1dc93ab9f1932371424880dbc6d240aa"
              #:hash "0w7nxdjarf41637xhxnxckyyh0mhr0v1bjnsq74b7jqabpg4zx23"
              #:inputs (list eutopia-cordis guile-json-4)
              #:synopsis "The core library of the Eutopia harness"
              #:description
              "The components that turn an instance document into a running harness:
loader, composition, assembly, agent, model, session and the rest of the core."))
    (license license:agpl3+)))

(define-public eutopia-context
  (eutopia-package
   #:name "eutopia-context"
   #:repo "eutopia-context"
   #:commit "edcbf8d445a08498347cd48eb697723d50234fcd"
   #:hash "1254hjjbgap518b4nfl7cblnvxjf87d67qgbyrzr33ssyyyqhrrn"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Keeping a conversation inside the model's window"
   #:description
   "A meter that measures the pressure a conversation puts on the model's window, and a
compaction that replaces a range of the surface with something readable back."))

(define-public eutopia-execution
  (eutopia-package
   #:name "eutopia-execution"
   #:repo "eutopia-execution"
   #:commit "1079b3bb777831433de4904cc54e1574453efe2f"
   #:hash "0iav12hvizgz54mjaz0wl4rskf4v34794hh1z7wph80nggsq30rw"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Starting a program, confining it, and deciding whether it may run"
   #:description
   "The execution layer: launching a subprocess, confining it to a workspace, deciding whether
an operation is permitted at all, and owning what the harness carries out with."))

(define-public eutopia-tools
  (eutopia-package
   #:name "eutopia-tools"
   #:repo "eutopia-tools"
   #:commit "9266ce8699914329f3c28c803e9e1eaafa3445d2"
   #:hash "1zkh0amwd3ks7qv5laawq0k78l7gjg9ag1qkw1fkz7q1lfzjzgra"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "What a model can call, and how a call reaches a capability"
   #:description
   "The tool surface: the registry a capability is declared to, and the tools a complete agent
has — each declared, offered, called and returned through one vocabulary."))

(define-public eutopia-security
  (eutopia-package
   #:name "eutopia-security"
   #:repo "eutopia-security"
   #:commit "99474ef9c5ac54b3d64d732266d84213105141a8"
   #:hash "1apw8k6f9n79jc48kx4ql6rkpcrfm0w6whfrlnjxkl4cbyxn270k"
   #:inputs (list eutopia-core eutopia-cordis)
   #:synopsis "Who reaches an instance, and what the harness carries out with"
   #:description
   "Two components and two directions: delegating a task to a subagent, and the credentials the
harness itself holds.  Neither is a policy about what an agent may do."))

(define-public eutopia-cli
  (package
    (inherit
     (eutopia-package
      #:name "eutopia-cli"
      #:repo "eutopia-cli"
      #:commit "f0664eccdc6b7a9359d8792fd53f02c121e6bed4"
      #:hash "07wd83qmlpnf63dsrmcv4w0g58wrr4qxw8kjhq8nf2ls33aqsxfq"
      #:inputs (list eutopia-core eutopia-cordis guile-json-4)
      #:script-inputs (list eutopia-context eutopia-execution
                           eutopia-tools eutopia-security)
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
                          (deps '("eutopia-core" "eutopia-cordis"
                                  "eutopia-context" "eutopia-execution"
                                  "eutopia-tools" "eutopia-security"
                                  "guile-json")))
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
                                 (apply append
                                        (map (lambda (dir)
                                               (if dir
                                                   (list (string-append
                                                          dir "/share/guile/site/3.0"))
                                                   '()))
                                             (cons (assoc-ref outputs "out")
                                                   (map (lambda (d) (assoc-ref inputs d))
                                                        deps)))))
                         (format port
                                 (string-append
                                  "(set! %load-compiled-path"
                                  " (append '~s %load-compiled-path))~%")
                                 (apply append
                                        (map (lambda (dir)
                                               (if dir
                                                   (list
                                                    (string-append
                                                     dir
                                                     "/lib/guile/3.0/site-ccache"))
                                                   '()))
                                             (cons (assoc-ref outputs "out")
                                                   (map (lambda (d) (assoc-ref inputs d))
                                                        deps)))))
                         (display
                          (string-append
                           "(use-modules (ice-9 match) (srfi srfi-1)"
                           " (eutopia program) (eutopia cli))\n"
                           "(match (command-line)\n"
                           "  ((_ \"--instance\" path task ...)\n"
                           "   (exit (cli-main (list \"--instance\" path"
                           " (string-join task \" \")) #:boot boot)))\n"
                           "  ((_ rest ...)\n"
                           "   (format (current-error-port)"
                           " \"usage: eutopia --instance PATH TASK\\n\")\n"
                           "   (exit 2)))\n")
                          port)))
                     (chmod program #o755)))))))))

;; distribution.md §Packages: "`eutopia` is what a user installs and `eutopia-cli` is what
;; runs."  A product has no source of its own — it is the set of pins rather than a part of
;; it — so installing it installs the shell, the tool surface, the execution layer, the
;; credentials and the context machinery together, each at the commit this channel pins.
(define-public eutopia
  (package
    (name "eutopia")
    (version %eutopia-version)
    (source #f)
    (build-system trivial-build-system)
    (arguments '(#:builder (begin (mkdir %output) #t)))
    (propagated-inputs
     (list eutopia-cli eutopia-context eutopia-execution eutopia-tools eutopia-security))
    (synopsis "The Eutopia agent harness")
    (description
      "The Eutopia agent harness, installed as one: the command-line shell,
the tool surface, the execution layer, the credentials the harness holds,
and context management.  Every part is a package of its own, so a
deployment may replace one; installing this one installs them all at the
commits this channel pins.")
    (home-page "https://github.com/Astra-Lab-Group/eutopia")
    (license license:agpl3+)))
