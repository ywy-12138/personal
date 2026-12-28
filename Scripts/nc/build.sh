#!/usr/bin/env bash
# Builds a Ncontainer IPA on Linux, without Xcode, from this checkout.
#
#   bash Scripts/nc/build.sh
#       The app with all its extensions: build/nc/Ncontainer.ipa
#   NC_BUNDLE_ID=com.example.app NC_EXTENSIONS=0 NC_DISPLAY_NAME="My Name" \
#   NC_IPA_NAME=Custom.ipa bash Scripts/nc/build.sh
#       Another bundle ID (extension IDs follow it), no extensions, another name.
#
# See env.sh for every setting and what the build needs installed.
#
# It mirrors the Release configuration of LiveContainer.xcodeproj. Sources are
# collected by folder, so files added upstream are picked up; the target folders
# are listed below. Before building, pbxproj.py compares the Xcode project with
# pbxproj-snapshot.txt and stops if it changed, because a setting this script
# doesn't copy would only show up as a crash on the device.
#
# Output: $NC_BUILD_DIR/<name>.ipa, with the staged app, objects and logs in
# $NC_BUILD_DIR/<name>/. Like the official IPA it is ad-hoc signed, with each
# target's entitlements, so a sideloader can see what to register; it still has
# to be signed when installing it (AltStore, SideStore, xtool install or
# another sideloader).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
cd "$NC_REPO"
started=$SECONDS
GIT_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
GIT_COMMIT="$(git log -1 --format=%h 2>/dev/null || echo unknown)"

if ! "$PYTHON" "$NC_SCRIPTS/pbxproj.py" check "$NC_REPO"; then
    [[ "${NC_ALLOW_PBXPROJ_DRIFT:-0}" == 1 ]] || exit 1
    echo "warning: building anyway because NC_ALLOW_PBXPROJ_DRIFT=1" >&2
fi
# LaunchAppExtension's App Intents metadata (gen/LaunchAppExtension) is written by
# hand, since only Xcode can extract it. Stop when the intent's source changed.
INTENT_SOURCES="$NC_SCRIPTS/gen/LaunchAppExtension/sources.sha256"
if [[ "$NC_EXTENSIONS" == 1 ]] && ! sha256sum LaunchAppExtension/*.swift | diff -u "$INTENT_SOURCES" - >&2; then
    echo "error: LaunchAppExtension's Swift sources changed since gen/LaunchAppExtension/Metadata.appintents was" \
        "written. Update it to match (or copy it from an Xcode build of this commit), then run" \
        "sha256sum LaunchAppExtension/*.swift > Scripts/nc/gen/LaunchAppExtension/sources.sha256" >&2
    [[ "${NC_ALLOW_PBXPROJ_DRIFT:-0}" == 1 ]] || exit 1
    echo "warning: building anyway because NC_ALLOW_PBXPROJ_DRIFT=1" >&2
fi

NAME="${NC_IPA_NAME%.ipa}"
WORK="$NC_BUILD_DIR/$NAME"
APP="$WORK/Payload/LiveContainer.app"
CACHE="$NC_BUILD_DIR/cache"
rm -rf "$WORK" "$NC_BUILD_DIR/$NC_IPA_NAME"
mkdir -p "$WORK"/{obj,gen,include,modules,logs,failed} "$APP/Frameworks" "$CACHE"

echo "Building $NC_IPA_NAME: $NC_BUNDLE_ID, extensions=$NC_EXTENSIONS, iOS $NC_MIN_IOS," \
    "SDK $NC_SDK_VERSION (recorded as $NC_RECORDED_SDK), ad-hoc signing=$NC_ADHOC_SIGN, $NC_JOBS jobs"

# Which folders each product is built from. A folder holding a kind of file its
# product doesn't compile stops the build instead of leaving the file out.
declare -A FOLDERS=(
    [LiveContainerShared]="LiveContainer"
    [LiveContainerSwiftUI]="LiveContainerSwiftUI MultitaskSupport"
    [TweakLoader]="TweakLoader"
    [TestJITLess]="TestJITLess"
    [LiveProcess]="LiveProcess"
    [ShareExtension]="ShareExtension"
    [LaunchAppExtension]="LaunchAppExtension"
    [DownloadWidget]="DownloadWidget"
)
declare -A KINDS=(
    [LiveContainerShared]="m c" [LiveContainerSwiftUI]="swift m" [TweakLoader]="m" [TestJITLess]="m"
    [LiveProcess]="m" [ShareExtension]="swift m"
    [LaunchAppExtension]="swift m"
    [DownloadWidget]="swift"
)
PRODUCTS=(LiveContainerShared LiveContainerSwiftUI TweakLoader TestJITLess)
if [[ "$NC_EXTENSIONS" == 1 ]]; then
    PRODUCTS+=(LiveProcess ShareExtension LaunchAppExtension DownloadWidget)
fi

# sources <product> <extension>: that product's files of one kind, sorted.
sources() {
    local dirs
    read -ra dirs <<< "${FOLDERS[$1]}"
    find "${dirs[@]}" -type f -name "*.$2" ! -path LiveContainer/main.c | LC_ALL=C sort
}

for product in "${!FOLDERS[@]}"; do
    read -ra dirs <<< "${FOLDERS[$product]}"
    while IFS= read -r file; do
        ext="${file##*.}"
        [[ " ${KINDS[$product]} " == *" $ext "* ]] ||
            nc_die "$file: $product is not set up to compile .$ext files (Scripts/nc/build.sh)"
    done < <(find "${dirs[@]}" -type f \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.c' \
        -o -name '*.cpp' -o -name '*.cc' -o -name '*.s' -o -name '*.S' \) ! -path LiveContainer/main.c)
    unsupported="$(find "${dirs[@]}" \( -name '*.storyboard' -o -name '*.xib' -o -name '*.xcassets' -o -name '*.xcstrings' \
        -o -name '*.xcdatamodeld' -o -name '*.metal' -o -name '*.intentdefinition' \))"
    [[ -z "$unsupported" ]] || nc_die "the Linux build can't compile these resources yet: $unsupported"
done

# Xcode's header maps let any project header be included by name; list every
# folder that holds headers instead. gen/ gets the generated *-Swift.h headers.
# (LiveContainerSwiftUI/codesign's headers are picked up the same way, and its
# CodeSigner.m finds LCMachOUtils.h in LiveContainer/.)
INCLUDES=(-I "$WORK/gen" -I "$WORK/include")
while IFS= read -r dir; do
    INCLUDES+=(-I "$NC_REPO/$dir")
done < <(find LiveContainer LiveContainerSwiftUI MultitaskSupport TweakLoader TestJITLess \
    LiveProcess ShareExtension LaunchAppExtension DownloadWidget litehook/src litehook/external -name '*.h' -printf '%h\n' | LC_ALL=C sort -u)
XCC=()
for flag in "${INCLUDES[@]}"; do XCC+=(-Xcc "$flag"); done

# Compiler flags (Release: -Os, NS_BLOCK_ASSERTIONS). compile() adds ARC and weak
# references for Objective-C files.
CFLAGS=(-target "arm64-apple-ios$NC_MIN_IOS" -isysroot "$NC_SDK" -Os -g0 -std=gnu17
    -fmodules "-fmodules-cache-path=$CACHE/clang-modules" -DNS_BLOCK_ASSERTIONS=1 "${INCLUDES[@]}")
SHARED_CFLAGS=("${CFLAGS[@]}" -fcommon)                  # OTHER_CFLAGS of LiveContainerShared
VERSION_DEFINES=(-DCONFIG_TYPE='"Release"' -DCONFIG_BRANCH="\"$GIT_BRANCH\"" -DCONFIG_COMMIT="\"$GIT_COMMIT\"")
UI_CFLAGS=("${CFLAGS[@]}" "${VERSION_DEFINES[@]}")       # OTHER_CFLAGS of LiveContainerSwiftUI
EXT_CFLAGS=("${CFLAGS[@]}" -fapplication-extension)
SWIFTFLAGS=(-target "arm64-apple-ios$NC_MIN_IOS" -sdk "$NC_SDK" -resource-dir "$NC_SWIFT_RESOURCES"
    -module-cache-path "$CACHE/swift-modules" -swift-version 5 -O -wmo
    -parse-as-library  # LCBootstrap looks up the SwiftUI app's `main` by name
    -Xfrontend -enable-cross-import-overlays
    -load-plugin-executable "$NC_MACROS#SwiftUIMacros"
    -load-plugin-library "$NC_SWIFT_PLUGINS/libObservationMacros.so"
    -load-plugin-executable "$NC_MACROS#AppIntentsMacros"
    "${XCC[@]}")
# SWIFT_APPROACHABLE_CONCURRENCY and SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY,
# set on ShareExtension and LaunchAppExtension.
APPROACHABLE=(-enable-upcoming-feature DisableOutwardActorInference
    -enable-upcoming-feature GlobalActorIsolatedTypesUsability -enable-upcoming-feature InferIsolatedConformances
    -enable-upcoming-feature InferSendableFromCaptures -enable-upcoming-feature NonisolatedNonsendingByDefault
    -enable-upcoming-feature MemberImportVisibility)

# Every link records NC_RECORDED_SDK (env.sh), the SDK of the official build.
# Without it, binaries linked through swiftc claim the deployment target as their
# SDK and lose the iOS 26+ design; with the real SDK (27.x) iOS would apply its
# newer "linked on or after" rules to Ncontainer and the guest apps it runs.
PLATFORM=(-Xlinker -platform_version -Xlinker ios -Xlinker "$NC_MIN_IOS" -Xlinker "$NC_RECORDED_SDK")
BASE_LINKFLAGS=(-target "arm64-apple-ios$NC_MIN_IOS" -isysroot "$NC_SDK" "--ld-path=$NC_LD" -mlinker-version=1200
    "${PLATFORM[@]}")
LINKFLAGS=("${BASE_LINKFLAGS[@]}" -fobjc-arc -fobjc-link-runtime)
CLINK=("$CLANG" "${LINKFLAGS[@]}")
SLINK=("$SWIFTC" -target "arm64-apple-ios$NC_MIN_IOS" -sdk "$NC_SDK" -resource-dir "$NC_SWIFT_RESOURCES"
    "-ld-path=$NC_LD" -Xclang-linker -mlinker-version=1200 "${PLATFORM[@]}" -Xlinker "$NC_CLANG_RT")
FRAMEWORK_RPATHS=(-Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -rpath -Xlinker @loader_path/Frameworks)
EXTENSION_RPATHS=(-Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -rpath -Xlinker @executable_path/../../Frameworks)
DYLIB_VERSIONS=(-Xlinker -compatibility_version -Xlinker 1 -Xlinker -current_version -Xlinker 1)

# Parallel jobs. Each job's output goes to logs/<name>.log; a failing job prints
# its log and leaves a marker, and `finish` stops the build if any job failed.
job() {
    local name=$1; shift
    while (( $(jobs -rp | wc -l) >= NC_JOBS )); do wait -n || true; done
    (
        if ! "$@" > "$WORK/logs/$name.log" 2>&1; then
            { echo "error: $name failed:"; echo "  $*" | cut -c1-600
              grep -v 'does not support linking for platform' "$WORK/logs/$name.log" | tail -n 40; } >&2
            touch "$WORK/failed/$name"
        fi
    ) &
}
finish() {
    wait
    local failed
    failed="$(ls "$WORK/failed")"
    [[ -z "$failed" ]] || nc_die "$(wc -l <<< "$failed") step(s) failed: $(tr '\n' ' ' <<< "$failed")(logs in $WORK/logs)"
    echo "  $1 ($((SECONDS - started))s)"
}

# compile <product> <flags array name> <files...>: one object per file.
compile() {
    local product=$1 src obj
    local -n flags=$2
    shift 2
    mkdir -p "$WORK/obj/$product"
    for src in "$@"; do
        obj="$WORK/obj/$product/${src//\//_}.o"
        case "$src" in
            *.cpp) job "$product-${src//\//_}" "$CLANGXX" "${flags[@]}" -c "$src" -o "$obj" ;;
            *.mm)  job "$product-${src//\//_}" "$CLANGXX" "${flags[@]}" -fobjc-arc -fobjc-weak -c "$src" -o "$obj" ;;
            *.m)   job "$product-${src//\//_}" "$CLANG" "${flags[@]}" -fobjc-arc -fobjc-weak -c "$src" -o "$obj" ;;
            *)     job "$product-${src//\//_}" "$CLANG" "${flags[@]}" -c "$src" -o "$obj" ;;
        esac
    done
}

# swift_module <product> <bridging header or ""> <extra swiftc flags...> -- <files...>
# One whole-module job; its code generation runs on NC_JOBS threads, one object
# per source file, as Xcode does for whole-module builds.
swift_module() {
    local product=$1 header=$2 extra=()
    shift 2
    while [[ $1 != -- ]]; do extra+=("$1"); shift; done
    shift
    mkdir -p "$WORK/obj/$product"
    "$PYTHON" - "$WORK/obj/$product" "$NC_REPO" "$@" > "$WORK/obj/$product.swift-outputs.json" <<'PY'
import json, os, sys
out, repo, files = sys.argv[1], sys.argv[2], sys.argv[3:]
name = lambda f: os.path.relpath(os.path.abspath(f), repo).replace('/', '_')
json.dump({f: {'object': os.path.join(out, name(f) + '.o')} for f in files}, sys.stdout, indent=1)
PY
    # The module itself isn't needed, but emitting the ObjC header writes one, so
    # give it a path inside the build folder (otherwise it lands in the repo root).
    local import_header=()
    [[ -z "$header" ]] || import_header=(-import-objc-header "$header")
    job "$product-swift" "$SWIFTC" "${SWIFTFLAGS[@]}" "${extra[@]}" -module-name "$product" \
        "${import_header[@]}" -emit-objc-header-path "$WORK/gen/$product-Swift.h" \
        -emit-module-path "$WORK/modules/$product.swiftmodule" \
        -num-threads "$NC_JOBS" -output-file-map "$WORK/obj/$product.swift-outputs.json" -c "$@"
}

# objects <array name> <product>: that product's object files.
objects() { local -n list=$1; list=("$WORK/obj/$2"/*.o); }
has() { [[ " ${PRODUCTS[*]} " == *" $1 "* ]]; }

# 1. SwiftASN1 first: LiveContainerSwiftUI/codesign imports it (PKCS12 parsing),
# and the UI module needs its .swiftmodule on the search path. It is compiled
# from the checkout env.sh names and linked into LiveContainerSwiftUI below,
# as the Xcode project links the SPM product into that target.
mapfile -t asn1_swift < <(find "$NC_SWIFT_ASN1_SRC/Sources/SwiftASN1" -name '*.swift' | LC_ALL=C sort)
[[ ${#asn1_swift[@]} -gt 0 ]] || nc_die "no Swift sources under $NC_SWIFT_ASN1_SRC/Sources/SwiftASN1"
swift_module SwiftASN1 "" -- "${asn1_swift[@]}"
finish "compiled SwiftASN1"

# 2. Everything that doesn't need a generated Swift header, with the Swift modules.
mapfile -t ui_swift < <(sources LiveContainerSwiftUI swift)
# The Live Activity attributes type is shared with DownloadWidget: the Xcode
# project compiles this one file into both targets (an explicit build file in
# LiveContainerSwiftUI's Sources phase), so the mirror does the same.
ui_swift+=(DownloadWidget/NCDownloadActivityAttributes.swift)
swift_module LiveContainerSwiftUI LiveContainerSwiftUI/LiveContainerSwiftUI-Bridging-Header.h \
    -I "$WORK/modules" -- "${ui_swift[@]}"
mapfile -t files < <(sources LiveContainerShared m; sources LiveContainerShared c)
compile LiveContainerShared SHARED_CFLAGS "${files[@]}" litehook/src/litehook.c
compile LiveContainer CFLAGS LiveContainer/main.c
mapfile -t files < <(sources TweakLoader m); compile TweakLoader CFLAGS "${files[@]}"
mapfile -t files < <(sources TestJITLess m); compile TestJITLess CFLAGS "${files[@]}"
if has LiveProcess; then
    mapfile -t files < <(sources LiveProcess m); compile LiveProcess EXT_CFLAGS "${files[@]}"
fi
for ext in ShareExtension LaunchAppExtension; do
    has $ext || continue
    mapfile -t files < <(sources $ext swift)
    swift_module $ext "$ext/$ext-Bridging-Header.h" -application-extension "${APPROACHABLE[@]}" -- "${files[@]}"
    mapfile -t files < <(sources $ext m); compile $ext EXT_CFLAGS "${files[@]}"
done
if has DownloadWidget; then
    mapfile -t files < <(sources DownloadWidget swift)
    swift_module DownloadWidget "" -application-extension "${APPROACHABLE[@]}" -- "${files[@]}"
fi
finish "compiled"

# 3. LiveContainerSwiftUI's Objective-C, which imports LiveContainerSwiftUI-Swift.h.
mapfile -t files < <(sources LiveContainerSwiftUI m); compile LiveContainerSwiftUI UI_CFLAGS "${files[@]}"
finish "compiled LiveContainerSwiftUI's Objective-C"

# 4. Link. LiveContainerShared first, since the others link against it.
# Only link what the code uses, as Xcode's build does: UIKit must not load before
# LCBootstrap has set up the guest app (SDK spoofing, then the guest's own
# libraries), and LiveProcess keeps it from loading at all (LiveProcess/main.m).
# check.py fails the build if any of these binaries links UIKit.
F="$APP/Frameworks"
mkdir -p "$F/LiveContainerShared.framework" "$F/LiveContainerSwiftUI.framework"
objects o LiveContainerShared
job link-LiveContainerShared "${CLINK[@]}" -dynamiclib "${DYLIB_VERSIONS[@]}" "${FRAMEWORK_RPATHS[@]}" \
    -install_name @rpath/LiveContainerShared.framework/LiveContainerShared \
    -framework Foundation -framework Security "${o[@]}" "$NC_CLANG_RT" \
    -o "$F/LiveContainerShared.framework/LiveContainerShared"
finish "linked LiveContainerShared"

# OTHER_LDFLAGS of the LiveContainer target: its entry point is in main.c, which
# loads LiveContainerShared and calls LiveContainerMain. It is plain C, linked
# without the Objective-C flags so it loads nothing but libSystem, and it exports
# only the header, like an executable stripped by Xcode.
objects o LiveContainer
job link-LiveContainer "$CLANG" "${BASE_LINKFLAGS[@]}" -Xlinker -e -Xlinker _LiveContainerMainC \
    -Xlinker -exported_symbol -Xlinker __mh_execute_header \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks "${o[@]}" "$NC_CLANG_RT" -o "$APP/LiveContainer"
objects o LiveContainerSwiftUI
objects asn1o SwiftASN1
# -framework Security: codesign/CodeSigner.m calls the SecCodeSigner/SecStaticCode
# SPI directly (the Security.framework signer that replaced ZSign/OpenSSL).
job link-LiveContainerSwiftUI "${SLINK[@]}" -emit-library -module-name LiveContainerSwiftUI "${DYLIB_VERSIONS[@]}" \
    "${FRAMEWORK_RPATHS[@]}" -Xlinker -install_name -Xlinker @rpath/LiveContainerSwiftUI.framework/LiveContainerSwiftUI \
    -Xlinker -U -Xlinker '_OBJC_CLASS_$_RBSTarget' -F "$F" -framework LiveContainerShared -framework IOKit \
    -framework Security -larchive \
    "${o[@]}" "${asn1o[@]}" -o "$F/LiveContainerSwiftUI.framework/LiveContainerSwiftUI"
objects o TweakLoader
job link-TweakLoader "${CLINK[@]}" -dynamiclib "${DYLIB_VERSIONS[@]}" -install_name @rpath/TweakLoader.dylib \
    -Xlinker -U -Xlinker '_OBJC_CLASS_$_FBSSceneParameters' -Xlinker -U -Xlinker '_OBJC_CLASS_$_LSApplicationWorkspace' \
    -Xlinker -U -Xlinker '_OBJC_CLASS_$_DOCConfiguration' -framework Foundation -framework UIKit \
    "${o[@]}" "$NC_CLANG_RT" -o "$F/TweakLoader.dylib"
objects o TestJITLess
job link-TestJITLess "${CLINK[@]}" -dynamiclib "${DYLIB_VERSIONS[@]}" -install_name @rpath/TestJITLess.dylib \
    -framework Foundation "${o[@]}" "$NC_CLANG_RT" -o "$F/TestJITLess.dylib"
if has LiveProcess; then
    # DEAD_CODE_STRIPPING = NO in the Xcode project; nothing here is dead-stripped.
    mkdir -p "$APP/PlugIns/LiveProcess.appex"
    objects o LiveProcess
    job link-LiveProcess "${CLINK[@]}" -fapplication-extension -Xlinker -e -Xlinker _NSExtensionMain \
        "${EXTENSION_RPATHS[@]}" -F "$F" -framework LiveContainerShared -framework Foundation \
        "${o[@]}" "$NC_CLANG_RT" -o "$APP/PlugIns/LiveProcess.appex/LiveProcess"
fi
if has ShareExtension; then
    mkdir -p "$APP/PlugIns/ShareExtension.appex"
    objects o ShareExtension
    job link-ShareExtension "${SLINK[@]}" -emit-executable -application-extension \
        -Xlinker -e -Xlinker _NSExtensionMain "${EXTENSION_RPATHS[@]}" -F "$F" -framework LiveContainerShared \
        "${o[@]}" -o "$APP/PlugIns/ShareExtension.appex/ShareExtension"
fi
if has LaunchAppExtension; then
    # An ExtensionKit extension, but the Xcode project embeds it in PlugIns with
    # the others. Like every extension Xcode links, it starts in NSExtensionMain,
    # not in the Swift @main. assemble.py adds its Metadata.appintents.
    mkdir -p "$APP/PlugIns/LaunchAppExtension.appex"
    objects o LaunchAppExtension
    job link-LaunchAppExtension "${SLINK[@]}" -emit-executable -application-extension \
        -Xlinker -e -Xlinker _NSExtensionMain "${EXTENSION_RPATHS[@]}" -F "$F" -framework LiveContainerShared \
        "${o[@]}" -o "$APP/PlugIns/LaunchAppExtension.appex/LaunchAppExtension"
fi
if has DownloadWidget; then
    # A WidgetKit extension: like the others it starts in NSExtensionMain,
    # not in the Swift @main. It links no project framework -- the activity
    # attributes are compiled in, and ActivityKit/WidgetKit/SwiftUI are the
    # system's.
    mkdir -p "$APP/PlugIns/DownloadWidget.appex"
    objects o DownloadWidget
    job link-DownloadWidget "${SLINK[@]}" -emit-executable -application-extension \
        -Xlinker -e -Xlinker _NSExtensionMain "${EXTENSION_RPATHS[@]}" \
        -framework ActivityKit -framework WidgetKit -framework SwiftUI \
        "${o[@]}" -o "$APP/PlugIns/DownloadWidget.appex/DownloadWidget"
fi
finish "linked"

# 5. Strip like an Xcode archive (STRIP_STYLE): executables fully, dylibs of
# their local symbols, and only debug symbols where the project says "debugging"
# (LiveContainerShared and LiveProcess; LiveContainerMain is looked up by name).
strip_style() {
    case "$1" in
        */LiveContainerShared|*/LiveProcess) echo -S ;;
        "$APP/LiveContainer"|*.appex/*) echo --strip-all ;;
        *) echo -x ;;
    esac
}
while IFS= read -r -d '' bin; do
    if [[ "$(head -c 4 "$bin" | od -An -tx1 | tr -d ' \n')" == cffaedfe ]]; then
        llvm-strip "$(strip_style "$bin")" "$bin" || nc_die "llvm-strip failed on $bin"
    fi
done < <(find "$APP" -type f -print0)
echo "  stripped"

# 6. Info.plists, resources, strings, icons and the prebuilt CydiaSubstrate.
# LCVersionInfo is what the Xcode target's Run Script writes.
export NC_VERSION_INFO="Release ($GIT_BRANCH/$GIT_COMMIT)"
"$PYTHON" "$NC_SCRIPTS/assemble.py" "$APP"

# 7. Ad-hoc sign like Xcode's archive, so the entitlements travel with the IPA.
if [[ "$NC_ADHOC_SIGN" == 1 ]]; then
    "$PYTHON" "$NC_SCRIPTS/codesign.py" "$APP"
fi

# 8. Check the bundle and its signatures before packaging it.
"$PYTHON" "$NC_SCRIPTS/check.py" "$APP"
if [[ "$NC_ADHOC_SIGN" == 1 ]]; then
    "$PYTHON" "$NC_SCRIPTS/verify_sig.py" --unsigned-ok "$APP"
fi

# 9. Package.
(cd "$WORK" && zip -qrX -y "$NC_BUILD_DIR/$NC_IPA_NAME" Payload)
echo "Built $NC_BUILD_DIR/$NC_IPA_NAME ($(du -h "$NC_BUILD_DIR/$NC_IPA_NAME" | cut -f1)) in $((SECONDS - started))s"
