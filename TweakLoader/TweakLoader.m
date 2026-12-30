#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <objc/runtime.h>
#include <stdbool.h>
#include <string.h>
#include <unistd.h>
#import "../LiveContainer/utils.h"

/// [LCAddOn] diagnostic lines for the host's own UIAddOns load,
/// synchronously to Documents/LCNav.log through LCSharedUtils
/// looked up by name (TweakLoader links none of it, as
/// UIKit+GuestHooks' LCGuestNavLog does): a line is on disk
/// before the call returns, so the last line before a crash
/// names the add-on that was loading. NSLog alone when the
/// class is absent.
static void LCAddOnLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void LCAddOnLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    if ([sharedUtils respondsToSelector:@selector(appendNavLogLine:)]) {
        [sharedUtils performSelector:@selector(appendNavLogLine:) withObject:line];
    } else {
        NSLog(@"%@", line);
    }
}

/// The host loading its UI add-ons (LCBootstrap sets
/// LC_HOST_UIADDONS and LC_ADDON_LOAD_MARKER only for that
/// load): each add-on is signature-pre-checked and its dlopen
/// guarded by the crash marker, so one bad add-on can neither
/// fail the load silently nor crash-loop the host. A guest's
/// tweaks load exactly as before -- under JIT an unsigned tweak
/// is legitimate there, and no marker guards it.
static BOOL lcHostAddOnMode;
static NSString *lcAddOnMarkerPath;
/// The add-on whose crash marker survived the last launch: it
/// is skipped this once, so the host comes up and the user can
/// disable or replace it. The next launch tries it again.
static NSString *lcAddOnCrashSkipPath;
static NSMutableSet<NSString *> *lcSeenFrameworkNames;

/// checkCodeSignature (LCMachOUtils, F_CHECK_LV) by name: it
/// lives in LiveContainerShared, which TweakLoader does not
/// link; in the host process it is already loaded. Nil where
/// it cannot be found, and the pre-check then says so and
/// lets dlopen answer, as it did before the pre-check existed.
typedef bool (*LCCheckCodeSignatureFn)(const char *path);
static LCCheckCodeSignatureFn lcCheckCodeSignature(void) {
    static LCCheckCodeSignatureFn fn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fn = (LCCheckCodeSignatureFn)dlsym(RTLD_DEFAULT, "checkCodeSignature");
    });
    return fn;
}

/// Writes the crash marker -- the add-on about to dlopen, by
/// path -- and fsyncs file and directory, so it survives the
/// crash it exists to report. NO (and a log line) where it
/// cannot be written; the load then proceeds unguarded rather
/// than not at all.
static BOOL lcWriteAddOnMarker(NSString *addOnPath) {
    if (!lcAddOnMarkerPath.length) {
        LCAddOnLog(@"[LCAddOn] crash marker unavailable (no LC_ADDON_LOAD_MARKER); loading %@ unguarded",
                   addOnPath.lastPathComponent);
        return NO;
    }
    NSString *contents = [addOnPath stringByAppendingString:@"\n"];
    const char *bytes = contents.UTF8String;
    size_t length = strlen(bytes);
    int fd = open(lcAddOnMarkerPath.fileSystemRepresentation,
                  O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        LCAddOnLog(@"[LCAddOn] crash marker write failed for %@: %s",
                   addOnPath.lastPathComponent, strerror(errno));
        return NO;
    }
    BOOL ok = write(fd, bytes, length) == (ssize_t)length && fsync(fd) == 0;
    int savedErrno = ok ? 0 : errno;
    close(fd);
    if (ok) {
        NSString *directory = lcAddOnMarkerPath.stringByDeletingLastPathComponent;
        int dirFd = open(directory.fileSystemRepresentation, O_RDONLY);
        if (dirFd >= 0) {
            fsync(dirFd);
            close(dirFd);
        }
        LCAddOnLog(@"[LCAddOn] crash marker written: %@ -> %@",
                   lcAddOnMarkerPath, addOnPath);
    } else {
        LCAddOnLog(@"[LCAddOn] crash marker write failed for %@: %s",
                   addOnPath.lastPathComponent, strerror(savedErrno));
    }
    return ok;
}

static void lcClearAddOnMarker(NSString *addOnPath) {
    if (!lcAddOnMarkerPath.length) {
        return;
    }
    if (unlink(lcAddOnMarkerPath.fileSystemRepresentation) == 0 || errno == ENOENT) {
        LCAddOnLog(@"[LCAddOn] crash marker cleared after dlopen returned: %@",
                   addOnPath.lastPathComponent);
    } else {
        LCAddOnLog(@"[LCAddOn] crash marker clear failed after %@: %s",
                   addOnPath.lastPathComponent, strerror(errno));
    }
}

/// Reads a marker a previous launch left behind, before any
/// add-on loads: that add-on's dlopen never returned, so it is
/// skipped this launch (and the user told, through the error
/// list). The marker is removed either way -- this launch
/// writes its own -- and a marker naming a file since deleted
/// or disabled is stale, not a skip.
static void lcReadAddOnCrashMarker(void) {
    if (!lcAddOnMarkerPath.length) {
        LCAddOnLog(@"[LCAddOn] crash marker unavailable (no LC_ADDON_LOAD_MARKER); no crash-loop guard this launch");
        return;
    }
    NSString *contents = [NSString stringWithContentsOfFile:lcAddOnMarkerPath
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    if (!contents) {
        LCAddOnLog(@"[LCAddOn] no leftover crash marker at %@", lcAddOnMarkerPath);
        return;
    }
    unlink(lcAddOnMarkerPath.fileSystemRepresentation);
    NSString *path = [contents stringByTrimmingCharactersInSet:
                      NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!path.length || [path hasSuffix:@".disabled"] ||
        ![NSFileManager.defaultManager fileExistsAtPath:path]) {
        LCAddOnLog(@"[LCAddOn] leftover crash marker was stale (%@); cleared, nothing skipped",
                   path.length ? path : @"(empty)");
        return;
    }
    lcAddOnCrashSkipPath = path;
    LCAddOnLog(@"[LCAddOn] leftover crash marker: %@ never finished loading last launch; skipping it this launch",
               path);
}

static NSString *loadTweakAtURL(NSURL *url, BOOL hostAddOn) {
    NSString *tweakPath = url.path;
    NSString *tweak = tweakPath.lastPathComponent;
    if (![tweakPath hasSuffix:@".dylib"] && ![tweakPath hasSuffix:@".framework"]) {
        if (hostAddOn) {
            LCAddOnLog(@"[LCAddOn] skipping %@: not a .dylib or .framework", tweak);
        }
        return nil;
    }
    if (hostAddOn) {
        LCAddOnLog(@"[LCAddOn] loading add-on %@ (%@)", tweak, tweakPath);
    }
    NSString *executablePath = tweakPath;
    if ([tweakPath hasSuffix:@".framework"]) {
        if (hostAddOn) {
            NSString *frameworkName = tweak.lowercaseString;
            if ([lcSeenFrameworkNames containsObject:frameworkName]) {
                LCAddOnLog(@"[LCAddOn] skipping %@: duplicate framework name, the first %@ already loaded or was refused",
                           tweakPath, tweak);
                return nil;
            }
            [lcSeenFrameworkNames addObject:frameworkName];
        }
        NSURL* infoPlistURL = [url URLByAppendingPathComponent:@"Info.plist"];
        NSDictionary* infoDict = [NSDictionary dictionaryWithContentsOfURL:infoPlistURL];
        NSString* binary = infoDict[@"CFBundleExecutable"];
        if(!binary || ![binary isKindOfClass:NSString.class]) {
            if (hostAddOn) {
                LCAddOnLog(@"[LCAddOn] skipping %@: Info.plist has no CFBundleExecutable string", tweak);
            }
            return [NSString stringWithFormat:@"Unable to load %@: Unable to read Info.Plist", tweak];
        }
        if (hostAddOn) {
            LCAddOnLog(@"[LCAddOn] %@ executable name: %@", tweak, binary);
            // The executable is a name inside the framework, never
            // a path out of it: an empty name, a separator or a
            // dot name would dlopen something the add-on folder
            // does not hold.
            if (!binary.length || [binary containsString:@"/"] ||
                [binary containsString:@"\\"] ||
                [binary isEqualToString:@"."] || [binary isEqualToString:@".."]) {
                LCAddOnLog(@"[LCAddOn] skipping %@: CFBundleExecutable %@ is not a plain file name",
                           tweak, binary);
                return [NSString stringWithFormat:
                        @"Unable to load %@: CFBundleExecutable %@ is not a plain file name",
                        tweak, binary];
            }
        }
        executablePath = [[url URLByAppendingPathComponent:binary] path];
    }

    if (hostAddOn) {
        BOOL isDirectory = NO;
        BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:executablePath
                                                        isDirectory:&isDirectory];
        if (!exists || isDirectory) {
            LCAddOnLog(@"[LCAddOn] skipping %@: executable %@ %@",
                       tweak, executablePath,
                       exists ? @"is a directory" : @"does not exist");
            return [NSString stringWithFormat:
                    @"Unable to load %@: executable %@ %@",
                    tweak, executablePath.lastPathComponent,
                    exists ? @"is a directory" : @"does not exist"];
        }
        if (lcAddOnCrashSkipPath &&
            [tweakPath.stringByStandardizingPath isEqualToString:lcAddOnCrashSkipPath.stringByStandardizingPath]) {
            lcAddOnCrashSkipPath = nil;
            LCAddOnLog(@"[LCAddOn] skipping %@: it crashed or hung Ncontainer while loading last launch",
                       tweak);
            return [NSString stringWithFormat:
                    @"%@ was skipped: it crashed or hung Ncontainer while loading last launch. "
                    @"Disable or replace it in Settings > Add-Ons if it keeps doing so; "
                    @"it will be tried again next launch.", tweak];
        }
        LCCheckCodeSignatureFn check = lcCheckCodeSignature();
        if (!check) {
            LCAddOnLog(@"[LCAddOn] signature pre-check unavailable for %@ (checkCodeSignature not found); dlopen will answer",
                       tweak);
        } else if (!check(executablePath.UTF8String)) {
            LCAddOnLog(@"[LCAddOn] skipping %@: signature pre-check (F_CHECK_LV) failed for %@; not dlopen'ed",
                       tweak, executablePath);
            return [NSString stringWithFormat:
                    @"Unable to load %@: its code signature is not valid for this install. "
                    @"Sign it (Settings > Advanced > Automatically Sign Add-Ons, or the Tweaks page) and restart Ncontainer.",
                    tweak];
        } else {
            LCAddOnLog(@"[LCAddOn] %@ signature pre-check passed", tweak);
        }
        lcWriteAddOnMarker(tweakPath);
    }

    void *handle = dlopen(executablePath.UTF8String, RTLD_LAZY | RTLD_GLOBAL);
    NSString *error = nil;
    if (!handle) {
        const char *dlError = dlerror();
        error = dlError ? @(dlError)
            : [NSString stringWithFormat:@"dlopen(%@): unknown error, handle is NULL", executablePath];
    }
    if (hostAddOn) {
        // Returned, one way or the other: this add-on did not
        // take the host down, so its marker goes.
        lcClearAddOnMarker(tweakPath);
        if (handle) {
            LCAddOnLog(@"[LCAddOn] dlopen succeeded: %@", tweak);
        } else {
            LCAddOnLog(@"[LCAddOn] dlopen failed: %@: %@", tweak, error);
        }
    }
    if (handle) {
        NSLog(@"Loaded tweak %@", tweak);
        return nil;
    }
    NSLog(@"Error: %@", error);
    return error;
}

static void loadTweaksRecursively(NSURL *folderURL, NSMutableArray *errors, BOOL hostAddOns) {
    NSArray<NSURL *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folderURL includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:0 error:nil];
    for (NSURL *fileURL in items) {
        NSString *name = fileURL.lastPathComponent;
        if ([name hasSuffix:@".disabled"]) {
            if (hostAddOns) {
                LCAddOnLog(@"[LCAddOn] skipping disabled add-on %@", name);
            } else {
                NSLog(@"Skipping disabled tweak %@", name);
            }
            continue;
        }
        NSNumber *isDirectory = nil;
        [fileURL getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
        // a .framework is a directory but loads as a single tweak
        if (isDirectory.boolValue && ![name hasSuffix:@".framework"]) {
            loadTweaksRecursively(fileURL, errors, hostAddOns);
        } else {
            NSString *error = loadTweakAtURL(fileURL, hostAddOns);
            if (error) {
                [errors addObject:error];
            }
        }
    }
}

/// The error alert, presented only once a scene is active:
/// this runs from a constructor, before UIApplicationMain, so
/// at the first main-queue turn there may be no scene at all,
/// or one still inactive, and an alert window hung on either
/// is lost. The errors are already in the log by then; the
/// alert waits for UISceneDidActivateNotification instead of
/// guessing. The window is held statically until dismissed,
/// as the alert's own window was before.
static UIWindow *lcDlerrWindow;
static id lcDlerrActivationObserver;

static UIWindowScene *lcActiveWindowScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

static void presentDlerrAlert(NSString *error, UIWindowScene *scene) {
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Failed to load tweaks" message:error preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* okAction = [UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        lcDlerrWindow.windowScene = nil;
        lcDlerrWindow = nil;
    }];
    [alert addAction:okAction];
    UIAlertAction* cancelAction = [UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleCancel handler:^(UIAlertAction * action) {
        UIPasteboard.generalPasteboard.string = error;
        lcDlerrWindow.windowScene = nil;
        lcDlerrWindow = nil;
    }];
    [alert addAction:cancelAction];
    window.rootViewController = [UIViewController new];
    window.windowLevel = 1000;
    lcDlerrWindow = window;
    [window makeKeyAndVisible];
    [window.rootViewController presentViewController:alert animated:YES completion:nil];
    if (lcHostAddOnMode) {
        LCAddOnLog(@"[LCAddOn] load-error alert presented on the active scene");
    }
}

static void showDlerrAlert(NSString *error) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindowScene *scene = lcActiveWindowScene();
        if (scene) {
            presentDlerrAlert(error, scene);
            return;
        }
        if (lcHostAddOnMode) {
            LCAddOnLog(@"[LCAddOn] load-error alert deferred: no active scene yet");
        }
        if (lcDlerrActivationObserver) {
            return;
        }
        lcDlerrActivationObserver =
            [NSNotificationCenter.defaultCenter
             addObserverForName:UISceneDidActivateNotification
                         object:nil
                          queue:NSOperationQueue.mainQueue
                     usingBlock:^(NSNotification *notification) {
            [NSNotificationCenter.defaultCenter removeObserver:lcDlerrActivationObserver];
            lcDlerrActivationObserver = nil;
            UIWindowScene *activeScene = lcActiveWindowScene();
            if (activeScene) {
                presentDlerrAlert(error, activeScene);
            } else if (lcHostAddOnMode) {
                LCAddOnLog(@"[LCAddOn] load-error alert still deferred after scene activation; the errors stand in the log");
            }
        }];
    });
}

 __attribute__((constructor))
static void TweakLoaderConstructor(void) {
    // The tweaks root, as official LiveContainer passes it: global tweaks
    // live in its "global" folder and an app's selected folder beside it.
    // Ncontainer also keeps global tweaks as files in the root itself, so
    // both places are loaded below.
    const char *tweakFolderC = getenv("LC_TWEAKS_FOLDER_ROOT");
    if (!tweakFolderC) {
        NSLog(@"LC_TWEAKS_FOLDER_ROOT is not set, skip loading tweaks");
        return;
    }
    NSString *tweakFolderRoot = @(tweakFolderC);
    unsetenv("LC_TWEAKS_FOLDER_ROOT");

    // The host's UIAddOns word (LCBootstrap): read and unset now,
    // so no add-on constructor inherits it. It is believed only
    // beside the UIAddOns folder below.
    const char *hostAddOnsC = getenv("LC_HOST_UIADDONS");
    BOOL hostAddOnsAsked = hostAddOnsC && strcmp(hostAddOnsC, "1") == 0;
    const char *markerPathC = getenv("LC_ADDON_LOAD_MARKER");
    NSString *markerPath = markerPathC ? @(markerPathC) : nil;
    unsetenv("LC_HOST_UIADDONS");
    unsetenv("LC_ADDON_LOAD_MARKER");

    if([NSUserDefaults.guestAppInfo[@"dontInjectTweakLoader"] boolValue]) {
        // don't load any tweak since tweakloader is loaded after all initializers
        NSLog(@"Skip loading tweaks");
        return;
    }

    NSMutableArray *errors = [NSMutableArray new];

    // The host loading its UI add-ons (Tweaks/UIAddOns, passed as the
    // selected folder) without "load tweaks to self": only the add-ons
    // load, not the global tweaks meant for guest apps.
    BOOL addOnsOnly = [NSUserDefaults.guestAppInfo[@"LCAddOnsOnly"] boolValue];

    NSArray<NSURL *> *rootTweaks = [NSFileManager.defaultManager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:tweakFolderRoot]
    includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:0 error:nil];
    NSString *globalTweakFolder = [tweakFolderRoot stringByAppendingPathComponent:@"global"];
    NSArray<NSURL *> *globalTweaks = [NSFileManager.defaultManager contentsOfDirectoryAtURL:[NSURL fileURLWithPath:globalTweakFolder]
    includingPropertiesForKeys:@[] options:0 error:nil];
    NSString *tweakFolderName = NSUserDefaults.guestAppInfo[@"LCTweakFolder"];

    lcHostAddOnMode = hostAddOnsAsked && [tweakFolderName isEqualToString:@"UIAddOns"];
    if (hostAddOnsAsked && !lcHostAddOnMode) {
        NSLog(@"[LCAddOn] LC_HOST_UIADDONS set but selected folder is %@, not UIAddOns; loading as ordinary tweaks",
              tweakFolderName ?: @"(none)");
    }
    if (lcHostAddOnMode) {
        lcAddOnMarkerPath = markerPath;
        lcSeenFrameworkNames = [NSMutableSet new];
        LCAddOnLog(@"[LCAddOn] TweakLoader host UIAddOns mode: folder=%@ addOnsOnly=%@ crashMarker=%@",
                   [tweakFolderRoot stringByAppendingPathComponent:tweakFolderName],
                   addOnsOnly ? @"yes" : @"no",
                   lcAddOnMarkerPath ?: @"(none)");
        lcReadAddOnCrashMarker();
    }

    BOOL hasRootTweak = NO;
    for (NSURL *fileURL in rootTweaks) {
        NSString *name = fileURL.lastPathComponent;
        if ([name isEqualToString:@"TweakLoader.dylib"] || [name hasSuffix:@".disabled"]) {
            continue;
        }
        if ([name hasSuffix:@".dylib"] || [name hasSuffix:@".framework"]) {
            hasRootTweak = YES;
            break;
        }
    }
    if(!addOnsOnly && !hasRootTweak && [globalTweaks count] == 0 && tweakFolderName.length == 0) {
        // nothing to load
        return;
    }

    // Load CydiaSubstrate
    const char *lcMainBundlePath;
    if(NSUserDefaults.isLiveProcess) {
        lcMainBundlePath = NSUserDefaults.lcMainBundle.bundlePath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.fileSystemRepresentation;
    } else {
        lcMainBundlePath = NSUserDefaults.lcMainBundle.bundlePath.fileSystemRepresentation;
    }
    char substratePath[PATH_MAX];
    snprintf(substratePath, sizeof(substratePath), "%s/Frameworks/CydiaSubstrate.framework/CydiaSubstrate", lcMainBundlePath);
    void *substrateHandle = dlopen(substratePath, RTLD_LAZY | RTLD_GLOBAL);
    if (!substrateHandle) {
        const char *substrateError = dlerror();
        if (substrateError) {
            [errors addObject:@(substrateError)];
            if (lcHostAddOnMode) {
                LCAddOnLog(@"[LCAddOn] CydiaSubstrate dlopen failed: %s", substrateError);
            }
        }
    }

    // Load global tweaks: the files in the tweaks root itself, then the
    // official "global" folder, recursively like a selected folder.
    if (!addOnsOnly) {
    NSLog(@"Loading tweaks from the global folder");

    for (NSURL *fileURL in rootTweaks) {
        NSString *name = fileURL.lastPathComponent;
        if ([name isEqualToString:@"TweakLoader.dylib"]) {
            // skip loading myself
            continue;
        }
        if ([name hasSuffix:@".disabled"]) {
            NSLog(@"Skipping disabled global tweak %@", name);
            continue;
        }
        NSNumber *isDirectory = nil;
        [fileURL getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
        if (isDirectory.boolValue && ![name hasSuffix:@".framework"]) {
            // a selected folder, or "global" itself, handled below
            continue;
        }
        NSString *error = loadTweakAtURL(fileURL, NO);
        if (error) {
            [errors addObject:error];
        }
    }
    loadTweaksRecursively([NSURL fileURLWithPath:globalTweakFolder], errors, NO);
    }

    // Load selected tweak folder, recursively. "global" is already loaded
    // above, so an app still set to it does not load it twice.
    if (tweakFolderName.length > 0 && ![tweakFolderName isEqualToString:@"global"]) {
        NSLog(@"Loading tweaks from the selected folder");
        NSString *tweakFolder = [tweakFolderRoot stringByAppendingPathComponent:tweakFolderName];
        loadTweaksRecursively([NSURL fileURLWithPath:tweakFolder], errors, lcHostAddOnMode);
    }

    if (lcHostAddOnMode) {
        LCAddOnLog(@"[LCAddOn] TweakLoader host UIAddOns load finished: %lu error(s)",
                   (unsigned long)errors.count);
    }
    if (errors.count > 0) {
        NSString *error = [errors componentsJoinedByString:@"\n"];
        // In the log before any alert is attempted: if the alert
        // never finds an active scene, the errors still stand.
        if (lcHostAddOnMode) {
            LCAddOnLog(@"[LCAddOn] load errors, alert to follow: %@", error);
        } else {
            NSLog(@"Failed to load tweaks: %@", error);
        }
        showDlerrAlert(error);
    }
}
