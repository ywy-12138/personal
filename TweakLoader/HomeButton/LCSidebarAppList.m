#import "LCSidebarAppList.h"
#import "../../LiveContainer/utils.h"
@import ImageIO;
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

// One plist file as a dictionary, or nil when it isn't there, can't be
// read, or doesn't hold a dictionary. Read through
// NSPropertyListSerialization rather than NSDictionary's
// dictionaryWithContentsOfFile:, whose failure is silent and whose result
// still has to be type-checked value by value: the folders read here hold
// every app ever installed, including half-installed and hand-edited ones,
// and one bad entry must cost that entry, not the process showing the
// sidebar over a running app.
// The largest plist / icon file the strip will read. Real ones are far
// smaller; a folder can hold anything a person or a half-finished install
// left there, and this read happens inside a running app, so one bloated
// or corrupt file must cost that entry, not the process.
static const unsigned long long LCSidebarMaxPlistBytes = 1 << 20;
static const unsigned long long LCSidebarMaxIconBytes = 4 << 20;

static BOOL LCSidebarFileIsReadable(NSString *path, unsigned long long maxBytes) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    NSNumber *size = attributes[NSFileSize];
    return ![size isKindOfClass:NSNumber.class] || size.unsignedLongLongValue <= maxBytes;
}

static NSDictionary *LCSidebarPlistDictionary(NSString *path) {
    if (!LCSidebarFileIsReadable(path, LCSidebarMaxPlistBytes)) {
        NSLog(@"[LCSidebar] skipping oversized plist %@", path.lastPathComponent);
        return nil;
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) {
        return nil;
    }
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                           options:NSPropertyListImmutable
                                                            format:NULL
                                                             error:NULL];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

// A plist value as a BOOL, only from the types a plist writes for one.
// Anything else (a stray array or dictionary in a hand-edited
// LCAppInfo.plist) reads as NO instead of being sent boolValue, which it
// doesn't answer.
static BOOL LCSidebarBoolValue(id value) {
    if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]) {
        return [value boolValue];
    }
    return NO;
}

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

// One icon file decoded at the size the strip draws it, through ImageIO's
// thumbnail path. The strip shows every installed app at once, so decoding
// each icon at its full size (a bundle icon can be 1024 points) on the
// load queue is a memory spike inside a running app for pixels that are
// never shown; a file ImageIO can't decode gives nil and the row falls
// back to the name's first letter.
static UIImage *LCSidebarIconAtPath(NSString *path) {
    if (!LCSidebarFileIsReadable(path, LCSidebarMaxIconBytes)) {
        NSLog(@"[LCSidebar] skipping oversized icon %@", path.lastPathComponent);
        return nil;
    }
    CGImageSourceRef source = CGImageSourceCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!source) {
        return nil;
    }
    NSDictionary *options = @{
        (NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (NSString *)kCGImageSourceThumbnailMaxPixelSize: @192,
        (NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0,
                                                           (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) {
        return nil;
    }
    UIImage *icon = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return icon;
}

static UIImage *LCSidebarIcon(NSString *bundlePath, NSDictionary *infoPlist, BOOL dark) {
    // The host's own drawn icon first, in the appearance the app is shown
    // in, then the other one, then whatever the bundle carries.
    NSArray<NSString *> *drawn = dark ? @[@"LCAppIconDark.png", @"LCAppIconLight.png"]
                                      : @[@"LCAppIconLight.png", @"LCAppIconDark.png"];
    for (NSString *name in drawn) {
        UIImage *icon = LCSidebarIconAtPath([bundlePath stringByAppendingPathComponent:name]);
        if (icon) {
            return icon;
        }
    }
    NSString *path = LCSidebarBundleIconPath(bundlePath, infoPlist);
    return path ? LCSidebarIconAtPath(path) : nil;
}

// One installed app from its bundle folder, or nil when the folder isn't
// a readable, visible app. Everything read here is untrusted (see
// LCSidebarPlistDictionary), so the caller isolates each entry: an
// exception or a memory spike from one bundle costs that entry only.
static LCSidebarApp *LCSidebarReadApp(NSString *applicationsPath, NSString *entry,
                                      NSString *currentPath, BOOL dark) {
    NSString *bundlePath = [applicationsPath stringByAppendingPathComponent:entry];
    BOOL isDirectory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:bundlePath isDirectory:&isDirectory] ||
        !isDirectory) {
        return nil;
    }
    NSDictionary *infoPlist = LCSidebarPlistDictionary(
        [bundlePath stringByAppendingPathComponent:@"Info.plist"]);
    if (!infoPlist) {
        return nil;
    }
    NSDictionary *appInfo = LCSidebarPlistDictionary(
        [bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"]) ?: @{};
    if (LCSidebarBoolValue(appInfo[@"isHidden"])) {
        return nil;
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
    app.isLocked = LCSidebarBoolValue(appInfo[@"isLocked"]);
    app.isCurrentApp = [entry isEqualToString:currentPath];
    id lastLaunched = appInfo[@"lastLaunched"];
    if ([lastLaunched isKindOfClass:NSDate.class]) {
        app.lastLaunched = lastLaunched;
    } else if ([lastLaunched isKindOfClass:NSNumber.class]) {
        app.lastLaunched = [NSDate dateWithTimeIntervalSince1970:[lastLaunched doubleValue]];
    }
    app.icon = LCSidebarIcon(bundlePath, infoPlist, dark);
    return app;
}

// The apps in one Applications folder, by folder name. `dark` picks the
// icon appearance; it is read on the main thread before the load starts.
// Each entry is read in its own autorelease pool, so the plists and icon
// data of every app installed are never all alive at once inside the
// running guest; only the finished LCSidebarApp (with its thumbnail icon)
// is kept.
static void LCSidebarReadFolder(NSString *applicationsPath, NSString *label, BOOL dark,
                               NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath) {
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:applicationsPath error:nil];
    NSString *currentPath = NSBundle.mainBundle.bundlePath.lastPathComponent;
    NSLog(@"[LCSidebar] reading %@ applications folder: %lu entries",
          label, (unsigned long)entries.count);
    NSUInteger added = 0;
    for (NSString *entry in entries) {
        if (![entry isKindOfClass:NSString.class] ||
            ![entry.pathExtension isEqualToString:@"app"] || appsByPath[entry]) {
            continue;
        }
        @autoreleasepool {
            @try {
                LCSidebarApp *app = LCSidebarReadApp(applicationsPath, entry, currentPath, dark);
                if (app) {
                    appsByPath[entry] = app;
                    added += 1;
                }
            } @catch (NSException *exception) {
                NSLog(@"[LCSidebar] skipping %@ app %@: %@",
                      label, entry, exception.name);
            }
        }
    }
    NSLog(@"[LCSidebar] %@ applications folder read: %lu apps added",
          label, (unsigned long)added);
}

@implementation LCSidebarAppList

+ (void)loadWithCompletion:(void (^)(NSArray<LCSidebarApp *> *apps))completion {
    if (!completion) {
        return;
    }
    // Everything that touches UIKit or the process's own state is read
    // here, on the caller's (main) thread; the background block only
    // reads folders and files from the paths it is handed.
    BOOL dark = UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    const char *home = getenv("LC_HOME_PATH");
    NSString *privatePath = (home && home[0])
        ? [NSString stringWithFormat:@"%s/Documents/Applications", home] : nil;
    NSString *appGroupPath = NSUserDefaults.lcAppGroupPath;
    NSString *sharedPath = appGroupPath.length > 0
        ? [appGroupPath stringByAppendingPathComponent:@"Ncontainer/Applications"] : nil;
    NSLog(@"[LCSidebar] reading installed apps: private=%d shared=%d dark=%d",
          privatePath != nil, sharedPath != nil, dark);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath = [NSMutableDictionary dictionary];
        // Private apps first, so one wins over a shared app with the same
        // folder name, as a launch finds it.
        if (privatePath) {
            LCSidebarReadFolder(privatePath, @"private", dark, appsByPath);
        }
        if (sharedPath) {
            LCSidebarReadFolder(sharedPath, @"shared", dark, appsByPath);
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
