# Toolchain and build settings for the Linux build. build.sh sources this
# file; it is not meant to be run on its own. (sign-adhoc.sh does not.)
#
# Needs: clang and swiftc on PATH (LLVM clang and the swift.org Linux
# toolchain), python3, zip, ImageMagick (magick or convert), and the Darwin SDK
# bundle that xtool installs (`xtool setup`), which provides the iPhoneOS SDK,
# Apple's Swift resources, ld64.lld and the macro plugins.
#
# Everything below can be overridden from the environment.

# Variant of the app to build.
: "${NC_BUNDLE_ID:=com.kdt.ncontainer}"    # main app; extension IDs are derived from it
: "${NC_EXTENSIONS:=1}"                       # 0 leaves out every .appex
: "${NC_DISPLAY_NAME:=Ncontainer}"             # this build's name; the Xcode project says LiveContainer
# URL scheme the app declares first and builds its own links with. Only a
# build that must sit next to Ncontainer on one iPhone takes another (for
# example ncontainer-test).
: "${NC_URL_SCHEME:=ncontainer}"
: "${NC_IPA_NAME:=Ncontainer.ipa}"            # file name of the IPA in $NC_BUILD_DIR
: "${NC_MIN_IOS:=17.0}"                       # deployment target of every binary we build
# SDK version the binaries record (LC_BUILD_VERSION) and Info.plist names. iOS
# turns on "linked on or after" behavior by it, for Ncontainer's own UI and for
# every guest app that doesn't spoof its own SDK, so it stays at what the official
# build uses (Xcode 26.2) rather than the newer SDK the headers come from.
: "${NC_RECORDED_SDK:=26.2}"
: "${NC_ADHOC_SIGN:=1}"                       # 1 ad-hoc signs with entitlements like Xcode's archive; 0 leaves it unsigned

NC_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${NC_REPO:=$(cd "$NC_SCRIPTS/../.." && pwd)}"
: "${NC_BUILD_DIR:=$NC_REPO/build/nc}"
: "${NC_JOBS:=$(nproc 2>/dev/null || echo 4)}"

: "${NC_SDK_BUNDLE:=$HOME/.swiftpm/swift-sdks/darwin.artifactbundle}"
: "${CLANG:=clang}"
: "${CLANGXX:=clang++}"
: "${SWIFTC:=swiftc}"
: "${PYTHON:=python3}"

nc_die() { echo "error: $*" >&2; exit 1; }

# Newest iPhoneOS SDK in the bundle, unless NC_SDK names one.
if [[ -z "${NC_SDK:-}" ]]; then
    NC_SDK="$(find "$NC_SDK_BUNDLE/Developer/Platforms/iPhoneOS.platform/Developer/SDKs" -maxdepth 1 \
        -name 'iPhoneOS[0-9]*.sdk' 2>/dev/null | sort -V | tail -n 1)"
fi
[[ -n "$NC_SDK" && -f "$NC_SDK/SDKSettings.json" ]] ||
    nc_die "no iPhoneOS SDK found in $NC_SDK_BUNDLE (install it with xtool setup, or set NC_SDK_BUNDLE or NC_SDK)"
NC_SDK_VERSION="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["Version"])' "$NC_SDK/SDKSettings.json")"

NC_TOOLCHAIN="$NC_SDK_BUNDLE/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib"
# The unwrapped linker: the wrapper next to it turns -r links into archives, and the
# system ld64.lld can't read the SDK's .tbd stubs.
NC_LD="$NC_SDK_BUNDLE/toolset/bin/orig/ld64.lld"
# Compiler runtime with ___isPlatformVersionAtLeast, which @available needs.
NC_CLANG_RT="$(ls "$NC_TOOLCHAIN"/clang/*/lib/darwin/libclang_rt.ios.a 2>/dev/null | sort -V | tail -n 1)"
NC_SWIFT_RESOURCES="$NC_TOOLCHAIN/swift"
NC_MACROS="$NC_SDK_BUNDLE/OpenAppleMacrosServer"
# Swift's own macros (@Observable) come from the Linux toolchain's plugins; the
# bundle has only Apple's macOS builds of them, and OpenAppleMacrosServer only
# stands in for SwiftUI's and App Intents'.
: "${NC_SWIFT_PLUGINS:=$(dirname "$(readlink -f "$(command -v "$SWIFTC")")")/../lib/swift/host/plugins}"
# SwiftASN1, the one SPM dependency (LiveContainerSwiftUI/codesign imports it
# for PKCS12 parsing). The version must match the exactVersion requirement in
# project.pbxproj; pbxproj.py check stops the build when that changes.
: "${NC_SWIFT_ASN1_VERSION:=1.6.0}"
: "${NC_SWIFT_ASN1_SRC:=$NC_BUILD_DIR/swift-asn1}"  # a checkout of apple/swift-asn1 at that version

# No C++ product is left (ZSign was the only one), so clang++ is not required.
for tool in "$CLANG" "$SWIFTC" "$PYTHON" zip llvm-strip; do
    command -v "$tool" >/dev/null || nc_die "$tool is not on PATH"
done
command -v magick >/dev/null || command -v convert >/dev/null || nc_die "ImageMagick (magick or convert) is not on PATH"
[[ -x "$NC_LD" ]] || nc_die "missing linker $NC_LD"
[[ -f "$NC_CLANG_RT" ]] || nc_die "missing libclang_rt.ios.a under $NC_TOOLCHAIN/clang"
[[ -d "$NC_SWIFT_RESOURCES/iphoneos" ]] || nc_die "missing Swift resources in $NC_SWIFT_RESOURCES"
[[ -x "$NC_MACROS" ]] || nc_die "missing macro plugin server $NC_MACROS"
[[ -f "$NC_SWIFT_PLUGINS/libObservationMacros.so" ]] ||
    nc_die "missing libObservationMacros.so in $NC_SWIFT_PLUGINS (set NC_SWIFT_PLUGINS to the toolchain's lib/swift/host/plugins)"
[[ -d "$NC_SWIFT_ASN1_SRC/Sources/SwiftASN1" ]] ||
    nc_die "no SwiftASN1 checkout at $NC_SWIFT_ASN1_SRC; clone it with: git clone --depth 1 --branch $NC_SWIFT_ASN1_VERSION https://github.com/apple/swift-asn1 \"$NC_SWIFT_ASN1_SRC\" (or set NC_SWIFT_ASN1_SRC to an existing checkout, e.g. Xcode's .build/checkouts/swift-asn1)"
[[ -f "$NC_REPO/litehook/src/litehook.c" ]] ||
    nc_die "litehook submodule is not checked out (git submodule update --init --recursive)"
[[ "$NC_EXTENSIONS" == 0 || "$NC_EXTENSIONS" == 1 ]] || nc_die "NC_EXTENSIONS must be 0 or 1"
[[ "$NC_ADHOC_SIGN" == 0 || "$NC_ADHOC_SIGN" == 1 ]] || nc_die "NC_ADHOC_SIGN must be 0 or 1"
[[ "$NC_RECORDED_SDK" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || nc_die "NC_RECORDED_SDK '$NC_RECORDED_SDK' is not a version"
[[ "$(printf '%s\n' "$NC_RECORDED_SDK" "$NC_SDK_VERSION" | sort -V | tail -n 1)" == "$NC_SDK_VERSION" ]] ||
    nc_die "NC_RECORDED_SDK $NC_RECORDED_SDK is newer than the SDK in use ($NC_SDK_VERSION)"
[[ "$NC_BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || nc_die "NC_BUNDLE_ID '$NC_BUNDLE_ID' is not a valid bundle ID"
[[ "$NC_URL_SCHEME" =~ ^[a-z][a-z0-9.+-]*$ && "$NC_URL_SCHEME" != *livecontainer* ]] ||
    nc_die "NC_URL_SCHEME '$NC_URL_SCHEME' must be a lowercase URL scheme, and not LiveContainer's"
[[ "$NC_IPA_NAME" =~ ^[A-Za-z0-9._+-]+\.ipa$ && ! "$NC_IPA_NAME" =~ ^(cache|tools|adhoc)\.ipa$ ]] ||
    nc_die "NC_IPA_NAME '$NC_IPA_NAME' must be a plain file name ending in .ipa"

export NC_BUNDLE_ID NC_EXTENSIONS NC_DISPLAY_NAME NC_URL_SCHEME NC_IPA_NAME NC_MIN_IOS NC_RECORDED_SDK NC_ADHOC_SIGN \
    NC_REPO NC_BUILD_DIR NC_SDK NC_SDK_VERSION NC_SWIFT_ASN1_VERSION NC_SWIFT_ASN1_SRC
