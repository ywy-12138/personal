# Building on Linux

These scripts build the LiveContainer IPA on Linux without Xcode, matching what
LiveContainer's official CI builds with Xcode. They follow the Release configuration of
`LiveContainer.xcodeproj` and read `project.pbxproj` for bundle IDs, versions,
entitlements and Info.plist settings, so the Xcode project stays the reference.

## Requirements

- `clang` (LLVM) and `swiftc` (the swift.org Linux toolchain) on `PATH`,
  plus `python3`, `zip`, `llvm-strip` and ImageMagick.
- The Darwin SDK bundle installed by [xtool](https://github.com/xtool-org/xtool)
  (`xtool setup`), by default at `~/.swiftpm/swift-sdks/darwin.artifactbundle`. It
  provides the iPhoneOS SDK, Apple's Swift libraries, `ld64.lld` and the SwiftUI and
  App Intents macro plugins. `@Observable` expands with the Linux toolchain's own
  `libObservationMacros.so`, found next to `swiftc` (`NC_SWIFT_PLUGINS` names
  another folder).
- The submodules: `git submodule update --init --recursive` (litehook).
- A checkout of [apple/swift-asn1](https://github.com/apple/swift-asn1) at the
  version `project.pbxproj` pins (the SPM dependency `LiveContainerSwiftUI/codesign`
  imports for PKCS12 parsing). `env.sh` looks in `build/nc/swift-asn1` by default
  (`NC_SWIFT_ASN1_SRC` names another checkout, e.g. Xcode's
  `.build/checkouts/swift-asn1`) and prints the clone command when it is missing.
  It is compiled as the `SwiftASN1` module and linked into
  `LiveContainerSwiftUI.framework`, as Xcode links the SPM product; signing
  itself is the in-app Security.framework signer, so there is no ZSign or
  OpenSSL in the bundle any more.

## Building

```sh
bash Scripts/nc/build.sh
```

builds `build/nc/Ncontainer.ipa` with every extension. Settings come from the
environment (all of them are listed in `env.sh`):

| Variable | Default | Meaning |
| --- | --- | --- |
| `NC_BUNDLE_ID` | `com.kdt.ncontainer` | Main app bundle ID; the extension IDs are derived from it |
| `NC_EXTENSIONS` | `1` | `0` leaves out every `.appex` |
| `NC_DISPLAY_NAME` | `Ncontainer` | Home Screen name, and the share extension's (the name the share sheet shows) |
| `NC_URL_SCHEME` | `ncontainer` | URL scheme the app declares first and makes its own links with |
| `NC_IPA_NAME` | `Ncontainer.ipa` | Output file in `build/nc/` |
| `NC_MIN_IOS` | `17.0` | Deployment target of every binary |
| `NC_RECORDED_SDK` | `26.2` | SDK version the binaries and Info.plists record (see below) |
| `NC_ADHOC_SIGN` | `1` | `0` leaves the IPA unsigned |
| `NC_JOBS` | number of CPUs | Parallel compile jobs |

For example, a test build without extensions under an App ID it borrows:

```sh
NC_BUNDLE_ID=com.rileytestut.Delta NC_EXTENSIONS=0 NC_DISPLAY_NAME="LiveContainer Test" \
NC_IPA_NAME=LiveContainer-Test.ipa bash Scripts/nc/build.sh
```

`NC_BUNDLE_ID` sets the app's bundle ID and its extensions' (`<ID>.LiveProcess`
and so on). The app groups are Ncontainer's own
(`group.com.kdt.ncontainer.shared`) plus the SideStore/AltStore ones
(`group.com.SideStore.SideStore`, `group.com.rileytestut.AltStore`), in that
order, for every build; installers append the team.
`LCSharedUtils.appGroupID` prefers Ncontainer's own group and falls back to
the store groups. The 128 keychain groups
(`<team>.com.kdt.ncontainer.shared` and `.1` to `.127`) stay the same for every
build too. The URL scheme is `ncontainer`, as the Xcode
project declares, unless `NC_URL_SCHEME` names another: the app reads its scheme
from its own Info.plist
(`LCSharedUtils.hostAppUrlScheme`) for every link it makes or takes as its own.

Don't install a test build and Ncontainer on one iPhone together. Both answer to
`ncontainer://`, so iOS may hand either one install links, web clips, the Launch
App shortcut, or the links LiveProcess sends back to its app. A scheme of its own,
for example `NC_URL_SCHEME=ncontainer-test`, stops the two from taking each
other's links. It keeps nothing private: any app can declare a scheme, which is
why install links carry nothing secret. Installed by one team, both builds also
share the same app groups (Ncontainer's own first), so they see the same
shared apps and settings. A build under another App ID never borrows Ncontainer's
LiveProcess extension (only Ncontainer's own copies look for it), so a test build
without extensions has no multitasking.

Like the official IPA, the build is ad-hoc signed the way Xcode signs an archive
without a signing identity: each binary has a certificate-less signature, and the
app and its extensions carry their targets' entitlements (app groups, keychain
groups, increased memory limit). Those can't be installed as they are; sign the
IPA when installing it (AltStore, SideStore, `xtool install` or another
sideloader). xtool and other sideloaders read the entitlements from the
executables to decide what to register, so an unsigned build
(`NC_ADHOC_SIGN=0`) would install without them.
Objects, logs and the staged app are kept in `build/nc/<name>/`.

## Files

- `env.sh`: finds the toolchain and holds the settings above.
- `build.sh`: compiles each product from its source folders in parallel, links,
  strips like an Xcode archive, then calls the scripts below and zips the IPA.
- `assemble.py`: Info.plists, resources, the string catalog (`.strings` and
  `.stringsdict` per language, English filling gaps), loose icon PNGs, the
  prebuilt CydiaSubstrate framework, and the license texts the About
  page shows (`Licenses/`, copied as the Xcode target's Run Script copies them:
  from each project's `LICENSE` file, and from `Resources/Licenses` for the
  licenses the source doesn't otherwise hold).
- `pbxproj.py`: reads the Xcode project. `pbxproj.py check` compares it with
  `pbxproj-snapshot.txt`; `build.sh` stops when they differ, since a project change
  this build doesn't copy would only show up as a crash on a device. After looking
  at what changed upstream (and updating `build.sh` or `assemble.py` to match), run
  `python3 Scripts/nc/pbxproj.py snapshot > Scripts/nc/pbxproj-snapshot.txt`.
- `codesign.py`: the ad-hoc signing. It signs innermost first, seals each
  bundle's files in `_CodeSignature/CodeResources` with Apple's iOS rules, fills
  in each target's `CODE_SIGN_ENTITLEMENTS` file with the Release settings, and
  leaves `TestJITLess.dylib` unsigned, as Xcode does for a dylib embedded without
  "Code Sign On Copy". Run on the files of the official IPA, it reproduces
  Xcode's signatures and CodeResources byte for byte (at Xcode's page size).
- `check.py`: checks the bundle layout, every Mach-O (arm64, minimum iOS, SDK
  version, embedded dependencies, the libraries loaded at launch, extension entry
  points, symbols looked up by name, signatures and entitlements), the
  Info.plists, the App Intents metadata and
  the string tables, that nothing of SideStore or AltStore is left in the bundle,
  the license texts the About page names, and LiveContainer's identity: the build's
  scheme (`NC_URL_SCHEME`) first and no `livecontainer` scheme, the name (the
  share extension's too), the keychain groups and app groups, and no user-facing string
  that still says LiveContainer (the About page's credits, `lc.about.*`, and links
  to LiveContainer's own pages aside). `build.sh` runs it on every build.
- `verify_sig.py`: checks every code signature and CodeResources seal against the
  files they cover. `build.sh` runs it on every signed build.
- `sign-adhoc.sh` and `tools/zsign-adhoc.cpp`: re-sign a copy of an IPA with
  zsign built for Linux (`NC_ZSIGN_SRC` names zsign's `src/` folder), then run
  `verify_sig.py` on it. Only a test of re-signing: never
  install or share that copy.
- `gen/LaunchAppExtension/Metadata.appintents`: the App Intents metadata Xcode
  extracts from LaunchAppExtension's Swift code, which Shortcuts reads to list
  its "Launch App" action. No Linux tool can extract it, so it is kept by hand;
  `sources.sha256` records the code it describes, and `build.sh` stops when that
  code changes. After updating the metadata, run
  `sha256sum LaunchAppExtension/*.swift > Scripts/nc/gen/LaunchAppExtension/sources.sha256`.
- `macho.py`: the small Mach-O reader the other scripts share.
- `art/AppIcon.svg`: the app icon, drawn as a full-bleed square (iOS masks it).
  `art/render-icon.sh` renders it into the asset catalog's icons (with the dark,
  tinted and grey variants) and into `art/icon-preview.png`, the icon masked the
  way iOS shows it. The build resizes the asset catalog's icon into loose PNGs.

## Differences from an Xcode build

- The headers and Swift modules come from the SDK in the bundle (iOS 27.1), but
  every binary and Info.plist records `NC_RECORDED_SDK`, the SDK of the official
  build (Xcode 26.2). iOS picks "linked on or after" behavior by the main
  executable's SDK, for LiveContainer and for every guest app that doesn't spoof
  its own, so a newer SDK would change how guest apps run (for example, apps
  built with the SDK after iOS 26 must adopt UIScene). Liquid Glass needs 26 or
  later.
- No asset catalog compiler: the app icon is a set of loose PNGs (no dark or
  tinted variants), and the asset catalog colors are missing, so the code's system
  color fallbacks are used.
- Signatures use 4 KiB pages everywhere; Xcode uses 16 KiB for the Swift
  extensions. iOS accepts both, and installing replaces them.
