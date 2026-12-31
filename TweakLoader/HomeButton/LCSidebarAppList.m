#import "LCSidebarAppList.h"
#import "../../LiveContainer/utils.h"
#import <ImageIO/ImageIO.h>
#import <mach/mach.h>
#import <objc/message.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

@interface LCSidebarApp ()
@property (nonatomic) NSString *relativeBundlePath;
@property (nonatomic) NSString *displayName;
@property (nonatomic, nullable) NSString *containerFolderName;
@property (nonatomic) BOOL isLocked;
@property (nonatomic) BOOL isCurrentApp;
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
        LCSidebarLogF(@"[LCSidebar] icon load cancel requested");
    }
    self.isCancelled = YES;
}
@end

@interface LCSidebarListLoad ()
@property (atomic) BOOL isCancelled;
@end

@implementation LCSidebarListLoad
- (void)cancel {
    if (!self.isCancelled) {
        LCSidebarLogF(@"[LCSidebar] app list read cancel requested");
    }
    self.isCancelled = YES;
}
@end

// The stage log (see LCSidebarAppList.h). The descriptor is kept open
// between lines, as LCNav.log's is, and reopened only if LC_HOME_PATH
// has moved or a write fails; every line is one O_APPEND write, which
// the kernel keeps across the process dying, so the line is readable
// after a crash without an fsync per line on the thread building the
// strip. A log that has grown past the cap is truncated in place when
// first opened in a process, never mid-open, so a crash's last lines
// are never the ones trimmed.
static const off_t LCSidebarLogMaxBytes = 4 << 20;

// The stage log answers to the same diagnostic switch as every
// other guest line (Settings > Advanced, LCSharedUtils looked up
// by name as TweakLoader links none of it): off, which is the
// default, no line is formatted, no footprint is taken and
// nothing is written -- the log used to write synchronously on
// the caller's thread for every app entry read, every row built
// and every icon decoded, inside a running guest, whether or
// not anyone had asked for diagnostics. On, the lines below are
// exactly as they stood, synchronous write and all, so a crash
// round still reads stage by stage.
static BOOL LCSidebarDiagnosticLogEnabled(void) {
    static Class sharedUtils;
    if (!sharedUtils) {
        sharedUtils = NSClassFromString(@"LCSharedUtils");
    }
    return [sharedUtils respondsToSelector:@selector(diagnosticLogEnabled)]
        && ((BOOL (*)(id, SEL))objc_msgSend)(sharedUtils,
                                             @selector(diagnosticLogEnabled));
}

static double LCSidebarFootprintMB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO,
                  (task_info_t)&info, &count) != KERN_SUCCESS) {
        return -1;
    }
    return (double)info.phys_footprint / (1024.0 * 1024.0);
}

void LCSidebarLogF(NSString *format, ...) {
    if (!LCSidebarDiagnosticLogEnabled()) {
        return;
    }
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tm;
    localtime_r(&tv.tv_sec, &tm);
    char stamp[32];
    strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &tm);
    double footprint = LCSidebarFootprintMB();
    NSString *full = [NSString stringWithFormat:
        @"%s.%03d pid=%d %@ fp=%@ %@\n", stamp, (int)(tv.tv_usec / 1000),
        (int)getpid(), NSThread.isMainThread ? @"main" : @"bg",
        footprint >= 0 ? [NSString stringWithFormat:@"%.1fMB", footprint] : @"?",
        message];
    NSData *data = [full dataUsingEncoding:NSUTF8StringEncoding];
    static int logFD = -1;
    static NSString *logFDHome = nil;
    @synchronized ([LCSidebarAppList class]) {
        const char *home = getenv("LC_HOME_PATH");
        NSString *homeKey = (home && home[0]) ? @(home) : @"";
        if (logFD >= 0 && ![logFDHome isEqualToString:homeKey]) {
            close(logFD);
            logFD = -1;
        }
        for (int attempt = 0; attempt < 2; attempt++) {
            if (logFD < 0) {
                NSString *base = homeKey.length > 0 ? homeKey : NSHomeDirectory();
                NSString *path = [[base stringByAppendingPathComponent:@"Documents"]
                    stringByAppendingPathComponent:@"LCSidebar.log"];
                logFD = open(path.fileSystemRepresentation,
                             O_WRONLY | O_APPEND | O_CREAT, 0644);
                if (logFD < 0) {
                    mkdir(path.stringByDeletingLastPathComponent.fileSystemRepresentation, 0755);
                    logFD = open(path.fileSystemRepresentation,
                                 O_WRONLY | O_APPEND | O_CREAT, 0644);
                }
                if (logFD < 0) {
                    return;
                }
                struct stat st;
                if (fstat(logFD, &st) == 0 && st.st_size > LCSidebarLogMaxBytes) {
                    ftruncate(logFD, 0);
                }
                logFDHome = homeKey;
                NSString *header = [NSString stringWithFormat:
                    @"%s.%03d pid=%d main fp=? [LCSidebar] stage log opened: %@\n",
                    stamp, (int)(tv.tv_usec / 1000), (int)getpid(), path];
                NSData *headerData = [header dataUsingEncoding:NSUTF8StringEncoding];
                write(logFD, headerData.bytes, headerData.length);
            }
            const uint8_t *bytes = data.bytes;
            NSUInteger remaining = data.length;
            BOOL written = YES;
            while (remaining > 0) {
                ssize_t count = write(logFD, bytes, remaining);
                if (count <= 0) {
                    written = NO;
                    break;
                }
                bytes += count;
                remaining -= (NSUInteger)count;
            }
            if (written) {
                return;
            }
            close(logFD);
            logFD = -1;
        }
    }
}

void LCSidebarLogFootprint(NSString *stage) {
    if (!LCSidebarDiagnosticLogEnabled()) {
        return;
    }
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO,
                                     (task_info_t)&info, &count);
    if (result == KERN_SUCCESS) {
        LCSidebarLogF(@"[LCSidebar] footprint at %@: %.1f MB", stage,
              (double)info.phys_footprint / (1024.0 * 1024.0));
    } else {
        LCSidebarLogF(@"[LCSidebar] footprint at %@: unavailable (%d)", stage, result);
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
// before any thumbnail is decoded.
static const CGFloat LCSidebarMaxIconPixels = 1024;
// The size the strip draws an icon at, in points. Thumbnails are decoded
// at the strip's display scale times this in pixels, so no full-size
// icon bitmap is ever retained and a 2x screen holds no 3x bitmaps.
static const CGFloat LCSidebarIconPointSize = 52;

static BOOL LCSidebarFileIsReadable(NSString *path, unsigned long long maxBytes) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    NSNumber *size = attributes[NSFileSize];
    // An unknown size is not a small size: a file whose attributes
    // cannot be read is refused whole, never read uncapped on the
    // strength of the missing number.
    return [size isKindOfClass:NSNumber.class] &&
        size.unsignedLongLongValue <= maxBytes;
}

static NSDictionary *LCSidebarPlistDictionary(NSString *path) {
    if (!LCSidebarFileIsReadable(path, LCSidebarMaxPlistBytes)) {
        LCSidebarLogF(@"[LCSidebar] skipping oversized plist %@", path.lastPathComponent);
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

// One icon file decoded at the size the strip draws it, as an ImageIO
// thumbnail straight from the file: the header's pixel size is read and
// checked before anything is decoded, and the thumbnail decode itself
// downsamples from the compressed data, so no full-size bitmap is ever
// materialized inside the running guest -- not on this queue, and not
// later on the main thread when the row first draws. (UIImage
// imageWithContentsOfFile: plus imageByPreparingThumbnailOfSize: left
// both of those to UIKit's lazy decode, whose timing and thread are not
// this code's to see, and the size cap could only be checked after the
// image object existed.) ImageIO is already loaded wherever UIKit is;
// the host reads its own drawn icons through it the same way
// (loadCGImageFromURL). Each step is logged before it runs, so a decode
// that kills the process leaves the file and the step as the log's last
// line. A file that can't be decoded gives nil and the row keeps the
// name's first letter.
static UIImage *LCSidebarIconAtPath(NSString *path, CGFloat displayScale) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    unsigned long long bytes = [attributes[NSFileSize] unsignedLongLongValue];
    LCSidebarLogF(@"[LCSidebar] icon file %@ (%llu bytes): reading header",
                  path.lastPathComponent, bytes);
    if (!LCSidebarFileIsReadable(path, LCSidebarMaxIconBytes)) {
        LCSidebarLogF(@"[LCSidebar] skipping oversized icon %@", path.lastPathComponent);
        return nil;
    }
    CGImageSourceRef source = CGImageSourceCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!source) {
        LCSidebarLogF(@"[LCSidebar] icon file unreadable: %@", path.lastPathComponent);
        return nil;
    }
    UIImage *thumbnail = nil;
    CFDictionaryRef properties = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    NSDictionary *header = (__bridge_transfer NSDictionary *)properties;
    CGFloat pixelWidth = [header[(__bridge NSString *)kCGImagePropertyPixelWidth] doubleValue];
    CGFloat pixelHeight = [header[(__bridge NSString *)kCGImagePropertyPixelHeight] doubleValue];
    LCSidebarLogF(@"[LCSidebar] icon header %@: %.0fx%.0f px, type %@",
                  path.lastPathComponent, pixelWidth, pixelHeight,
                  (__bridge NSString *)CGImageSourceGetType(source) ?: @"?");
    if (pixelWidth > LCSidebarMaxIconPixels || pixelHeight > LCSidebarMaxIconPixels ||
        pixelWidth <= 0 || pixelHeight <= 0) {
        LCSidebarLogF(@"[LCSidebar] skipping icon %@ at %.0fx%.0f px",
                      path.lastPathComponent, pixelWidth, pixelHeight);
        CFRelease(source);
        return nil;
    }
    CGFloat maxPixels = LCSidebarIconPointSize * displayScale;
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(maxPixels),
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
    };
    LCSidebarLogF(@"[LCSidebar] icon decoding thumbnail: %@ (max %.0f px)",
                  path.lastPathComponent, maxPixels);
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(
        source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) {
        LCSidebarLogF(@"[LCSidebar] icon thumbnail failed: %@ (%.0fx%.0f px)",
                      path.lastPathComponent, pixelWidth, pixelHeight);
        return nil;
    }
    CGFloat decodedWidth = CGImageGetWidth(image);
    CGFloat decodedHeight = CGImageGetHeight(image);
    CGFloat scale = MAX(1, MIN(displayScale,
                               MAX(decodedWidth, decodedHeight) / LCSidebarIconPointSize));
    thumbnail = [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(image);
    LCSidebarLogF(@"[LCSidebar] icon decoded: %@ %.0fx%.0f px -> %.0fx%.0f px @%.2fx",
                  path.lastPathComponent, pixelWidth, pixelHeight,
                  decodedWidth, decodedHeight, scale);
    return thumbnail;
}

// A display name cut to at most 64 UTF-16 units without splitting a
// composed character sequence: a plain substringToIndex: can leave a lone
// surrogate at the cut, and that string is then handed to a label, an
// accessibility element and the sort comparator inside the guest.
static NSString *LCSidebarTruncatedName(NSString *name) {
    if (name.length <= 64) {
        return name;
    }
    NSUInteger end = 0;
    while (end < name.length) {
        NSRange sequence = [name rangeOfComposedCharacterSequenceAtIndex:end];
        if (NSMaxRange(sequence) > 64) {
            break;
        }
        end = NSMaxRange(sequence);
    }
    return end > 0 ? [name substringToIndex:end] : @"?";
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
    app.displayName = LCSidebarTruncatedName(displayName);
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
                               NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath,
                               LCSidebarListLoad *load) {
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:applicationsPath error:nil];
    NSString *currentPath = NSBundle.mainBundle.bundlePath.lastPathComponent;
    LCSidebarLogF(@"[LCSidebar] reading %@ applications folder: %lu entries",
          label, (unsigned long)entries.count);
    NSUInteger added = 0;
    NSUInteger index = 0;
    for (NSString *entry in entries) {
        if (load.isCancelled) {
            LCSidebarLogF(@"[LCSidebar] %@ applications folder read stopped at %lu/%lu",
                  label, (unsigned long)index, (unsigned long)entries.count);
            return;
        }
        index += 1;
        if (![entry isKindOfClass:NSString.class] ||
            ![entry.pathExtension isEqualToString:@"app"] || appsByPath[entry]) {
            continue;
        }
        LCSidebarLogF(@"[LCSidebar] reading %@ entry %lu/%lu: %@",
              label, (unsigned long)index, (unsigned long)entries.count, entry);
        @autoreleasepool {
            @try {
                LCSidebarApp *app = LCSidebarReadApp(applicationsPath, entry, currentPath, dark);
                if (app) {
                    appsByPath[entry] = app;
                    added += 1;
                    LCSidebarLogF(@"[LCSidebar] read %@: locked=%d current=%d iconCandidates=%lu",
                          entry, app.isLocked, app.isCurrentApp,
                          (unsigned long)app.iconPaths.count);
                } else {
                    LCSidebarLogF(@"[LCSidebar] skipped unreadable or hidden app %@", entry);
                }
            } @catch (NSException *exception) {
                LCSidebarLogF(@"[LCSidebar] skipping %@ app %@: %@",
                      label, entry, exception.name);
            }
        }
    }
    LCSidebarLogF(@"[LCSidebar] %@ applications folder read: %lu apps added",
          label, (unsigned long)added);
}

@implementation LCSidebarAppList

+ (LCSidebarListLoad *)loadWithCompletion:(void (^)(NSArray<LCSidebarApp *> *apps))completion {
    LCSidebarListLoad *load = [[LCSidebarListLoad alloc] init];
    if (!completion) {
        return load;
    }
    // Everything that touches UIKit or the process's own state is read
    // here, on the caller's (main) thread; the background block only
    // reads folders and files from the paths it is handed.
    LCSidebarLogF(@"[LCSidebar] resolving app list paths on main thread");
    BOOL dark = UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    const char *home = getenv("LC_HOME_PATH");
    NSString *privatePath = (home && home[0])
        ? [NSString stringWithFormat:@"%s/Documents/Applications", home] : nil;
    NSString *appGroupPath = NSUserDefaults.lcAppGroupPath;
    NSString *sharedPath = appGroupPath.length > 0
        ? [appGroupPath stringByAppendingPathComponent:@"Ncontainer/Applications"] : nil;
    LCSidebarLogF(@"[LCSidebar] reading installed apps (metadata only): private=%d shared=%d dark=%d",
          privatePath != nil, sharedPath != nil, dark);
    LCSidebarLogFootprint(@"list load start");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        LCSidebarLogF(@"[LCSidebar] app list read starting on background queue");
        NSArray<LCSidebarApp *> *apps = @[];
        @try {
            NSMutableDictionary<NSString *, LCSidebarApp *> *appsByPath = [NSMutableDictionary dictionary];
            // Private apps first, so one wins over a shared app with the same
            // folder name, as a launch finds it.
            if (privatePath) {
                LCSidebarReadFolder(privatePath, @"private", dark, appsByPath, load);
            }
            if (sharedPath && !load.isCancelled) {
                LCSidebarReadFolder(sharedPath, @"shared", dark, appsByPath, load);
            }
            LCSidebarLogF(@"[LCSidebar] sorting %lu installed apps",
                  (unsigned long)appsByPath.count);
            apps = [appsByPath.allValues sortedArrayUsingComparator:
                ^NSComparisonResult(LCSidebarApp *a, LCSidebarApp *b) {
                NSDate *aDate = a.lastLaunched ?: NSDate.distantPast;
                NSDate *bDate = b.lastLaunched ?: NSDate.distantPast;
                NSComparisonResult byDate = [bDate compare:aDate];
                return byDate != NSOrderedSame ? byDate
                    : [a.displayName localizedStandardCompare:b.displayName];
            }];
            LCSidebarLogF(@"[LCSidebar] sorted %lu installed apps",
                          (unsigned long)apps.count);
        } @catch (NSException *exception) {
            LCSidebarLogF(@"[LCSidebar] app list read failed: %@, showing empty strip",
                  exception.name);
            apps = @[];
        }
        if (load.isCancelled) {
            LCSidebarLogF(@"[LCSidebar] app list read cancelled, nothing delivered");
            return;
        }
        LCSidebarLogF(@"[LCSidebar] read %lu installed apps (metadata only)",
              (unsigned long)apps.count);
        LCSidebarLogFootprint(@"list load done");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (load.isCancelled) {
                LCSidebarLogF(@"[LCSidebar] app list delivery dropped, read cancelled");
                return;
            }
            LCSidebarLogF(@"[LCSidebar] delivering app list on main queue: %lu apps",
                  (unsigned long)apps.count);
            completion(apps);
        });
    });
    return load;
}

+ (LCSidebarIconLoad *)loadIconsForApps:(NSArray<LCSidebarApp *> *)apps
                           displayScale:(CGFloat)displayScale
                               progress:(void (^)(NSUInteger index, UIImage * _Nullable icon))progress
                             completion:(void (^)(NSUInteger loaded, NSUInteger missing, BOOL cancelled))completion {
    LCSidebarIconLoad *load = [[LCSidebarIconLoad alloc] init];
    // The strip's own scale, bounded to the scales a screen reports;
    // anything else (no window yet) decodes at 2x rather than 3x.
    CGFloat scale = displayScale >= 1 && displayScale <= 3 ? displayScale : 2;
    LCSidebarLogF(@"[LCSidebar] icon load starting: %lu apps, one at a time, %.0fx",
          (unsigned long)apps.count, scale);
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
                LCSidebarLogF(@"[LCSidebar] icon load stopped at %lu/%lu",
                      (unsigned long)index, (unsigned long)apps.count);
                break;
            }
            LCSidebarLogF(@"[LCSidebar] icon %lu/%lu decoding: %@ (%lu candidates)",
                  (unsigned long)(index + 1), (unsigned long)apps.count,
                  app.relativeBundlePath, (unsigned long)app.iconPaths.count);
            UIImage *icon = nil;
            @autoreleasepool {
                @try {
                    for (NSString *path in app.iconPaths) {
                        icon = LCSidebarIconAtPath(path, scale);
                        if (icon) {
                            break;
                        }
                    }
                } @catch (NSException *exception) {
                    LCSidebarLogF(@"[LCSidebar] icon decode failed for %@: %@",
                          app.relativeBundlePath, exception.name);
                    icon = nil;
                }
            }
            if (icon) {
                loaded += 1;
            } else {
                missing += 1;
                LCSidebarLogF(@"[LCSidebar] icon %lu/%lu missing, letter tile stays: %@",
                      (unsigned long)(index + 1), (unsigned long)apps.count,
                      app.relativeBundlePath);
            }
            NSUInteger deliveredIndex = index;
            UIImage *deliveredIcon = icon;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (load.isCancelled) {
                    LCSidebarLogF(@"[LCSidebar] icon %lu dropped, load cancelled",
                          (unsigned long)(deliveredIndex + 1));
                    return;
                }
                LCSidebarLogF(@"[LCSidebar] icon %lu delivered on main queue",
                      (unsigned long)(deliveredIndex + 1));
                if (progress) {
                    progress(deliveredIndex, deliveredIcon);
                }
            });
            index += 1;
        }
        BOOL cancelled = load.isCancelled;
        LCSidebarLogF(@"[LCSidebar] icon load finished: loaded=%lu missing=%lu cancelled=%d",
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
