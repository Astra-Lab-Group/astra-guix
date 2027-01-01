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
  #:use-module (guix gexp)
  #:use-module (guix base32)
  #:use-module (guix download)
  #:use-module (guix monads)
  #:use-module (guix modules)
  #:use-module (guix store)
  #:use-module (guix build-system guile)
  #:use-module (guix build-system trivial)
  #:use-module (gnu packages guile)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages base)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages node)
  #:use-module (astra packages pnpm)
  #:use-module ((guix licenses) #:prefix license:)
  #:export (eutopia
            eutopia-webui
            eutopia-ui-server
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

(define %eutopia-release "0.6.4")

;; The commit that release came from. protocol.md §Handshake: a `hello` carries the program
;; version of the build behind it — the release and the commit — so a surface can tell the
;; reader what it reached. The build supplies these; a source tree that was not packaged
;; says nothing, which is a different fact from an empty version.
(define %eutopia-commit "675e1a9f4268920254dc6964cf1cf2d4f58a554e")

;; The interface server's own commit: the same handshake, the same reason, a different
;; repository. Named once so the source it fetches and the version its launcher states
;; cannot drift apart.
(define %eutopia-ui-server-commit "af53050e66e14c0cd00891edd5476dec179c2425")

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
   #:commit "623e0c30788a448f41c1816aaa614b2e953ba66d"
   #:hash "124flf1r5xkg2n4nspqizp590n318n0hsqrkwa096civcrwvyp76"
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
              #:commit %eutopia-commit
              #:hash "0kdl41942hqfr6ci655gs8g369l2rzabznh8l3x9m0dv7q8sl6qm"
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
   #:commit "1fe19e5fe271687535ff9c19f36e8092a8d3523d"
   #:hash "0pacc2yg5prc15m1ps52h0zzybpbl77bjdlqjpan7yg769x08vjb"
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
   #:commit "5d0bfa790d5614452e8a013128317afa1d5d5ebc"
   #:hash "082sc3br6haxc00z3j5s83i80746axvbfgkjhd626vl7mm06xnr0"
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
   #:commit "ad82d425bc4367bdd855ebb69f79f043edb227f9"
   #:hash "1b4ypw37194338vpqzgrqbaahmnyyncilcbrb44rs06s01dl9qm4"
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
   #:commit "771e36ab61c150b24f5f04e6af58e10245f5e0f3"
   #:hash "1s9j8n7akmh8cah8v52sa5hv1f8fck7rxnlh3wz125hp4dv2vnhs"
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
   #:commit "3d34ca4c90a07c15e07f3e6ed2e1dd37243d6c02"
   #:hash "1nwyql7kwbxlaixgzr67031b2zyidf5mpgxr4ny7sfqixassn5xm"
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
   #:commit "aa95a9e58252970c8c4b0df95d0e598d3dbe8866"
   #:hash "1q8g5adzlnqay2r77clhyql4qh5vj1kld7jpvbnrwz3vgz9j1jz5"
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
   #:commit "c12af366452702c590dfddf1ba722b1d562424e8"
   #:hash "1j2m5az6c2ll9612pl5wylkwmmq8d7z55dzv8fy5hkyvxbvvx2yi"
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
   #:commit "ac0e71a4e41c1121a57ce01f1dca1bd65c948c90"
   #:hash "0mvl64hhzrbzw3vnnk5g38b8gc0vk271zgqx94w8wjxcn6xzi8pd"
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
   #:commit "246067a5f80d923c155080878ce9ad9d9fd1ef38"
   #:hash "1gha8vw355hcpzdm9x6ahl5wn0bsykwcb1pzw0apbi7xp9n9v649"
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
   #:commit "55fe10b18fbe75f3861686183d44da6636dcdbde"
   #:hash "1h5diwgmbm1554h2qlms90lz9nv8667zbwy0hnd7ypwvarg6c9n4"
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
   #:commit "681d9ddf02318191a5421d2ee211d75e7e8abc34"
   #:hash "1g246fkg5sk7n5md7343hmj1vr05d9hmsdnh5jiy0m8d96fwww84"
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
      #:commit "4ce2d79261d63fc2019119ad9996c9cb48e8e36e"
      #:hash "1bmw1bs1x1x56ydanif38d8nsrchnlwm5f1p9ah99iq5nfnyc9ic"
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
                         ;; protocol.md §Handshake: the build supplies its own program
                         ;; version, and the shell is the process the harness runs in, so
                         ;; this is where a packaged tree states it. Nothing supplies
                         ;; `EUTOPIA_DIRTY` here: a build from a fixed archive is not a
                         ;; modified tree, and a value nothing supplied stays absent.
                         (display
                          (string-append
                           "(setenv \"EUTOPIA_RELEASE\" \"" #$%eutopia-release "\")\n"
                           "(setenv \"EUTOPIA_COMMIT\" \"" #$%eutopia-commit "\")\n")
                          port)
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


;; ---------------------------------------------------------------------------
;; The interface: the page a browser loads, and the process that serves it.
;; ---------------------------------------------------------------------------
;;
;; Neither is a component of the harness — the interface server is a process of its own
;; that spawns the harness and speaks the protocol to it (interface.md §The process
;; model) — so neither is a row of the bundle.  They are packages for the reason any
;; package is one: a deployment installs them.

;; The WebUI's dependencies are not in upstream Guix: react, vite and the tabler icons
;; are all absent, and `node-build-system` installs with `npm --offline`, so it cannot
;; fetch them either.  A fixed-output derivation is the one build with network access,
;; so the dependencies are fetched there — under the lockfile the repository pins — and
;; the package builds offline from the result.
;;
;; The output is the checkout with `node_modules` beside it, hashed as a directory: a
;; NAR carries no timestamp and no owner, so two builds differ only if the content
;; does.  pnpm's record of where it installed from is deleted — it names the build
;; machine — and HOME is redirected into the build directory so nothing else can.
(define* (pnpm-source-fetch uri hash-algo hash
                            #:optional name
                            #:key (system (%current-system))
                            (guile (default-guile))
                            (node node) (pnpm pnpm-12.16)
                            (bash bash-minimal))
  ;; URI is a pair: the checkout's archive URL, and the hash of that archive.  A
  ;; fetch method must be handed a hash before it may fetch anything, and keeping
  ;; the two together means a commit that moves takes its hash with it.
  (let ((url (car uri))
        (archive-hash (nix-base32-string->bytevector (cdr uri))))
    (mlet %store-monad ((archive (url-fetch url 'sha256 archive-hash
                                            #:system system))
                        (guile* (package->derivation guile system)))
      (gexp->derivation
       (or name "eutopia-webui-source")
       ;; The build script runs with Guile alone unless the modules it names are
       ;; copied into the derivation: `(guix build utils)' is Guix's, not Guile's.
       (with-imported-modules (source-module-closure '((guix build utils)))
         #~(begin
             (use-modules (guix build utils) (ice-9 ftw) (srfi srfi-1))
             (let ((work (string-append (getcwd) "/work")))
               (mkdir work)
               (chdir work)
               (setenv "PATH" (string-append #$gzip "/bin:" #$node "/bin:"
                                             (getenv "PATH")))
               (setenv "HOME" work)
               (setenv "XDG_CACHE_HOME" (string-append work "/cache"))
               (setenv "XDG_DATA_HOME" (string-append work "/data"))
               (setenv "XDG_CONFIG_HOME" (string-append work "/config"))
               ;; The archive comes from Guix's own downloader, so the only thing this
               ;; build fetches is what the lockfile pins — and node carries its own root
               ;; certificates, where curl would have needed the sandbox's.
               (invoke (string-append #$tar "/bin/tar") "xzf" #$archive)
               (chdir (find (lambda (f)
                              (and (not (member f '("." "..")))
                                   (file-is-directory? f)))
                            (scandir ".")))
               ;; The sandbox has no `/bin/sh', and pnpm spawns every package's
               ;; lifecycle script through one: the shell is named rather than
               ;; found, since PATH here holds no shell at all.
               (invoke (string-append #$pnpm "/bin/pnpm")
                       "install" "--frozen-lockfile"
                       (string-append "--config.script-shell="
                                      #$bash "/bin/bash"))
               ;; pnpm records where it installed from, and when: absolute paths of the
               ;; build directory and nanosecond timestamps of the lockfile are written
               ;; into these three.  A build machine's own paths and clock in the output
               ;; would make two builds of the same lockfile differ (measured: one run
               ;; against another differed in the workspace-state file alone).
               (for-each (lambda (f) (when (file-exists? f) (delete-file f)))
                         '("node_modules/.modules.yaml"
                           "node_modules/.pnpm/lock.yaml"
                           "node_modules/.pnpm-workspace-state-v1.json"))
               (let ((out #$output))
                 (mkdir out)
                 (copy-recursively "." out #:keep-mtime? #f)))))
       #:hash hash #:hash-algo hash-algo #:recursive? #t
       #:system system #:guile-for-build guile* #:local-build? #t
       #:leaked-env-vars '("http_proxy" "https_proxy"
                           "LC_ALL" "LC_MESSAGES" "LANG")))))

(define-public eutopia-webui
  (package
    (name "eutopia-webui")
    (version "0.1.0")
    (source
     (origin
       (method pnpm-source-fetch)
       ;; The archive URL and the hash of that archive: the method fetches it with
       ;; Guix's own downloader before anything in this build runs.
       (uri (cons "https://github.com/Astra-Lab-Group/eutopia-webui/archive/c4be2355bd8516c5d6ef6cfdf1594e843d53e9ad.tar.gz"
                  "03kkldmkv5417ss69nv6iqq39nsxpc96fwfmvgvf94k4lhfcwa1m"))
       ;; The hash of the checkout with its dependencies installed: the first build
       ;; reports what it produced, and this is what every later build must reproduce.
       (sha256 (base32 "1471k707akfzwdp9bahkl19vvcnpr98cxsd7dpap803vffmhd7ny"))))
    (build-system trivial-build-system)
    (arguments
     (list #:modules '((guix build utils))
           #:builder
           #~(begin
               (use-modules (guix build utils))
               (let* ((work (string-append (getcwd) "/work"))
                      (out #$output))
                 (mkdir work)
                 (copy-recursively #$source work #:keep-mtime? #f)
                 (chdir work)
                 (setenv "PATH" (string-append #$node "/bin:" #$pnpm-12.16 "/bin:"
                                               (getenv "PATH")))
                 (setenv "HOME" work)
                 (setenv "XDG_CACHE_HOME" (string-append work "/cache"))
                 (setenv "XDG_DATA_HOME" (string-append work "/data"))
                 (setenv "XDG_CONFIG_HOME" (string-append work "/config"))
                 ;; The build script is `tsc --noEmit && vite build'.  Its two halves
                 ;; are run by node directly: `pnpm run' would spawn a shell the sandbox
                 ;; does not have, and before that would re-verify the install by
                 ;; running `install', a coreutils program absent from this PATH.
                 (invoke (string-append #$node "/bin/node")
                         "node_modules/typescript/bin/tsc" "--noEmit")
                 (invoke (string-append #$node "/bin/node")
                         "node_modules/vite/bin/vite.js" "build")
                 (mkdir-p (string-append out "/share/eutopia/webui"))
                 (copy-recursively "dist"
                                   (string-append out "/share/eutopia/webui"))))))
    (native-inputs (list node pnpm-12.16))
    (synopsis "The Eutopia web interface: the page a browser loads")
    (description
     "The surface a browser drives the harness with: a TypeScript and React
application built with Vite, served by eutopia-ui-server.  It speaks the protocol and
reads nothing the stream does not carry.")
    (home-page "https://github.com/Astra-Lab-Group/eutopia-webui")
    (license license:agpl3+)))

;; The interface server is a Guile library like every component, but it is not one: it
;; declares no `component-provides`, so no evidence module is written for it — a
;; deployment document names components, and this is the process that serves them.
(define-public eutopia-ui-server
  (package
    (name "eutopia-ui-server")
    (version "0.1.0")
    (source (eutopia-source "eutopia-ui-server"
                            %eutopia-ui-server-commit
                            "0azc0hlrld08m652cpna79hjbn7d57s0crggr92g5ynhba9ihf99"))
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
                   (for-each (lambda (path)
                               (when (file-exists? path)
                                 (delete-file-recursively path)))
                             '("guix.scm" "test" "tests" "scripts"))))
               ;; The library is what a deployment's launcher calls; the program is what
               ;; a deployment installs.  Without one the package could only be reached
               ;; by writing the Scheme to call `web-adapter-main' by hand, which is
               ;; what the demo launcher did.  The page it serves is the sibling
               ;; package's, named here so the two are installed together.
               (add-after 'install-documentation 'install-program
                 (lambda* (#:key inputs outputs #:allow-other-keys)
                   (let* ((out (assoc-ref outputs "out"))
                          (guile (assoc-ref inputs "guile"))
                          (webui (assoc-ref inputs "eutopia-webui"))
                          (bin (string-append out "/bin"))
                          (program (string-append bin "/eutopia-ui-server"))
                          ;; Every input that ships Guile modules, the same way the
                          ;; shell finds them: from the build's inputs rather than a
                          ;; list of names that can fall behind the product.
                          (dirs (let loop ((inputs (acons "out" out inputs))
                                           (acc '()))
                                  (cond ((null? inputs) (reverse acc))
                                        ((let ((dir (cdar inputs)))
                                           (and dir
                                                (file-exists?
                                                 (string-append dir "/share/guile/site/3.0"))))
                                         (loop (cdr inputs) (cons (cdar inputs) acc)))
                                        (else (loop (cdr inputs) acc))))))
                     (mkdir-p bin)
                     (call-with-output-file program
                       (lambda (port)
                         (format port "#!~a/bin/guile --no-auto-compile~%!#~%" guile)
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
                         ;; protocol.md §Handshake: the build supplies its own program
                         ;; version, and this launcher is the process the interface server
                         ;; runs in, so this is where a packaged tree states it — the same
                         ;; two variables the shell states, read back by `server-versions`
                         ;; at /api/peer. Nothing supplies `EUTOPIA_DIRTY` here: a build
                         ;; from a fixed archive is not a modified tree.
                         (display
                          (string-append
                           "(setenv \"EUTOPIA_RELEASE\" \"" #$%eutopia-release "\")\n"
                           "(setenv \"EUTOPIA_COMMIT\" \"" #$%eutopia-ui-server-commit "\")\n")
                          port)
                         (display
                          (string-append
                           "(use-modules (eutopia web-adapter))\n"
                           ";; --port, --host and --assets, then the harness command\n"
                           ";; as the rest of the line: the adapter spawns it.  The host\n"
                           ";; is an address string here and an integer at the socket.\n"
                           "(define (host-value v)\n"
                           "  (cond ((string=? v \"any\") INADDR_ANY)\n"
                           "        ((string=? v \"loopback\") INADDR_LOOPBACK)\n"
                           "        (else (inet-pton AF_INET v))))\n"
                           "(let loop ((args (cdr (command-line)))\n"
                           "           (port 8000) (host \"loopback\")\n"
                           "           (assets \"" webui "/share/eutopia/webui\") (harness '()))\n"
                           "  (cond\n"
                           "    ((null? args)\n"
                           "     (web-adapter-main (reverse harness)\n"
                           "                       #:port port #:host (host-value host) #:assets assets))\n"
                           "    ((string=? (car args) \"--port\")\n"
                           "     (loop (cddr args) (string->number (cadr args)) host assets harness))\n"
                           "    ((string=? (car args) \"--host\")\n"
                           "     (loop (cddr args) port (cadr args) assets harness))\n"
                           "    ((string=? (car args) \"--assets\")\n"
                           "     (loop (cddr args) port host (cadr args) harness))\n"
                           "    (else (loop (cdr args) port host assets (cons (car args) harness)))))\n")
                          port)))
                     (chmod program #o755)))))))
    (native-inputs (list guile-3.0))
    (inputs (list eutopia-webui))
    (propagated-inputs (list guile-3.0 guile-json-4))
    (synopsis "The Eutopia interface server: the harness's protocol, served to a page")
    (description
     "The process that stands between a browser and the harness: it spawns the harness
as its child, speaks the protocol to it over that child's standard streams, and serves
the page and the events the page renders.  It holds one thing of its own — which tab
read where — and infers nothing outside the stream.")
    (home-page "https://github.com/Astra-Lab-Group/eutopia-ui-server")
    (license license:agpl3+)))

(define-public eutopia
  (package
    (name "eutopia")
    (version %eutopia-release)
    (source #f)
    (build-system trivial-build-system)
    (arguments '(#:builder (begin (mkdir %output) #t)))
    ;; The program, every package that ships a component module, and the interface:
    ;; installing the product is how a deployment gets a working page to open.  The
    ;; interface server is not a component — it spawns the harness and speaks the
    ;; protocol to it (interface.md §The process model) — so it is named here rather
    ;; than in the component list, and it carries the page.
    (propagated-inputs (append (list eutopia-cli eutopia-ui-server)
                               %eutopia-component-packages))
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
