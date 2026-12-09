#!/usr/bin/env python3
"""Shrink a resolved package clone to what one platform's build reads.

    Scripts/prune-package-clone.py <clonedSourcePackagesDir> <Package.resolved> macos

The macOS CI build caches its package clone, which is 8 GB as SwiftPM leaves
it. Two parts of it are never read again once the packages are resolved:

- XCFramework slices for other platforms (iOS, tvOS, visionOS, watchOS,
  simulators, Catalyst): about 4 GB. Each XCFramework keeps only the slices
  for the given platform (no variant), and its Info.plist lists only those,
  so Xcode never looks for a removed one.
- The full history in SwiftPM's repository clones: 3.5 GB. Each becomes a
  shallow clone of its pinned revision, tagged with its pinned version. The
  checkouts borrow their objects from these, so they keep working. With
  -skipPackageUpdates Xcode only checks that the pinned revision is there;
  an empty clone would make it fetch the whole history again.

Run it only on a clone that builds that one platform at those pins. Another
platform or a changed Package.resolved needs a fresh clone.
"""

import json
import os
import plistlib
import shutil
import subprocess
import sys


def make_writable(path: str) -> None:
    for root, _, files in os.walk(path):
        for name in [root, *(os.path.join(root, f) for f in files)]:
            if not os.path.islink(name):
                os.chmod(name, os.stat(name).st_mode | 0o200)


def tree_size(path: str) -> int:
    total = 0
    for root, _, files in os.walk(path):
        for name in files:
            file_path = os.path.join(root, name)
            if not os.path.islink(file_path):
                total += os.path.getsize(file_path)
    return total


def prune_xcframework(xcframework: str, platform: str) -> int:
    info_path = os.path.join(xcframework, "Info.plist")
    if not os.path.isfile(info_path):
        return 0
    with open(info_path, "rb") as file:
        info = plistlib.load(file)
    libraries = info.get("AvailableLibraries", [])
    keep = [
        library for library in libraries
        if library.get("SupportedPlatform") == platform
        and not library.get("SupportedPlatformVariant")
    ]
    if not keep or len(keep) == len(libraries):
        return 0
    kept = {library["LibraryIdentifier"] for library in keep}
    # Package checkouts are read-only. The plist is rewritten first, so an
    # interrupted run never lists a slice that is already gone.
    make_writable(xcframework)
    info["AvailableLibraries"] = keep
    with open(info_path, "wb") as file:
        plistlib.dump(info, file)
    freed = 0
    for library in libraries:
        path = os.path.join(xcframework, library["LibraryIdentifier"])
        if library["LibraryIdentifier"] in kept or not os.path.isdir(path):
            continue
        freed += tree_size(path)
        shutil.rmtree(path)
    return freed


def prune_slices(clone: str, platform: str) -> None:
    freed = 0
    count = 0
    for top in ("checkouts", "artifacts"):
        for root, dirs, _ in os.walk(os.path.join(clone, top)):
            if ".git" in dirs:
                dirs.remove(".git")
            for name in [d for d in dirs if d.endswith(".xcframework")]:
                dirs.remove(name)
                removed = prune_xcframework(os.path.join(root, name), platform)
                if removed:
                    freed += removed
                    count += 1
    print(f"Pruned {count} XCFrameworks to {platform}, freeing {freed / 2**30:.1f} GiB.")


def git(*args: str) -> None:
    subprocess.run(["git", *args], check=True)


def shallow_repositories(clone: str, resolved: str) -> None:
    with open(resolved, encoding="utf-8") as file:
        pins = {pin["identity"]: pin["state"] for pin in json.load(file)["pins"]}
    repositories = os.path.join(clone, "repositories")
    if not os.path.isdir(repositories):
        return
    before = tree_size(repositories)
    for name in sorted(os.listdir(repositories)):
        full = os.path.join(repositories, name)
        # SwiftPM names each clone <last path component>-<hash>.
        state = pins.get(name.rsplit("-", 1)[0].lower())
        if not os.path.isdir(full) or name.endswith(".shallow") or not state:
            continue
        revision = state["revision"]
        shallow = full + ".shallow"
        shutil.rmtree(shallow, ignore_errors=True)
        git("init", "-q", "--bare", shallow)
        # Same remote and settings, so SwiftPM sees the clone it made.
        shutil.copyfile(os.path.join(full, "config"), os.path.join(shallow, "config"))
        git("-C", shallow, "fetch", "-q", "--depth=1", "--no-tags",
            "file://" + os.path.abspath(full), revision)
        reference = f"refs/tags/{state['version']}" if "version" in state else "refs/heads/main"
        git("-C", shallow, "update-ref", reference, revision)
        make_writable(full)
        shutil.rmtree(full)
        os.rename(shallow, full)
    after = tree_size(repositories)
    print(f"Shallowed the repository clones, freeing {(before - after) / 2**30:.1f} GiB.")


def main() -> int:
    if len(sys.argv) != 4:
        print("Usage: Scripts/prune-package-clone.py <clonedSourcePackagesDir> <Package.resolved> <platform>",
              file=sys.stderr)
        return 2
    clone, resolved, platform = sys.argv[1:]
    prune_slices(clone, platform)
    shallow_repositories(clone, resolved)
    return 0


if __name__ == "__main__":
    sys.exit(main())
