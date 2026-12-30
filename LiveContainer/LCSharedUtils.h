@import Foundation;

@interface LCSharedUtils : NSObject
+ (NSString*) teamIdentifier;
+ (NSString *)appGroupID;
+ (NSURL*) appGroupPath;
+ (BOOL)hasAppGroup;
// Copies the settings saved while the app had no app group (the "Unknown"
// suite in its own preferences) into the group's, once per group. Settings the
// group holds already are kept, and the certificate is only copied into a group
// without one. The first time Ncontainer has a group, it also moves the app
// groups of apps inside into it, except names the group holds already. The main
// app calls it at launch, before anything reads them.
+ (void)migrateSharedDefaultsIfNeeded;
+ (NSString *)certificatePassword;
+ (BOOL)launchToGuestAppWithClassicMode:(NSUInteger)classicMode;
+ (BOOL)launchToGuestAppWithURL:(NSURL *)url;
+ (void)setWebPageUrlForNextLaunch:(NSString*)urlString;
+ (BOOL)isLCSchemeInUse:(NSString*)lc;
+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folderName;
+ (void)setContainerUsingByLC:(NSString*)lc folderName:(NSString*)folderName auditToken:(uint64_t)val57;
+ (void)moveSharedAppFolderBack;
+ (NSBundle*)findBundleWithBundleId:(NSString*)bundleId isSharedAppOut:(bool*)isSharedAppOut;
+ (void)dumpPreferenceToPath:(NSString*)plistLocationTo dataUUID:(NSString*)dataUUID;
+ (NSString*)findDefaultContainerWithBundleId:(NSString*)bundleId;
// The URL scheme this Ncontainer answers to (see LCSharedUtils.m).
+ (NSString *)hostAppUrlScheme;
+ (NSArray<NSString*>*)lcUnorderedUrlSchemes;
+ (NSArray<NSString*>*)lcUrlSchemes;
// Gesture/scene diagnostic log, Documents/LCNav.log under LC_HOME_PATH:
// one file the host and every guest append to (the guest gets a bookmark
// for this file alone), so a device test can be read back from Settings
// instead of needing a console nobody has attached.
+ (NSString *)navLogPath;
// Diagnostic lines are off unless the user turns them on in
// Settings > Advanced: a round of opening and going home
// must not pay for formatting dozens of lines nobody reads.
+ (BOOL)diagnosticLogEnabled;
// Scene probe, its own switch (LCSceneProbeEnabled in the same
// shared defaults, off unless set): lines about the guest
// scene's extensions, the presenter's active state, the scene
// settings' foreground/deactivation/occlusion state and the
// resign/active signals reaching the guest, into the same
// LCNav.log. Separate from the diagnostic log above so a probe
// round need not turn on every gesture line, and turning the
// gesture log on does not start probing. Read-only either way:
// nothing the probe reads is written back.
+ (BOOL)sceneProbeEnabled;
// One timestamped (millisecond), pid-stamped line appended
// with a single O_APPEND write on a serial utility queue
// (no synchronous NSLog), so host and guest lines never
// interleave mid-line. The file truncates past a size cap.
+ (void)appendNavLogLine:(NSString *)line NS_SWIFT_NAME(appendNavLogLine(_:));
// The scene probe's door to the same file, gated on
// sceneProbeEnabled instead of diagnosticLogEnabled.
+ (void)appendSceneProbeLine:(NSString *)line NS_SWIFT_NAME(appendSceneProbeLine(_:));
// Writes land on one serial queue; flush waits for the lines
// already asked for, and clear truncates in that same order,
// so a clear cannot be overtaken by a line queued before it.
+ (void)flushNavLog;
+ (BOOL)clearNavLog;
@end

// NSLog-shaped entry to appendNavLogLine: for the host's Objective-C.
// A macro, so a disabled log evaluates none of its arguments.
void LCNavLogFImpl(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
#define LCNavLogF(...) do { \
    if ([LCSharedUtils diagnosticLogEnabled]) LCNavLogFImpl(__VA_ARGS__); \
} while (0)

// The scene probe's NSLog-shaped entry, gated the same way:
// off, none of its arguments is evaluated.
void LCSceneProbeFImpl(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
#define LCSceneProbeF(...) do { \
    if ([LCSharedUtils sceneProbeEnabled]) LCSceneProbeFImpl(__VA_ARGS__); \
} while (0)
