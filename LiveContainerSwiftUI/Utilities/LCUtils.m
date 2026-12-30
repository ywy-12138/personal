@import Darwin;
@import MachO;
@import UIKit;
@import Security;
@import UniformTypeIdentifiers;
#import <IOKit/IOKitLib.h>

#import "LCUtils.h"
#import <objc/runtime.h>

// PKZipArchiver is provided at runtime (PassKitCore's zip library).
// Declare the selector we use so ARC does not reject the dynamic call
// and we do not link its class statically.
@interface NSObject (NCRuntimeHelpers)
- (NSData *)zippedDataForURL:(NSURL *)url;
@end

#import "../../LiveContainer/LCSharedUtils.h"
#import "LCAppInfo.h"
#import "../../MultitaskSupport/DecoratedAppSceneViewController.h"
#import "../codesign/CodeSigner.h"
#import "LiveContainerSwiftUI-Swift.h"

// make SFSafariView happy and open data: URLs
@implementation NSURL(hack)
- (BOOL)safari_isHTTPFamilyURL {
    // Screw it, Apple
    return YES;
}
@end

@interface LCWeakControllerBox : NSObject
@property (nonatomic, weak) UIViewController *controller;
@end
@implementation LCWeakControllerBox
@end

@implementation UIView (LCWindowRegistry)
- (void)lc_registerWindowController:(UIViewController *)controller {
    LCWeakControllerBox *box = [LCWeakControllerBox new];
    box.controller = controller;
    objc_setAssociatedObject(self, @selector(lc_windowController), box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (UIViewController *)lc_windowController {
    LCWeakControllerBox *box = objc_getAssociatedObject(self, @selector(lc_windowController));
    return box.controller;
}
@end

@implementation LCUtils
#pragma mark Certificate & password

// Stored with the password in the shared defaults: the app group's, or the
// "Unknown" suite in the app's own preferences when it has no app group.
+ (NSData *)certificateData {
    NSUserDefaults* nud = NSUserDefaults.lcSharedDefaults ?: NSUserDefaults.standardUserDefaults;
    return [nud objectForKey:@"LCCertificateData"];
}


#pragma mark Multitasking
+ (NSString *)liveProcessBundleIdentifier {
    // first check if we have LiveProcess extension in our own bundle
    NSBundle *liveProcessBundle = [NSBundle bundleWithPath:[NSBundle.mainBundle.builtInPlugInsPath stringByAppendingPathComponent:@"LiveProcess.appex"]];
    if(liveProcessBundle) {
        return liveProcessBundle.bundleIdentifier;
    }
    
    // in LC2, attempt to guess LC1's LiveProcess extension. Only Ncontainer's own
    // copies guess, so a build under another App ID (the test build) never runs its
    // apps in Ncontainer's extension.
    NSString *ownBundleID = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
    // The primary copy (com.kdt.ncontainer, optionally team-suffixed) and
    // its numbered copies (com.kdt.ncontainer2, ...) only: a test build
    // under another App ID suffix never guesses Ncontainer's extension.
    NSRegularExpression *ownIDPattern = [NSRegularExpression regularExpressionWithPattern:@"^com\\.kdt\\.ncontainer[0-9]*(\\.|$)" options:0 error:nil];
    if(!ownBundleID || [ownIDPattern numberOfMatchesInString:ownBundleID options:0 range:NSMakeRange(0, ownBundleID.length)] == 0) {
        return nil;
    }
    // Without a team identifier there is no LC1 extension name to guess:
    // formatting nil in would look up a literal "(null)" bundle instead.
    NSString *teamIdentifier = LCSharedUtils.teamIdentifier;
    if(teamIdentifier.length == 0) {
        return nil;
    }
    NSString *bundleID = [[@"com.kdt.ncontainer" stringByAppendingPathExtension:teamIdentifier]
                          stringByAppendingPathExtension:@"LiveProcess"];
    if([NSExtension extensionWithIdentifier:bundleID error:nil]) {
        return bundleID;
    }
    
    return nil;
}

+ (void)launchMultitaskGuestApp:(NSString *)displayName completionHandler:(void (^)(NSNumber *pid, NSError *error))completionHandler {
    [self launchMultitaskGuestApp:displayName sourceRect:CGRectZero completionHandler:completionHandler];
}

+ (void)launchMultitaskGuestApp:(NSString *)displayName sourceRect:(CGRect)sourceRect completionHandler:(void (^)(NSNumber *pid, NSError *error))completionHandler {
    [self launchMultitaskGuestApp:displayName sourceRect:sourceRect spawnGate:nil completionHandler:completionHandler];
}

+ (void)launchMultitaskGuestApp:(NSString *)displayName sourceRect:(CGRect)sourceRect spawnGate:(LCGuestSpawnGate *)spawnGate completionHandler:(void (^)(NSNumber *pid, NSError *error))completionHandler {
    // Taken before anything can fail: left behind, Ncontainer's next start
    // would turn into the app, without asking for Face ID for a locked one.
    NSUserDefaults *lcUserDefaults = NSUserDefaults.standardUserDefaults;
    NSString* bundleId = [lcUserDefaults stringForKey:@"selected"];
    NSString* dataUUID = [lcUserDefaults stringForKey:@"selectedContainer"];
    
    [lcUserDefaults removeObjectForKey:@"selected"];
    [lcUserDefaults removeObjectForKey:@"selectedContainer"];

    if(!self.liveProcessBundleIdentifier) {
        NSError *error = [NSError errorWithDomain:displayName code:2 userInfo:@{NSLocalizedDescriptionKey: @"LiveProcess extension not found. Please reinstall Ncontainer and select Keep Extensions"}];
        if (completionHandler) completionHandler(nil, error);
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        if (@available(iOS 16.1, *)) {
            if(UIApplication.sharedApplication.supportsMultipleScenes && [NSUserDefaults.lcSharedDefaults integerForKey:@"LCMultitaskMode"] == 1) {
                [MultitaskWindowManager openAppWindowWithDisplayName:displayName dataUUID:dataUUID bundleId:bundleId spawnGate:spawnGate pidCallback:completionHandler];
                MultitaskDockManager *dock = [MultitaskDockManager shared];
                [dock addRunningApp:displayName appUUID:dataUUID view:nil];
                return;
            }
        }
        
        // The Home Screen's window: on iPad another scene, such as an app's own
        // window, can be connected too.
        UIViewController *rootVC = MainWindow.window.rootViewController;
        DecoratedAppSceneViewController *launcherView = [[DecoratedAppSceneViewController alloc] initWindowName:displayName bundleId:bundleId dataUUID:dataUUID rootVC:rootVC spawnGate:spawnGate];
        [launcherView.view lc_registerWindowController:launcherView];
        // Wire PID callback
        launcherView.pidAvailableHandler = completionHandler;
        launcherView.view.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
        launcherView.view.center = rootVC.view.center;
        // Last, since it starts the entrance: where the window grows out of
        // when it opens full screen — the icon the user tapped (zero: none on
        // screen, so it grows from the middle instead).
        launcherView.zoomIconRect = sourceRect;
        // On iPhone a pending split-screen request is claimed by the window
        // itself: DecoratedAppSceneViewController consumes it from
        // MultitaskManager as it sets up, so nothing to do here.
    });
}

#pragma mark Code signing


+ (NSProgress *)signAppBundleWithURL:(NSURL *)url completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    NSLog(@"[LC] starting signing...");
    return [SecuritySigner signWithAppURL:url key:self.certificateData pass:LCSharedUtils.certificatePassword completionHandler:completionHandler];
}

+ (NSProgress *)signFilesWithURLs:(NSArray<NSURL *> *)urls completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    return [SecuritySigner signWithFileURLs:urls key:self.certificateData pass:LCSharedUtils.certificatePassword completionHandler:completionHandler];
}

+ (NSString *)getCertTeamIdWithKeyData:(NSData *)keyData password:(NSString *)password {
    return [LCCertWrapper certificateWithPKCS12Data:keyData password:password error:nil].organizationalUnit;
}

+ (void)validateCertificateWithCompletionHandler:(void (^)(int status, NSDate *expirationDate, NSString *organizationalUnitName, NSError *error))completionHandler {
    NSData *data = self.certificateData;
    NSString *password = LCSharedUtils.certificatePassword;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error;
        LCCertWrapper *certificate = [LCCertWrapper certificateWithPKCS12Data:data password:password error:&error];
        BOOL valid = certificate && [certificate checkValidityWithError:&error];
        int status = valid ? 0 : (error.code == errSecCertificateRevoked ? 1 : 2);
        NSDate *expirationDate = certificate.notValidAfter;
        NSString *teamId = certificate.organizationalUnit;
        dispatch_async(dispatch_get_main_queue(), ^{
            completionHandler(status, expirationDate, teamId, status == 2 ? error : nil);
        });
    });
}

#pragma mark JIT

+ (BOOL)isTXMScriptRequired {
    if (@available(iOS 19.0, *)) {
        // https://github.com/opa334/Dopamine/commit/e8438b4a64ead3997d2c70a575431cb1b4070fb9
        io_registry_entry_t memory_map = IORegistryEntryFromPath(0, "IODeviceTree:/chosen/memory-map");
        if (memory_map == IO_OBJECT_NULL)
            return NO;
        NSArray *keys = (__bridge_transfer NSArray *)IORegistryEntryCreateCFProperty(memory_map, CFSTR(kIORegistryEntryPropertyKeysKey), 0, 0);
        IOObjectRelease(memory_map);
        return keys && [keys containsObject:@"TXM"];
    }
    return NO;
}

+ (NSString *)base64EncodedUniversalJITScript {
    static dispatch_once_t onceToken;
    static NSString *script;
    dispatch_once(&onceToken, ^{
        NSData *data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"universal" ofType:@"js"]];
        script = [data base64EncodedStringWithOptions:0];
    });
    return script;
}

#pragma mark Setup

+ (NSString *)appUrlScheme {
    return NSBundle.mainBundle.infoDictionary[@"CFBundleURLTypes"][0][@"CFBundleURLSchemes"][0];
}

+ (void)validateJITLessSetupWithCompletionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    // Verify that the certificate is usable
    // Create a test app bundle
    NSString *path = NSTemporaryDirectory();
    [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *tmpLibPath = [path stringByAppendingPathComponent:@"TestJITLess.dylib"];
    [NSFileManager.defaultManager copyItemAtPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/TestJITLess.dylib"] toPath:tmpLibPath error:nil];

    dispatch_semaphore_t sema = dispatch_semaphore_create(0);
    __block bool signSuccess = false;
    __block NSError* signError = nil;
    
    // Sign the test app bundle

    [LCUtils signFilesWithURLs:@[[NSURL fileURLWithPath:tmpLibPath]]
                  completionHandler:^(BOOL success, NSError *_Nullable error) {
        signSuccess = success;
        signError = error;
        dispatch_semaphore_signal(sema);
    }];

    dispatch_semaphore_wait(sema, DISPATCH_TIME_FOREVER);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        if(!signSuccess) {
            completionHandler(NO, signError);
        } else if (checkCodeSignature([tmpLibPath UTF8String])) {
            completionHandler(YES, signError);
        } else {
            completionHandler(NO, [NSError errorWithDomain:NSBundle.mainBundle.bundleIdentifier code:2 userInfo:@{NSLocalizedDescriptionKey: @"lc.signer.latestCertificateInvalidErr"}]);
        }
        [NSFileManager.defaultManager removeItemAtPath:tmpLibPath error:nil];
    });
}

+ (NSString *)getVersionInfo {
    return [NSString stringWithFormat:@"Version %@-%@",
            NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"],
            NSBundle.mainBundle.infoDictionary[@"LCVersionInfo"]];
}

+ (NSData*)bookmarkForURL:(NSURL*) url {
    return [url bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
}



#pragma mark - Multiple LiveContainers

+ (NCInstalledStore)installedStore {
    static NCInstalledStore ans;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ans = NCInstalledStoreNone;
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
        // The store that installed this copy declares a UTType for it, the
        // accurate signal LiveContainer reads first.
        if (bundleID.length) {
            if ([UTType typeWithIdentifier:[NSString stringWithFormat:@"io.sidestore.Installed.%@", bundleID]]) {
                ans = NCInstalledStoreSideStore;
                return;
            }
            if ([UTType typeWithIdentifier:[NSString stringWithFormat:@"io.altstore.Installed.%@", bundleID]]) {
                ans = NCInstalledStoreAltStore;
                return;
            }
        }
        // Fallback: the app group only these stores hand to what they install.
        // A copy neither store installed keeps a group of its own instead of
        // the unknown one, which is how a developer-certificate install is
        // told apart; the certificate row stays hidden for it either way.
        NSString *groupID = LCSharedUtils.appGroupID ?: @"";
        if ([groupID containsString:@"SideStore"]) {
            ans = NCInstalledStoreSideStore;
        } else if ([groupID containsString:@"AltStore"]) {
            ans = NCInstalledStoreAltStore;
        } else if (![groupID containsString:@"Unknown"]) {
            ans = NCInstalledStoreDeveloperCertificate;
        }
    });
    return ans;
}

+ (NSURL *)archiveIPAWithBundleName:(NSString*)newBundleName includingExtraInfoDict:(NSDictionary *)extraInfoDict error:(NSError **)error {
    if (*error) return nil;

    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *bundlePath = NSBundle.mainBundle.bundleURL;

    NSURL *tmpPath = manager.temporaryDirectory;

    NSURL *tmpPayloadPath = [tmpPath URLByAppendingPathComponent:[NSString stringWithFormat:@"%@/Payload", newBundleName]];
    [manager removeItemAtURL:tmpPayloadPath error:nil];
    [manager createDirectoryAtURL:tmpPayloadPath withIntermediateDirectories:YES attributes:nil error:error];
    if (*error) return nil;
    
    NSURL *tmpIPAPath = [tmpPath URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.ipa", newBundleName]];
    

    [manager copyItemAtURL:bundlePath toURL:[tmpPayloadPath URLByAppendingPathComponent:@"App.app"] error:error];
    if (*error) return nil;
    
    NSURL *infoPath = [tmpPayloadPath URLByAppendingPathComponent:@"App.app/Info.plist"];
    NSMutableDictionary *infoDict = [NSMutableDictionary dictionaryWithContentsOfURL:infoPath];
    if (!infoDict) return nil;

    infoDict[@"CFBundleDisplayName"] = newBundleName;
    infoDict[@"CFBundleName"] = newBundleName;
    infoDict[@"CFBundleIdentifier"] = [NSString stringWithFormat:@"com.kdt.%@", newBundleName];
    infoDict[@"CFBundleURLTypes"][0][@"CFBundleURLSchemes"][0] = [newBundleName lowercaseString];
    while([infoDict[@"CFBundleURLTypes"] count] > 1) {
        [infoDict[@"CFBundleURLTypes"] removeLastObject];
    }
    [infoDict removeObjectForKey:@"UTExportedTypeDeclarations"];
    infoDict[@"CFBundleIconName"] = @"AppIcon";
    if (infoDict[@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconName"]) {
        infoDict[@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconName"] = @"AppIcon";
    }
    infoDict[@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"][0] = @"AppIcon60x60";
    
    if (infoDict[@"CFBundleIcons~ipad"][@"CFBundlePrimaryIcon"][@"CFBundleIconName"]) {
        infoDict[@"CFBundleIcons~ipad"][@"CFBundlePrimaryIcon"][@"CFBundleIconName"] = @"AppIcon";
    }
    infoDict[@"CFBundleIcons~ipad"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"][0] = @"AppIcon60x60";
    infoDict[@"CFBundleIcons~ipad"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"][1] = @"AppIcon76x76";
    [infoDict addEntriesFromDictionary:extraInfoDict];
    
    // reset a executable name so they don't look the same on the log
    NSURL* appBundlePath = [tmpPayloadPath URLByAppendingPathComponent:@"App.app"];
    
    NSURL* execFromPath = [appBundlePath URLByAppendingPathComponent:infoDict[@"CFBundleExecutable"]];
    infoDict[@"CFBundleExecutable"] = newBundleName;
    NSURL* execToPath = [appBundlePath URLByAppendingPathComponent:infoDict[@"CFBundleExecutable"]];
    
    // MARK: patch main executable
    // we remove the teamId after app group id so it can be correctly signed by AltSign.
    NSString* entitlementXML = getExecutableEntitlementXML(NSBundle.mainBundle.executablePath);
    NSData *plistData = [entitlementXML dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableDictionary *dict = [NSPropertyListSerialization propertyListWithData:plistData
                                                                          options:NSPropertyListMutableContainers
                                                                           format:nil
                                                                            error:error];
    if(*error) {
        return nil;
    }
    
    NSString* teamId = dict[@"com.apple.developer.team-identifier"];
    if(![teamId isKindOfClass:NSString.class]) {
        *error = [NSError errorWithDomain:@"archiveIPAWithBundleName" code:-1 userInfo:@{NSLocalizedDescriptionKey:@"com.apple.developer.team-identifier is not a string!"}];
        return nil;
    }
    infoDict[@"PrimaryNcontainerTeamId"] = teamId;
    NSArray* appGroupsToFind = @[
        @"group.com.kdt.ncontainer.shared",
        @"group.com.SideStore.SideStore",
        @"group.com.rileytestut.AltStore",
    ];
    
    // remove the team id prefix in app group id added by SideStore/AltStore
    for(NSString* appGroup in appGroupsToFind) {
        NSUInteger appGroupCount = [dict[@"com.apple.security.application-groups"] count];
        for(int i = 0; i < appGroupCount; ++i) {
            NSString* targetAppGroup = [NSString stringWithFormat:@"%@.%@", appGroup, teamId];
            if([dict[@"com.apple.security.application-groups"][i] isEqualToString:targetAppGroup]) {
                dict[@"com.apple.security.application-groups"][i] = appGroup;
            }
        }
    }
    
    // set correct application-identifier
    dict[@"application-identifier"] = [NSString stringWithFormat:@"%@.%@", teamId, infoDict[@"CFBundleIdentifier"]];
    
    // For TrollStore
    NSString* containerId = dict[@"com.apple.private.security.container-required"];
    if(containerId) {
        dict[@"com.apple.private.security.container-required"] = infoDict[@"CFBundleIdentifier"];
    }
    
    
    // We have to change executable's UUID so iOS won't consider 2 executables the same
    NSString* errorChangeUUID = LCParseMachO([execFromPath.path UTF8String], false, ^(const char *path, struct mach_header_64 *header, int fd, void* filePtr, uint64_t size) {
        LCChangeMachOUUID(header);
    });
    if (errorChangeUUID) {
        NSMutableDictionary* details = [NSMutableDictionary dictionary];
        [details setValue:errorChangeUUID forKey:NSLocalizedDescriptionKey];
        // populate the error object with the details
        *error = [NSError errorWithDomain:@"world" code:200 userInfo:details];
        NSLog(@"[LC] %@", errorChangeUUID);
        return nil;
    }
    
    NSData* newEntitlementData = [NSPropertyListSerialization dataWithPropertyList:dict format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (!newEntitlementData) return nil;

    BOOL adhocSignSuccess = [SecuritySigner adhocSignMachOAtPath:execFromPath bundleId:infoDict[@"CFBundleIdentifier"] entitlementData:newEntitlementData];
    if (!adhocSignSuccess) {
        *error = [NSError errorWithDomain:@"archiveIPAWithBundleName" code:-1 userInfo:@{NSLocalizedDescriptionKey:@"Failed to adhoc sign main executable!"}];
        return nil;
    }
    
    // MARK: archive bundle
    
    [manager moveItemAtURL:execFromPath toURL:execToPath error:error];
    if (*error) {
        NSLog(@"[LC] %@", *error);
        return nil;
    }
    
    // we don't care about errors when removing unnecessary files. errors occur probably because the file does not exist
    // we remove the extension and all sidestore stuff
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"PlugIns"] error:nil];
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"Frameworks/SideStoreSupport.framework"] error:nil];
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"Frameworks/SideStore.framework"] error:nil];
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"Frameworks/SideStoreApp.framework"] error:nil];
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"Intents.intentdefinition"] error:nil];
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"ViewApp.intentdefinition"] error:nil];
    [manager removeItemAtURL:[appBundlePath URLByAppendingPathComponent:@"Metadata.appintents"] error:nil];
    [infoDict removeObjectForKey:@"INIntentsSupported"];
    [infoDict removeObjectForKey:@"NSUserActivityTypes"];
    
    [infoDict writeToURL:infoPath error:error];
    
    dlopen("/System/Library/PrivateFrameworks/PassKitCore.framework/PassKitCore", RTLD_GLOBAL);
    NSData *zipData = [[NSClassFromString(@"PKZipArchiver") new] zippedDataForURL:tmpPayloadPath.URLByDeletingLastPathComponent];
    if (!zipData) return nil;

    [manager removeItemAtURL:tmpPayloadPath error:error];
    if (*error) return nil;
    
    if([manager fileExistsAtPath:tmpIPAPath.path]) {
        [manager removeItemAtURL:tmpIPAPath error:error];
        if (*error) return nil;
    }

    [zipData writeToURL:tmpIPAPath options:0 error:error];
    if (*error) return nil;

    return tmpIPAPath;
}

@end
