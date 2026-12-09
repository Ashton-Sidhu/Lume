#!/usr/bin/env python3
"""Drop every XCFramework slice but one platform's from a package clone.

    Scripts/prune-package-slices.py <clonedSourcePackagesDir> macos

The macOS CI build caches its package checkouts. Their XCFrameworks carry
iOS, tvOS, visionOS, watchOS, simulator and Catalyst slices it never links,
about 4 GB of the 4.6 GB of binaries. Each XCFramework keeps only the slices
for the given platform (no variant), and its Info.plist lists only those, so
Xcode never looks for a removed one. Run it only on a clone that builds that
one platform: a later build for another platform needs a fresh clone.
"""

import os
import plistlib
import shutil
import sys


def make_writable(path: str) -> None:
    for root, dirs, files in os.walk(path):
        for name in [root, *(os.path.join(root, f) for f in files)]:
            if not os.path.islink(name):
                os.chmod(name, os.stat(name).st_mode | 0o200)


def prune(xcframework: str, platform: str) -> int:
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
        identifier = library["LibraryIdentifier"]
        path = os.path.join(xcframework, identifier)
        if identifier in kept or not os.path.isdir(path):
            continue
        for root, _, files in os.walk(path):
            for name in files:
                file_path = os.path.join(root, name)
                if not os.path.islink(file_path):
                    freed += os.path.getsize(file_path)
        shutil.rmtree(path)
    return freed


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    clone, platform = sys.argv[1], sys.argv[2]
    freed = 0
    count = 0
    for top in ("checkouts", "artifacts"):
        for root, dirs, _ in os.walk(os.path.join(clone, top)):
            if ".git" in dirs:
                dirs.remove(".git")
            for name in [d for d in dirs if d.endswith(".xcframework")]:
                dirs.remove(name)
                removed = prune(os.path.join(root, name), platform)
                if removed:
                    freed += removed
                    count += 1
    print(f"Pruned {count} XCFrameworks to {platform}, freeing {freed / 2**30:.1f} GiB.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
