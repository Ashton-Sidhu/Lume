# Source from Lume's Xcode build scripts to share SwiftPM storage.
if [[ -d /Volumes/DevSSD/Xcode ]]; then
    : "${LUME_SHARED_SPM:=/Volumes/DevSSD/Xcode/Lume-SharedSPM}"
    : "${LUME_PACKAGE_CACHE:=/Volumes/DevSSD/Xcode/SwiftPM-Cache}"
else
    : "${LUME_SHARED_SPM:=$HOME/Library/Developer/Lume-SharedSPM}"
    : "${LUME_PACKAGE_CACHE:=$HOME/Library/Caches/org.swift.swiftpm}"
fi
# Exported so the build's script phases (fix-ksplayer-frameworks.sh) find the
# shared checkouts too.
export LUME_SHARED_SPM LUME_PACKAGE_CACHE
