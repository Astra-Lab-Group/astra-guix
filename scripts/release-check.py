#!/usr/bin/env python3
"""Check the facts a release across repositories must satisfy.

A release that spans repositories is a set of facts, each of which either holds
or does not. This script establishes the ones that can be established by
reading git: that the channel's pin names the tagged commit, that every
published branch carries the tagged content, that no private file is in a
published tree, and that every key the signature policy authorises is published.

Trees are compared rather than commits. A pull request adds a merge commit, so a
correct branch tip differs from the tag while carrying identical content; a
comparison of commit identifiers reports a divergence that does not exist.

    release-check.py                 every repository the channel pins
    release-check.py --repo eutopia  one repository
    release-check.py --gates         also run each repository's check target
    release-check.py --offline       use the refs as they are, fetch nothing

Exit status: 0 when every fact holds, 1 when one does not, 2 when a repository
or a pin cannot be read at all.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CHANNEL = HERE.parent
VERSION = re.compile(r'\(define %eutopia-version "([^"]+)"\)')
REPO = re.compile(r'#:repo "([^"]+)"')
COMMIT = re.compile(r'#:commit "([0-9a-f]{40})"')
PRIVATE = ("AGENTS.local.md", ".forgejo")

failures: list[str] = []
unreadable: list[str] = []


def run(args: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        args, cwd=cwd, capture_output=True, text=True, timeout=600
    )


def git(*args: str, cwd: Path) -> str | None:
    """The command's stdout, or None when it fails — a missing ref is not an error here."""
    done = run(["git", *args], cwd=cwd)
    return done.stdout.strip() if done.returncode == 0 else None


def remotes(path: Path) -> list[str]:
    """The repository's remote names. An unreadable repository has none."""
    return (git("remote", cwd=path) or "").split()


def report(ok: bool, where: str, what: str, detail: str = "") -> bool:
    line = f"{'ok  ' if ok else 'FAIL'} {where:<22} {what}"
    print(line + (f"  ({detail})" if detail and not ok else ""))
    if not ok:
        failures.append(f"{where}: {what}")
    return ok


def pins() -> list[tuple[str, str]]:
    """(repository, commit) for every package the channel defines."""
    text = (CHANNEL / "astra/packages/eutopia.scm").read_text(encoding="utf-8")
    repos = REPO.findall(text)
    commits = COMMIT.findall(text)
    if not repos or len(repos) != len(commits):
        unreadable.append("astra/packages/eutopia.scm: repo and commit counts differ")
        return []
    return list(zip(repos, commits))


def check_repository(repo: str, pin: str, root: Path, version: str, offline: bool) -> None:
    where = repo
    path = root / repo
    if not path.is_dir():
        unreadable.append(f"{repo}: no checkout at {path}")
        return

    if not offline:
        for remote in remotes(path):
            run(["git", "fetch", remote, "--quiet"], cwd=path)
        run(["git", "fetch", "origin", "keyring", "--quiet"], cwd=path)

    tag = f"v{version}"
    tagged = git("rev-parse", "--verify", "--quiet", f"refs/tags/{tag}^{{}}", cwd=path)
    exists = tagged is not None
    report(exists, where, f"tag {tag} exists")
    if not exists:
        return

    report(
        git("rev-parse", f"{tag}^{{}}", cwd=path) == pin,
        where,
        f"the pin names the tagged commit",
        f"pin={pin[:7]} tag={tagged[:7]}",
    )

    tag_tree = git("rev-parse", f"{tag}^{{}}^{{tree}}", cwd=path)
    readable = tag_tree is not None
    report(readable, where, "the tag's tree is readable")
    if not readable or tag_tree is None:
        return
    for remote in remotes(path):
        tip = git("rev-parse", "--verify", "--quiet", f"{remote}/master", cwd=path)
        if tip is None:
            report(False, where, f"{remote}/master is readable", "fetch failed or no such ref")
            continue
        tip_tree = git("rev-parse", f"{tip}^{{tree}}", cwd=path)
        if tip_tree is None:
            report(False, where, f"{remote}/master's tree is readable")
            continue
        report(
            tip_tree == tag_tree,
            where,
            f"the tag's content is on {remote}/master",
            f"tag={tag_tree[:7]} {remote}={tip_tree[:7]}",
        )

    for name in PRIVATE:
        present = git("ls-tree", "-r", "--name-only", f"{tag}^{{}}", cwd=path) or ""
        if name in present.splitlines():
            report(False, where, f"{name} is not in the published tree")


def check_keyring(channel: Path, offline: bool) -> None:
    """Every key the authorisation file names is published, and nothing else is."""
    authorised = set(
        re.findall(r'"([0-9A-F]{40})"', (channel / ".guix-authorizations").read_text())
    )
    if not offline:
        run(["git", "fetch", "origin", "keyring", "--quiet"], cwd=channel)
    listed = git("ls-tree", "-r", "--name-only", "origin/keyring", cwd=channel) or ""
    published = {name[: -len(".key")] for name in listed.splitlines() if name.endswith(".key")}

    report(
        authorised <= published,
        "astra-guix",
        "every authorised key is published",
        f"missing={sorted(authorised - published)}",
    )
    report(
        published <= authorised,
        "astra-guix",
        "every published key is authorised",
        f"unlisted={sorted(published - authorised)}",
    )


def check_gates(root: Path, repos: list[str]) -> None:
    for repo in repos:
        path = root / repo
        if not path.is_dir():
            continue
        done = run(["make", "check"], cwd=path)
        report(done.returncode == 0, repo, "its own gates pass", f"exit={done.returncode}")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="check the facts a release across repositories must satisfy"
    )
    parser.add_argument("--repo", help="check one repository")
    parser.add_argument("--gates", action="store_true", help="also run each check target")
    parser.add_argument("--offline", action="store_true", help="fetch nothing")
    parser.add_argument(
        "--root",
        type=Path,
        default=CHANNEL.parent,
        help="directory holding the repositories the channel pins",
    )
    args = parser.parse_args()

    all_pins = pins()
    if unreadable:
        for item in unreadable:
            print(f"FAIL {item}")
        return 2
    if args.repo:
        all_pins = [(r, c) for r, c in all_pins if r == args.repo]
        if not all_pins:
            print(f"FAIL no pin for {args.repo}")
            return 2

    definitions = (CHANNEL / "astra/packages/eutopia.scm").read_text(encoding="utf-8")
    found = VERSION.search(definitions)
    if found is None:
        print("FAIL astra/packages/eutopia.scm: no %eutopia-version")
        return 2
    version = found.group(1)
    print(f"release {version}: {len(all_pins)} pinned repositories\n")

    for repo, commit in all_pins:
        check_repository(repo, commit, args.root, version, args.offline)
    check_keyring(CHANNEL, args.offline)

    if args.gates:
        print()
        check_gates(args.root, [r for r, _ in all_pins])

    print()
    if unreadable:
        for item in unreadable:
            print(f"FAIL {item}")
        return 2
    if failures:
        print(f"{len(failures)} of the release's facts do not hold")
        return 1
    print("every fact holds")
    return 0


if __name__ == "__main__":
    sys.exit(main())
