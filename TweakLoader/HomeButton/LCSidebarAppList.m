#import "LCSidebarAppList.h"
#import "../../LiveContainer/utils.h"
#import <mach/mach.h>
#include <stdlib.h>

@interface LCSidebarApp ()
@property (nonatomic) NSString *relativeBundlePath;
@property (nonatomic) NSString *displayName;
@property (nonatomic, nullable) NSString *containerFolderName;
@property (nonatomic) BOOL isLocked;
@property (nonatomic) BOOL isCurrentApp;
@property (nonatomic, nullable) UIImage *icon;
// Where this app's icon may be, best first, resolved while the list is
// read. The files themselves are decoded later, one at a time, by
// loadIconsForApps:; the list read never decodes an icon.
@property (nonatomic) NSArray<NSString *> *iconPaths;
// When the app was last opened (LCAppInfo.plist's lastLaunched), for the
// order the sidebar shows. Not shown itself.
@property (nonatomic, nullable) NSDate *lastLaunched;
@end

@implementation LCSidebarApp
@end

@interface LCSidebarIconLoad ()
@property (atomic) BOOL isCancelled;
@end

@implementation LCSidebarIconLoad
- (void)cancel {
    if (!self.isCancelled) {
        NSLog(@"[LCSidebar] icon load cancel requested");
    }
    self.isCancelled = YES;
}
@end

void LCSidebarLogFootprint(NSString *stage) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO,
                                     (task_info_t)&info, &count);
    if (result == KERN_SUCCESS) {
        NSLog(@"[LCSidebar] footprint at %@: %.1f MB", stage,
              (double)info.phys_footprint / (1024.0 * 1024.0));
    } else {
        NSLog(@"[LCSidebar] footprint at %@: unavailable (%d)", stage, result);
    }
}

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
static const unsigned long long LCSidebarMaxIconBytes = 1 << 20;
// The largest icon, in pixels on a side, the strip will decode. A bundle
// icon is at most 1024 and the host-drawn LCAppIcon far smaller; anything
// past that is not an icon, and
// decoding it at full size inside a running guest is a memory spike for
// pixels that are never shown. Checked from the image header's size
// before any thumbnail is prepared.
static const CGFloat LCSidebarMaxIconPixels = 1024;
// The size the strip draws an icon at, in points. Thumbnails are prepared
// at this size so no full-size icon bitmap is ever retained.
static const CGFloat LCSidebarIconPointSize = 52;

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

// Where an app's icon may be, best first: the host's own drawn icon in the
// appearance the app is shown in, then the other one, then whatever the
// bundle carries. Paths only; nothing is decoded here.
static NSArray<NSString *> *LCSidebarIconPaths(NSString *bundlePath,
                                               NSDictionary *infoPlist, BOOL dark) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSArray<NSString *> *drawn = dark ? @[@"LCAppIconDark.png", @"LCAppIconLight.png"]
                                      : @[@"LCAppIconLight.png", @"LCAppIconDark.png"];
    for (NSString *name in drawn) {
        NSString *path = [bundlePath stringByAppendingPathComponent:name];
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
            [paths addObject:path];
        }
    }
    NSString *bundleIcon = LCSidebarBundleIconPath(bundlePath, infoPlist);
    if (bundleIcon) {
        [paths addObject:bundleIcon];
    }
    return paths;
}

// One icon file decoded at the size the strip draws it, through UIKit's
// own thumbnail preparation. Deliberately no direct ImageIO use: this code
// runs injected in a guest process, and the strip's first expand should
// not be the first time a framework the guest may never have loaded is
// touched for every installed app at once. UIKit is already loaded and
// rendering the strip; its thumbnail path downsamples before the bitmap
// is retained, and the header size is checked first so an oversized file
// is refused before any full-size decode. A file that can't be decoded
// gives nil and the row keeps the name's first letter.
static UIImage *LCSidebarIconAtPath(NSString *path) {
    if (!LCSidebarFileIsReadable(path, LCSidebarMaxIconBytes)) {
        NSLog(@"[LCSidebar] skipping oversized icon %@", path.lastPathComponent);
        return nil;
    }
    UIImage *full = [UIImage imageWithContentsOfFile:path];
    if (!full) {
        NSLog(@"[LCSidebar] icon file unreadable: %@", path.lastPathComponent);
        return nil;
    }
    CGFloat pixelWidth = full.size.width * full.scale;
    CGFloat pixelHeight = full.size.height * full.scale;
    if (pixelWidth > LCSidebarMaxIconPixels || pixelHeight > LCSidebarMaxIconPixels ||
        pixelWidth <= 0 || pixelHeight <= 0) {
        NSLog(@"[LCSidebar] skipping icon %@ at %.0fx%.0f px",
              path.lastPathComponent, pixelWidth, pixelHeight);
        return nil;
    }
    UIImage *thumbnail = [full imageByPreparingThumbnailOfSize:
        CGSizeMake(LCSidebarIconPointSize, LCSidebarIconPointSize)];
    if (!thumbnail) {
        NSLog(@"[LCSidebar] icon thumbnail failed: %@ (%.0fx%.0f px)",
              path.lastPathComponent, pixelWidth, pixelHeight);
        return nil;
    }
    NSLog(@"[LCSidebar] icon decoded: %@ %.0fx%.0f px -> %.0fx%.0f pt @%.0fx",
          path.lastPathComponent, pixelWidth, pixelHeight,
          thumbnail.size.width, thumbnail.size.height, thumbnail.scale);
    return thumbnail;
}

// One installed app from its bundle folder, or nil when the folder isn't
// a readable, visible app. Everything read here is untrusted (see
// LCSidebarPlistDictionary), so the caller isolates each entry: an
// exception or a memory spike from one bundle costs that entry only.
// Metadata only; the icon files are located, not decoded.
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
    // A name far longer than any row shows is cut here, once, rather than
    // handed whole to a label and an accessibility element in the guest.
    NSString *displayName = name ?: entry.stringByDeletingPathExtension;
    app.displayName = displayName.length > 64
        ? [displayName substringToIndex:64] : displayName;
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
    app.iconPaths = LCSidebarIconPaths(bundlePath, infoPlist, dark);
    return app;
}

// The apps in one Applications folder, by folder name. `dark` picks the
// icon appearance; it is read on the main thread before the load starts.
// Each entry is read in its own autorelease pool, so the plists of every
// app installed are never all alive at once inside the running guest;
// only the finished LCSidebarApp (metadata, no icon) is kept.
static void LCSidebarReadFolder(NSString *applicationsPath, NSString *label, BOOL dark,
                               NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath) {
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:applicationsPath error:nil];
    NSString *currentPath = NSBundle.mainBundle.bundlePath.lastPathComponent;
    NSLog(@"[LCSidebar] reading %@ applications folder: %lu entries",
          label, (unsigned long)entries.count);
    NSUInteger added = 0;
    NSUInteger index = 0;
    for (NSString *entry in entries) {
        index += 1;
        if (![entry isKindOfClass:NSString.class] ||
            ![entry.pathExtension isEqualToString:@"app"] || appsByPath[entry]) {
            continue;
        }
        NSLog(@"[LCSidebar] reading %@ entry %lu/%lu: %@",
              label, (unsigned long)index, (unsigned long)entries.count, entry);
        @autoreleasepool {
            @try {
                LCSidebarApp *app = LCSidebarReadApp(applicationsPath, entry, currentPath, dark);
                if (app) {
                    appsByPath[entry] = app;
                    added += 1;
                    NSLog(@"[LCSidebar] read %@: locked=%d current=%d iconCandidates=%lu",
                          entry, app.isLocked, app.isCurrentApp,
                          (unsigned long)app.iconPaths.count);
                } else {
                    NSLog(@"[LCSidebar] skipped unreadable or hidden app %@", entry);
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
    NSLog(@"[LCSidebar] reading installed apps (metadata only): private=%d shared=%d dark=%d",
          privatePath != nil, sharedPath != nil, dark);
    LCSidebarLogFootprint(@"list load start");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<LCSidebarApp *> *apps = @[];
        @try {
            NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath = [NSMutableDictionary dictionary];
            // Private apps first, so one wins over a shared app with the same
            // folder name, as a launch finds it.
            if (privatePath) {
                LCSidebarReadFolder(privatePath, @"private", dark, appsByPath);
            }
            if (sharedPath) {
                LCSidebarReadFolder(sharedPath, @"shared", dark, appsByPath);
            }
            NSLog(@"[LCSidebar] sorting %lu installed apps",
                  (unsigned long)appsByPath.count);
            apps = [appsByPath.allValues sortedArrayUsingComparator:
                ^NSComparisonResult(LCSidebarApp *a, LCSidebarApp *b) {
                NSDate *aDate = a.lastLaunched ?: NSDate.distantPast;
                NSDate *bDate = b.lastLaunched ?: NSDate.distantPast;
                NSComparisonResult byDate = [bDate compare:aDate];
                return byDate != NSOrderedSame ? byDate
                    : [a.displayName localizedStandardCompare:b.displayName];
            }];
        } @catch (NSException *exception) {
            NSLog(@"[LCSidebar] app list read failed: %@, showing empty strip",
                  exception.name);
            apps = @[];
        }
        NSLog(@"[LCSidebar] read %lu installed apps (metadata only)",
              (unsigned long)apps.count);
        LCSidebarLogFootprint(@"list load done");
        dispatch_async(dispatch_get_main_queue(), ^{
            NSLog(@"[LCSidebar] delivering app list on main queue: %lu apps",
                  (unsigned long)apps.count);
            completion(apps);
        });
    });
}

+ (LCSidebarIconLoad *)loadIconsForApps:(NSArray<LCSidebarApp *> *)apps
                               progress:(void (^)(NSUInteger index, UIImage * _Nullable icon))progress
                             completion:(void (^)(NSUInteger loaded, NSUInteger missing, BOOL cancelled))completion {
    LCSidebarIconLoad *load = [[LCSidebarIconLoad alloc] init];
    NSLog(@"[LCSidebar] icon load starting: %lu apps, one at a time",
          (unsigned long)apps.count);
    LCSidebarLogFootprint(@"icon load start");
    // One serial utility queue for every icon load, so two loads (a strip
    // closed and reopened) never decode in parallel inside the guest; the
    // cancelled one drains between icons.
    static dispatch_queue_t iconQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        iconQueue = dispatch_queue_create("nc.sidebar.icons",
                                          DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(iconQueue,
            dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    dispatch_async(iconQueue, ^{
        NSUInteger loaded = 0;
        NSUInteger missing = 0;
        NSUInteger index = 0;
        for (LCSidebarApp *app in apps) {
            if (load.isCancelled) {
                NSLog(@"[LCSidebar] icon load stopped at %lu/%lu",
                      (unsigned long)index, (unsigned long)apps.count);
                break;
            }
            NSLog(@"[LCSidebar] icon %lu/%lu decoding: %@ (%lu candidates)",
                  (unsigned long)(index + 1), (unsigned long)apps.count,
                  app.relativeBundlePath, (unsigned long)app.iconPaths.count);
            UIImage *icon = nil;
            @autoreleasepool {
                @try {
                    for (NSString *path in app.iconPaths) {
                        icon = LCSidebarIconAtPath(path);
                        if (icon) {
                            break;
                        }
                    }
                } @catch (NSException *exception) {
                    NSLog(@"[LCSidebar] icon decode failed for %@: %@",
                          app.relativeBundlePath, exception.name);
                    icon = nil;
                }
            }
            if (icon) {
                loaded += 1;
            } else {
                missing += 1;
                NSLog(@"[LCSidebar] icon %lu/%lu missing, letter tile stays: %@",
                      (unsigned long)(index + 1), (unsigned long)apps.count,
                      app.relativeBundlePath);
            }
            NSUInteger deliveredIndex = index;
            UIImage *deliveredIcon = icon;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (load.isCancelled) {
                    NSLog(@"[LCSidebar] icon %lu dropped, load cancelled",
                          (unsigned long)(deliveredIndex + 1));
                    return;
                }
                app.icon = deliveredIcon;
                NSLog(@"[LCSidebar] icon %lu delivered on main queue",
                      (unsigned long)(deliveredIndex + 1));
                if (progress) {
                    progress(deliveredIndex, deliveredIcon);
                }
            });
            index += 1;
        }
        BOOL cancelled = load.isCancelled;
        NSLog(@"[LCSidebar] icon load finished: loaded=%lu missing=%lu cancelled=%d",
              (unsigned long)loaded, (unsigned long)missing, cancelled);
        LCSidebarLogFootprint(@"icon load done");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(loaded, missing, cancelled);
            }
        });
    });
    return load;
}

@end
