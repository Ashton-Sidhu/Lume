#!/usr/bin/env python3
"""Set each tracked file's mtime to the time of the last commit that changed it.

A fresh clone stamps every file with the clone time, so Xcode's incremental
build treats a cached DerivedData as stale and recompiles everything. With
mtimes derived from history, a file keeps the same mtime from run to run until
a commit changes it, and only what changed is rebuilt. A shallow clone gives
every file its HEAD commit's time, which is still stable for a pinned ref.

Usage: Scripts/pin-source-mtimes.py REPO [REPO ...]
"""

import os
import subprocess
import sys


def git(repo, *args):
    return subprocess.run(
        ["git", "-C", repo, "-c", "core.quotePath=false", *args],
        capture_output=True, text=True, check=True,
    ).stdout


def pin(repo):
    changed = {}
    when = None
    for line in git(repo, "log", "--format=%x00%ct", "--name-only", "--no-renames").split("\n"):
        if line.startswith("\0"):
            when = int(line[1:])
        elif line and line not in changed:
            changed[line] = when
    pinned = 0
    for path in git(repo, "ls-files", "-z").split("\0"):
        if path not in changed:
            continue
        full = os.path.join(repo, path)
        if os.path.isfile(full) and not os.path.islink(full):
            os.utime(full, (changed[path], changed[path]))
            pinned += 1
    print(f"{repo}: pinned {pinned} files")


for repo in sys.argv[1:]:
    pin(repo)
