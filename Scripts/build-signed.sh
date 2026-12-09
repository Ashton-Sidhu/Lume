#!/bin/bash
# Build personal, Apple-signed apps using the local Xcode account and Keychain.
set -euo pipefail

usage() {
    echo "Usage: Scripts/build-signed.sh [macos|tvos|all]"
}

case "${1:-all}" in
    -h|--help) usage; exit 0 ;;
    all)
        result=0
        "$0" macos || result=1
        "$0" tvos || result=1
        exit "$result"
        ;;
    macos|tvos) platform="$1" ;;
    *) usage >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
source Scripts/xcode-storage.sh
team="${LUME_APPLE_TEAM_ID:-F4AQ9YJ7Q3}"
bundle_id="${LUME_SIGNING_BUNDLE_ID:-local.ashtonsidhu.Lume}"
app_group="${LUME_TV_APP_GROUP:-group.$bundle_id}"
output="${LUME_SIGNING_OUTPUT:-$PWD/build/signing}"
notary_profile="${LUME_NOTARY_PROFILE:-}"

mkdir -p "$output"
output="$(cd "$output" && pwd)"
result_dir="$(mktemp -d "$output/$platform.XXXXXX")"
work_dir="$(mktemp -d "$output/.work-$platform.XXXXXX")"
trap 'rm -r "$work_dir"' EXIT
# A fixed DerivedData path (CI restores it from a cache) lets the build reuse
# what an earlier run compiled; by default every run starts clean.
derived_data="${LUME_SIGNING_DERIVED_DATA:-$work_dir/DerivedData}"

make_entitlements() {
    local source="$1" destination="$2"
    cp "$source" "$destination"
    # Sideload builds use their own Apple identity and run without CloudKit.
    /usr/libexec/PlistBuddy \
        -c 'Delete :aps-environment' \
        -c 'Delete :com.apple.developer.aps-environment' \
        -c 'Delete :com.apple.developer.icloud-container-identifiers' \
        -c 'Delete :com.apple.developer.icloud-services' "$destination"
}

# Keep the playback packages optimized even in local development builds.
app_optimization=-Onone
if [[ "$platform" == tvos && "${LUME_TV_AD_HOC:-NO}" == YES ]]; then
    app_optimization=-O
fi
# shellcheck disable=SC2016
build_args=(
    -project Lume.xcodeproj -configuration Sideload
    -clonedSourcePackagesDirPath "$LUME_SHARED_SPM"
    -packageCachePath "$LUME_PACKAGE_CACHE"
    -onlyUsePackageVersionsFromResolvedFile
    "DEVELOPMENT_TEAM=$team"
    "LUME_INJECT_ENV=${LUME_INJECT_ENV:-YES}"
    ENABLE_DEBUG_DYLIB=NO
    'PRODUCT_BUNDLE_IDENTIFIER=$(LUME_BUNDLE_ID_$(TARGET_NAME):default=$(LUME_SIGNING_BUNDLE_PREFIX).framework.$(TARGET_NAME:rfc1034identifier))'
    "LUME_SIGNING_BUNDLE_PREFIX=$bundle_id"
    "LUME_BUNDLE_ID_Lume=$bundle_id"
    'SWIFT_OPTIMIZATION_LEVEL=$(LUME_SIGNING_OPTIMIZATION_$(TARGET_NAME):default=-O)'
    "LUME_SIGNING_OPTIMIZATION_Lume=$app_optimization"
)

if [[ -n "${LUME_SIGNING_DERIVED_DATA:-}" ]]; then
    # A reused DerivedData only pays off with incremental compilation: in
    # whole-module mode any change recompiles all of the app's Swift files.
    # shellcheck disable=SC2016
    build_args+=(
        'SWIFT_COMPILATION_MODE=$(LUME_SIGNING_COMPILATION_$(TARGET_NAME):default=wholemodule)'
        LUME_SIGNING_COMPILATION_Lume=singlefile
    )
fi

if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    # The checkout cache and SwiftPM's repository cache would otherwise each
    # store the large FFmpeg repositories on the same hosted runner.
    # Index data only serves an editor.
    build_args+=(-disablePackageRepositoryCache -jobs 2 -showBuildTimingSummary COMPILER_INDEX_STORE_ENABLE=NO)
fi

if [[ "$platform" == macos ]]; then
    identity="${LUME_MAC_SIGNING_IDENTITY:-}"
    if [[ -z "$identity" ]]; then
        identity="$(security find-identity -v -p codesigning |
            awk -v team="$team" '/Developer ID Application:/ && index($0, "(" team ")") { print $2 }' |
            sort -u)"
    fi
    if [[ -z "$identity" || "$identity" == *$'\n'* ]]; then
        echo "Set LUME_MAC_SIGNING_IDENTITY to a Developer ID Application certificate in your Keychain." >&2
        exit 1
    fi
    make_entitlements Lume/Lume.entitlements "$work_dir/mac.entitlements"
    if [[ -n "$notary_profile" ]]; then
        build_args+=(LUME_INJECT_ENV=NO)
    fi
    app="$derived_data/Build/Products/Sideload/Lume.app"
    build_args+=(
        -scheme Lume -derivedDataPath "$derived_data"
        -destination "platform=macOS,arch=$(uname -m)"
        "ARCHS=$(uname -m)" ONLY_ACTIVE_ARCH=YES
        CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$identity"
        "CODE_SIGN_ENTITLEMENTS=$work_dir/mac.entitlements"
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
        ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp REGISTER_APP_GROUPS=NO
    )
else
    make_entitlements Lume/Lume-tvOS.entitlements "$work_dir/tv.entitlements"
    cp LumeTopShelf/LumeTopShelf.entitlements "$work_dir/topshelf.entitlements"
    for entitlements in "$work_dir/tv.entitlements" "$work_dir/topshelf.entitlements"; do
        /usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $app_group" "$entitlements"
    done
    app_profile="${LUME_TV_APP_PROFILE:-}"
    topshelf_profile="${LUME_TV_TOPSHELF_PROFILE:-}"
    tv_signing_identity="Apple Development"
    if [[ "${LUME_TV_AD_HOC:-NO}" == YES ]]; then
        if [[ -z "$app_profile" || -z "$topshelf_profile" ]]; then
            echo "Ad Hoc signing requires the installed profiles for Lume and Top Shelf." >&2
            exit 1
        fi
        tv_signing_identity="${LUME_TV_SIGNING_IDENTITY:-Apple Distribution}"
        swift_version="$(xcrun swiftc --version)"
        if [[ "$swift_version" == *'Swift version 6.3.'* ]]; then
            # Swift 6.3 crashes in multiple SIL optimization passes for Lume.
            # Keep LLVM optimization enabled and limit the workaround to the app.
            # shellcheck disable=SC2016
            build_args+=(
                'OTHER_SWIFT_FLAGS=$(inherited) $(LUME_WORKAROUND_$(TARGET_NAME))'
                'LUME_WORKAROUND_Lume=-Xfrontend -disable-sil-perf-optzns'
            )
        fi
    fi
    if [[ -n "$app_profile" || -n "$topshelf_profile" ]]; then
        if [[ -z "$app_profile" || -z "$topshelf_profile" ]]; then
            echo "Manual tvOS signing requires both LUME_TV_APP_PROFILE and LUME_TV_TOPSHELF_PROFILE." >&2
            exit 1
        fi
        # shellcheck disable=SC2016
        build_args+=(
            CODE_SIGN_STYLE=Manual
            'PROVISIONING_PROFILE_SPECIFIER=$(LUME_PROFILE_$(TARGET_NAME))'
            "LUME_PROFILE_Lume=$app_profile"
            "LUME_PROFILE_LumeTopShelf=$topshelf_profile"
        )
    else
        build_args+=(-allowProvisioningUpdates CODE_SIGN_STYLE=Automatic)
    fi
    if [[ -n "${LUME_TV_DEVICE:-}" && -z "$app_profile" ]]; then
        build_args+=(
            -scheme Lume -derivedDataPath "$derived_data"
            -destination "platform=tvOS,id=$LUME_TV_DEVICE" -allowProvisioningDeviceRegistration
        )
        app="$derived_data/Build/Products/Sideload-appletvos/Lume.app"
    else
        build_args+=(-target Lume -sdk appletvos "OBJROOT=$work_dir/Objects" "SYMROOT=$work_dir/Products")
        app="$work_dir/Products/Sideload-appletvos/Lume.app"
    fi
    # Xcode expands the target-specific settings separately for the app and extension.
    # shellcheck disable=SC2016
    build_args+=(
        "CODE_SIGN_IDENTITY=$tv_signing_identity"
        'CODE_SIGN_ENTITLEMENTS=$(LUME_ENTITLEMENTS_$(TARGET_NAME))'
        "LUME_BUNDLE_ID_LumeTopShelf=$bundle_id.topshelf"
        "LUME_ENTITLEMENTS_Lume=$work_dir/tv.entitlements"
        "LUME_ENTITLEMENTS_LumeTopShelf=$work_dir/topshelf.entitlements"
        "LUME_APP_GROUP_IDENTIFIER=$app_group"
    )
    if [[ -z "$app_profile" && ( -n "${LUME_ASC_KEY_PATH:-}" || -n "${LUME_ASC_KEY_ID:-}" || -n "${LUME_ASC_ISSUER_ID:-}" ) ]]; then
        if [[ ! -r "${LUME_ASC_KEY_PATH:-}" || -z "${LUME_ASC_KEY_ID:-}" || -z "${LUME_ASC_ISSUER_ID:-}" ]]; then
            echo "API key signing requires LUME_ASC_KEY_PATH, LUME_ASC_KEY_ID, and LUME_ASC_ISSUER_ID." >&2
            exit 1
        fi
        build_args+=(
            -authenticationKeyPath "$LUME_ASC_KEY_PATH"
            -authenticationKeyID "$LUME_ASC_KEY_ID"
            -authenticationKeyIssuerID "$LUME_ASC_ISSUER_ID"
        )
    fi
fi

# A few pinned packages don't compile with this Xcode as published. Resolve
# the packages, then apply each Patches/<Package>-<version>-*.patch to its
# checkout once, so every machine builds the same source.
#
# LUME_PACKAGES_RESOLVED=YES (CI, after restoring the patched and pruned clone
# from its cache) skips that and builds the checkouts as they are.
if [[ "${LUME_PACKAGES_RESOLVED:-NO}" == YES ]]; then
    build_args+=(-disableAutomaticPackageResolution -skipPackageUpdates)
else
    resolve_args=(
        -project Lume.xcodeproj -scheme Lume
        -clonedSourcePackagesDirPath "$LUME_SHARED_SPM"
        -packageCachePath "$LUME_PACKAGE_CACHE"
        -onlyUsePackageVersionsFromResolvedFile
    )
    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
        resolve_args+=(-disablePackageRepositoryCache)
    fi
    echo "Resolving packages."
    xcodebuild -resolvePackageDependencies "${resolve_args[@]}" >"$result_dir/resolve.log" 2>&1 || {
        tail -30 "$result_dir/resolve.log" >&2
        exit 1
    }
    for patch in "$PWD"/Patches/*.patch; do
        [[ -e "$patch" ]] || continue
        package="$(basename "$patch")"
        package="${package%%-*}"
        checkout="$LUME_SHARED_SPM/checkouts/$package"
        if git -C "$checkout" apply --reverse --check "$patch" 2>/dev/null; then
            continue
        fi
        git -C "$checkout" apply "$patch"
        echo "Patched $package with $(basename "$patch")."
    done
    if [[ -n "${LUME_PRUNE_PACKAGES:-}" ]]; then
        Scripts/prune-package-clone.py "$LUME_SHARED_SPM" \
            Lume.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved "$LUME_PRUNE_PACKAGES"
    fi
fi

if [[ "$platform" == macos ]]; then
    # The Lume target's script phase converts KSPlayer's shallow macOS slices
    # to the deep layout mid-build: after Xcode has planned their copy and
    # signing for the shallow one, and while the embed copies (which don't wait
    # for it) may be writing the same frameworks. Fix the slices here instead,
    # so every build plans the layout it finds, and skip the phase.
    fixed="$(PLATFORM_NAME=macosx BUILD_DIR="$work_dir/none" BUILT_PRODUCTS_DIR="$work_dir/none" \
        Scripts/fix-ksplayer-frameworks.sh)"
    echo "Restructured $(grep -c Restructured <<<"$fixed" || true) KSPlayer frameworks."
    build_args+=(LUME_KSPLAYER_SLICES_FIXED=YES)
fi

echo "Building $platform. Log: $result_dir/build.log"
if ! xcodebuild build "${build_args[@]}" 2>&1 |
    awk '!/-authenticationKey(Path|ID|IssuerID)/' >"$result_dir/build.log"; then
    grep -E '(error:|failed with a nonzero exit code|BUILD FAILED)' "$result_dir/build.log" >&2 ||
        tail -30 "$result_dir/build.log" >&2
    exit 1
fi

if [[ "$platform" == tvos ]]; then
    extension="$app/PlugIns/LumeTopShelf.appex"
    for bundle in "$app" "$extension"; do
        if [[ ! -s "$bundle/embedded.mobileprovision" ]]; then
            echo "Missing embedded provisioning profile in $(basename "$bundle")." >&2
            exit 1
        fi
        /usr/libexec/PlistBuddy -c 'Print :LumeAppGroupIdentifier' "$bundle/Info.plist" |
            grep -Fx "$app_group" >/dev/null
    done
fi

codesign --verify --deep --strict "$app"
codesign -dv "$app" 2>&1 | grep -Fx "TeamIdentifier=$team" >/dev/null

if [[ "$platform" == macos && -n "$notary_profile" ]]; then
    ditto -c -k --keepParent "$app" "$work_dir/Lume.zip"
    xcrun notarytool submit "$work_dir/Lume.zip" --keychain-profile "$notary_profile" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
fi

# Copied, not moved: a reused DerivedData keeps its product for the next run.
ditto "$app" "$result_dir/Lume.app"
echo "Signed $platform app: $result_dir/Lume.app"
