# Agent Instructions — astra-guix

## Scope

This repository is a **Guix channel**: package modules under
`(astra packages …)`, consumed by `guix pull`. It publishes definitions for
software that upstream Guix does not carry.

The agent may add, change and test package definitions. It may not add machine
definitions, deployment manifests, or anything that names a host — those belong
to the fleet configuration repository, which is private and never mirrored
here.

## Working style

Concise, present-tense, forward-looking. State rules, not history; history is
in `git log`.

## Rules

1. **A definition pins a commit and a hash.** If upstream moves, the pin moves
   in a reviewed commit — a channel that resolves a branch head is not
   reproducible and cannot be built offline.
2. **Modules group by what a project needs.** `(astra packages <subject>)`:
   `astra-harness` and `eutopia` for what each project needs, `toolchain` for
   build tools more than one of them uses. Add a flat topic when a subject
   outgrows its file; do not nest. Guix upstream and nonguix both stop at one
   level, even where a single module carries more than a thousand packages.
3. **Test with `-L` before pushing.** `guix build -L . <package>` from the
   checkout is the whole development loop; there is no second one.
4. **`master` is the release branch.** Do not push to it directly from a working
   tree that has not been built.
5. **Merging: fast-forward only, and no pull-request merge button.** `master`
   takes fast-forward merges only — never a merge commit. `guix pull` verifies
   a GPG signature on *every* commit between the channel's introduction and
   its pin, and the forge's merge button produces a commit signed by the forge
   (not an authorized key) while its rebase / squash options produce an
   unsigned commit; every one of those paths aborts the pull with
   `commit <sha> lacks a signature`. Review happens before the merge, on the
   branch itself; the branch is then rebased onto `master` and pushed with a
   fast-forward. A PR, if opened at all, is a discussion record and is never
   merged through the UI.
5. **No host, no credential, no private domain.** A definition that carries one
   cannot be published; the repository is public from its first commit.
6. **`guix lint` is part of the gate**, not a suggestion: synopsis and
   description wording is checked by real people reading a package list.

## Completion discipline

Before declaring a change done: build the package, install it, run `guix lint`,
and re-read this file and `README.md` for claims the change just made false.

## Licence

AGPL-3.0-or-later for the definitions in this repository. Each packaged
program keeps its own licence, declared in its definition.
