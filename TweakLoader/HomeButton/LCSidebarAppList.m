#import "LCSidebarAppList.h"
#import "../../LiveContainer/utils.h"
#include <stdlib.h>

@interface LCSidebarApp ()
@property (nonatomic) NSString *relativeBundlePath;
@property (nonatomic) NSString *displayName;
@property (nonatomic, nullable) NSString *containerFolderName;
@property (nonatomic) BOOL isLocked;
@property (nonatomic) BOOL isCurrentApp;
@property (nonatomic, nullable) UIImage *icon;
// When the app was last opened (LCAppInfo.plist's lastLaunched), for the
// order the sidebar shows. Not shown itself.
@property (nonatomic, nullable) NSDate *lastLaunched;
@end

@implementation LCSidebarApp
@end

// The icon file an app bundle names for itself, largest first, for an app
// the host has not drawn an LCAppIcon for yet (installed and never shown on
// the desktop since). Asset-catalog icons name no file and give nil.
static NSString *LCSidebarBundleIconPath(NSString *bundlePath, NSDictionary *infoPlist) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSDictionary *icons = infoPlist[@"CFBundleIcons"];
    if ([icons isKindOfClass:NSDictionary.class]) {
        NSDictionary *primary = icons[@"CFBundlePrimaryIcon"];
        if ([primary isKindOfClass:NSDictionary.class]) {
            NSArray *files = primary[@"CFBundleIconFiles"];
            if ([files isKindOfClass:NSArray.class]) {
                for (id file in files) {
                    if ([file isKindOfClass:NSString.class]) {
                        [names addObject:file];
                    }
                }
            }
        }
    }
    id legacy = infoPlist[@"CFBundleIconFiles"];
    if ([legacy isKindOfClass:NSArray.class]) {
        for (id file in legacy) {
            if ([file isKindOfClass:NSString.class]) {
                [names addObject:file];
            }
        }
    }
    // The last name is usually the largest; try the @3x/@2x spellings of
    // each before giving up on it.
    for (NSString *name in names.reverseObjectEnumerator) {
        NSString *base = [name stringByDeletingPathExtension];
        for (NSString *candidate in @[[base stringByAppendingString:@"@3x.png"],
                                      [base stringByAppendingString:@"@2x.png"],
                                      [base stringByAppendingString:@".png"]]) {
            NSString *path = [bundlePath stringByAppendingPathComponent:candidate];
            if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
                return path;
            }
        }
    }
    return nil;
}

static UIImage *LCSidebarIcon(NSString *bundlePath, NSDictionary *infoPlist, BOOL dark) {
    // The host's own drawn icon first, in the appearance the app is shown
    // in, then the other one, then whatever the bundle carries.
    NSArray<NSString *> *drawn = dark ? @[@"LCAppIconDark.png", @"LCAppIconLight.png"]
                                      : @[@"LCAppIconLight.png", @"LCAppIconDark.png"];
    for (NSString *name in drawn) {
        UIImage *icon = [UIImage imageWithContentsOfFile:[bundlePath stringByAppendingPathComponent:name]];
        if (icon) {
            return icon;
        }
    }
    NSString *path = LCSidebarBundleIconPath(bundlePath, infoPlist);
    return path ? [UIImage imageWithContentsOfFile:path] : nil;
}

// The apps in one Applications folder, by folder name. `dark` picks the
// icon appearance; it is read on the main thread before the load starts.
static void LCSidebarReadFolder(NSString *applicationsPath, BOOL dark,
                               NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath) {
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:applicationsPath error:nil];
    NSString *currentPath = NSBundle.mainBundle.bundlePath.lastPathComponent;
    for (NSString *entry in entries) {
        if (![entry.pathExtension isEqualToString:@"app"] || appsByPath[entry]) {
            continue;
        }
        NSString *bundlePath = [applicationsPath stringByAppendingPathComponent:entry];
        NSDictionary *infoPlist = [NSDictionary dictionaryWithContentsOfFile:
            [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
        if (![infoPlist isKindOfClass:NSDictionary.class]) {
            continue;
        }
        NSDictionary *appInfo = [NSDictionary dictionaryWithContentsOfFile:
            [bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"]];
        if (![appInfo isKindOfClass:NSDictionary.class]) {
            appInfo = @{};
        }
        if ([appInfo[@"isHidden"] boolValue]) {
            continue;
        }
        NSString *name = nil;
        for (NSString *key in @[@"CFBundleDisplayName", @"CFBundleName", @"CFBundleExecutable"]) {
            id value = infoPlist[key];
            if ([value isKindOfClass:NSString.class] && [value length] > 0) {
                name = value;
                break;
            }
        }
        LCSidebarApp *app = [[LCSidebarApp alloc] init];
        app.relativeBundlePath = entry;
        app.displayName = name ?: entry.stringByDeletingPathExtension;
        id container = appInfo[@"LCDataUUID"];
        app.containerFolderName = [container isKindOfClass:NSString.class] && [container length] > 0
            ? container : nil;
        app.isLocked = [appInfo[@"isLocked"] boolValue];
        app.isCurrentApp = [entry isEqualToString:currentPath];
        id lastLaunched = appInfo[@"lastLaunched"];
        app.lastLaunched = [lastLaunched isKindOfClass:NSDate.class] ? lastLaunched : nil;
        app.icon = LCSidebarIcon(bundlePath, infoPlist, dark);
        appsByPath[entry] = app;
    }
}

@implementation LCSidebarAppList

+ (void)loadWithCompletion:(void (^)(NSArray<LCSidebarApp *> *apps))completion {
    BOOL dark = UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath = [NSMutableDictionary dictionary];
        // Private apps first, so one wins over a shared app with the same
        // folder name, as a launch finds it.
        const char *home = getenv("LC_HOME_PATH");
        if (home && home[0]) {
            LCSidebarReadFolder([NSString stringWithFormat:@"%s/Documents/Applications", home],
                                dark, appsByPath);
        }
        NSString *appGroupPath = NSUserDefaults.lcAppGroupPath;
        if (appGroupPath.length > 0) {
            LCSidebarReadFolder([appGroupPath stringByAppendingPathComponent:@"Ncontainer/Applications"],
                                dark, appsByPath);
        }
        NSArray<LCSidebarApp *> *apps = [appsByPath.allValues sortedArrayUsingComparator:
            ^NSComparisonResult(LCSidebarApp *a, LCSidebarApp *b) {
            NSDate *aDate = a.lastLaunched ?: NSDate.distantPast;
            NSDate *bDate = b.lastLaunched ?: NSDate.distantPast;
            NSComparisonResult byDate = [bDate compare:aDate];
            return byDate != NSOrderedSame ? byDate
                : [a.displayName localizedStandardCompare:b.displayName];
        }];
        NSLog(@"[LCSidebar] read %lu installed apps", (unsigned long)apps.count);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(apps);
        });
    });
}

@end
