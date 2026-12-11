# astra-guix

English | [中文](README.zh.md)

> The Guix channel for the Astra Lab Group's public projects.

<div align="center">

[![License](https://badgen.net/github/license/Astra-Lab-Group/astra-guix)](LICENSE)
[![Stars](https://badgen.net/github/stars/Astra-Lab-Group/astra-guix)](https://github.com/Astra-Lab-Group/astra-guix)
[![Last commit](https://badgen.net/github/last-commit/Astra-Lab-Group/astra-guix)](https://github.com/Astra-Lab-Group/astra-guix)
[![Star history](https://api.star-history.com/svg?repos=Astra-Lab-Group/astra-guix&type=Date)](https://star-history.com/#Astra-Lab-Group/astra-guix&Date)

</div>

---

## What this is

A **Guix channel**: a Git repository whose root is added to Guile's load path
by `guix pull`, so the package modules it carries become available to every
`guix` command afterwards.

It publishes what the organisation's public projects need in order to install
and to be built reproducibly: package definitions for software that upstream
Guix does not carry, and the module scaffolding those definitions share.

It is **not** a fleet configuration repository. Machine definitions, channel
pinning for a specific set of hosts, and deployment manifests live elsewhere and
are not published here — this channel describes *what the projects are*, never
*where they run*.

## Status

**One subject, three lines: `pnpm-11.28`, `pnpm-12.16`, `pnpm-12.21`.** The rule
this channel opened with was that the first package arrives when the project it
packages reaches a milestone that produces a release artefact. `astra-norma`
reached `0.1.0`, and its gates need pnpm, which upstream Guix does not carry.
Three lines are carried because three are in use — the harness lockfile pins
11.28.5, and two of its plugins were written against the 12.x lines — and a
consumer names the line it needs, so a bump is an edit to that consumer rather
than a change to everyone sharing one binding. The sections below remain the
contract for what follows rather than a description of content that exists.

## Use it

Add the channel to `~/.config/guix/channels.scm` beside the defaults:

```scheme
(cons (channel
        (name 'astra-guix)
        (url "https://github.com/Astra-Lab-Group/astra-guix.git")
        (branch "master"))
      %default-channels)
```

Then pull once:

```sh
guix pull
guix describe          # the astra-guix channel must appear with a commit
```

`guix describe` is the check, not the pull: a channel that is listed in the file
but absent from the output was not read, and the reason is almost always a URL
or branch that does not resolve.

## Develop against a checkout

Testing a definition before it is pushed does not require editing the channel
file — `-L` points one evaluation at a working tree:

```sh
guix build -L /path/to/astra-guix <package>
```

A definition is ready to publish when that build succeeds, the package installs,
and its `synopsis`/`description` pass `guix lint`.

## Conventions

| Rule | Why |
|:--|:--|
| Module namespace `(astra packages …)` | `astra` is this channel's namespace in Guile's global module space; a name outside it collides with other channels |
| One module per subject, not one per package | a package's dependencies are usually its neighbours |
| A definition pins an upstream commit and its hash | a channel that resolves a moving target is not reproducible |
| `master` is the release branch | Guix's own convention, and the branch a channel entry matches by default |
| No machine-specific values | a package definition that knows a hostname cannot be published |

## Licence

AGPL-3.0-or-later. See [LICENSE](LICENSE).

Package definitions carry the licence of the software they package; this
repository's licence covers the definitions themselves.
