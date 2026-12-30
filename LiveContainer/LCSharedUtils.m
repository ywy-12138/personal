#import "LCSharedUtils.h"
#import "FoundationPrivate.h"
#import "UIKitPrivate.h"
#import "utils.h"
@import MachO;
#include <fcntl.h>
#include <stdarg.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

extern NSUserDefaults *lcUserDefaults;
extern NSString *lcAppUrlScheme;
extern NSBundle *lcMainBundle;

NSString* FBSOpenApplicationOptionKeyActivateAsClassic = @"__ActivateAsClassic";
NSString* FBSOpenApplicationOptionKeyPayloadURL = @"__PayloadURL";

@interface LCSharedUtils ()
+ (NSUserDefaults *)lc_diagnosticDefaults;
+ (void)lc_appendLogLine:(NSString *)line;
@end

@implementation LCSharedUtils

+ (NSString*) teamIdentifier {
    static NSString* ans = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
#if !TARGET_OS_SIMULATOR
        // Weak imports (FoundationPrivate.h): every other call site
        // checks before calling, this one must too, or a missing
        // symbol is a jump through a null pointer instead of the
        // keychain fallback below.
        void* taskSelf = SecTaskCreateFromSelf ? SecTaskCreateFromSelf(NULL) : NULL;
        if(taskSelf) {
            CFErrorRef error = NULL;
            CFTypeRef cfans = SecTaskCopyValueForEntitlement ? SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.developer.team-identifier"), &error) : NULL;
            if(cfans && CFGetTypeID(cfans) == CFStringGetTypeID()) {
                ans = (__bridge_transfer NSString*)cfans;
            } else if(cfans) {
                CFRelease(cfans);
            }
            if(error) {
                CFRelease(error);
            }
            CFRelease(taskSelf);
        }
#endif
        if(!ans) {
            // the above seems not to work if the device is jailbroken by Palera1n, so we use the public api one as backup
            // https://stackoverflow.com/a/11841898
            NSString *tempAccountName = @"bundleSeedID";
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass : (__bridge NSString *)kSecClassGenericPassword,
                (__bridge NSString *)kSecAttrAccount : tempAccountName,
                (__bridge NSString *)kSecAttrService : @"",
                (__bridge NSString *)kSecReturnAttributes: (__bridge NSNumber *)kCFBooleanTrue,
            };
            CFDictionaryRef result = nil;
            OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
            if (status == errSecItemNotFound)
                status = SecItemAdd((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
            if (status == errSecSuccess) {
                status = SecItemDelete((__bridge CFDictionaryRef)query); // remove temp item
                NSDictionary *dict = (__bridge_transfer NSDictionary *)result;
                NSString *accessGroup = dict[(__bridge NSString *)kSecAttrAccessGroup];
                NSArray *components = [accessGroup componentsSeparatedByString:@"."];
                NSString *bundleSeedID = [[components objectEnumerator] nextObject];
                ans = bundleSeedID;
            }
        }
    });
    return ans;
}

// The app groups in our own entitlements, as the installer signed them.
// Entries that aren't strings are left out; empty when the entitlement is
// missing or can't be read.
+ (NSArray<NSString *> *)entitledAppGroups {
    NSMutableArray<NSString *> *groups = [NSMutableArray array];
#if !TARGET_OS_SIMULATOR
    void* taskSelf = SecTaskCreateFromSelf ? SecTaskCreateFromSelf(NULL) : NULL;
    if(!taskSelf) {
        return groups;
    }
    CFErrorRef error = NULL;
    CFTypeRef value = SecTaskCopyValueForEntitlement ? SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.security.application-groups"), &error) : NULL;
    CFRelease(taskSelf);
    if(error) {
        CFRelease(error);
    }
    if(!value) {
        return groups;
    }
    if(CFGetTypeID(value) != CFArrayGetTypeID()) {
        CFRelease(value);
        return groups;
    }
    NSArray *entries = (__bridge_transfer NSArray *)value;
    for(id entry in entries) {
        if([entry isKindOfClass:NSString.class] && [entry length] > 0) {
            [groups addObject:entry];
        }
    }
#endif
    return groups;
}

+ (NSString *)appGroupID {
    static dispatch_once_t once;
    // Without an app group, the shared defaults are the suite of this name, kept
    // in the app's own preferences. Ncontainer has always used it, so an
    // install updated in place keeps its settings and certificate.
    static NSString *appGroupID = @"Unknown";
    dispatch_once(&once, ^{
        NSString *team = self.teamIdentifier;
        // Ncontainer's own group comes first when the entitlements carry it,
        // so Ncontainer and official LiveContainer never share a container
        // even when both are installed by the same store. The installer may
        // have added the team as a suffix, as it does for the store groups.
        NSArray<NSString *> *entitledGroups = [self entitledAppGroups];
        NSMutableArray<NSString *> *ownGroups = [NSMutableArray arrayWithObject:@"group.com.kdt.ncontainer.shared"];
        if(team.length > 0) {
            [ownGroups addObject:[@"group.com.kdt.ncontainer.shared" stringByAppendingPathExtension:team]];
        }
        for(NSString *group in ownGroups) {
            if([entitledGroups containsObject:group] &&
               [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group]) {
                appGroupID = group;
                return;
            }
        }
        // Without its own group, the store groups come next: they are what
        // the installer hands this copy, and Ncontainer's folder inside one
        // (Ncontainer/, not LiveContainer/) still keeps it apart from the
        // official app sharing the same store group.
        NSMutableArray<NSString *> *storeGroups = [NSMutableArray array];
        if(team.length > 0) {
            [storeGroups addObject:[@"group.com.SideStore.SideStore" stringByAppendingPathExtension:team]];
            [storeGroups addObject:[@"group.com.rileytestut.AltStore" stringByAppendingPathExtension:team]];
        }
        [storeGroups addObject:@"group.com.SideStore.SideStore"];
        [storeGroups addObject:@"group.com.rileytestut.AltStore"];
        // A group holding "Apps" is the one the store actually uses.
        for(NSString *group in storeGroups) {
            NSURL *path = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            if(!path) {
                continue;
            }
            NSURL *appsFolder = [path URLByAppendingPathComponent:@"Apps"];
            if([NSFileManager.defaultManager fileExistsAtPath:appsFolder.path]) {
                appGroupID = group;
                return;
            }
        }
        // If no Apps folder is found, take the first store group the system gives us.
        for(NSString *group in storeGroups) {
            if([NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group]) {
                appGroupID = group;
                return;
            }
        }
        // The installer may sign us with a group of its own instead of a
        // store group. Whatever group the entitlements carry is the shared
        // container the extensions can reach too, so take it over the
        // "Unknown" suite, which only this process can read: a guest in the
        // LiveProcess extension would find no certificate there. A group
        // holding "Apps" wins, then the group remembered when a certificate
        // was imported, then any entitled group the system gives us.
        NSArray<NSString *> *entitled = entitledGroups;
        for(NSString *group in entitled) {
            NSURL *path = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            if(path && [NSFileManager.defaultManager fileExistsAtPath:[path URLByAppendingPathComponent:@"Apps"].path]) {
                appGroupID = group;
                return;
            }
        }
        NSMutableOrderedSet<NSString *> *candidates = [NSMutableOrderedSet orderedSet];
        id cached = [lcUserDefaults objectForKey:@"LCAppGroupID"];
        if([cached isKindOfClass:NSString.class] && [cached length] > 0) {
            [candidates addObject:cached];
        }
        for(NSString *group in entitled) {
            [candidates addObject:group];
        }
        for(NSString *candidate in candidates) {
            if([candidate isEqualToString:@"Unknown"] || ![entitled containsObject:candidate]) {
                continue;
            }
            if([NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:candidate]) {
                appGroupID = candidate;
                return;
            }
        }
        // With no entitled group at all, the "Unknown" suite above stands,
        // as upstream LiveContainer has it.
    });
    return appGroupID;
}

+ (NSURL*) appGroupPath {
    static NSURL *appGroupPath = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        appGroupPath = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[LCSharedUtils appGroupID]];
    });
    return appGroupPath;
}

+ (BOOL)hasAppGroup {
    return self.appGroupPath != nil;
}

// One preferences domain as it is stored. Unlike NSUserDefaults, it leaves out
// the app's own and the global defaults. Empty when the domain holds nothing.
+ (NSDictionary<NSString *, id> *)preferencesInDomain:(NSString *)domain {
    CFDictionaryRef values = CFPreferencesCopyMultiple(NULL, (__bridge CFStringRef)domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if(!values) {
        return @{};
    }
    if(CFGetTypeID(values) != CFDictionaryGetTypeID()) {
        CFRelease(values);
        return @{};
    }
    return (__bridge_transfer NSDictionary *)values;
}

// Apps inside kept their app groups in Documents/Data/AppGroup while the
// app had none of its own; with one, NSFileManager+GuestHooks looks for them in the
// group's Ncontainer/Data/AppGroup. Each moves over once, unless the group
// already holds one of that name.
+ (void)moveGuestAppGroupsIntoAppGroup {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *documents = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    NSString *from = [documents.path stringByAppendingPathComponent:@"Data/AppGroup"];
    NSString *to = [self.appGroupPath.path stringByAppendingPathComponent:@"Ncontainer/Data/AppGroup"];
    NSArray<NSString *> *names = [fm contentsOfDirectoryAtPath:from error:nil];
    if(names.count == 0 || ![fm createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:nil]) {
        return;
    }
    for(NSString *name in names) {
        NSString *destination = [to stringByAppendingPathComponent:name];
        if([fm fileExistsAtPath:destination]) {
            continue;
        }
        NSError *error = nil;
        if(![fm moveItemAtPath:[from stringByAppendingPathComponent:name] toPath:destination error:&error]) {
            NSLog(@"[LC] Couldn't move the app group %@ into the shared one: %@", name, error.localizedDescription);
        }
    }
}

+ (void)migrateSharedDefaultsIfNeeded {
    NSString *group = self.appGroupID;
    if(!self.hasAppGroup || [group isEqualToString:@"Unknown"]) {
        return;
    }
    NSUserDefaults *standard = lcUserDefaults ?: NSUserDefaults.standardUserDefaults;
    NSString *migratedTo = [standard stringForKey:@"ZCSharedDefaultsMigratedTo"];
    if([migratedTo isEqualToString:group]) {
        return;
    }
    NSUserDefaults *shared = NSUserDefaults.lcSharedDefaults;
    if(!shared) {
        return;
    }
    NSDictionary<NSString *, id> *unknown = [self preferencesInDomain:@"Unknown"];
    NSDictionary<NSString *, id> *current = [self preferencesInDomain:group];

    // The certificate and what is known about it only make sense together, so
    // they are copied as one set, and only into a group that holds none.
    NSArray<NSString *> *certificateKeys = @[@"LCCertificateData", @"LCCertificatePassword",
                                             @"LCCertificateUpdateDate"];
    // Left behind, with the Launch App shortcut's requests (LCLaunchExtension*):
    // the page to come back to after an app, and caches that are made again.
    NSSet<NSString *> *skipped = [NSSet setWithArray:@[
        @"ZCHomeScreenPage", @"symbolOffsetCache", @"LCLastIOSBuildVersion", @"LCGuestURLSchemes",
    ]];

    NSUInteger copied = 0;
    if(unknown[@"LCCertificateData"] && !current[@"LCCertificateData"]) {
        for(NSString *key in certificateKeys) {
            id value = unknown[key];
            if(value) {
                [shared setObject:value forKey:key];
                copied++;
            } else {
                [shared removeObjectForKey:key];
            }
        }
    }
    for(NSString *key in unknown) {
        if(![key isKindOfClass:NSString.class] || [certificateKeys containsObject:key] ||
           [skipped containsObject:key] || [key hasPrefix:@"LCLaunchExtension"] || current[key]) {
            continue;
        }
        [shared setObject:unknown[key] forKey:key];
        copied++;
    }
    // Only the first group Ncontainer has takes in the app groups it kept
    // without one.
    if(!migratedTo) {
        [self moveGuestAppGroupsIntoAppGroup];
    }
    // The "Unknown" suite stays as it is, for a build that runs without the
    // group again.
    [standard setObject:group forKey:@"ZCSharedDefaultsMigratedTo"];
    NSLog(@"[LC] Copied %lu settings from the Unknown suite into %@", (unsigned long)copied, group);
}

+ (NSString *)certificatePassword {
    NSUserDefaults* nud = NSUserDefaults.lcSharedDefaults ?: NSUserDefaults.standardUserDefaults;
    return [nud objectForKey:@"LCCertificatePassword"];
}

+ (BOOL)launchToGuestAppWithClassicMode:(NSUInteger)classicMode {
    void (^completionHandler)(BOOL) = ^(BOOL success) {
        // syscall(SYS_ptrace, PT_DENY_ATTACH, 0, 0, 0);
#if defined(__arm64__)
        __asm__ __volatile__ (
                              "mov x0, #31\n"
                              "mov x16, #26\n"
                              "svc #0x80"
                              );
#endif
        raise(SIGKILL);
    };
    
    if (!self.certificatePassword) {
        NSString *urlScheme = nil;
        NSString *tsPath = [NSString stringWithFormat:@"%@/../_TrollStore", NSBundle.mainBundle.bundlePath];
        if (!access(tsPath.UTF8String, F_OK)) {
            urlScheme = @"apple-magnifier://enable-jit?bundle-id=%@";
        }
        
        if(urlScheme) {
            NSURL *launchURL = [NSURL URLWithString:[NSString stringWithFormat:urlScheme, NSBundle.mainBundle.bundleIdentifier]];
            UIApplication *application = [NSClassFromString(@"UIApplication") sharedApplication];
            [application openURL:launchURL options:@{} completionHandler:completionHandler];
            return YES;
        }
    }

    int tries = 2;
    _LSOpenConfiguration *configuration = [[PrivClass(_LSOpenConfiguration) alloc] init];
    if(classicMode) {
        NSMutableDictionary* dict = [NSMutableDictionary new];
        dict[FBSOpenApplicationOptionKeyActivateAsClassic] = @(classicMode);
        configuration.frontBoardOptions = dict;
    }
    LSApplicationWorkspace* workspace = [PrivClass(LSApplicationWorkspace) defaultWorkspace];
    
    for (int i = 0; i < tries; i++) {
        [workspace openApplicationWithBundleIdentifier:NSUserDefaults.lcMainBundle.bundleIdentifier
                                         configuration:configuration
                                     completionHandler:^(BOOL success, NSError* error) {
            NSLog(@"success=%d error=%@", success, error);
            completionHandler(success);
        }];
    }
    return YES;
}

+ (BOOL)launchToGuestAppWithURL:(NSURL *)url {
    NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if(![components.host isEqualToString:@"ncontainer-launch"]) return NO;

    NSString* launchBundleId = nil;
    NSString* openUrl = nil;
    NSString* containerFolderName = nil;
    NSString* jit = nil;
    for (NSURLQueryItem* queryItem in components.queryItems) {
        if ([queryItem.name isEqualToString:@"bundle-name"]) {
            launchBundleId = queryItem.value;
        } else if ([queryItem.name isEqualToString:@"open-url"]){
            NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:queryItem.value options:0];
            openUrl = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];
        } else if ([queryItem.name isEqualToString:@"container-folder-name"]) {
            containerFolderName = queryItem.value;
        } else if ([queryItem.name isEqualToString:@"jit"]) {
            jit = queryItem.value;
        }
    }
    if(launchBundleId) {
        bool isSharedApp = false;
        NSBundle *appBundle = [self findBundleWithBundleId:launchBundleId isSharedAppOut:&isSharedApp];
        NSDictionary *appInfo = [NSDictionary dictionaryWithContentsOfFile:
            [appBundle.bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"]];
        NSUInteger classicMode = [appInfo[@"classicMode"] boolValue]
            ? [appInfo[@"LCClassicModeCache"][@"defaultClassicMode"] unsignedIntegerValue]
            : 0;

        // The app opens with JIT when it always does, or when the link says
        // so with jit=true, as an icon Add to Home Screen made can; jit=false
        // says it doesn't, whatever the app's own setting. This is the same
        // reading AppLink gives the link when Ncontainer's own screens are
        // running. Here a guest app is running instead, and restarting
        // straight into the next app would skip JIT entirely: the tool set
        // in Settings > Advanced > JIT is asked from the Swift side
        // (LCAppModel.runApp, through LCUtils.askForJIT), which this process
        // can't reach. So a launch that needs JIT restarts into Ncontainer's
        // screens with the link left for them to carry out, the way
        // setWebPageUrlForNextLaunch leaves a page; HomeRouter picks it up
        // and the app opens with JIT as Open with JIT does. The one launch
        // that needs no detour is a TrollStore install without a signing
        // certificate, where launchToGuestAppWithClassicMode already asks
        // the Magnifier for JIT on the way.
        BOOL needsJIT = [appInfo[@"isJITNeeded"] boolValue] || [appInfo[@"is32bit"] boolValue];
        if ([jit isEqualToString:@"true"]) {
            needsJIT = YES;
        } else if ([jit isEqualToString:@"false"]) {
            needsJIT = NO;
        }
        NSString *tsPath = [NSString stringWithFormat:@"%@/../_TrollStore", NSBundle.mainBundle.bundlePath];
        BOOL magnifierAsksForJIT = !self.certificatePassword && !access(tsPath.UTF8String, F_OK);
        if (needsJIT && !magnifierAsksForJIT) {
            [lcUserDefaults setObject:url.absoluteString forKey:@"launchLinkForNextLaunch"];
            [lcUserDefaults setObject:@"ui" forKey:@"selected"];
            [lcUserDefaults removeObjectForKey:@"selectedContainer"];
            return [self launchToGuestAppWithClassicMode:0];
        }

        if (openUrl) {
            [lcUserDefaults setObject:openUrl forKey:@"launchAppUrlScheme"];
        }

        // Attempt to restart LiveContainer with the selected guest app
        [lcUserDefaults setObject:launchBundleId forKey:@"selected"];
        [lcUserDefaults setObject:containerFolderName forKey:@"selectedContainer"];
        return [self launchToGuestAppWithClassicMode:classicMode];
    }
    
    return NO;
}

+ (void)setWebPageUrlForNextLaunch:(NSString*) urlString {
    [lcUserDefaults setObject:urlString forKey:@"webPageToOpen"];
}

+ (NSURL*)containerLockPath {
    static dispatch_once_t once;
    static NSURL *infoPath;
    
    dispatch_once(&once, ^{
        infoPath = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"Ncontainer/containerLock.plist"];
    });
    return infoPath;
}

+ (BOOL)isLCSchemeInUse:(NSString*)lc {
    NSURL* infoPath = [self containerLockPath];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        return NO;
    }
    
    NSNumber* num57 = info[lc];
    if(![num57 isKindOfClass:NSNumber.class]) {
        return NO;
    }
    
    uint64_t val57 = [num57 longLongValue];
    audit_token_t token;
    token.val[5] = val57 >> 32;
    token.val[7] = val57 & 0xffffffff;
    
    errno = 0;
    csops_audittoken(token.val[5], 0, NULL, 0, &token);
    return errno != ESRCH;
}

+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folderName {
    NSURL* infoPath = [self containerLockPath];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        return nil;
    }
    
    NSDictionary* appUsageInfo = info[folderName];
    if (!appUsageInfo) {
        return nil;
    }
    uint64_t val57 = [appUsageInfo[@"auditToken57"] longLongValue];
    audit_token_t token;
    token.val[5] = val57 >> 32;
    token.val[7] = val57 & 0xffffffff;
    
    errno = 0;
    csops_audittoken(token.val[5], 0, NULL, 0, &token);
    return errno==ESRCH ? nil : appUsageInfo[@"runningLC"];
}

// lc can be something like ncontainer or ncontainer2.liveprocess, such that one Ncontainer can jump to another hosting the multitask app when user presses run while it's running
+ (void)setContainerUsingByLC:(NSString*)lc folderName:(NSString*)folderName auditToken:(uint64_t)val57 {
    NSURL* infoPath = [self containerLockPath];
    
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        info = [NSMutableDictionary new];
    }
    
    if(val57 == 0) {
        audit_token_t token;
        mach_msg_type_number_t size = TASK_AUDIT_TOKEN_COUNT;
        
        kern_return_t kr = task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&token, &size);
        if (kr != KERN_SUCCESS) {
            NSLog(@"Error getting task audit_token");
        }
        val57 = token.val[7] | ((uint64_t)token.val[5] << 32);
    }
    info[folderName] = @{
        @"runningLC": lc,
        @"auditToken57": @(val57)
    };
    
    info[lc] = @(val57);

    [info writeBinToFile:infoPath.path atomically:YES];
}

// move app data to private folder to prevent 0xdead10cc https://forums.developer.apple.com/forums/thread/126438
// This method is here for backward compatability, 0xdead10cc is already resolved.
+ (void)moveSharedAppFolderBack {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *libraryPathUrl = [fm URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask]
        .lastObject;
    NSURL *docPathUrl = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask]
        .lastObject;
    NSURL *appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"Ncontainer"];
    
    NSError *error;
    NSString *sharedAppDataFolderPath = [libraryPathUrl.path stringByAppendingPathComponent:@"SharedDocuments"];
    if(![fm fileExistsAtPath:sharedAppDataFolderPath]){
        return;
    }
    // move all apps in shared folder back
    NSArray<NSString *> * sharedDataFoldersToMove = [fm contentsOfDirectoryAtPath:sharedAppDataFolderPath error:&error];
    
    // something went wrong with app group
    if(!appGroupFolder && sharedDataFoldersToMove.count > 0) {
        [lcUserDefaults setObject:@"Ncontainer was unable to move the data of shared app back because Ncontainer cannot access app group. Please check JITLess diagnose page in Ncontainer settings for more information." forKey:@"error"];
        return;
    }
    
    for(int i = 0; i < [sharedDataFoldersToMove count]; ++i) {
        NSString* destPath = [appGroupFolder.path stringByAppendingPathComponent:[NSString stringWithFormat:@"Data/Application/%@", sharedDataFoldersToMove[i]]];
        if([fm fileExistsAtPath:destPath]) {
            [fm
             moveItemAtPath:[sharedAppDataFolderPath stringByAppendingPathComponent:sharedDataFoldersToMove[i]]
             toPath:[docPathUrl.path stringByAppendingPathComponent:[NSString stringWithFormat:@"FOLDER_EXISTS_AT_APP_GROUP_%@", sharedDataFoldersToMove[i]]]
             error:&error
            ];
            
        } else {
            [fm
             moveItemAtPath:[sharedAppDataFolderPath stringByAppendingPathComponent:sharedDataFoldersToMove[i]]
             toPath:destPath
             error:&error
            ];
        }
    }
    
}

+ (NSBundle*)findBundleWithBundleId:(NSString*)bundleId isSharedAppOut:(bool*)isSharedAppOut {
    NSString *docPath = [NSString stringWithFormat:@"%s/Documents", getenv("LC_HOME_PATH")];
    
    NSURL *appGroupFolder = nil;
    
    NSString *bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", docPath, bundleId];
    NSBundle *appBundle;
    if([NSFileManager.defaultManager fileExistsAtPath:bundlePath]) {
        appBundle = [[NSBundle alloc] initWithPath:bundlePath];
    }

    // not found locally, let's look for the app in shared folder
    if (!appBundle) {
        appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"Ncontainer"];
        
        bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", appGroupFolder.path, bundleId];
        if([NSFileManager.defaultManager fileExistsAtPath:bundlePath]) {
            appBundle = [[NSBundle alloc] initWithPath:bundlePath];
        }
        if(appBundle && isSharedAppOut) {
            *isSharedAppOut = true;
        }
    } else if (isSharedAppOut) {
        *isSharedAppOut = false;
    }
    return appBundle;
}

// This method is here for backward compatability, preferences is direcrly saved to app's preference folder.
+ (void)dumpPreferenceToPath:(NSString*)plistLocationTo dataUUID:(NSString*)dataUUID {
    NSFileManager* fm = [[NSFileManager alloc] init];
    NSError* error1;
    
    NSDictionary* preferences = [lcUserDefaults objectForKey:dataUUID];
    if(!preferences) {
        return;
    }
    
    [fm createDirectoryAtPath:plistLocationTo withIntermediateDirectories:YES attributes:@{} error:&error1];
    for(NSString* identifier in preferences) {
        NSDictionary* preference = preferences[identifier];
        NSString *itemPath = [plistLocationTo stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", identifier]];
        if([preference count] == 0) {
            // Attempt to delete the file
            [fm removeItemAtPath:itemPath error:&error1];
            continue;
        }
        [preference writeToFile:itemPath atomically:YES];
    }
    [lcUserDefaults removeObjectForKey:dataUUID];
}

+ (NSString*)findDefaultContainerWithBundleId:(NSString*)bundleId {
    // find app's default container
    NSURL* appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"Ncontainer"];
    
    NSString* bundleInfoPath = [NSString stringWithFormat:@"%@/Applications/%@/LCAppInfo.plist", appGroupFolder.path, bundleId];
    NSDictionary* infoDict = [NSDictionary dictionaryWithContentsOfFile:bundleInfoPath];
    return infoDict[@"LCDataUUID"];
}

// The first URL scheme in the app's own Info.plist, read from the host app when
// this runs in one of its extensions (LiveProcess, the share and launch
// extensions), which sit two folders down in PlugIns. It is "ncontainer" unless
// a build sets another (NC_URL_SCHEME in the Linux build), so a test build can
// sit next to Ncontainer without taking its links. Every link Ncontainer makes
// for itself, or checks as its own, uses this rather than a literal scheme.
+ (NSString *)hostAppUrlScheme {
    static NSString *scheme = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // lcMainBundle keeps the app's bundle after a guest app takes over
        // NSBundle.mainBundle; extensions that don't run LiveContainerMain leave it nil.
        NSBundle *bundle = lcMainBundle ?: NSBundle.mainBundle;
        if([bundle.bundlePath.pathExtension isEqualToString:@"appex"]) {
            NSURL *appURL = bundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
            bundle = [NSBundle bundleWithURL:appURL] ?: bundle;
        }
        id urlTypes = bundle.infoDictionary[@"CFBundleURLTypes"];
        if([urlTypes isKindOfClass:NSArray.class] && [urlTypes count] > 0 && [urlTypes[0] isKindOfClass:NSDictionary.class]) {
            id schemes = urlTypes[0][@"CFBundleURLSchemes"];
            if([schemes isKindOfClass:NSArray.class] && [schemes count] > 0 && [schemes[0] isKindOfClass:NSString.class]) {
                scheme = schemes[0];
            }
        }
        if(scheme.length == 0) {
            scheme = @"ncontainer";
        }
    });
    return scheme;
}

+ (NSArray<NSString*>*)lcUnorderedUrlSchemes {
    // The copies that can run a shared app for each other: the primary
    // Ncontainer and the numbered copies multi-Ncontainer installs. A build
    // under another scheme (a test build) stands alone, so it neither takes
    // the primary copy's launches nor hands its own to it. The old
    // livecontainer schemes are not listed: they belong to official
    // LiveContainer and must never be treated as a free Ncontainer.
    NSString *own = self.hostAppUrlScheme.lowercaseString;
    NSRegularExpression *numbered = [NSRegularExpression regularExpressionWithPattern:@"^ncontainer[0-9]*$" options:0 error:nil];
    if(own && [numbered numberOfMatchesInString:own options:0 range:NSMakeRange(0, own.length)] > 0) {
        return @[@"ncontainer", @"ncontainer2", @"ncontainer3"];
    }
    return @[self.hostAppUrlScheme];
}

+ (NSArray<NSString*>*)lcUrlSchemes {
    NSArray<NSString *> *defaultSchemes = [self lcUnorderedUrlSchemes];
    NSSet<NSString *> *allowedSchemes = [NSSet setWithArray:defaultSchemes];
    NSMutableArray<NSString *> *result = [NSMutableArray array];

    id savedValue = [NSUserDefaults.lcSharedDefaults objectForKey:@"LCMultiLaunchPriority"];
    if([savedValue isKindOfClass:NSArray.class]) {
        for(id value in (NSArray *)savedValue) {
            if(![value isKindOfClass:NSString.class]) {
                continue;
            }

            NSString *scheme = [(NSString *)value lowercaseString];
            if(![allowedSchemes containsObject:scheme] || [result containsObject:scheme]) {
                continue;
            }

            [result addObject:scheme];
        }
    }

    for(NSString *scheme in defaultSchemes) {
        if(![result containsObject:scheme]) {
            [result addObject:scheme];
        }
    }

    return result;
}

// The shared defaults both diagnostic switches stand in,
// cached whole: asked on every log call and every gesture
// frame, only the bool is read each time.
+ (NSUserDefaults *)lc_diagnosticDefaults {
    static NSUserDefaults *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *group = [self appGroupID];
        defaults = group.length
            ? [[NSUserDefaults alloc] initWithSuiteName:group]
            : NSUserDefaults.standardUserDefaults;
    });
    return defaults;
}

+ (BOOL)diagnosticLogEnabled {
    return [[self lc_diagnosticDefaults] boolForKey:@"LCDiagnosticLogEnabled"];
}

+ (BOOL)sceneProbeEnabled {
    return [[self lc_diagnosticDefaults] boolForKey:@"LCSceneProbeEnabled"];
}

+ (NSString *)navLogPath {
    const char *home = getenv("LC_HOME_PATH");
    NSString *base = (home && home[0]) ? @(home) : NSHomeDirectory();
    return [[base stringByAppendingPathComponent:@"Documents"]
            stringByAppendingPathComponent:@"LCNav.log"];
}

static dispatch_queue_t LCNavLogQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.kdt.ncontainer.nav-log",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                    QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

+ (void)flushNavLog {
    dispatch_sync(LCNavLogQueue(), ^{});
}

// The log file's standing descriptor and size, touched only
// on LCNavLogQueue: appends, the clear and the size cap all
// run there in call order, so no lock stands beside them.
static int LCNavLogFD = -1;
static NSString *LCNavLogFDHome = nil;
static off_t LCNavLogSize = 0;
// Bounded whole: past this the file truncates and starts
// again, so months of rounds cannot grow it without limit
// (the copy door reads only the tail either way).
static const off_t LCNavLogMaxBytes = 2 * 1024 * 1024;

+ (BOOL)clearNavLog {
    __block BOOL cleared = NO;
    dispatch_sync(LCNavLogQueue(), ^{
        NSString *path = [self navLogPath];
        int fd = open(path.fileSystemRepresentation, O_WRONLY);
        if(fd < 0) return;
        cleared = ftruncate(fd, 0) == 0;
        if(cleared) LCNavLogSize = 0;
        close(fd);
    });
    return cleared;
}

+ (void)appendNavLogLine:(NSString *)line {
    // The gate stands here, at the one door every diagnostic
    // line goes through, so no caller -- the guest hooks and
    // TweakLoader included, which reach this by name and
    // cannot use the LCNavLogF macro -- can write the file
    // while the log is off. Callers that can also skip
    // formatting the line check diagnosticLogEnabled first.
    if(!line || ![self diagnosticLogEnabled]) return;
    [self lc_appendLogLine:line];
}

+ (void)appendSceneProbeLine:(NSString *)line {
    // The probe's own gate, at its own door: a probe line
    // lands only while LCSceneProbeEnabled stands, whether
    // or not the gesture diagnostic log is on beside it.
    if(!line || ![self sceneProbeEnabled]) return;
    [self lc_appendLogLine:line];
}

// The one writer under both doors, gate already answered.
+ (void)lc_appendLogLine:(NSString *)line {
    // No NSLog: it was a synchronous console write per line
    // on the caller's thread, dozens of times a round. The
    // file is the log (Settings > Advanced reads it); the
    // stamp, formatting and write all run on the one serial
    // utility queue, in call order, so nothing here lands
    // on a finger's or an opening's breath. Lines land
    // whole under O_APPEND; only a crash in the same breath
    // can lose the last of them.
    struct timeval tv;
    gettimeofday(&tv, NULL);
    dispatch_async(LCNavLogQueue(), ^{
        struct tm tm;
        localtime_r(&tv.tv_sec, &tm);
        char stamp[32];
        strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &tm);
        NSString *full = [NSString stringWithFormat:@"%s.%03d pid=%d %@\n",
                          stamp, (int)(tv.tv_usec / 1000), (int)getpid(), line];
        NSData *data = [full dataUsingEncoding:NSUTF8StringEncoding];
        const char *home = getenv("LC_HOME_PATH");
        NSString *homeKey = (home && home[0]) ? @(home) : @"";
        if(LCNavLogFD >= 0 && ![LCNavLogFDHome isEqualToString:homeKey]) {
            close(LCNavLogFD);
            LCNavLogFD = -1;
            LCNavLogSize = 0;
        }
        for(int attempt = 0; attempt < 2; attempt++) {
            if(LCNavLogFD < 0) {
                NSString *path = [self navLogPath];
                LCNavLogFD = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
                if(LCNavLogFD < 0) {
                    mkdir(path.stringByDeletingLastPathComponent.fileSystemRepresentation, 0755);
                    LCNavLogFD = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
                }
                if(LCNavLogFD < 0) return;
                LCNavLogFDHome = homeKey;
                struct stat logStat;
                LCNavLogSize = fstat(LCNavLogFD, &logStat) == 0
                    ? logStat.st_size : 0;
            }
            if(LCNavLogSize > LCNavLogMaxBytes) {
                // Truncate in place on the standing
                // descriptor: O_APPEND puts the next write
                // at the new end (offset 0) either way, and
                // a guest appending in the same breath can
                // at worst lose a line to the cap.
                if(ftruncate(LCNavLogFD, 0) == 0) LCNavLogSize = 0;
            }
            ssize_t written = write(LCNavLogFD, data.bytes, data.length);
            if(written >= 0) {
                LCNavLogSize += written;
                return;
            }
            close(LCNavLogFD);
            LCNavLogFD = -1;
            LCNavLogSize = 0;
        }
    });
}
@end

void LCNavLogFImpl(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    [LCSharedUtils appendNavLogLine:line];
}

void LCSceneProbeFImpl(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    [LCSharedUtils appendSceneProbeLine:line];
}
