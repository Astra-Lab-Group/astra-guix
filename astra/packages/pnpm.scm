;;; astra/packages/pnpm.scm — three pnpm release lines, packaged one way.
;;; Copyright © 2026 Alrcatraz <alrcatraz@gmx.com>
;;;
;;; This file is part of astra-guix.
;;;
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;;
;;; Why this package exists: the harness and its plugins build with pnpm, and
;;; `guix package -A ^pnpm` is empty — upstream carries npm and yarn but no
;;; pnpm. Without definitions here, every consumer either reaches for an
;;; installer script or inherits whatever pnpm happens to be on PATH, and
;;; neither is reproducible. Three lines are carried because three are in use:
;;; 11.28.5 is what the harness lockfile pins, and the two 12.x lines are what
;;; two of the plugins were written against. A consumer names the line it
;;; needs, so a bump is a reviewed edit to that consumer rather than a silent
;;; change to everyone sharing one binding.
;;;
;;; Naming follows what upstream does for a fast-moving toolchain with several
;;; lines in flight: `rust-1.55` … `rust-1.60`, `python-3.10` … `python-3.12`,
;;; `guile-2.2` and `guile-3.0`. Each name is a line, not an exact version —
;;; `pnpm-11.28` takes every 11.28.x patch without being renamed.
;;;
;;; All three are the single-file executable from the GitHub release, unpacked
;;; and linked into `bin/`. They are deliberately NOT patchelf'd. The binary is
;;; Node's single-executable-application build: patchelf rewrites the ELF that
;;; the embedded payload locates itself from, and the result SIGSEGVs on start
;;; (measured in-container: a raw run answers 11.28.5, a patched run dies with
;;; 139). Instead the ELF is left alone and `bin/pnpm` is a wrapper that puts
;;; this package's own `lib/` on `LD_LIBRARY_PATH`, because the binary needs
;;; `libatomic.so.1` — glibc does not ship it and no profile puts it on the
;;; dynamic linker's search path (measured: `guix shell` leaves
;;; LD_LIBRARY_PATH unset even with gcc:lib in the manifest). The library is
;;; COPIED into the output rather than referenced: a gexp reference to gcc's lib
;;; output registers a different path than the wrapper names, so nothing
;;; protected it and a collection removed it (measured on a Guix System host).
;;; The executor image and an openSUSE host happen to have the library, which is
;;; why the bare binary ran there and failed elsewhere with `libatomic.so.1:
;;; cannot open shared object file`. A package in a public channel has to work
;;; on hosts it has never seen, so it carries what it needs. The 12.x lines are
;;; built the same way as the 11.x line rather than the way they were first
;;; packaged elsewhere — one from a `local-file` path that only exists inside
;;; the executor image, one as the npm tarball wrapped in a node shim — and
;;; neither of those is a definition a public channel can rebuild.
;;;
;;; The source is a public release asset: one URL per line, one sha256, no
;;; registry lookup — which is the whole point, since a shim that resolved a
;;; package manager at run time would leave the version a build uses unpinned
;;; by this repository.
;;;
;;; The `uri` is a LIST because `url-fetch` accepts "a string, or a list of
;;; strings denoting alternate URLs" (guix/download.scm, url-fetch*). GitHub is
;;; first because it is the canonical source and the only one whose continued
;;; existence we can rely on; three mirrors follow it for hosts that cannot
;;; reach github.com directly, which is a real condition on a China network.
;;; All three were proven byte-identical against this asset's sha256 before
;;; being written down — a mirror that returns HTML, or a different revision,
;;; fails the hash and the next URL is tried, so the fallback costs latency
;;; and cannot cost correctness. Order is therefore a latency choice: a user
;;; behind a GitHub block pays one timeout on the first URL and then builds.
;;; These mirrors are third-party and have been known to disappear; the recipe
;;; keeps working without them because GitHub is tried first.
;;;
;;; `origin` has no `mirrors` field — measured against the installed Guix, the
;;; record carries uri, method, hash, file-name, patches, snippet and
;;; patch-inputs, and declaring one produced `extraneous field initializers
;;; (mirrors)` — which is why the alternates live in `uri` instead. Guix's
;;; `%mirrors` table in (guix download) is consulted too, but it maps known
;;; hosts globally and none of its entries carry a pnpm release asset: every
;;; one of them answered 404 when 12.16.1 was fetched during a network blip.

(define-module (astra packages pnpm)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix build-system trivial)
  #:use-module (guix licenses)
  #:use-module (gnu packages base)                 ; tar, gzip
  #:use-module (gnu packages bash)                 ; the wrapper's interpreter
  #:use-module (gnu packages compression)
  #:use-module (gnu packages gcc))                 ; gcc:lib — libatomic.so.1

(define (pnpm-uris version)
  "Where to fetch the release asset for VERSION: GitHub first, then mirrors.
The path is shared so the four URLs cannot disagree about it, and every mirror
was proven byte-identical against this asset's sha256 before being listed."
  (let ((path (string-append "/pnpm/pnpm/releases/download/v"
                             version "/pnpm-linux-x64.tar.gz")))
    (list (string-append "https://github.com" path)
          (string-append "https://ghfast.top/https://github.com" path)
          (string-append "https://gh-proxy.com/https://github.com" path)
          (string-append "https://ghproxy.net/https://github.com" path))))

(define (make-pnpm version base32-hash)
  "A pnpm release line at VERSION, fetched from the public GitHub release asset
and verified against BASE32-HASH. The three lines differ only in those two
values, so they share one recipe: a second copy of it would be a place for the
packaging to drift between lines."
  (package
    (name "pnpm")
    (version version)
    (source (origin
              (method url-fetch)
              (uri (pnpm-uris version))
              (sha256 (base32 base32-hash))))
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let* ((out #$output)
                 (tar-bin #$(file-append tar "/bin/tar"))
                 (gzip-bin #$(file-append gzip "/bin/gzip"))
                 (bash-bin #$(file-append bash-minimal "/bin/bash"))
                 (loader #$(file-append glibc "/lib/ld-linux-x86-64.so.2"))
                 ;; gcc's lib OUTPUT, declared as an input below and read back
                 ;; by name. `(file-append gcc "lib")` is not the way: it
                 ;; concatenates rather than selecting the output, yielding a
                 ;; `…-gcc-14.3.0lib` path that no store has ever held — which
                 ;; is why the first version of this wrapper named a directory
                 ;; that did not exist. Upstream never spells it that way
                 ;; either; `(list gcc "lib")` in an inputs list is the form
                 ;; used in gnu/packages/storage.scm.
                 (atomic-dir (string-append (assoc-ref %build-inputs "gcc")
                                            "/lib"))
                 (work (string-append (getcwd) "/pnpm-work")))
            (mkdir work)
            (chdir work)
            (invoke tar-bin "-xf" (assoc-ref %build-inputs "source")
                    (string-append "--use-compress-program=" gzip-bin))
            (copy-recursively "." out)
            ;; The binary needs libatomic.so.1, libstdc++.so.6 and libgcc_s.so.1,
            ;; none of which glibc ships and no profile puts on the dynamic
            ;; linker's search path. Measured: `guix shell` leaves LD_LIBRARY_PATH
            ;; unset even with gcc:lib in the manifest, and a Guix System host has
            ;; no /usr/lib64 to fall back on — the executor image and an openSUSE
            ;; host do, which is why the bare binary ran there and failed here with
            ;; `libatomic.so.1: cannot open shared object file`. So `bin/pnpm`
            ;; becomes a wrapper naming the directory this output carries them in,
            ;; which works on every host without asking the host for anything.
            ;; The binary itself STAYS where the tarball put it: the 11.x
            ;; executable resolves `dist/` relative to its own location, and
            ;; moving it to libexec broke that with `Cannot find module
            ;; '…/libexec/dist/pnpm.mjs'` (measured). Rewriting the ELF with
            ;; patchelf is the other fix and it is the one measured to kill this
            ;; binary: patchelf rewrites the ELF the embedded payload locates
            ;; itself from, and the result SIGSEGVs on start.
            ;; Carry the libraries rather than point at their store paths. A gexp
            ;; reference to gcc's lib output is recorded as a reference to a
            ;; path the package does not actually name — `guix gc --references`
            ;; reported the `out` output while the wrapper held the `lib` one —
            ;; so nothing protected it, a collection removed it, and the wrapper
            ;; was left naming a directory that no longer existed. Copied into
            ;; this output they are part of the package's own closure, and no
            ;; collection can take them from there.
            ;;
            ;; Three, not one: the ELF's DT_NEEDED decides, and it differs by
            ;; line. Measured with the loader restricted to this directory —
            ;; which is what a Guix System host sees, having no /usr/lib64 —
            ;; 11.28.5 stopped at libstdc++.so.6 and both 12.x lines at
            ;; libgcc_s.so.1, after libatomic alone had already been carried.
            ;; All three come from gcc's lib output, and carrying the two a
            ;; line does not need costs a directory entry rather than a second
            ;; recipe.
            (mkdir-p (string-append out "/lib"))
            (for-each (lambda (name)
                        (copy-file (string-append atomic-dir "/" name)
                                   (string-append out "/lib/" name)))
                      '("libatomic.so.1" "libstdc++.so.6" "libgcc_s.so.1"))
            (mkdir-p (string-append out "/bin"))
            ;; The ELF's own interpreter is `/lib64/ld-linux-x86-64.so.2' — a path
            ;; every Guix System and every openSUSE host carries and no build
            ;; sandbox does, so the bare binary starts there with `required file
            ;; not found'. Running it through the store's loader says the same
            ;; thing without touching the ELF: patchelf would fix PT_INTERP
            ;; directly and is measured above to SIGSEGV this binary, while the
            ;; loader leaves it alone. `argv[0]' and `/proc/self/exe' both stay
            ;; the binary's own path, which is what `dist/' is resolved from.
            (call-with-output-file (string-append out "/bin/pnpm")
              (lambda (port)
                (display (string-append
                          "#!" bash-bin "\n"
                          "export LD_LIBRARY_PATH=\"" out "/lib"
                          "${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"\n"
                          "exec \"" loader "\" \"" out "/pnpm\" \"$@\"\n")
                         port)))
            (chmod (string-append out "/bin/pnpm") #o555)))))
    (native-inputs (list tar gzip bash-minimal (list gcc "lib")))
    (synopsis "Fast, disk space efficient package manager (single-file binary)")
    (description "The pnpm release binary, installed from the upstream
single-file executable and left unmodified so its embedded payload stays
intact.")
    (home-page "https://pnpm.io")
    (license expat)))

;; The line the harness lockfile pins.
(define-public pnpm-11.28
  (make-pnpm "11.28.5"
             "1na2kr283k85bl28h68fcsgagd0hv6bw19bpjzlcblrq5b9m7z4c"))

;; The lines two of the plugins were written against.
(define-public pnpm-12.16
  (make-pnpm "12.16.1"
             "09d80ayicpdy4kza2w6k601ahc8hwlbink6qsmxnykx1fh8zhpsn"))

(define-public pnpm-12.21
  (make-pnpm "12.21.0"
             "0454an7k0zgk5qlc29i4yhy11rnfwj8jlyydhd07y8aarwxpgi44"))
