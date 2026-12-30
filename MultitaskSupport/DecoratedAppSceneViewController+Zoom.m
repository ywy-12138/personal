#import "DecoratedAppSceneViewController+Internal.h"
#import <ImageIO/ImageIO.h>
#import <sys/stat.h>

/// The one timed backstop a zoom presentation keeps: seconds
/// after any real entrance, a presentation still standing
/// means a report went missing whole (the cover's own
/// signals -- appearance and coordinator completion -- are
/// the finish's ordinary doors, with a live swap's half-second
/// insurance in front of this).
static const NSTimeInterval LCZoomPresentationWatchdogDelay = 3.0;

#pragma mark - Switcher still store (the disk tier under the clone)

// The clone a card reads stands in memory alone: the first card
// to ask takes it, a memory warning sheds it, and either way the
// next card is the app's icon on dark ground. This store is the
// tier under that -- the same @2x clone, kept as one JPEG at the
// container folder's root (`LCSwitcherStill.jpg`, beside
// LCContainerInfo.plist, outside the guest's Documents), so it
// is found by container uuid alone, stands after the memory
// tier is shed or consumed, and dies with the container when
// the container goes. The zoom entrance picture and the genie
// picture are never written here: full resolution and window
// chrome are theirs, and the card shows neither.
//
// Everything runs on one serial background queue, in call
// order -- persist, load, delete, sweep -- so no operation can
// overtake one called before it, and nothing encodes, reads or
// deletes on a finger's breath. A persist only queues its
// image; a newer persist for the same uuid supersedes a queued
// one whole (only the latest ever encodes), and a delete or a
// sweep invalidates a queued persist on the spot, by generation,
// so a write already on its way cannot resurrect a file behind
// the hand that took it away. The pending table and the
// generations are touched only under the class lock, briefly,
// on whichever thread calls; the queue blocks take their image
// out from under the same lock and work lock-free after that.

static NSString * const LCSwitcherStillFileName = @"LCSwitcherStill.jpg";
static const void *LCPictureWipeBlockedKey = &LCPictureWipeBlockedKey;

/// One sampled read of a picture's own bitmap, the statistics
/// behind both questions asked of any frame in this file:
/// uniform black (the decoder's empty stretch) and real
/// picture (pictured content with variation, not transparent,
/// not flat black, not flat white). The gate that judges the
/// live scene and the checks that judge a bitmap about to be
/// stored, handed to a card or read back from disk are the
/// same sample of the same shape, because the bug they guard
/// was precisely the two coming apart: the gate pictured one
/// frame and passed it, and a different frame -- black, or
/// the guest's resign mask -- was stored on that pass and
/// then stood in every tier, blocking the icon and the disk
/// still behind it. `sampled` NO is no verdict at all (no
/// bitmap, or one that would not draw): not real, and not
/// proven black either.
typedef struct {
    BOOL sampled;
    BOOL hasRealPicture;
    BOOL uniformBlack;
    NSUInteger alphaMean;
    NSUInteger pictured;
    NSUInteger nearBlack;
    NSUInteger nearWhite;
    NSUInteger mean;
    NSUInteger brightest;
} LCPictureSample;

/// Samples the middle of `image` on a coarse 16x16 grid: a
/// tenth in from every edge, so a bright status bar over a
/// black decoder cannot answer for the picture, and letterbox
/// bars cannot either. Coarse because the question is only
/// "is there any picture at all": a guest UI standing round a
/// black video layer answers real, and rightly. No logging
/// here -- the cover's hide gate samples every few frames,
/// and only the capture/store points log, with the statistics
/// this returns.
static LCPictureSample lc_sampleCGImage(CGImageRef image) {
    LCPictureSample sample = {0};
    if (!image) return sample;
    CGFloat width = CGImageGetWidth(image);
    CGFloat height = CGImageGetHeight(image);
    if (width < 1 || height < 1) return sample;
    const size_t grid = 16;
    uint8_t pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = space
        ? CGBitmapContextCreate(pixels, grid, grid, 8, grid * 4, space,
                                kCGImageAlphaPremultipliedLast)
        : NULL;
    if (space) CGColorSpaceRelease(space);
    if (!context) return sample;
    CGRect crop = CGRectMake(width * 0.1, height * 0.1,
                             width * 0.8, height * 0.8);
    CGImageRef middle = CGImageCreateWithImageInRect(image, crop);
    if (middle) {
        CGContextDrawImage(context, CGRectMake(0, 0, grid, grid), middle);
        CGImageRelease(middle);
    }
    CGContextRelease(context);
    if (!middle) return sample;
    NSUInteger brightest = 0;
    NSUInteger total = 0;
    NSUInteger alphaTotal = 0;
    NSUInteger pictured = 0;
    NSUInteger nearBlack = 0;
    NSUInteger nearWhite = 0;
    for (size_t i = 0; i < grid * grid; i++) {
        NSUInteger alpha = pixels[i * 4 + 3];
        NSUInteger luminance = (pixels[i * 4] * 54 + pixels[i * 4 + 1] * 182
                                + pixels[i * 4 + 2] * 19) >> 8;
        total += luminance;
        alphaTotal += alpha;
        if (luminance > brightest) brightest = luminance;
        if (alpha >= 32) {
            // Unpremultiply for the near-black/near-white
            // read: a half-transparent white frame is still
            // a white frame, not a grey picture.
            NSUInteger plain = MIN((NSUInteger)255, luminance * 255 / alpha);
            pictured++;
            if (plain <= 24) nearBlack++;
            if (plain >= 231) nearWhite++;
        }
    }
    sample.sampled = YES;
    sample.alphaMean = alphaTotal / (grid * grid);
    sample.pictured = pictured;
    sample.nearBlack = nearBlack;
    sample.nearWhite = nearWhite;
    sample.mean = total / (grid * grid);
    sample.brightest = brightest;
    // Black across the grid, not merely dark: mean and peak
    // both at the floor a decoder's empty frame stands at.
    sample.uniformBlack = sample.mean <= 6 && brightest <= 24;
    // A real picture: something pictured at all, with at
    // least a few sampled points standing clear of each flat
    // extreme. A transparent frame, the decoder's uniform
    // black and the empty uniform white a guest stands on
    // before its first frame are all "not yet" -- one has no
    // pictured points, the others none clear of their own
    // extreme. A mostly-white UI with a line of text, or a
    // mostly-black one with a logo, answers real on the
    // points that variation actually covers, where a
    // near-unanimity rule read it as still flat. (That logo
    // case is also why sampling alone cannot keep a resign
    // mask out of the clone: the held check at the capture
    // doors is the other half of that guard.)
    sample.hasRealPicture = sample.alphaMean > 8
        && pictured - nearBlack >= 3
        && pictured - nearWhite >= 3;
    return sample;
}

/// The same sample of an image's own bitmap. An image with no
/// CGImage behind it (a CIImage-backed one, say) is
/// unverifiable and answers unsampled, never real: a picture
/// that cannot be read cannot be trusted into a tier.
static LCPictureSample lc_sampleUIImage(UIImage *image) {
    return lc_sampleCGImage(image.CGImage);
}

/// The statistics as one log field, no spaces, so a capture
/// line's gate and stored samples read side by side.
static NSString *lc_pictureSampleDescription(LCPictureSample sample) {
    if (!sample.sampled) return @"(none)";
    return [NSString stringWithFormat:
        @"(mean:%lu,brightest:%lu,nearBlack:%lu,nearWhite:%lu,pictured:%lu,alphaMean:%lu)",
        (unsigned long)sample.mean, (unsigned long)sample.brightest,
        (unsigned long)sample.nearBlack, (unsigned long)sample.nearWhite,
        (unsigned long)sample.pictured, (unsigned long)sample.alphaMean];
}

/// When each memory tier's picture was captured, wall-clock
/// seconds since 1970 on the window, so either compares
/// directly with the disk still's modification time:
/// freshness between the tiers is a time comparison, not a
/// tier order, so a stale file never displaces a fresh
/// capture and a masked recapture always displaces the
/// clear frame it answers. The clone
/// and the zoom picture keep separate stamps: they are taken
/// at different doors, and either may be the fresher.
static const void *LCCloneCaptureTimeKey = &LCCloneCaptureTimeKey;
static const void *LCLastZoomCaptureTimeKey = &LCLastZoomCaptureTimeKey;
/// The guest background signal's standing wire state on the
/// window, hoisted out of `lc_signalGuestBackgroundState:`
/// so the capture doors can read whether the guest already
/// stands held before they picture it.
static const void *LCGuestBackgroundSignalKey =
    &LCGuestBackgroundSignalKey;

static NSTimeInterval lc_cloneCaptureTime(
        DecoratedAppSceneViewController *window) {
    return [objc_getAssociatedObject(window, LCCloneCaptureTimeKey)
        doubleValue];
}

static NSTimeInterval lc_lastZoomCaptureTime(
        DecoratedAppSceneViewController *window) {
    return [objc_getAssociatedObject(window, LCLastZoomCaptureTimeKey)
        doubleValue];
}

static void lc_setCloneCaptureTime(DecoratedAppSceneViewController *window,
                                   NSTimeInterval time) {
    objc_setAssociatedObject(window, LCCloneCaptureTimeKey,
        time > 0 ? @(time) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void lc_setLastZoomCaptureTime(
        DecoratedAppSceneViewController *window, NSTimeInterval time) {
    objc_setAssociatedObject(window, LCLastZoomCaptureTimeKey,
        time > 0 ? @(time) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// Queued persists, uuid -> [image, sequence, generation]:
/// the sequence says which persist is the latest for its
/// uuid (an earlier block that finds a later sequence
/// standing knows it was coalesced away), and the generation
/// says whether a delete or sweep has since invalidated it.
/// The host is the still's only writer, so queue order and
/// sequence are the whole arbitration: the latest capture
/// asked for is the one that lands.
static NSMutableDictionary<NSString *, NSArray *> *LCSwitcherStillPending;
/// Per-uuid invalidation count, bumped by every delete and by a
/// sweep that does not keep the uuid. A persist encodes and
/// writes only while the generation it queued under still
/// stands, checked again at the write itself, so even a delete
/// that lands mid-encode leaves no file behind it -- and the
/// delete's own block, queued after the persist's on the serial
/// queue, takes away anything that did land.
static NSMutableDictionary<NSString *, NSNumber *> *LCSwitcherStillGenerations;
/// Loads standing per uuid, so generation pruning cannot
/// reset a uuid to 0 under a load that queued before a
/// delete and let that load answer after the wipe.
static NSMutableDictionary<NSString *, NSNumber *> *LCSwitcherStillLoads;
static NSUInteger LCSwitcherStillNextSequence;
/// A sweep queued but not yet run, and the union of the
/// keep sets asked for since: sweeps coalesce whole --
/// one directory walk answers every ask that landed
/// while it queued, and the union is the safe merge
/// (a container any ask kept is kept).
static NSMutableSet<NSString *> *LCSwitcherStillSweepKeep;
static BOOL LCSwitcherStillSweepQueued;

static dispatch_queue_t LCSwitcherStillQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.kdt.ncontainer.switcher-still",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                    QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

/// The uuid is a container folder name and nothing else: empty,
/// a path, or a step up the tree names no container, and is
/// refused before it can be joined onto a root.
static BOOL LCSwitcherStillUUIDIsFolderName(NSString *uuid) {
    return uuid.length > 0
        && ![uuid isEqualToString:@"."]
        && ![uuid containsString:@"/"]
        && ![uuid containsString:@".."];
}

/// Where container folders stand, in the order they are probed:
/// the app group's shared containers, the app group's legacy
/// container root, then Documents' private ones -- the same
/// roots, in the same order, the card side already probes to
/// find a container by uuid alone. A uuid says nothing about
/// which root holds it, so existence is the answer.
static NSArray<NSString *> *LCSwitcherStillContainerRoots(void) {
    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    NSString *appGroup = [LCSharedUtils appGroupPath].path;
    if (appGroup.length) {
        [roots addObject:[appGroup stringByAppendingPathComponent:@"Ncontainer/Data/Application"]];
        [roots addObject:[appGroup stringByAppendingPathComponent:@"Containers"]];
    }
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                               NSUserDomainMask, YES).firstObject;
    if (documents.length) {
        [roots addObject:[documents stringByAppendingPathComponent:@"Data/Application"]];
    }
    return roots;
}

/// A real directory where it stands, never a symlink to
/// one: `lstat`, so a link is read as itself. This -- a
/// folder named for the container under a root only the
/// host writes containers into -- is the folder's identity
/// for the still. `LCContainerInfo.plist` is not: containers
/// imported, migrated or made before that file was written
/// have none, so requiring it here
/// refused the read of a file that was sitting whole on
/// disk -- the black card with every capture succeeding.
static BOOL LCSwitcherStillFolderIsRealDirectory(NSString *folder) {
    if (!folder.length) return NO;
    struct stat folderStat;
    return lstat(folder.fileSystemRepresentation, &folderStat) == 0
        && S_ISDIR(folderStat.st_mode);
}

/// The app identifier a folder's `LCContainerInfo.plist`
/// names, or nil where none stands. A preference signal
/// only, for telling duplicate folders apart below: never
/// a gate. Its appIdentifier is the guest's original bundle
/// id, which need not equal the running bundle's identifier
/// (a guest told to use the host's bundle id has its
/// Info.plist rewritten), so a mismatch proves nothing
/// about whose folder this is.
static NSString *LCSwitcherStillFolderAppIdentifier(NSString *folder) {
    if (!LCSwitcherStillFolderIsRealDirectory(folder)) return nil;
    NSString *infoPath =
        [folder stringByAppendingPathComponent:@"LCContainerInfo.plist"];
    struct stat infoStat;
    if (lstat(infoPath.fileSystemRepresentation, &infoStat) != 0
        || !S_ISREG(infoStat.st_mode)) {
        return nil;
    }
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    id appIdentifier = info[@"appIdentifier"];
    return [appIdentifier isKindOfClass:NSString.class]
            && [appIdentifier length] > 0
        ? appIdentifier : nil;
}

static BOOL LCSwitcherStillStatIsPlausible(NSString *path,
                                           NSTimeInterval *mtimeOut);

/// Which of several same-named folders is this container's:
/// the one whose plist names the expected app, else the one
/// holding the newest plausible still -- the folder the
/// host last pictured into, where a stale duplicate left by
/// a move between roots holds an older file or none -- else
/// the first in probe order. Duplicates used to answer nil
/// whole, which lost the still to a folder nobody reads.
static NSString *LCSwitcherStillChooseFolder(
        NSArray<NSString *> *candidates,
        NSString *expectedAppIdentifier) {
    if (candidates.count <= 1) return candidates.firstObject;
    if (expectedAppIdentifier.length) {
        for (NSString *folder in candidates) {
            if ([LCSwitcherStillFolderAppIdentifier(folder)
                    isEqualToString:expectedAppIdentifier]) {
                return folder;
            }
        }
    }
    NSString *newest = nil;
    NSTimeInterval newestMtime = 0;
    for (NSString *folder in candidates) {
        NSTimeInterval mtime = 0;
        NSString *path = [folder
            stringByAppendingPathComponent:LCSwitcherStillFileName];
        if (LCSwitcherStillStatIsPlausible(path, &mtime)
            && mtime > newestMtime) {
            newest = folder;
            newestMtime = mtime;
        }
    }
    return newest ?: candidates.firstObject;
}

/// Every probed folder standing for `uuid`, in probe order.
static NSArray<NSString *> *LCSwitcherStillCandidateFolders(NSString *uuid) {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    for (NSString *root in LCSwitcherStillContainerRoots()) {
        NSString *folder = [root stringByAppendingPathComponent:uuid];
        if (LCSwitcherStillFolderIsRealDirectory(folder)) {
            [candidates addObject:folder];
        }
    }
    return candidates;
}

/// A folder the caller named as this container's own,
/// verified where it stands: last component the uuid and a
/// real directory. The plist beside it is read for the log
/// alone -- a caller that knows its window's folder is not
/// overruled by a missing plist or an original-bundle-id
/// mismatch (see LCSwitcherStillFolderAppIdentifier).
static NSString *LCSwitcherStillVerifiedFolder(NSString *uuid,
                                               NSString *folder,
                                               NSString *expectedAppIdentifier) {
    if (!folder.length) return nil;
    if (![folder.lastPathComponent isEqualToString:uuid]
        || !LCSwitcherStillFolderIsRealDirectory(folder)) {
        LCNavLogF(@"[LCNav] switcher still folder refused uuid=%@ namedLast=%@ reason=%@",
                  uuid, folder.lastPathComponent ?: @"(none)",
                  ![folder.lastPathComponent isEqualToString:uuid]
                      ? @"name-not-uuid" : @"not-a-directory");
        return nil;
    }
    NSString *appIdentifier = LCSwitcherStillFolderAppIdentifier(folder);
    if (!appIdentifier
        || (expectedAppIdentifier.length
            && ![appIdentifier isEqualToString:expectedAppIdentifier])) {
        LCNavLogF(@"[LCNav] switcher still folder accepted uuid=%@ plistApp=%@ expectedApp=%@",
                  uuid, appIdentifier ?: @"(none)",
                  expectedAppIdentifier ?: @"(none)");
    }
    return folder;
}

/// The folder to read or write, by what the caller knows
/// (see LCSwitcherStillContainerState): a known owning
/// folder verified where it stands; external-unknown and
/// not-found answer nil with no probed fallback, so a
/// bookmark container's still is never kept in, or read
/// from, a same-named folder under a probed root. The
/// legacy uuid-only doors probe the roots and choose among
/// the folders standing there (LCSwitcherStillChooseFolder).
static NSString *LCSwitcherStillFolderFor(NSString *uuid,
                                         NSString *namedFolder,
                                         LCSwitcherStillContainerState state,
                                         NSString *expectedAppIdentifier) {
    switch (state) {
        case LCSwitcherStillContainerStateKnown:
            return LCSwitcherStillVerifiedFolder(uuid, namedFolder,
                                                 expectedAppIdentifier);
        case LCSwitcherStillContainerStateExternalUnknown:
        case LCSwitcherStillContainerStateNotFound:
            LCNavLogF(@"[LCNav] switcher still folder none uuid=%@ state=%ld reason=external-or-not-found",
                      uuid, (long)state);
            return nil;
        case LCSwitcherStillContainerStateLegacyProbe:
            break;
    }
    if (namedFolder.length) {
        return LCSwitcherStillVerifiedFolder(uuid, namedFolder,
                                             expectedAppIdentifier);
    }
    NSArray<NSString *> *candidates =
        LCSwitcherStillCandidateFolders(uuid);
    NSString *chosen = LCSwitcherStillChooseFolder(candidates,
                                                   expectedAppIdentifier);
    if (!chosen) {
        LCNavLogF(@"[LCNav] switcher still folder none uuid=%@ state=legacy-probe candidates=0 roots=%lu",
                  uuid,
                  (unsigned long)LCSwitcherStillContainerRoots().count);
        return nil;
    }
    if (candidates.count > 1
        || !LCSwitcherStillFolderAppIdentifier(chosen)) {
        LCNavLogF(@"[LCNav] switcher still folder chosen uuid=%@ candidates=%lu chosenIndex=%lu plistApp=%@",
                  uuid, (unsigned long)candidates.count,
                  (unsigned long)[candidates indexOfObject:chosen],
                  LCSwitcherStillFolderAppIdentifier(chosen) ?: @"(none)");
    }
    return chosen;
}

/// Readback validation, in order, before any decode: the
/// file stands in a guest-visible folder, so it is trusted exactly as
/// far as it proves itself. First the stat alone -- a
/// regular file, not a symlink, no larger than a @2x
/// screen JPEG can honestly be -- and only a file that
/// passes is read at all, ordinarily and bounded, never
/// mapped; then the header's dimensions, inside a
/// screen's bounds at that scale.
static const unsigned long long LCSwitcherStillMaxBytes = 8 * 1024 * 1024;

static BOOL LCSwitcherStillStatIsPlausible(NSString *path,
                                           NSTimeInterval *mtimeOut) {
    if (mtimeOut) *mtimeOut = 0;
    struct stat fileStat;
    if (lstat(path.fileSystemRepresentation, &fileStat) != 0
        || !S_ISREG(fileStat.st_mode)
        || fileStat.st_size <= 0
        || (unsigned long long)fileStat.st_size
            > LCSwitcherStillMaxBytes) {
        return NO;
    }
    if (mtimeOut) {
        *mtimeOut = (NSTimeInterval)fileStat.st_mtimespec.tv_sec
            + (NSTimeInterval)fileStat.st_mtimespec.tv_nsec / 1e9;
    }
    return YES;
}

static BOOL LCSwitcherStillDimensionsArePlausible(NSData *data) {
    static const NSUInteger kMaxDimension = 4096;
    static const NSUInteger kMaxPixels = 16 * 1024 * 1024;
    if (!data.length || data.length > LCSwitcherStillMaxBytes) return NO;
    CGImageSourceRef source = CGImageSourceCreateWithData(
        (__bridge CFDataRef)data, NULL);
    if (!source) return NO;
    NSDictionary *properties = (__bridge_transfer NSDictionary *)
        CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    id widthValue = properties[(NSString *)kCGImagePropertyPixelWidth];
    id heightValue = properties[(NSString *)kCGImagePropertyPixelHeight];
    if (![widthValue isKindOfClass:NSNumber.class]
        || ![heightValue isKindOfClass:NSNumber.class]) {
        return NO;
    }
    NSUInteger width = [widthValue unsignedIntegerValue];
    NSUInteger height = [heightValue unsignedIntegerValue];
    return width >= 8 && height >= 8
        && width <= kMaxDimension && height <= kMaxDimension
        && width <= kMaxPixels / height;
}

/// The standing generation for `uuid`; the class lock is held.
static NSUInteger LCSwitcherStillGenerationLocked(NSString *uuid) {
    return LCSwitcherStillGenerations[uuid].unsignedIntegerValue;
}

/// Invalidates whatever persist is queued for `uuid`, and any
/// encode already running for it; the class lock is held.
static void LCSwitcherStillInvalidateLocked(NSString *uuid) {
    LCSwitcherStillGenerations[uuid] =
        @(LCSwitcherStillGenerationLocked(uuid) + 1);
    [LCSwitcherStillPending removeObjectForKey:uuid];
    // The generation table is an invalidation witness,
    // not a registry: past a bound, entries with nothing
    // pending are dropped whole. A persist queued under
    // a dropped entry is impossible -- pending is what
    // keeps its entry -- and a later persist for that
    // uuid starts again from the standing generation 0,
    // with no older block left to confuse it.
    if (LCSwitcherStillGenerations.count > 256) {
        NSMutableArray<NSString *> *stale = [NSMutableArray array];
        for (NSString *key in LCSwitcherStillGenerations) {
            if (!LCSwitcherStillPending[key]
                && !LCSwitcherStillLoads[key]) [stale addObject:key];
        }
        [LCSwitcherStillGenerations removeObjectsForKeys:stale];
    }
}

/// The image as JPEG can hold it. The scene is opaque and
/// full-bleed, so alpha in the clone is only the downscaler's
/// non-opaque redraw showing through where the guest drew
/// nothing; it is composited over black -- the card's dark
/// ground is what would stand there -- rather than left for
/// the encoder to decide. An image with no alpha, which is
/// the ordinary clone, stands exactly as captured.
static UIImage *LCSwitcherStillFlattenedImage(UIImage *image) {
    CGImageRef cgImage = image.CGImage;
    if (cgImage) {
        CGImageAlphaInfo alpha = CGImageGetAlphaInfo(cgImage);
        if (alpha == kCGImageAlphaNone
            || alpha == kCGImageAlphaNoneSkipFirst
            || alpha == kCGImageAlphaNoneSkipLast) {
            return image;
        }
    }
    CGSize size = image.size;
    if (size.width < 1 || size.height < 1) return image;
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = image.scale > 0 ? image.scale : 1;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *flattened = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.blackColor setFill];
        UIRectFill(CGRectMake(0, 0, size.width, size.height));
        [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
    return flattened ?: image;
}

@implementation LCSwitcherStillStore

+ (void)initialize {
    if (self == LCSwitcherStillStore.class) {
        LCSwitcherStillPending = [NSMutableDictionary dictionary];
        LCSwitcherStillGenerations = [NSMutableDictionary dictionary];
        LCSwitcherStillLoads = [NSMutableDictionary dictionary];
    }
}

+ (void)lc_persistStillImage:(UIImage *)image forDataUUID:(NSString *)dataUUID {
    [self lc_persistStillImage:image forDataUUID:dataUUID containerFolderPath:nil];
}

+ (void)lc_persistStillImage:(UIImage *)image
                 forDataUUID:(NSString *)dataUUID
         containerFolderPath:(NSString *)containerFolderPath {
    [self lc_persistStillImage:image
                   forDataUUID:dataUUID
           containerFolderPath:containerFolderPath
                containerState:LCSwitcherStillContainerStateLegacyProbe
         expectedAppIdentifier:nil];
}

+ (void)lc_persistStillImage:(UIImage *)image
                 forDataUUID:(NSString *)dataUUID
         containerFolderPath:(NSString *)containerFolderPath
              containerState:(LCSwitcherStillContainerState)containerState
       expectedAppIdentifier:(NSString *)expectedAppIdentifier {
    if (!LCSwitcherStillUUIDIsFolderName(dataUUID)
        || image.size.width < 1 || image.size.height < 1) {
        LCNavLogF(@"[LCNav] switcher still persist refused uuid=%@ image=%@",
                  dataUUID, image ? @"unusable" : @"none");
        return;
    }
    NSString *uuid = [dataUUID copy];
    NSString *namedFolder = [containerFolderPath copy];
    NSString *expected = [expectedAppIdentifier copy];
    NSUInteger sequence = 0;
    NSUInteger generation = 0;
    @synchronized (self) {
        sequence = ++LCSwitcherStillNextSequence;
        generation = LCSwitcherStillGenerationLocked(uuid);
        // The latest image stands in the table; any block queued
        // for an earlier one finds its sequence superseded and
        // encodes nothing.
        LCSwitcherStillPending[uuid] =
            @[image, @(sequence), @(generation)];
    }
    dispatch_async(LCSwitcherStillQueue(), ^{
        UIImage *standing = nil;
        @synchronized (self) {
            NSArray *pending = LCSwitcherStillPending[uuid];
            if (pending
                && [pending[1] unsignedIntegerValue] == sequence
                && [pending[2] unsignedIntegerValue] == generation
                && LCSwitcherStillGenerationLocked(uuid) == generation) {
                standing = pending[0];
                [LCSwitcherStillPending removeObjectForKey:uuid];
            }
        }
        if (!standing) {
            // Coalesced into a newer persist, or invalidated by
            // a delete/sweep behind it: that newer word owns
            // what stands on disk, and this one writes nothing.
            LCNavLogF(@"[LCNav] switcher still persist superseded uuid=%@", uuid);
            return;
        }
        // The bitmap itself is judged before it may stand on
        // disk, here on the queue where the encode already
        // pays: a transparent or black frame flattened over
        // black becomes a perfectly legal black JPEG, which
        // then reads back as a still and blocks the icon and
        // every tier behind it. The clone door verifies before
        // queueing; this is the same read for every other door.
        LCPictureSample sample = lc_sampleUIImage(standing);
        if (!sample.hasRealPicture) {
            LCNavLogF(@"[LCNav] switcher still persist refused uuid=%@ reason=not-real stats=%@",
                      uuid, lc_pictureSampleDescription(sample));
            return;
        }
        NSString *folder = LCSwitcherStillFolderFor(uuid, namedFolder,
                                                    containerState, expected);
        if (!folder) {
            LCNavLogF(@"[LCNav] switcher still persist skipped uuid=%@ reason=no-owning-container",
                      uuid);
            return;
        }
        NSString *path = [folder stringByAppendingPathComponent:LCSwitcherStillFileName];
        NSData *jpeg = UIImageJPEGRepresentation(
            LCSwitcherStillFlattenedImage(standing), 0.85);
        if (!jpeg.length) {
            LCNavLogF(@"[LCNav] switcher still persist failed uuid=%@ reason=encode",
                      uuid);
            return;
        }
        // Asked again at the write: a delete that landed while
        // this encoded invalidated the generation, and the file
        // must not come back behind it.
        @synchronized (self) {
            if (LCSwitcherStillGenerationLocked(uuid) != generation) {
                LCNavLogF(@"[LCNav] switcher still persist invalidated uuid=%@",
                          uuid);
                return;
            }
        }
        NSURL *fileURL = [NSURL fileURLWithPath:path];
        NSError *error = nil;
        // Atomic, so a card never reads half a still, and under
        // complete file protection: it is the guest's screen at
        // rest, in a folder the guest itself can see.
        if (![jpeg writeToURL:fileURL
                      options:NSDataWritingAtomic | NSDataWritingFileProtectionComplete
                        error:&error]) {
            LCNavLogF(@"[LCNav] switcher still persist failed uuid=%@ error=%@",
                      uuid, error);
            return;
        }
        // The atomic write lands a new file every time, so the
        // standing file is told both things afresh: its
        // protection class, reasserted on the file that stands
        // rather than the temp it arrived through, and that it
        // stays out of backups -- a cache the next capture
        // remakes has no business being restored.
        NSError *attributeError = nil;
        if (![NSFileManager.defaultManager
                setAttributes:@{NSFileProtectionKey: NSFileProtectionComplete}
                 ofItemAtPath:path error:&attributeError]) {
            LCNavLogF(@"[LCNav] switcher still persist protection failed uuid=%@ error=%@",
                      uuid, attributeError);
        }
        NSError *backupError = nil;
        if (![fileURL setResourceValue:@YES
                                 forKey:NSURLIsExcludedFromBackupKey
                                  error:&backupError]) {
            LCNavLogF(@"[LCNav] switcher still persist backup-exclusion failed uuid=%@ error=%@",
                      uuid, backupError);
        }
        LCNavLogF(@"[LCNav] switcher still persisted uuid=%@ bytes=%lu stats=%@",
                  uuid, (unsigned long)jpeg.length,
                  lc_pictureSampleDescription(sample));
    });
}

+ (void)lc_loadStillImageForDataUUID:(NSString *)dataUUID
                         completion:(void (^)(UIImage * _Nullable))completion {
    [self lc_loadStillImageForDataUUID:dataUUID
                   containerFolderPath:nil
                            completion:completion];
}

+ (void)lc_loadStillImageForDataUUID:(NSString *)dataUUID
                 containerFolderPath:(NSString *)containerFolderPath
                          completion:(void (^)(UIImage * _Nullable))completion {
    if (!completion) return;
    [self lc_loadStillImageForDataUUID:dataUUID
                   containerFolderPath:containerFolderPath
                        containerState:LCSwitcherStillContainerStateLegacyProbe
                 expectedAppIdentifier:nil
                            completion:^(UIImage *image, NSDate *mtime) {
        (void)mtime;
        completion(image);
    }];
}

+ (void)lc_loadStillImageForDataUUID:(NSString *)dataUUID
                 containerFolderPath:(NSString *)containerFolderPath
                      containerState:(LCSwitcherStillContainerState)containerState
               expectedAppIdentifier:(NSString *)expectedAppIdentifier
                          completion:(void (^)(UIImage * _Nullable, NSDate * _Nullable))completion {
    if (!completion) return;
    if (!LCSwitcherStillUUIDIsFolderName(dataUUID)) {
        LCNavLogF(@"[LCNav] switcher still load miss uuid=%@ reason=not-a-folder-name",
                  dataUUID);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil); });
        return;
    }
    NSString *uuid = [dataUUID copy];
    NSString *namedFolder = [containerFolderPath copy];
    NSString *expected = [expectedAppIdentifier copy];
    // The generation this load queued under: a delete or
    // wipe landing before the answer stands retires it, so
    // a card load asked before a wipe cannot resurrect the
    // wiped still behind it. The standing-load count keeps
    // pruning from resetting the generation under it.
    NSUInteger generation = 0;
    @synchronized (self) {
        generation = LCSwitcherStillGenerationLocked(uuid);
        LCSwitcherStillLoads[uuid] =
            @(LCSwitcherStillLoads[uuid].unsignedIntegerValue + 1);
    }
    dispatch_async(LCSwitcherStillQueue(), ^{
        UIImage *image = nil;
        NSDate *mtime = nil;
        BOOL retired = NO;
        @synchronized (self) {
            retired = LCSwitcherStillGenerationLocked(uuid) != generation;
        }
        NSString *folder = retired ? nil
            : LCSwitcherStillFolderFor(uuid, namedFolder,
                                       containerState, expected);
        NSString *path = folder
            ? [folder stringByAppendingPathComponent:LCSwitcherStillFileName] : nil;
        NSTimeInterval fileMtime = 0;
        if (!path) {
            LCNavLogF(@"[LCNav] switcher still load miss uuid=%@ reason=%@",
                      uuid, retired ? @"retired" : @"no-owning-container");
        } else if (!LCSwitcherStillStatIsPlausible(path, &fileMtime)) {
            // Stat first, whole: a symlink, a non-regular
            // file or an oversized one is refused before a
            // byte is read.
            LCNavLogF(@"[LCNav] switcher still load refused uuid=%@ reason=stat",
                      uuid);
        } else {
            // Ordinary bounded read, never mapped: at most
            // one byte past the stat bound, so a file swapped
            // larger between stat and read is refused by
            // length, not trusted by the earlier stat.
            NSFileHandle *handle =
                [NSFileHandle fileHandleForReadingAtPath:path];
            NSData *jpeg = nil;
            @try {
                jpeg = [handle readDataOfLength:
                    (NSUInteger)LCSwitcherStillMaxBytes + 1];
            } @catch (NSException *exception) {
                LCNavLogF(@"[LCNav] switcher still load failed uuid=%@ exception=%@",
                          uuid, exception.name);
            }
            [handle closeFile];
            UIImage *decoded = (jpeg.length
                && LCSwitcherStillDimensionsArePlausible(jpeg))
                ? [UIImage imageWithData:jpeg] : nil;
            if (!decoded || decoded.size.width < 1 || decoded.size.height < 1) {
                // A file that will not decode is a miss, never a
                // crash and never a blank card: the plain ground stands,
                // and the next capture overwrites the file whole.
                LCNavLogF(@"[LCNav] switcher still load corrupt uuid=%@ bytes=%lu mtimeAgeSec=%.1f",
                          uuid, (unsigned long)jpeg.length,
                          [NSDate date].timeIntervalSince1970 - fileMtime);
            } else {
                // Decoded for display here, off the main queue,
                // so installing it on a card costs no decode
                // under the finger.
                if ([decoded respondsToSelector:@selector(imageByPreparingForDisplay)]) {
                    decoded = [decoded imageByPreparingForDisplay] ?: decoded;
                }
                // The file is the @2x clone and JPEG carries no
                // scale, so scale 2 is restored by hand: the
                // point size is the scene's bounds again, and a
                // card lays this out as it lays out the clone.
                if (decoded.CGImage) {
                    decoded = [UIImage imageWithCGImage:decoded.CGImage
                                                  scale:2.0
                                            orientation:decoded.imageOrientation]
                        ?: decoded;
                }
                // What decoded is judged as a picture, not
                // merely as a JPEG: a black frame an older
                // capture kept (a transparent frame flattened
                // over black is a legal black JPEG) is a miss,
                // so the icon or a fresher tier stands instead
                // of a black card that blocks both. The file
                // is left where it stands -- the next verified
                // capture overwrites it whole, and deleting
                // here would race a persist landing beside
                // this load.
                LCPictureSample sample = lc_sampleUIImage(decoded);
                if (!sample.hasRealPicture) {
                    LCNavLogF(@"[LCNav] switcher still load black uuid=%@ bytes=%lu mtimeAgeSec=%.1f black=%@ stats=%@",
                              uuid, (unsigned long)jpeg.length,
                              [NSDate date].timeIntervalSince1970 - fileMtime,
                              sample.uniformBlack ? @"yes" : @"no",
                              lc_pictureSampleDescription(sample));
                } else {
                    image = decoded;
                    mtime = [NSDate dateWithTimeIntervalSince1970:fileMtime];
                    LCNavLogF(@"[LCNav] switcher still load hit uuid=%@ bytes=%lu mtimeAgeSec=%.1f black=no stats=%@",
                              uuid, (unsigned long)jpeg.length,
                              [NSDate date].timeIntervalSince1970 - fileMtime,
                              lc_pictureSampleDescription(sample));
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL stillRetired = NO;
            @synchronized (self) {
                NSUInteger loads =
                    LCSwitcherStillLoads[uuid].unsignedIntegerValue;
                if (loads <= 1) {
                    [LCSwitcherStillLoads removeObjectForKey:uuid];
                } else {
                    LCSwitcherStillLoads[uuid] = @(loads - 1);
                }
                stillRetired =
                    LCSwitcherStillGenerationLocked(uuid) != generation;
            }
            completion(stillRetired ? nil : image,
                       stillRetired ? nil : mtime);
        });
    });
}

+ (void)lc_deleteStillForDataUUID:(NSString *)dataUUID {
    [self lc_deleteStillForDataUUID:dataUUID containerFolderPath:nil];
}

+ (void)lc_deleteStillForDataUUID:(NSString *)dataUUID
              containerFolderPath:(NSString *)containerFolderPath {
    [self lc_deleteStillForDataUUID:dataUUID
                containerFolderPath:containerFolderPath
                     containerState:LCSwitcherStillContainerStateLegacyProbe
              expectedAppIdentifier:nil];
}

+ (void)lc_deleteStillForDataUUID:(NSString *)dataUUID
              containerFolderPath:(NSString *)containerFolderPath
                   containerState:(LCSwitcherStillContainerState)containerState
            expectedAppIdentifier:(NSString *)expectedAppIdentifier {
    if (!LCSwitcherStillUUIDIsFolderName(dataUUID)) {
        LCNavLogF(@"[LCNav] switcher still delete refused uuid=%@", dataUUID);
        return;
    }
    NSString *uuid = [dataUUID copy];
    NSString *namedFolder = [containerFolderPath copy];
    NSString *expected = [expectedAppIdentifier copy];
    // Invalidated now, on the calling thread, not when the
    // delete's block runs: a persist queued ahead of the delete
    // finds its generation gone and writes nothing, instead of
    // landing a file the delete then has to chase.
    @synchronized (self) {
        LCSwitcherStillInvalidateLocked(uuid);
    }
    dispatch_async(LCSwitcherStillQueue(), ^{
        // Every root, not just the first that holds the folder:
        // a container that moved roots leaves the file in the
        // old one, and a delete that stops at the first root
        // leaves a still standing for a container that is gone.
        NSUInteger removed = 0;
        NSMutableArray<NSString *> *folders = [NSMutableArray array];
        if (containerState == LCSwitcherStillContainerStateKnown) {
            NSString *verified = LCSwitcherStillVerifiedFolder(uuid,
                                                               namedFolder,
                                                               expected);
            if (verified) [folders addObject:verified];
        } else if (containerState
                   == LCSwitcherStillContainerStateLegacyProbe) {
            NSString *verified = LCSwitcherStillVerifiedFolder(uuid,
                                                               namedFolder,
                                                               expected);
            if (verified) [folders addObject:verified];
            // The probed roots beside the named folder: a
            // container that moved roots, or a still written
            // before the owning path was named, still dies
            // with its delete.
            for (NSString *root in LCSwitcherStillContainerRoots()) {
                NSString *folder = [root stringByAppendingPathComponent:uuid];
                if (![folders containsObject:folder]) [folders addObject:folder];
            }
        }
        // External-unknown and not-found delete nothing by
        // probe: the invalidation above is their whole
        // answer here, and an external still dies with its
        // container folder, where it lives.
        for (NSString *folder in folders) {
            NSString *path = [folder
                stringByAppendingPathComponent:LCSwitcherStillFileName];
            if (![NSFileManager.defaultManager fileExistsAtPath:path]) continue;
            NSError *error = nil;
            if ([NSFileManager.defaultManager removeItemAtPath:path error:&error]) {
                removed++;
            } else {
                LCNavLogF(@"[LCNav] switcher still delete failed uuid=%@ error=%@",
                          uuid, error);
            }
        }
        LCNavLogF(@"[LCNav] switcher still deleted uuid=%@ removed=%lu",
                  uuid, (unsigned long)removed);
    });
}

+ (void)lc_sweepStillFilesKeepingDataUUIDs:(NSSet<NSString *> *)keepDataUUIDs {
    if (!keepDataUUIDs) {
        LCNavLogF(@"[LCNav] switcher still sweep refused reason=no-keep-set");
        return;
    }
    // Coalesced: an ask landing while a sweep already
    // queues merges its keep set into that sweep's union
    // and queues nothing of its own -- every switcher
    // present used to walk every root again.
    __block NSSet<NSString *> *keep = nil;
    @synchronized (self) {
        if (LCSwitcherStillSweepQueued) {
            [LCSwitcherStillSweepKeep unionSet:keepDataUUIDs];
            LCNavLogF(@"[LCNav] switcher still sweep coalesced keep=%lu",
                      (unsigned long)LCSwitcherStillSweepKeep.count);
            return;
        }
        LCSwitcherStillSweepQueued = YES;
        LCSwitcherStillSweepKeep = [keepDataUUIDs mutableCopy];
    }
    dispatch_async(LCSwitcherStillQueue(), ^{
        @synchronized (self) {
            keep = [LCSwitcherStillSweepKeep copy];
            LCSwitcherStillSweepKeep = nil;
            LCSwitcherStillSweepQueued = NO;
        }
        // Queued persists for containers the sweep does
        // not keep are invalidated before the walk, as a
        // delete invalidates its own, so none of them
        // lands a file behind the sweep's back. Read
        // here, against the merged keep set, not at the
        // first ask.
        NSUInteger invalidated = 0;
        @synchronized (self) {
            for (NSString *uuid in LCSwitcherStillPending.allKeys) {
                if (![keep containsObject:uuid]) {
                    LCSwitcherStillInvalidateLocked(uuid);
                    invalidated++;
                }
            }
            // Generation entries for containers neither
            // kept nor pending die with the sweep.
            NSMutableArray<NSString *> *stale = [NSMutableArray array];
            for (NSString *uuid in LCSwitcherStillGenerations) {
                if (![keep containsObject:uuid]
                    && !LCSwitcherStillPending[uuid]
                    && !LCSwitcherStillLoads[uuid]) {
                    [stale addObject:uuid];
                }
            }
            [LCSwitcherStillGenerations removeObjectsForKeys:stale];
        }
        NSUInteger deleted = 0;
        NSFileManager *files = NSFileManager.defaultManager;
        for (NSString *root in LCSwitcherStillContainerRoots()) {
            for (NSString *name in [files contentsOfDirectoryAtPath:root error:nil]) {
                if ([keep containsObject:name]) continue;
                NSString *folder = [root stringByAppendingPathComponent:name];
                BOOL isDirectory = NO;
                if (![files fileExistsAtPath:folder isDirectory:&isDirectory]
                    || !isDirectory) {
                    continue;
                }
                NSString *path =
                    [folder stringByAppendingPathComponent:LCSwitcherStillFileName];
                if (![files fileExistsAtPath:path]) continue;
                NSError *error = nil;
                if ([files removeItemAtPath:path error:&error]) {
                    deleted++;
                } else {
                    LCNavLogF(@"[LCNav] switcher still sweep failed uuid=%@ error=%@",
                              name, error);
                }
            }
        }
        LCNavLogF(@"[LCNav] switcher still sweep deleted=%lu kept=%lu invalidated=%lu",
                  (unsigned long)deleted, (unsigned long)keep.count,
                  (unsigned long)invalidated);
    });
}

@end

@implementation DecoratedAppSceneViewController (Zoom)

#pragma mark - System zoom open / close (full screen)
//
// One state machine for a full-screen window, the Settings/app-source way: the
// system's zoom presentation is up exactly while the window is full screen and
// on stage, and every way out of that state — green dot, small window, a split
// half, picture in picture, red dot, the app exiting, another app opening —
// takes it down through lc_dismissZoomAnimated:goesHome:completion: first, so
// no snapshot, sensor strip or driver outlives the state that needed it. Small
// and split windows never have one and keep their own paths untouched.
//
// The edge swipes are sensor strips inside this window's container, above the
// guest scene. A gesture on the host window cannot work here: the system routes
// a scene touch straight to the guest process (the drag strip, the tap-outside
// scrim and the guest's windowTouched notification all exist for that reason),
// so a window-level driver over an app never sees a finger. Settings is all host
// views, which is the only reason the same driver works there untouched.

- (BOOL)isZoomPresented {
    return self.zoomSnapshotVC != nil;
}

/// The one settled report every open path ends through (see
/// `lc_onOpenSettled` in the public header): fired once, cleared
/// behind the call where it is still the handler that ran (a
/// handler that stood a successor up inside its own call keeps
/// it), and logged with its reason so a device log names the
/// path that settled a grown card's handoff -- or failed it.
/// Nothing where nobody waits: an ordinary icon open reports to
/// no one and costs a nil check.
- (void)lc_reportOpenSettled:(BOOL)standing reason:(NSString *)reason {
    void (^handler)(BOOL, NSString *) = self.lc_onOpenSettled;
    // Terminal for this open, whoever waits or not: the
    // card-gate flags are consumed here, before the
    // handler runs, so no stale flag stands into the
    // next open and a successor the handler stands up
    // keeps its own.
    self.lc_nextZoomOpenUnanimated = NO;
    self.lc_nextZoomOpenFromCard = NO;
    self.lc_currentZoomFromCard = NO;
    self.lc_openSettledDeferredForDismissal = NO;
    if (!handler) return;
    LCNavLogF(@"[LCNav] open settled signal: standing=%@ reason=%@",
              standing ? @"yes" : @"NO", reason);
    handler(standing, reason);
    if (self.lc_onOpenSettled == handler) {
        self.lc_onOpenSettled = nil;
    }
}

/// The next-open flags, consumed at whichever open door
/// is reached first -- from-rect, animated, pending,
/// sync: a card tap that landed on any of them spends
/// its unanimated/card-gate ask there, never into a
/// later icon open. Returns the unanimated ask; the
/// current flag is set only where a next ask stood, so
/// a door reached second in the same open (from-rect
/// into animated) keeps the first door's answer.
- (BOOL)lc_consumeNextZoomOpenFlags {
    BOOL unanimated = self.lc_nextZoomOpenUnanimated;
    if (unanimated || self.lc_nextZoomOpenFromCard) {
        self.lc_currentZoomFromCard = self.lc_nextZoomOpenFromCard;
    }
    self.lc_nextZoomOpenUnanimated = NO;
    self.lc_nextZoomOpenFromCard = NO;
    return unanimated;
}

/// A card gate's settled report, deferred only until
/// this cover's own dismissal stands attached -- and
/// never past the prewarm's final scan: unattached
/// there, the report goes out as it stands, so the
/// grown still and the touch-live handoff behind it
/// cannot stick on an attach that never comes. The
/// touch-down scan can still attach later; its
/// callback then finds no deferral standing and
/// reports nothing twice. Generation-safe by cover
/// identity: a newer cover owns its own report.
- (void)lc_reportCardGateSettledForCover:(LCZoomSnapshotViewController *)vc
                                 reason:(NSString *)reason {
    if (!self.lc_currentZoomFromCard || !vc || vc.dismissalAttached) {
        [self lc_reportOpenSettled:YES reason:reason];
        return;
    }
    if (self.lc_openSettledDeferredForDismissal) return;
    self.lc_openSettledDeferredForDismissal = YES;
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    vc.onDismissalAttached = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC
            || !strongSelf.lc_openSettledDeferredForDismissal) return;
        [strongSelf lc_reportOpenSettled:YES
                                  reason:@"zoom presentation finished, dismissal attached"];
    };
    LCNavLogF(@"[LCNav] card-gate settled deferred: dismissal not yet attached");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *cover = weakVC;
        if (!strongSelf || !cover || strongSelf.zoomSnapshotVC != cover
            || !strongSelf.lc_openSettledDeferredForDismissal) return;
        if (cover.view.window && !strongSelf.zoomPresenting) {
            [cover prewarmInteraction];
        }
        if (!strongSelf.lc_openSettledDeferredForDismissal) return;
        LCNavLogF(@"[LCNav] card-gate settled reported at prewarm final scan, dismissal unattached");
        [strongSelf lc_reportOpenStandingOrFailed:
            @"zoom presentation finished, dismissal unattached at prewarm"];
    });
}

- (void)lc_reportOpenStandingOrFailed:(NSString *)reason {
    BOOL standing = self.view.window != nil && !self.view.hidden
        && self.view.alpha >= 0.1;
    [self lc_reportOpenSettled:standing reason:reason];
}

- (BOOL)lc_isDead {
    // Asked to terminate (the red dot, SIGTERM still in flight), or a
    // process that once had a pid and is gone — whose exit report can be
    // lost for good when the scene's delegate was cleared on the way out
    // of the window, leaving this window in the dock's list to be
    // "brought back" by every later tap instead of a fresh launch.
    return _isAppTerminationRequested
        || (self.appSceneVC.pid > 0 && !self.appSceneVC.isAppRunning);
}

- (void)setZoomIconRect:(CGRect)zoomIconRect {
    _zoomIconRect = zoomIconRect;
    if (self.pendingZoomOpen) {
        self.pendingZoomOpen = NO;
        [self lc_openFullScreenWithZoomAnimated:YES];
        return;
    }
    // A small window just launched: it comes out of the icon just
    // tapped, quick bar on or off -- the icon tapped is on the Home
    // Screen either way -- instead of fading up in the middle. The
    // rect arrives synchronously right after init (LCUtils), before
    // the plain entrance has shown a frame worth keeping; no icon
    // on screen (a URL, a link), a split half, full screen or
    // Reduce Motion leaves that entrance alone.
    if (!self.entranceAwaitingIconRect) return;
    self.entranceAwaitingIconRect = NO;
    if (self.isMaximized || self.snapSlot != 0 || self.view.hidden
        || UIAccessibilityIsReduceMotionEnabled()) return;
    UIView *hostView = self.view.superview;
    CGRect icon = [self lc_desktopIconRectInHost:hostView];
    if (CGRectIsNull(icon)) return;
    // A first launch has no guest frame to picture yet, so what
    // pours out of the icon is the window it is becoming: a
    // container the window's own size and corners carrying the
    // guest's own launch picture itself where it declared one,
    // and a plain black body where it declared none -- never
    // the app icon centred in a clear frame, which read as a
    // transparent box with a logo in it, and never a launch
    // picture of ours. On the genie's reverse trip, the same
    // trip a restore takes, so the first open and every later
    // one read as one motion.
    UIView *launchPicture = [self lc_launchScreenPicture];
    if (launchPicture.window) {
        // Standing on the glass already (a cover's picture):
        // not this trip's to steal. The black body below
        // answers instead. A picture left in a finished
        // trip's removed container has no window and is
        // this trip's to stand again.
        launchPicture = nil;
    }
    // Said before the entrance's animations come off, so its
    // completion -- whenever it lands -- leaves the window to
    // this trip (see the entrance), and a second tap mid-flight
    // leaves the trip to land (restoreFromDock).
    self.lc_genieRestoring = YES;
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    // Out of sight, not hidden: the guest is launching under the
    // picture, and a hidden scene is one the system may not give
    // a first frame to at all. Shown only where the picture
    // lands -- any earlier, its whole rectangle would stand where
    // the neck has not reached yet.
    self.view.alpha = 0;
    CGRect windowRect = self.view.frame;
    UIView *picture = [[UIView alloc] initWithFrame:windowRect];
    picture.userInteractionEnabled = NO;
    UIView *body = [[UIView alloc] initWithFrame:picture.bounds];
    // Opaque either way: the launch picture itself, or black
    // where the guest declared none. The window's own
    // background is clear, and a clear body was the
    // transparent frame around the centred icon.
    body.backgroundColor = UIColor.blackColor;
    body.opaque = YES;
    body.layer.cornerRadius = self.view.layer.cornerRadius;
    body.clipsToBounds = YES;
    if (launchPicture) {
        launchPicture.frame = body.bounds;
        launchPicture.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        [body addSubview:launchPicture];
    }
    [picture addSubview:body];
    CALayer *windowLayer = self.view.layer;
    picture.layer.shadowColor = windowLayer.shadowColor;
    picture.layer.shadowOpacity = windowLayer.shadowOpacity;
    picture.layer.shadowRadius = windowLayer.shadowRadius;
    picture.layer.shadowOffset = windowLayer.shadowOffset;
    picture.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:picture.bounds cornerRadius:windowLayer.cornerRadius].CGPath;
    [hostView addSubview:picture];
    self.dockFlyer = picture;
    __weak typeof(self) weakSelf = self;
    [self lc_animateGeniePicture:picture
                      windowRect:windowRect
                        iconRect:icon
                         reverse:YES
                       fadeShare:LCGenieIconFadeShare
                      completion:^{
        // Only the current trip's completion runs (the generation
        // guard in lc_animateGeniePicture:).
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [picture removeFromSuperview];
        if (!strongSelf) return;
        strongSelf.lc_genieRestoring = NO;
        if (strongSelf.dockFlyer == picture) strongSelf.dockFlyer = nil;
        // Gone or hidden meanwhile (the app exited, or was put
        // away under the animation): nothing to show here; the
        // way back sets its own alpha.
        if (!strongSelf.view.superview || strongSelf.view.hidden) {
            [strongSelf lc_reportOpenSettled:NO
                                      reason:@"genie restore landed with no stage"];
            return;
        }
        strongSelf.view.alpha = 1;
        [strongSelf lc_reportOpenStandingOrFailed:@"genie restore landed"];
        [strongSelf refreshSplitDivider];
        [[MultitaskDockManager shared] updateStatusBarFix];
    }];
}

- (void)lc_openFullScreenWithZoomFromRect:(CGRect)rect {
    BOOL unanimated = [self lc_consumeNextZoomOpenFlags];
    self.zoomIconRect = rect;
    self.pendingZoomOpen = NO;
    if (self.zoomSnapshotVC) {
        if (self.zoomPresenting
            || self.zoomSnapshotVC.view.window) { // the cover's child: in a window is up
            // Its picture is really up (or on its way up): the live window
            // goes back on top of it.
            [self lc_restoreLiveParts];
            self.view.hidden = NO;
            [self lc_adoptIntoZoomPresentation];
            [self lc_layoutZoomEdgeStrips];
            [self lc_applyLeftEdgeStripVisibility];
            // Already up and settled, the finish is in the past:
            // whoever waits on this open is told here, or never.
            // Still presenting, the finish (or its dismissal, or
            // the watchdog) is the report still to come.
            if (!self.zoomPresenting) {
                // Already up is not attached: a card gate
                // over a standing cover defers exactly as
                // a finish does, prewarm final scan and all.
                if (self.lc_currentZoomFromCard) {
                    [self lc_reportCardGateSettledForCover:self.zoomSnapshotVC
                                                    reason:@"zoom cover already up"];
                } else {
                    [self lc_reportOpenStandingOrFailed:@"zoom cover already up"];
                }
            }
            return;
        }
        // A picture that is in no window and presented by nobody is a
        // leftover, not a presentation — a dismissal that never reported,
        // a presenter torn down under it. Trusting it here reported
        // success while showing nothing, and the icon took tap after tap.
        // It comes down properly and the app opens afresh below.
        LCZoomSnapshotViewController *dead = self.zoomSnapshotVC;
        self.zoomSnapshotVC = nil;
        [dead dismissZoomAnimated:NO completion:nil]; // clears any stale cover item
        // The dead cover's cleanup clears the card-gate
        // flags with its own presentation; this open's
        // ask, already consumed above, is restored
        // across it so the fresh cover below is still
        // the card gate the tap asked for.
        BOOL fromCard = self.lc_currentZoomFromCard;
        [self lc_cleanupZoomGoesHome:YES];
        self.lc_currentZoomFromCard = fromCard;
    }
    // Already on stage (a dock tap on a window nothing covered): the
    // presentation goes up under it unanimated, never replaying an entrance
    // over a window the user is looking at.
    // Unanimated where a grown card already stands as the full
    // screen over this: zooming out of the desktop icon under it
    // would only be a second entrance to wait out, and the still
    // picture going before it landed is the jump.
    [self lc_openFullScreenWithZoomAnimated:!unanimated && (self.view.hidden || self.view.alpha < 0.1)];
}

/// Whether the left edge goes home, read synchronously from the state the
/// guest publishes (see TweakLoader's guest hooks). Only a confirmed
/// can-go-back answers NO — then the left strip is physically hidden (and
/// declines in its hit test besides), so the guest's own interactive pop
/// gets the touch untouched. Root and unknown both go home: unknown used
/// to hide the strip too, and on device that read as a left edge that
/// simply never reacted in any app whose structure could not be proven,
/// which was most of them. The trade is stated plainly: a self-drawn
/// stack the guest cannot see into (Flutter, a game) goes home from its
/// second level on the left as well as the right, because nothing here
/// can tell its levels apart. A missing uuid or a failed notify call is
/// unknown like any other, never a dead edge.
- (BOOL)lc_guestLeftEdgeShouldGoHome {
    if (!self.dataUUID.length) return YES;
    if (!self.hasGuestNavNotifyToken) {
        // One registration, for dispatch: its token answers
        // notify_get_state synchronously here, and its handler hears the
        // guest post every change (the guest posts after setting the
        // state), which is what physically hides and shows the left
        // strip below. Registering check and dispatch separately would
        // leave two tokens for one name and one of them to lose.
        NSString *name = [NSString stringWithFormat:@"%s%@", LC_GUEST_NAV_STATE_NOTIFICATION_PREFIX, self.dataUUID];
        __weak typeof(self) weakSelf = self;
        int token = 0;
        uint32_t status = notify_register_dispatch(name.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
            [weakSelf lc_applyLeftEdgeStripVisibility];
        });
        if (status != NOTIFY_STATUS_OK) return YES;
        self.guestNavNotifyToken = token;
        self.hasGuestNavNotifyToken = YES;
    }
    uint64_t state = LC_GUEST_NAV_STATE_UNKNOWN;
    if (notify_get_state(self.guestNavNotifyToken, &state) != NOTIFY_STATUS_OK) return YES;
    if (!self.hasLastGuestNavState || state != self.lastGuestNavState) {
        self.hasLastGuestNavState = YES;
        self.lastGuestNavState = state;
        LCNavLogF(@"[LCNav] state=%llu (0 unknown, 1 root, 2 can-go-back) uuid=%@", state, self.dataUUID);
    }
    return state != LC_GUEST_NAV_STATE_CAN_GO_BACK;
}

/// The left strip, physically present unless the guest can go back.
///
/// Declining the touch in `pointInside` was not enough on device: the
/// strip is a tinted host view above a remote scene, and once the window
/// stack has routed an edge touch to the host, no hit-test answer hands
/// it on to the guest process — level 2 went home anyway. A hidden view
/// is not in the routing at all, so the guest's own interactive pop gets
/// the edge exactly as if no strip existed. The guest posts its state on
/// every change and the dispatch registration above lands here; the
/// strip's own gate stays as the synchronous second opinion.
///
/// Never under a finger: while a close gesture is in flight the strips
/// stand as they are, and the settle re-applies this.
- (void)lc_applyLeftEdgeStripVisibility {
    if (self.zoomEdgeStrips.count != 2 || self.zoomInteractionInFlight) return;
    self.zoomEdgeStrips.firstObject.hidden = ![self lc_guestLeftEdgeShouldGoHome];
}

/// The switcher's clone at card resolution: the same bounds (the
/// card layout scales by transform alone, so the bounds are the
/// scene's), redrawn at no more than @2x. A maximized clone kept
/// at @3x is a full-screen bitmap retained for every background
/// guest, for pixels no card shows -- the card stands at about
/// @2x of the scene, and only the growth back to full screen
/// goes slightly soft, for its half second; the zoom's own
/// picture stays full resolution, as the entrance grown to the
/// glass. Any failure -- contents that are not a CGImage, a
/// redraw that comes back empty -- hands the raw clone back: a
/// card that had a picture never blanks for the saving.
static UIView *lc_downscaledSwitcherPicture(UIView *clone) {
    id contents = clone.layer.contents;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) {
        return clone;
    }
    CGImageRef image = (__bridge CGImageRef)contents;
    CGSize bounds = clone.bounds.size;
    CGFloat targetScale = MIN(2.0, UIScreen.mainScreen.scale);
    size_t targetWidth = (size_t)lround(bounds.width * targetScale);
    size_t targetHeight = (size_t)lround(bounds.height * targetScale);
    if (targetWidth < 1 || targetHeight < 1
        || (targetWidth >= CGImageGetWidth(image)
            && targetHeight >= CGImageGetHeight(image))) {
        // Already at or under the cap (a small window, a @2x
        // screen): the clone stands as captured.
        return clone;
    }
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = targetScale;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:bounds format:format];
    UIImage *source = [UIImage imageWithCGImage:image];
    UIImage *redrawn = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [source drawInRect:CGRectMake(0, 0, bounds.width, bounds.height)];
    }];
    if (!redrawn || redrawn.size.width < 1 || redrawn.size.height < 1) {
        return clone;
    }
    UIImageView *picture = [[UIImageView alloc] initWithFrame:clone.frame];
    picture.image = redrawn;
    picture.contentMode = UIViewContentModeScaleToFill;
    picture.backgroundColor = clone.backgroundColor;
    picture.opaque = clone.opaque;
    picture.autoresizingMask = UIViewAutoresizingNone;
    return picture;
}

/// The switcher clone as an image, for the disk tier: the
/// downscaler's redrawn picture already is one, and a raw clone
/// that stood at or under the cap carries its bitmap as its
/// layer's contents, wrapped at the scale the pixels stand at
/// over the bounds. Wrapping only -- no encode, no redraw -- so
/// the capture breath pays a retain, and the store's queue pays
/// the rest. Where neither shape answers (a snapshot whose
/// contents are not a plain CGImage), the picture is rendered
/// into an image instead: that redraw is the expensive path and
/// is paid only where wrapping failed, but a capture that
/// really pictured the scene must always reach the disk tier --
/// the old answer, no image and no file, left the second card
/// raise with the plain ground alone. The render reads the bounds
/// whole, transform aside, at the clone's own @2x cap; the
/// standing picture's alpha/hidden are lent back exactly as
/// found, in the same turn, so nothing on the glass moves.
/// Nil only where even the render comes back empty.
static UIImage *lc_imageFromSwitcherPicture(UIView *picture) {
    if ([picture isKindOfClass:UIImageView.class]) {
        UIImage *image = ((UIImageView *)picture).image;
        if (image) return image;
    }
    id contents = picture.layer.contents;
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
        CGImageRef image = (__bridge CGImageRef)contents;
        CGFloat boundsWidth = picture.bounds.size.width;
        CGFloat scale = boundsWidth > 0
            ? (CGFloat)CGImageGetWidth(image) / boundsWidth : 1;
        if (!(scale > 0) || !isfinite(scale)) scale = 1;
        return [UIImage imageWithCGImage:image
                                   scale:scale
                             orientation:UIImageOrientationUp];
    }
    CGRect bounds = picture.bounds;
    if (bounds.size.width < 8 || bounds.size.height < 8) return nil;
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = MIN(2.0, UIScreen.mainScreen.scale);
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:bounds.size
                                               format:format];
    CGFloat standingAlpha = picture.alpha;
    BOOL standingHidden = picture.hidden;
    picture.alpha = 1;
    picture.hidden = NO;
    UIImage *rendered = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        CGRect rect = CGRectMake(0, 0, bounds.size.width,
                                 bounds.size.height);
        if (![picture drawViewHierarchyInRect:rect
                           afterScreenUpdates:NO]) {
            [picture.layer renderInContext:context.CGContext];
        }
    }];
    picture.alpha = standingAlpha;
    picture.hidden = standingHidden;
    if (!rendered || rendered.size.width < 1
            || rendered.size.height < 1) {
        LCNavLogF(@"[LCNav] switcher still render fallback failed bounds=%.0fx%.0f",
                  bounds.size.width, bounds.size.height);
        return nil;
    }
    LCNavLogF(@"[LCNav] switcher still render fallback used bounds=%.0fx%.0f",
              bounds.size.width, bounds.size.height);
    return rendered;
}

static BOOL lc_pictureIsUsable(UIView *picture) {
    return picture.bounds.size.width >= 8 && picture.bounds.size.height >= 8;
}

/// The sample of a standing picture's own bitmap, read the
/// one way every tier is read: an image view's image, a raw
/// snapshot's layer contents wrapped whole, and -- where the
/// contents are no plain CGImage, a raw clone the downscaler
/// handed back, say -- the render `lc_imageFromSwitcherPicture`
/// already falls back to. Bounds alone never answer here: a
/// black frame has perfectly good bounds, and bounds were
/// the whole of the old check, which is how black frames
/// stood in every tier. No image shape at all is unsampled,
/// and unsampled is not real.
static LCPictureSample lc_samplePictureView(UIView *picture) {
    if (!lc_pictureIsUsable(picture)) {
        LCPictureSample unsampled = {0};
        return unsampled;
    }
    return lc_sampleUIImage(lc_imageFromSwitcherPicture(picture));
}

/// A copy of a standing picture the cover or a card may own:
/// the switcher clone itself stays where the card reads it,
/// so the borrower takes the same image in its own view
/// (shared bitmap, no redraw). Only a verified real picture
/// copies: a black or unverifiable standing picture answers
/// nil, so the caller's chain falls through to the next tier
/// -- the disk still, then the icon -- instead of a black
/// copy standing in front of both. The old snapshot-of-the-
/// picture fallback is gone with it: a picture with no image
/// shape to verify is exactly the shape that must not be
/// trusted on bounds alone.
static UIView *lc_copyOfPicture(UIView *picture,
                                LCPictureSample *sampleOut) {
    if (sampleOut) *sampleOut = (LCPictureSample){0};
    if (!lc_pictureIsUsable(picture)) return nil;
    UIImage *image = lc_imageFromSwitcherPicture(picture);
    LCPictureSample sample = lc_sampleUIImage(image);
    if (sampleOut) *sampleOut = sample;
    if (!image || !sample.hasRealPicture) return nil;
    UIImageView *copy = [[UIImageView alloc] initWithFrame:picture.bounds];
    copy.image = image;
    copy.contentMode = UIViewContentModeScaleToFill;
    copy.backgroundColor = picture.backgroundColor;
    copy.opaque = picture.opaque;
    copy.autoresizingMask = UIViewAutoresizingNone;
    return copy;
}

/// The rendered launch picture, cached across windows: what a
/// guest declared does not change between one window closing
/// and the next opening, so re-instantiating its storyboard,
/// re-resolving its colours and re-rendering at full size on
/// every cold open was pure repeat cost on the open path. The
/// cache holds the rendered result alone -- a scale-1 bitmap
/// and its ground colour, a ground colour alone where the
/// declaration is only a colour, or the absence where the
/// guest declared nothing usable (a declaration that failed
/// to render caches as the absence/fallback it answered, so
/// the failure is not retried on every open either) -- keyed
/// by bundle path, the bundle's and its Info.plist's mtimes
/// (a replaced guest is a new key), size, appearance and
/// idiom. Each ask vends a fresh view over the shared bitmap,
/// so no window steals another's picture out of its hierarchy.
/// Bounded (a handful of scale-1 full-screen bitmaps) and
/// shed whole on a memory warning; the per-window reference
/// below is only the vended copy, dropped as before wherever
/// a real still stands.
static NSCache<NSString *, NSDictionary *> *lc_launchPictureCache(void) {
    static NSCache<NSString *, NSDictionary *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 6;
        cache.totalCostLimit = 12 << 20;
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
                        [cache removeAllObjects];
                    }];
    });
    return cache;
}

static NSString *lc_launchPictureCacheKey(NSBundle *bundle, CGSize size,
                                          NSInteger style,
                                          UIUserInterfaceIdiom idiom) {
    if (!bundle.bundlePath.length) return nil;
    struct stat bundleStat = {0};
    struct stat plistStat = {0};
    stat(bundle.bundlePath.fileSystemRepresentation, &bundleStat);
    stat([bundle.bundlePath stringByAppendingPathComponent:@"Info.plist"]
             .fileSystemRepresentation, &plistStat);
    return [NSString stringWithFormat:@"%@|%lld.%ld|%lld.%ld|%.0fx%.0f|%ld|%ld",
            bundle.bundlePath,
            (long long)bundleStat.st_mtimespec.tv_sec,
            bundleStat.st_mtimespec.tv_nsec,
            (long long)plistStat.st_mtimespec.tv_sec,
            plistStat.st_mtimespec.tv_nsec,
            size.width, size.height, (long)style, (long)idiom];
}

/// A fresh view standing the cached entry at `size`, or nil
/// where the entry is the cached absence.
static UIView *lc_vendLaunchPicture(NSDictionary *entry, CGSize size) {
    UIImage *image = entry[@"image"];
    UIColor *ground = entry[@"ground"];
    UIView *picture;
    if ([image isKindOfClass:UIImage.class]) {
        UIImageView *imageView = [[UIImageView alloc]
            initWithFrame:CGRectMake(0, 0, size.width, size.height)];
        imageView.image = image;
        imageView.contentMode = UIViewContentModeScaleToFill;
        imageView.backgroundColor = ground;
        imageView.opaque = YES;
        picture = imageView;
    } else if ([ground isKindOfClass:UIColor.class]) {
        picture = [[UIView alloc]
            initWithFrame:CGRectMake(0, 0, size.width, size.height)];
        picture.backgroundColor = ground;
        picture.opaque = YES;
    } else {
        return nil;
    }
    picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
        | UIViewAutoresizingFlexibleHeight;
    picture.userInteractionEnabled = NO;
    picture.clipsToBounds = YES;
    return picture;
}

/// The launch picture is a stand-in for a still that does not
/// exist yet, never a second standing tier beside one: wherever
/// a real still arrives (a fresh capture, the disk tier) or the
/// cached pictures are shed, the window's own reference goes.
/// A cover already showing it holds its copy in its hierarchy,
/// so dropping the cache never blanks the glass.
static void lc_dropLaunchScreenPicture(DecoratedAppSceneViewController *window) {
    window.lc_launchScreenPictureView = nil;
    window.lc_launchScreenPictureSize = CGSizeZero;
    window.lc_launchScreenPictureStyle = UIUserInterfaceStyleUnspecified;
    window.lc_launchScreenPictureAbsent = NO;
}

/// The default definition of a plural launch key
/// (`UILaunchScreens` / `UILaunchStoryboards`): a dictionary
/// holding an array of definitions, each named by its
/// identifier, and a default identifier naming the one a
/// plain launch -- no URL scheme to associate -- stands.
/// That default definition alone is resolved here; the
/// per-scheme variants are not this container's to choose
/// between. A default that is itself a dictionary is taken
/// whole, and a lone definition with no default named is
/// the guest's only declaration, taken as its default.
/// Nil where the plural key declares nothing usable.
static NSDictionary *lc_launchDefaultDefinition(
        NSDictionary *info, NSString *idiomSuffix,
        NSString *pluralKey, NSString *definitionsKey,
        NSString *defaultKey, NSString *identifierKey) {
    id plural = idiomSuffix
        ? info[[pluralKey stringByAppendingString:idiomSuffix]] : nil;
    if (![plural isKindOfClass:NSDictionary.class]) {
        plural = info[pluralKey];
    }
    if (![plural isKindOfClass:NSDictionary.class]) return nil;
    id fallback = ((NSDictionary *)plural)[defaultKey];
    if ([fallback isKindOfClass:NSDictionary.class]) {
        return fallback;
    }
    id definitions = ((NSDictionary *)plural)[definitionsKey];
    if (![definitions isKindOfClass:NSArray.class]) return nil;
    NSDictionary *lone = nil;
    NSUInteger usable = 0;
    for (id entry in definitions) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        usable++;
        lone = entry;
        id identifier = ((NSDictionary *)entry)[identifierKey];
        if ([fallback isKindOfClass:NSString.class]
            && [identifier isKindOfClass:NSString.class]
            && [identifier isEqualToString:fallback]) {
            return entry;
        }
    }
    return usable == 1 && ![fallback isKindOfClass:NSString.class]
        ? lone : nil;
}

/// The guest's bundle, found by the same door the guest itself
/// is launched through (`findBundleWithBundleId:`), so a
/// same-named private and shared copy resolve to the one that
/// runs and no root order is guessed here.
- (NSBundle *)lc_guestBundle {
    NSString *relative = self.appSceneVC.bundleId;
    if (!relative.length || [relative containsString:@"/"]
        || [relative isEqualToString:@"."] || [relative isEqualToString:@".."]) {
        return nil;
    }
    bool isSharedApp = false;
    return [LCSharedUtils findBundleWithBundleId:relative
                                  isSharedAppOut:&isSharedApp];
}

/// The guest's own launch screen, as iOS shows it while the
/// guest's first frame is coming, resolved in iOS's own
/// order: a launch storyboard first (where one is declared
/// the system ignores the dictionary whole), then the
/// `UILaunchScreen` dictionary, then a legacy launch image.
/// The plural keys (`UILaunchStoryboards` /
/// `UILaunchScreens`) answer through their default
/// definition where no singular key stands. Only what the
/// guest itself declared stands here -- no icon, no added
/// launch screen of ours: a guest with no launch declaration
/// at all answers nil, and the cover's own opaque black
/// ground (the transition container's, not a launch
/// picture) is what stands until a real frame or still
/// exists.
///
/// The dictionary's semantics are the system's: its mere
/// presence is a launch screen, an empty one included. The
/// ground is the declared colour, or `systemBackground`
/// where none is declared (or the named colour will not
/// resolve), resolved against this appearance either way,
/// and the declared image stands centred over it. A
/// storyboard's ground is its root view's background, or
/// black where the root declares none (a clear root is
/// none); a legacy image's ground is black. A storyboard
/// or legacy render that samples near-wholly transparent
/// pictured nothing -- a custom class the host cannot
/// stand, a resource that would not load -- and is a
/// failure, not a picture: the chain falls through, and
/// whatever then answers (a fallback picture, or the
/// absence) is what stands, cached across windows as the
/// rendered result (see lc_launchPictureCache) so neither
/// the render nor the failure is paid again on the next
/// open; a replaced bundle is a new cache key and is
/// resolved afresh. Every guest-supplied name and value is
/// type-checked, and the storyboard is instantiated under
/// @try. The vended copy is kept on the window only until
/// a real still stands in its place (a fresh capture, the
/// disk tier) or the cached pictures are shed.
- (UIView * _Nullable)lc_launchScreenPicture {
    CGSize size = self.appSceneVC.view.bounds.size;
    if (size.width < 8 || size.height < 8) size = self.view.bounds.size;
    if (size.width < 8 || size.height < 8) size = self.view.window.bounds.size;
    if (size.width < 8 || size.height < 8) size = UIScreen.mainScreen.bounds.size;
    UITraitCollection *trait = self.view.traitCollection;
    if (trait.userInterfaceStyle == UIUserInterfaceStyleUnspecified) {
        trait = UITraitCollection.currentTraitCollection;
    }
    NSInteger style = trait.userInterfaceStyle;
    if (CGSizeEqualToSize(self.lc_launchScreenPictureSize, size)
        && self.lc_launchScreenPictureStyle == style) {
        if (lc_pictureIsUsable(self.lc_launchScreenPictureView)) {
            return self.lc_launchScreenPictureView;
        }
        if (self.lc_launchScreenPictureAbsent) return nil;
    }

    NSBundle *bundle = [self lc_guestBundle];
    UIView *picture = nil;
    NSString *source = nil;
    // A declared storyboard or legacy image that rendered
    // near-wholly transparent: the chain falls through, and
    // the answer is cached as it stands (see the header).
    BOOL renderFailed = NO;
    // What the cross-window cache keeps of this resolution:
    // the rendered bitmap and/or its ground, set beside
    // `picture` at each door below. A picture with neither
    // (a render that would not produce a bitmap at all) is
    // vended for this call and not cached.
    UIImage *cacheImage = nil;
    UIColor *cacheGround = nil;
    // The device-suffixed keys are the ones iOS itself reads
    // for this idiom; the bare key answers only where the
    // guest declared no suffixed one.
    UIUserInterfaceIdiom idiom = trait.userInterfaceIdiom;
    if (idiom == UIUserInterfaceIdiomUnspecified) {
        idiom = UIDevice.currentDevice.userInterfaceIdiom;
    }
    NSString *idiomSuffix = idiom == UIUserInterfaceIdiomPad ? @"~ipad"
        : idiom == UIUserInterfaceIdiomPhone ? @"~iphone" : nil;

    // The cross-window cache first: a hit is a fresh view over
    // the shared bitmap (or the cached absence) with no
    // storyboard, no colour or image resolution and no log
    // line on the open path. A missing bundle is not cached:
    // installing the guest must answer on the next open.
    NSString *cacheKey = lc_launchPictureCacheKey(bundle, size, style, idiom);
    NSDictionary *cached = cacheKey
        ? [lc_launchPictureCache() objectForKey:cacheKey] : nil;
    if (cached) {
        UIView *vended = lc_vendLaunchPicture(cached, size);
        self.lc_launchScreenPictureSize = size;
        self.lc_launchScreenPictureStyle = style;
        self.lc_launchScreenPictureView = vended;
        self.lc_launchScreenPictureAbsent = vended == nil;
        return vended;
    }
    NSDictionary *info = bundle.infoDictionary;

    // The storyboard first, singular then the plural key's
    // default definition: where a storyboard is declared,
    // iOS stands it and ignores the dictionary whole.
    if (bundle) {
        id storyboardName = idiomSuffix
            ? info[[@"UILaunchStoryboardName" stringByAppendingString:idiomSuffix]]
            : nil;
        if (![storyboardName isKindOfClass:NSString.class]
            || ![storyboardName length]) {
            storyboardName = info[@"UILaunchStoryboardName"];
        }
        if (![storyboardName isKindOfClass:NSString.class]
            || ![storyboardName length]) {
            NSDictionary *definition = lc_launchDefaultDefinition(
                info, idiomSuffix, @"UILaunchStoryboards",
                @"UILaunchStoryboardDefinitions",
                @"UIDefaultLaunchStoryboard",
                @"UILaunchStoryboardIdentifier");
            id named = definition[@"UILaunchStoryboardName"];
            if ([named isKindOfClass:NSString.class] && [named length]) {
                storyboardName = named;
            }
        }
        if ([storyboardName isKindOfClass:NSString.class] && [storyboardName length]
            && ![storyboardName containsString:@"/"]
            && ![storyboardName containsString:@".."]
            && [bundle pathForResource:storyboardName ofType:@"storyboardc"]) {
            @try {
                UIStoryboard *storyboard =
                    [UIStoryboard storyboardWithName:storyboardName bundle:bundle];
                UIViewController *launchVC =
                    [storyboard instantiateInitialViewController];
                [launchVC loadViewIfNeeded];
                UIView *launchView = launchVC.view;
                if (launchView) {
                    launchView.frame = CGRectMake(0, 0, size.width, size.height);
                    if (style == UIUserInterfaceStyleLight
                        || style == UIUserInterfaceStyleDark) {
                        launchView.overrideUserInterfaceStyle =
                            (UIUserInterfaceStyle)style;
                    }
                    // Off-window, the launch view has no safe
                    // area of its own: hand it the host
                    // window's, as iOS lays the real launch
                    // screen out inside that window, before
                    // any layout reads it.
                    UIWindow *hostWindow = self.view.window
                        ?: self.appSceneVC.view.window;
                    if (!hostWindow) {
                        for (UIScene *scene in
                             UIApplication.sharedApplication.connectedScenes) {
                            if ([scene isKindOfClass:UIWindowScene.class]
                                && ((UIWindowScene *)scene).keyWindow) {
                                hostWindow = ((UIWindowScene *)scene).keyWindow;
                                break;
                            }
                        }
                    }
                    launchVC.additionalSafeAreaInsets =
                        hostWindow ? hostWindow.safeAreaInsets : UIEdgeInsetsZero;
                    [launchView layoutIfNeeded];
                    // The root's own background, resolved
                    // against this appearance; no background,
                    // or a clear one, is black -- the ground
                    // the render's transparent parts stand on,
                    // never the desktop through a clear frame.
                    UIColor *rootColor = launchView.backgroundColor;
                    if (rootColor
                        && CGColorGetAlpha(rootColor.CGColor) < 0.99) {
                        rootColor = nil;
                    }
                    UIColor *groundColor = rootColor
                        ? [rootColor resolvedColorWithTraitCollection:trait]
                        : UIColor.blackColor;
                    UIGraphicsImageRendererFormat *format =
                        [UIGraphicsImageRendererFormat preferredFormat];
                    // Scale 1: the picture stands only until the
                    // guest's first frame, and a scale-2/3 render
                    // of a full screen was the open path's
                    // single biggest bitmap for that moment.
                    format.scale = 1.0;
                    format.opaque = NO;
                    UIGraphicsImageRenderer *renderer =
                        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                    __block BOOL drew = NO;
                    UIImage *rendered = [renderer imageWithActions:
                        ^(UIGraphicsImageRendererContext *context) {
                            drew = [launchView drawViewHierarchyInRect:
                                CGRectMake(0, 0, size.width, size.height)
                                             afterScreenUpdates:YES];
                        }];
                    LCPictureSample sample = lc_sampleUIImage(rendered);
                    if (drew && rendered.size.width >= 8
                        && rendered.size.height >= 8
                        && sample.sampled && sample.alphaMean > 8) {
                        UIImageView *imageView =
                            [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
                        imageView.image = rendered;
                        imageView.contentMode = UIViewContentModeScaleToFill;
                        imageView.backgroundColor = groundColor;
                        imageView.opaque = YES;
                        picture = imageView;
                        cacheImage = rendered;
                        cacheGround = groundColor;
                        source = @"launch storyboard";
                    } else {
                        renderFailed = YES;
                        LCNavLogF(@"[LCNav] cover launch storyboard render failed uuid=%@ name=%@ drew=%@ stats=%@",
                                  self.dataUUID, storyboardName,
                                  drew ? @"yes" : @"no",
                                  lc_pictureSampleDescription(sample));
                    }
                } else {
                    renderFailed = YES;
                }
            } @catch (NSException *exception) {
                renderFailed = YES;
                LCNavLogF(@"[LCNav] cover launch storyboard refused uuid=%@ name=%@ exception=%@",
                          self.dataUUID, storyboardName, exception.name);
            }
        } else if ([storyboardName isKindOfClass:NSString.class]
                   && [storyboardName length]) {
            // Declared, but no resource this host can stand:
            // a failure like a transparent render, not an
            // absence to cache over the declaration.
            renderFailed = YES;
            LCNavLogF(@"[LCNav] cover launch storyboard missing uuid=%@ name=%@",
                      self.dataUUID, storyboardName);
        }
    }

    // The dictionary, singular then the plural key's default
    // definition (whose launch keys stand flat in the
    // definition or nested under its own `UILaunchScreen`).
    if (!picture && bundle) {
        id launchScreen = idiomSuffix
            ? info[[@"UILaunchScreen" stringByAppendingString:idiomSuffix]] : nil;
        if (![launchScreen isKindOfClass:NSDictionary.class]) {
            launchScreen = info[@"UILaunchScreen"];
        }
        if (![launchScreen isKindOfClass:NSDictionary.class]) {
            NSDictionary *definition = lc_launchDefaultDefinition(
                info, idiomSuffix, @"UILaunchScreens",
                @"UILaunchScreenDefinitions",
                @"UIDefaultLaunchScreen",
                @"UILaunchScreenIdentifier");
            id nested = definition[@"UILaunchScreen"];
            launchScreen = [nested isKindOfClass:NSDictionary.class]
                ? nested : definition;
        }
        if ([launchScreen isKindOfClass:NSDictionary.class]) {
            NSDictionary *launch = launchScreen;
            UIColor *declaredColor = nil;
            id colorName = launch[@"UIColorName"];
            if ([colorName isKindOfClass:NSString.class] && [colorName length]) {
                declaredColor = [UIColor colorNamed:colorName
                                           inBundle:bundle
                     compatibleWithTraitCollection:trait];
            }
            // The dictionary standing at all is the launch
            // screen, empty included: the declared colour,
            // else the system background, either resolved
            // against this appearance -- never clear, which
            // was the transparent frame.
            UIColor *groundColor = [(declaredColor
                ?: UIColor.systemBackgroundColor)
                resolvedColorWithTraitCollection:trait];
            UIView *ground = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
            ground.backgroundColor = groundColor;
            ground.opaque = YES;
            ground.clipsToBounds = YES;
            id imageName = launch[@"UIImageName"];
            UIImage *image = nil;
            if ([imageName isKindOfClass:NSString.class] && [imageName length]) {
                image = [UIImage imageNamed:imageName
                                   inBundle:bundle
             compatibleWithTraitCollection:trait];
            }
            if (image) {
                UIImageView *imageView = [[UIImageView alloc] initWithImage:image];
                imageView.contentMode = UIViewContentModeCenter;
                imageView.clipsToBounds = YES;
                imageView.translatesAutoresizingMaskIntoConstraints = NO;
                [ground addSubview:imageView];
                id respectsSafeArea = launch[@"UIImageRespectsSafeAreaInsets"];
                BOOL safeArea = [respectsSafeArea respondsToSelector:@selector(boolValue)]
                    && [respectsSafeArea boolValue];
                UILayoutGuide *guide = safeArea ? ground.safeAreaLayoutGuide : nil;
                [NSLayoutConstraint activateConstraints:@[
                    [imageView.centerXAnchor constraintEqualToAnchor:
                        guide ? guide.centerXAnchor : ground.centerXAnchor],
                    [imageView.centerYAnchor constraintEqualToAnchor:
                        guide ? guide.centerYAnchor : ground.centerYAnchor],
                    [imageView.widthAnchor constraintLessThanOrEqualToAnchor:
                        guide ? guide.widthAnchor : ground.widthAnchor],
                    [imageView.heightAnchor constraintLessThanOrEqualToAnchor:
                        guide ? guide.heightAnchor : ground.heightAnchor],
                ]];
            }
            if (image) {
                // Rendered once at scale 1 and cached as a
                // bitmap, as the storyboard is: the live
                // constraint-held view could not be shared
                // between windows, and re-resolving the
                // colour and image on every open was the
                // repeat cost. The ground is opaque in the
                // render, exactly as it stood.
                [ground layoutIfNeeded];
                UIGraphicsImageRendererFormat *format =
                    [UIGraphicsImageRendererFormat preferredFormat];
                format.scale = 1.0;
                format.opaque = YES;
                UIGraphicsImageRenderer *renderer =
                    [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                UIImage *rendered = [renderer imageWithActions:
                    ^(UIGraphicsImageRendererContext *context) {
                        [ground drawViewHierarchyInRect:
                            CGRectMake(0, 0, size.width, size.height)
                                 afterScreenUpdates:YES];
                    }];
                if (rendered) {
                    cacheImage = rendered;
                    cacheGround = groundColor;
                    picture = lc_vendLaunchPicture(
                        @{@"image": rendered, @"ground": groundColor}, size);
                } else {
                    picture = ground;
                }
            } else {
                // A colour alone: no bitmap at all, the cached
                // ground vends as a plain opaque view.
                cacheGround = groundColor;
                picture = ground;
            }
            source = declaredColor ? @"UILaunchScreen colour"
                : image ? @"UILaunchScreen" : @"UILaunchScreen empty";
        }
    }

    if (!picture && bundle) {
        id launchImages = info[@"UILaunchImages"];
        if ([launchImages isKindOfClass:NSArray.class]) {
            BOOL landscape = size.width > size.height;
            UIImage *best = nil;
            CGFloat bestDistance = CGFLOAT_MAX;
            for (id entry in launchImages) {
                if (![entry isKindOfClass:NSDictionary.class]) continue;
                NSDictionary *entryDict = entry;
                id name = entryDict[@"UILaunchImageName"];
                if (![name isKindOfClass:NSString.class] || ![name length]) continue;
                id orientation = entryDict[@"UILaunchImageOrientation"];
                if ([orientation isKindOfClass:NSString.class]) {
                    BOOL entryLandscape =
                        [orientation localizedCaseInsensitiveContainsString:@"Landscape"];
                    BOOL entryPortrait =
                        [orientation localizedCaseInsensitiveContainsString:@"Portrait"];
                    if ((landscape && entryPortrait && !entryLandscape)
                        || (!landscape && entryLandscape && !entryPortrait)) {
                        continue;
                    }
                }
                CGSize imageSize = CGSizeZero;
                id sizeValue = entryDict[@"UILaunchImageSize"];
                if ([sizeValue isKindOfClass:NSString.class]) {
                    imageSize = CGSizeFromString(sizeValue);
                }
                UIImage *image = [UIImage imageNamed:name
                                            inBundle:bundle
                      compatibleWithTraitCollection:trait];
                if (!image) continue;
                CGFloat distance = imageSize.width >= 8 && imageSize.height >= 8
                    ? fabs(imageSize.width - size.width)
                        + fabs(imageSize.height - size.height)
                    : CGFLOAT_MAX - 1;
                if (distance < bestDistance) {
                    bestDistance = distance;
                    best = image;
                }
            }
            if (best) {
                LCPictureSample sample = lc_sampleUIImage(best);
                if (sample.sampled && sample.alphaMean > 8) {
                    // Downscaled to the window at scale 1 once,
                    // over the black ground it always stood on:
                    // the asset's own full-resolution bitmap is
                    // neither retained in the cache nor scaled
                    // by the compositor on every open.
                    UIGraphicsImageRendererFormat *format =
                        [UIGraphicsImageRendererFormat preferredFormat];
                    format.scale = 1.0;
                    format.opaque = YES;
                    UIGraphicsImageRenderer *renderer =
                        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                    UIImage *rendered = [renderer imageWithActions:
                        ^(UIGraphicsImageRendererContext *context) {
                            [UIColor.blackColor setFill];
                            UIRectFill(CGRectMake(0, 0, size.width, size.height));
                            [best drawInRect:CGRectMake(0, 0, size.width, size.height)];
                        }];
                    cacheImage = rendered ?: best;
                    cacheGround = UIColor.blackColor;
                    picture = lc_vendLaunchPicture(
                        @{@"image": cacheImage, @"ground": cacheGround}, size);
                    source = @"launch image";
                } else {
                    renderFailed = YES;
                    LCNavLogF(@"[LCNav] cover launch image render failed uuid=%@ stats=%@",
                              self.dataUUID,
                              lc_pictureSampleDescription(sample));
                }
            }
        }
    }

    // The answer stands cached across windows, failure
    // included: a declaration that would not render caches
    // as whatever answered behind it, the absence where
    // nothing did, so the next open pays neither the render
    // nor the retry. Only a picture with no bitmap or ground
    // to keep, and a missing bundle (installing the guest
    // must answer next open), stay uncached.
    BOOL cacheable = cacheKey && (!picture || cacheImage || cacheGround);
    if (cacheable) {
        NSMutableDictionary *entry = [NSMutableDictionary new];
        if (cacheImage) entry[@"image"] = cacheImage;
        if (cacheGround) entry[@"ground"] = cacheGround;
        NSUInteger cost = cacheImage
            ? (NSUInteger)(size.width * size.height * 4) : 0;
        [lc_launchPictureCache() setObject:entry forKey:cacheKey cost:cost];
    }
    self.lc_launchScreenPictureSize = size;
    self.lc_launchScreenPictureStyle = style;
    if (!picture) {
        // No launch declaration of the guest's own: none
        // stands, and none is synthesised.
        self.lc_launchScreenPictureView = nil;
        self.lc_launchScreenPictureAbsent = YES;
        LCNavLogF(@"[LCNav] cover launch picture uuid=%@ source=none bundle=%@ cached=%@ reason=%@",
                  self.dataUUID, bundle ? @"found" : @"missing",
                  cacheable ? @"yes" : @"no",
                  renderFailed ? @"render-failed" : @"no-declaration");
        return nil;
    }
    picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
        | UIViewAutoresizingFlexibleHeight;
    picture.userInteractionEnabled = NO;
    self.lc_launchScreenPictureView = picture;
    self.lc_launchScreenPictureAbsent = NO;
    LCNavLogF(@"[LCNav] cover launch picture uuid=%@ source=%@ bundle=%@ cached=%@%@",
              self.dataUUID, source, bundle ? @"found" : @"missing",
              cacheable ? @"yes" : @"no",
              renderFailed ? @" reason=render-failed-fallback" : @"");
    return picture;
}

/// This window's owning container folder, as a tri-state
/// (see LCSwitcherStillContainerState): known wherever a
/// folder named for the container stands under a probed
/// root, chosen among duplicates by plist app match, then
/// by newest still (LCSwitcherStillChooseFolder). The plist
/// and the bundle identifier are preference signals, never
/// gates: a container with no `LCContainerInfo.plist`, or
/// one naming the guest's original bundle id while the
/// running bundle carries the host's, is still this
/// window's container, and refusing it lost every still
/// kept in it. None standing under a running
/// window is external-unknown: a bookmark container stands
/// under none of these roots, the launch layer owns that
/// path and does not hand it to this window, and the still
/// is then not kept at all rather than kept in, or read
/// from, a stranger's folder. A dead window with no folder
/// standing is not-found.
- (LCSwitcherStillContainerState)lc_switcherStillContainerState:
        (NSString **)folderOut
        expectedAppIdentifier:(NSString **)expectedOut {
    if (folderOut) *folderOut = nil;
    if (expectedOut) *expectedOut = nil;
    if (!self.dataUUID.length) {
        LCNavLogF(@"[LCNav] switcher still container none uuid=(none) reason=no-data-uuid dead=%@",
                  self.lc_isDead ? @"yes" : @"no");
        return self.lc_isDead
            ? LCSwitcherStillContainerStateNotFound
            : LCSwitcherStillContainerStateExternalUnknown;
    }
    NSString *relative = self.appSceneVC.bundleId;
    NSString *bundleIdentifier = nil;
    if (relative.length
        && ![relative containsString:@"/"]
        && ![relative isEqualToString:@"."]
        && ![relative isEqualToString:@".."]) {
        BOOL isSharedApp = NO;
        NSBundle *bundle = [LCSharedUtils findBundleWithBundleId:relative
                                                   isSharedAppOut:&isSharedApp];
        bundleIdentifier = bundle.bundleIdentifier;
    }
    NSArray<NSString *> *candidates =
        LCSwitcherStillCandidateFolders(self.dataUUID);
    NSString *found = LCSwitcherStillChooseFolder(candidates,
                                                  bundleIdentifier);
    if (!found) {
        LCNavLogF(@"[LCNav] switcher still container none uuid=%@ candidates=0 bundleId=%@ dead=%@",
                  self.dataUUID, bundleIdentifier ?: @"(none)",
                  self.lc_isDead ? @"yes" : @"no");
        return self.lc_isDead
            ? LCSwitcherStillContainerStateNotFound
            : LCSwitcherStillContainerStateExternalUnknown;
    }
    NSString *plistApp = LCSwitcherStillFolderAppIdentifier(found);
    if (candidates.count > 1 || !plistApp
        || (bundleIdentifier.length
            && ![plistApp isEqualToString:bundleIdentifier])) {
        LCNavLogF(@"[LCNav] switcher still container known uuid=%@ candidates=%lu chosenIndex=%lu plistApp=%@ bundleId=%@",
                  self.dataUUID, (unsigned long)candidates.count,
                  (unsigned long)[candidates indexOfObject:found],
                  plistApp ?: @"(none)",
                  bundleIdentifier ?: @"(none)");
    }
    if (folderOut) *folderOut = found;
    if (expectedOut) *expectedOut = plistApp ?: bundleIdentifier;
    return LCSwitcherStillContainerStateKnown;
}

/// The owning container folder alone, for the switcher
/// card: a running guest's card asks the disk tier for
/// this folder by name instead of probing by uuid, so the
/// card and this window can never resolve the container
/// to different roots. Nil where no probed folder stands
/// (a bookmark container); the card then probes by uuid,
/// which answers the same nil there.
- (NSString *)lc_switcherStillContainerFolderPath {
    NSString *folder = nil;
    LCSwitcherStillContainerState state =
        [self lc_switcherStillContainerState:&folder
                       expectedAppIdentifier:NULL];
    return state == LCSwitcherStillContainerStateKnown ? folder : nil;
}

/// Whether a data wipe has retired this window's pictures:
/// set by `lc_wipeCachedPictures`, standing for the
/// window's life. The guest process in it still holds the
/// wiped state in memory, so no capture of it is cached,
/// cloned or persisted again -- a transient close picture
/// may still be taken for the animation alone. A fresh
/// window after relaunch starts unblocked.
- (BOOL)lc_pictureWipeBlocked {
    return [objc_getAssociatedObject(self, LCPictureWipeBlockedKey)
        boolValue];
}

- (void)lc_setPictureWipeBlocked {
    objc_setAssociatedObject(self, LCPictureWipeBlockedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// The newest real memory picture's capture moment (see the
/// header): each tier counts only where its picture stands
/// and verifies real, so a black frame's fresh stamp cannot
/// outrank an older good disk still in a caller's freshness
/// comparison -- that comparison is the disk still's way
/// back onto a card or cover a black memory frame took.
- (NSTimeInterval)lc_memoryPictureCaptureTime {
    NSTimeInterval newest = 0;
    if (lc_samplePictureView(self.lc_switcherPictureView).hasRealPicture) {
        newest = MAX(newest, lc_cloneCaptureTime(self));
    }
    if (lc_samplePictureView(self.lastZoomSnapshotView).hasRealPicture) {
        newest = MAX(newest, lc_lastZoomCaptureTime(self));
    }
    return newest;
}

/// Whether the guest already stands held, for capture (see
/// the internal header). The standing signal is the reliable
/// read: it is set on every transition the guest is told,
/// plain held and held-inactive alike -- the commit capture
/// lands while held-inactive still stands where the finger's
/// pause could not deactivate, and a resign mask is possible
/// from either word. The scene hold flag beside it covers a
/// signal whose registration failed and so never stood.
/// Maximized only, as the hold itself is: a window since
/// shrunk to small is not held, and its minimize capture
/// stores its clone whole.
- (BOOL)lc_guestIsBackgroundHeldForPictureCapture {
    if (!self.isMaximized) return NO;
    if (self.zoomPauseHoldIsBackground) return YES;
    NSNumber *standing =
        objc_getAssociatedObject(self, LCGuestBackgroundSignalKey);
    uint64_t base = lc_guest_background_base_state(
        standing.unsignedLongLongValue);
    return standing && (base == LC_GUEST_BACKGROUND_STATE_HELD
        || base == LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE);
}

/// The disk still for the cover, asked for off the main queue
/// (the store decodes and verifies there) and installed on
/// arrival where it is fresher than every real picture in
/// memory: a privacy-masked recapture persists after the
/// clear tiers were taken, and a shed memory tier leaves
/// the file the only frame standing -- and where memory
/// holds only a black frame, the disk still
/// is the picture that takes the cover back. Freshness is
/// the file's modification time against the memory tiers'
/// capture moments, never bounds: the old guard, a usable
/// lastZoom picture answering the load whole, is how a black
/// frame blocked the good still behind it indefinitely. One
/// load at a time; a shed meanwhile retires it by generation.
/// A still that lands while the cover's picture stands hidden
/// under the live window is cached for the next open instead
/// of being swapped in under a running guest.
- (void)lc_loadDiskStillForCoverIfNeeded {
    if (self.lc_coverStillLoadInFlight || !self.dataUUID.length
        || [self lc_pictureWipeBlocked]) {
        return;
    }
    self.lc_coverStillLoadInFlight = YES;
    NSUInteger generation = self.lc_coverStillLoadGeneration;
    __weak typeof(self) weakSelf = self;
    NSString *containerFolder = nil;
    NSString *expectedAppIdentifier = nil;
    LCSwitcherStillContainerState containerState =
        [self lc_switcherStillContainerState:&containerFolder
                       expectedAppIdentifier:&expectedAppIdentifier];
    [LCSwitcherStillStore lc_loadStillImageForDataUUID:self.dataUUID
                                   containerFolderPath:containerFolder
                                        containerState:containerState
                                 expectedAppIdentifier:expectedAppIdentifier
                                            completion:^(UIImage *image, NSDate *mtime) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.lc_coverStillLoadInFlight = NO;
        if (!image || [strongSelf lc_pictureWipeBlocked]
            || generation != strongSelf.lc_coverStillLoadGeneration) {
            return;
        }
        // Judged again on arrival, not at the ask: a fresh
        // capture landing while the load queued is newer than
        // the file and stands whole. No real memory picture
        // reads as moment 0, so any verified disk still
        // installs over a black or missing tier.
        NSTimeInterval memoryTime =
            [strongSelf lc_memoryPictureCaptureTime];
        NSTimeInterval diskTime = mtime.timeIntervalSince1970;
        if (diskTime <= memoryTime) {
            LCNavLogF(@"[LCNav] cover disk still skipped uuid=%@ reason=not-newer mtimeAgeSec=%.1f memoryAgeSec=%.1f",
                      strongSelf.dataUUID,
                      [NSDate date].timeIntervalSince1970 - diskTime,
                      memoryTime > 0
                          ? [NSDate date].timeIntervalSince1970 - memoryTime
                          : -1);
            return;
        }
        UIImageView *picture = [[UIImageView alloc]
            initWithFrame:CGRectMake(0, 0, image.size.width, image.size.height)];
        picture.image = image;
        picture.contentMode = UIViewContentModeScaleToFill;
        picture.autoresizingMask = UIViewAutoresizingNone;
        strongSelf.lastZoomSnapshotView = picture;
        lc_setLastZoomCaptureTime(strongSelf,
            diskTime > 0 ? diskTime
                         : [NSDate date].timeIntervalSince1970);
        // A real still stands now; the launch picture's cache
        // goes (a cover showing it holds its own copy until
        // the swap below, or its hide gate lands).
        lc_dropLaunchScreenPicture(strongSelf);
        LCZoomSnapshotViewController *cover = strongSelf.zoomSnapshotVC;
        BOOL swapped = NO;
        // No picture on the cover reads as hidden, and at
        // rest that is the live guest showing -- but
        // mid-entrance it is a guest with no still and no
        // launch picture of its own, standing on the
        // cover's black container ground, and this still
        // is the picture that entrance
        // should grow. A live swap's entrance is the one
        // exception: its cover stands transparent over the
        // live window on the glass, and swapping this still
        // onto it would cover that window with an older
        // frame until adoption -- cached above is where it
        // belongs, for the next entrance that needs it.
        if (cover && (!cover.isSnapshotHidden
                      || (strongSelf.zoomPresenting
                          && !cover.entranceWasLiveSwap))) {
            // The swap is no longer launch-picture-only. The
            // install above already proved this still fresher
            // than every real memory picture, and the cover's
            // standing picture is one of those, the launch
            // screen, or a black frame no tier would answer
            // for -- in each case the fresher verified still
            // is what the cover should show, where the old
            // launch-only swap left a black lastZoom standing
            // on the glass with the good still cached behind
            // it -- or no picture at all, where the guest
            // declared no launch screen. A hidden snapshot
            // at rest is the live guest showing: cached
            // above, never swapped under it.
            BOOL wasLaunchScreen = cover.snapshotIsLaunchScreen;
            strongSelf.lc_lastCoverPictureWasLaunchScreen = NO;
            [cover updateSnapshot:picture isLaunchScreen:NO];
            swapped = YES;
            // The entrance already landed and its gate was
            // counting over the old picture: the still stands
            // under the live window now, so the gate counts
            // over it instead. Mid-entrance, the finish's own
            // restore starts the gate.
            if (!strongSelf.zoomPresenting) {
                [cover hideSnapshotAfterLiveRestore];
            }
            LCNavLogF(@"[LCNav] cover disk still installed on arrival uuid=%@ mtimeAgeSec=%.1f swapped=yes wasLaunchScreen=%@",
                      strongSelf.dataUUID,
                      [NSDate date].timeIntervalSince1970 - diskTime,
                      wasLaunchScreen ? @"yes" : @"no");
        }
        if (!swapped) {
            LCNavLogF(@"[LCNav] cover disk still installed on arrival uuid=%@ mtimeAgeSec=%.1f swapped=no",
                      strongSelf.dataUUID,
                      [NSDate date].timeIntervalSince1970 - diskTime);
        }
    }];
}

/// A disk still a card just installed, adopted into this
/// window's memory tiers in the same breath: the clone and
/// the zoom picture both, as two image views over the one
/// shared bitmap, stamped at the file's own moment. The
/// card alone holding the still was not enough -- a
/// masked still persisted while the clear pre-resign
/// frame still stood in clone and lastZoom would let the
/// next card or cover raised from memory cover the mask
/// with the clear picture again.
/// Adopted whole, every tier answers the same frame the
/// disk does. Only where the file is newer than every real
/// memory picture (the card arbitrated against its own
/// standing picture; a fresh capture may have landed
/// since, and it stands), never over a wiped window, and
/// only a verified real picture adopts. NSNumber for the
/// moment because the one caller is Swift across a header
/// this file does not own.
- (void)lc_adoptCardDiskStill:(UIImage *)image
                   capturedAt:(NSNumber *)capturedAt {
    if (!image || image.size.width < 8 || image.size.height < 8
        || [self lc_pictureWipeBlocked]) {
        return;
    }
    if (!lc_sampleUIImage(image).hasRealPicture) return;
    NSTimeInterval diskTime = capturedAt.doubleValue;
    NSTimeInterval memoryTime = [self lc_memoryPictureCaptureTime];
    if (diskTime > 0 && memoryTime > 0 && diskTime <= memoryTime) {
        LCNavLogF(@"[LCNav] card disk still adopt skipped uuid=%@ reason=not-newer mtimeAgeSec=%.1f memoryAgeSec=%.1f",
                  self.dataUUID,
                  [NSDate date].timeIntervalSince1970 - diskTime,
                  [NSDate date].timeIntervalSince1970 - memoryTime);
        return;
    }
    NSTimeInterval stamp = diskTime > 0 ? diskTime
        : [NSDate date].timeIntervalSince1970;
    for (int tier = 0; tier < 2; tier++) {
        UIImageView *picture = [[UIImageView alloc]
            initWithFrame:CGRectMake(0, 0, image.size.width,
                                     image.size.height)];
        picture.image = image;
        picture.contentMode = UIViewContentModeScaleToFill;
        picture.autoresizingMask = UIViewAutoresizingNone;
        if (tier == 0) {
            self.lc_switcherPictureView = picture;
            lc_setCloneCaptureTime(self, stamp);
        } else {
            self.lastZoomSnapshotView = picture;
            lc_setLastZoomCaptureTime(self, stamp);
        }
    }
    // A real still stands in both tiers now; the launch
    // picture's cache goes with it, as at every still door.
    lc_dropLaunchScreenPicture(self);
    LCNavLogF(@"[LCNav] card disk still adopted uuid=%@ tiers=clone+lastZoom mtimeAgeSec=%.1f",
              self.dataUUID,
              [NSDate date].timeIntervalSince1970 - stamp);
}

/// The cover picture when no fresh capture can be taken -- a
/// hidden scene (reopening, cold) or a capture that came back
/// blank: the last zoom still, then a copy of the switcher
/// clone (the clone itself stays for the card), then the disk
/// still on its way in, with the guest's own launch screen
/// standing until it lands. Every memory tier is verified
/// against its own bitmap here, not its bounds: a black tier
/// is skipped whole -- left standing in its slot, where a
/// later verified capture replaces it, but never handed out
/// and never allowed to block the tiers behind it. The disk
/// load is asked for on every path, real picture or not,
/// because the still on disk may be fresher than
/// the memory picture being handed out (a masked
/// recapture persisted past it); the load installs
/// only where its modification time proves that. Where no
/// tier answers and the guest declared no launch picture of
/// its own, nil: no picture stands, and the cover's own
/// black container ground -- not a launch picture -- is
/// what the transition scales until a real frame lands.
- (UIView * _Nullable)lc_cachedCoverPicture {
    if ([self lc_pictureWipeBlocked]) {
        // Wiped: no cached tier answers, disk included --
        // the guest's own launch picture stands, as cold,
        // and where it has none, no picture stands.
        UIView *launch = [self lc_launchScreenPicture];
        self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
        return launch;
    }
    LCPictureSample lastZoomSample =
        lc_samplePictureView(self.lastZoomSnapshotView);
    if (lastZoomSample.hasRealPicture) {
        [self lc_loadDiskStillForCoverIfNeeded];
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return self.lastZoomSnapshotView;
    }
    if (lc_pictureIsUsable(self.lastZoomSnapshotView)) {
        LCNavLogF(@"[LCNav] cover cached picture skipped uuid=%@ layer=lastZoom reason=not-real stats=%@",
                  self.dataUUID,
                  lc_pictureSampleDescription(lastZoomSample));
    }
    LCPictureSample cloneSample = {0};
    UIView *copy = lc_copyOfPicture(self.lc_switcherPictureView,
                                    &cloneSample);
    if (copy) {
        self.lastZoomSnapshotView = copy;
        // The copy is the clone's frame, so it carries the
        // clone's capture moment, not this breath's: stamping
        // it now would outrank a still persisted after
        // the clone but before this cover.
        lc_setLastZoomCaptureTime(self, lc_cloneCaptureTime(self));
        [self lc_loadDiskStillForCoverIfNeeded];
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return copy;
    }
    if (lc_pictureIsUsable(self.lc_switcherPictureView)) {
        LCNavLogF(@"[LCNav] cover cached picture skipped uuid=%@ layer=clone reason=not-real stats=%@",
                  self.dataUUID,
                  lc_pictureSampleDescription(cloneSample));
    }
    [self lc_loadDiskStillForCoverIfNeeded];
    UIView *launch = [self lc_launchScreenPicture];
    self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
    return launch;
}

/// A picture of the guest scene as it is this instant, and the window's one
/// cached snapshot from here on. The scene view alone, which is full-bleed in
/// every state: no traffic lights, no sensor strips, no scrim can be in it by
/// construction, and nothing has to be hidden to take it — hiding the strip
/// that owns the closing gesture, even for a synchronous instant, is how that
/// gesture gets cancelled. A hidden or empty scene keeps the last picture
/// rather than replacing it with a blank -- and where no last
/// picture stands (cold, cap-terminated, shed, consumed), the
/// fallback chain in `lc_cachedCoverPicture` answers -- nil
/// where no tier and no launch picture of the guest's own
/// stands, never a synthesised ground. The snapshot actually taken
/// is verified against its own bitmap before it may replace
/// the standing picture: the gate pictured a different frame
/// a breath earlier, and a frame that turned black or masked
/// between the two is refused here, however the gate read.
/// Where the guest already stands background-held, a verified
/// frame may refresh this cover picture alone -- the clone
/// and disk still were captured before the hold, and a
/// post-hold frame, mask and all, must never overwrite them.
- (UIView * _Nullable)lc_captureZoomSnapshot {
    UIView *scene = self.appSceneVC.view;
    if (!scene || self.view.hidden || scene.hidden
        || scene.bounds.size.width < 8 || scene.bounds.size.height < 8) {
        UIView *cached = [self lc_cachedCoverPicture];
        LCNavLogF(@"[LCNav] capture door=zoom uuid=%@ gateStats=(none) storedStats=(none) action=%@ reason=no-scene",
                  self.dataUUID,
                  self.lc_lastCoverPictureWasLaunchScreen
                      ? @"refused" : @"keptOld");
        return cached;
    }
    // A blank frame is not a capture: uniform black/white,
    // transparent or no contents keeps the cached picture
    // standing whole -- lastZoom, clone and the disk still
    // are none of them replaced by nothing pictured.
    NSString *gateStats = nil;
    if (![self lc_liveSceneGateHasRealPicture:&gateStats]) {
        UIView *cached = [self lc_cachedCoverPicture];
        LCNavLogF(@"[LCNav] capture door=zoom uuid=%@ gateStats=%@ storedStats=(none) action=%@ reason=gate-blank",
                  self.dataUUID, gateStats,
                  self.lc_lastCoverPictureWasLaunchScreen
                      ? @"refused" : @"keptOld");
        return cached;
    }
    NSTimeInterval capturedAt = [NSDate date].timeIntervalSince1970;
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    LCPictureSample storedSample = lc_samplePictureView(snapshot);
    if (!storedSample.hasRealPicture) {
        // The gate passed its frame and this one is not a
        // picture: the standing tiers keep their places whole.
        UIView *cached = [self lc_cachedCoverPicture];
        LCNavLogF(@"[LCNav] capture door=zoom uuid=%@ gateStats=%@ storedStats=%@ action=%@ reason=stored-not-real",
                  self.dataUUID, gateStats,
                  lc_pictureSampleDescription(storedSample),
                  self.lc_lastCoverPictureWasLaunchScreen
                      ? @"refused" : @"keptOld");
        return cached;
    }
    if ([self lc_pictureWipeBlocked]) {
        // Transient only, for the close animation in hand:
        // never cached, cloned or persisted (see
        // lc_pictureWipeBlocked).
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        LCNavLogF(@"[LCNav] capture door=zoom uuid=%@ gateStats=%@ storedStats=%@ action=stored transient=yes",
                  self.dataUUID, gateStats,
                  lc_pictureSampleDescription(storedSample));
        return snapshot;
    }
    self.lc_lastCoverPictureWasLaunchScreen = NO;
    if ([self lc_guestIsBackgroundHeldForPictureCapture]) {
        // Held, this frame was pictured after the resign
        // word, and however real it samples -- a privacy mask
        // is a logo on black, which samples real -- it is not
        // the app as the hand left it. It is handed back for
        // the cover in hand (the close shrink animates what
        // is on the glass), but it stores no clone, persists
        // nothing, and takes the cached zoom slot only where
        // no real picture stands in either memory tier: the
        // pre-hold clone is the reopen picture, and letting a
        // held frame replace it -- slot or fresh stamp alike
        // -- is how the good picture was overwritten three
        // times over (the cards' commit, a code dismissal,
        // cleanup) and the reopen stood on black with a logo.
        // Where it does take the slot, it takes no stamp, so
        // a still on disk, whenever it was written,
        // still outranks it and swaps in on arrival.
        BOOL slotUpdated = NO;
        if (!lc_samplePictureView(self.lc_switcherPictureView)
                .hasRealPicture
            && !lc_samplePictureView(self.lastZoomSnapshotView)
                .hasRealPicture) {
            self.lastZoomSnapshotView = snapshot;
            lc_setLastZoomCaptureTime(self, 0);
            lc_dropLaunchScreenPicture(self);
            slotUpdated = YES;
        }
        LCNavLogF(@"[LCNav] capture door=zoom uuid=%@ gateStats=%@ storedStats=%@ action=stored held=yes slotUpdated=%@",
                  self.dataUUID, gateStats,
                  lc_pictureSampleDescription(storedSample),
                  slotUpdated ? @"yes" : @"no");
        return snapshot;
    }
    self.lastZoomSnapshotView = snapshot;
    lc_setLastZoomCaptureTime(self, capturedAt);
    // A fresh still stands; the launch picture's cache goes
    // with it (a cover showing it holds its own copy).
    lc_dropLaunchScreenPicture(self);
    LCNavLogF(@"[LCNav] capture door=zoom uuid=%@ gateStats=%@ storedStats=%@ action=stored held=no",
              self.dataUUID, gateStats,
              lc_pictureSampleDescription(storedSample));
    [self lc_storeSwitcherCloneFromScene:scene
                                    door:@"clone"
                               gateStats:gateStats];
    return snapshot;
}

/// The switcher's clone, of the scene itself at this instant
/// (a snapshot of a snapshot view can come back empty), never
/// put in any hierarchy. Only a verified one replaces the
/// last: the actual bitmap that would stand in memory and on
/// disk is sampled before either tier moves, so a black or
/// masked frame keeps the standing clone whole and writes
/// nothing. The same clone is kept on disk under the memory
/// tier (LCSwitcherStillStore): only here, where a new clone
/// really was stored -- a capture that stood on the last
/// picture writes nothing, so the file is always the last
/// scene actually pictured, never a re-encode of a standing
/// still. Handed over as an image
/// and encoded on the store's queue; this breath pays the
/// wrapping (or, where wrapping cannot answer, the render
/// fallback) alone. NO where no verified clone could be
/// taken and the standing picture was left.
- (BOOL)lc_storeSwitcherCloneFromScene:(UIView *)scene
                                  door:(NSString *)door
                             gateStats:(NSString * _Nullable)gateStats {
    NSTimeInterval capturedAt = [NSDate date].timeIntervalSince1970;
    UIView *clone = [scene snapshotViewAfterScreenUpdates:NO];
    if (clone.bounds.size.width < 8 || clone.bounds.size.height < 8) {
        LCNavLogF(@"[LCNav] capture door=%@ uuid=%@ gateStats=%@ storedStats=(none) action=%@ reason=unusable-snapshot",
                  door, self.dataUUID, gateStats ?: @"(none)",
                  self.lc_switcherPictureView ? @"keptOld" : @"refused");
        return NO;
    }
    clone.autoresizingMask = UIViewAutoresizingNone;
    // Retained at card resolution, not the glass's (see
    // lc_downscaledSwitcherPicture); the zoom picture stays
    // full resolution for the entrance.
    UIView *picture = lc_downscaledSwitcherPicture(clone);
    // The image is the bitmap both tiers would hold -- the
    // downscaler's redraw, a raw clone's contents wrapped, or
    // the render fallback where the contents are no plain
    // CGImage -- and it is verified as that bitmap, not on
    // the gate's earlier frame and not on bounds. No image
    // at all is unverifiable and stores nothing.
    UIImage *still = lc_imageFromSwitcherPicture(picture);
    LCPictureSample storedSample = lc_sampleUIImage(still);
    if (!still || !storedSample.hasRealPicture) {
        LCNavLogF(@"[LCNav] capture door=%@ uuid=%@ gateStats=%@ storedStats=%@ action=%@ reason=stored-not-real",
                  door, self.dataUUID, gateStats ?: @"(none)",
                  lc_pictureSampleDescription(storedSample),
                  self.lc_switcherPictureView ? @"keptOld" : @"refused");
        return NO;
    }
    self.lc_switcherPictureView = picture;
    lc_setCloneCaptureTime(self, capturedAt);
    NSString *containerFolder = nil;
    NSString *expectedAppIdentifier = nil;
    LCSwitcherStillContainerState containerState =
        [self lc_switcherStillContainerState:&containerFolder
                       expectedAppIdentifier:&expectedAppIdentifier];
    [LCSwitcherStillStore lc_persistStillImage:still
                                 forDataUUID:self.dataUUID
                         containerFolderPath:containerFolder
                              containerState:containerState
                       expectedAppIdentifier:expectedAppIdentifier];
    LCNavLogF(@"[LCNav] capture door=%@ uuid=%@ gateStats=%@ storedStats=%@ action=stored",
              door, self.dataUUID, gateStats ?: @"(none)",
              lc_pictureSampleDescription(storedSample));
    return YES;
}

/// The card's still, captured before the guest is told it is
/// being taken away -- the one order that pictures the app as
/// the hand left it. Every door that signals held first and
/// captured after read whatever the resign left behind: a
/// privacy mask, a paused UI, a video's black frame, which
/// the blank refusal then quite rightly rejected, and the
/// card stood plain (or a still from an earlier
/// trip). iOS takes its switcher snapshot as the app leaves,
/// before the app can cover itself; this is that instant for
/// the edge finger and for a code dismissal alike. Only the
/// clone and its disk still are taken -- the cover's own
/// picture is the zoom's to capture at its commit, and
/// replacing it under a standing cover is a change nobody
/// asked for. The cost is one snapshot and the @2x downscale
/// on the finger's breath, the encode coalesced onto the
/// store's utility queue; a spring-back wastes that much and
/// no more, and what it leaves behind is a fresher clone, not
/// a wrong one -- the blank refusal still protects the
/// standing picture whole. Repeated edge fingers inside two
/// seconds stand on the clone already taken: the frame has
/// barely moved, and the gesture's first frames are not the
/// place to spend a full-screen redraw twice. Maximized only:
/// a small or split window is never signalled held, its card
/// picture is captured at its own minimize, and nothing here
/// may pause or picture one by mistake.
- (void)lc_captureSwitcherStillBeforeBackgroundHold {
    if (!self.isMaximized || [self lc_pictureWipeBlocked]) {
        LCNavLogF(@"[LCNav] capture door=preHold uuid=%@ action=refused reason=%@",
                  self.dataUUID,
                  self.isMaximized ? @"wipe-blocked" : @"not-maximized");
        return;
    }
    UIView *scene = self.appSceneVC.view;
    if (!scene || self.view.hidden || scene.hidden
        || scene.bounds.size.width < 8
        || scene.bounds.size.height < 8) {
        LCNavLogF(@"[LCNav] capture door=preHold uuid=%@ action=refused reason=no-scene sceneHidden=%@ shellHidden=%@",
                  self.dataUUID, scene.hidden ? @"yes" : @"no",
                  self.view.hidden ? @"yes" : @"no");
        return;
    }
    static const void *stillCaptureKey = &stillCaptureKey;
    NSTimeInterval now = CACurrentMediaTime();
    NSNumber *last = objc_getAssociatedObject(self, stillCaptureKey);
    if (last && now - last.doubleValue < 2.0
        && lc_samplePictureView(self.lc_switcherPictureView)
            .hasRealPicture) {
        LCNavLogF(@"[LCNav] capture door=preHold uuid=%@ action=keptOld reason=throttled ageSec=%.2f",
                  self.dataUUID, now - last.doubleValue);
        return;
    }
    // The gate is a reading, not a veto: it samples an
    // earlier frame than the clone stores, and windows
    // whose contents are no plain CGImage read blank at
    // the gate however real the clone's own bitmap is.
    // The store verifies the actual bitmap it would keep;
    // that verdict alone decides, the gate stats ride the
    // log line either way.
    NSString *gateStats = nil;
    [self lc_liveSceneGateHasRealPicture:&gateStats];
    if ([self lc_storeSwitcherCloneFromScene:scene
                                        door:@"preHold"
                                   gateStats:gateStats]) {
        objc_setAssociatedObject(self, stillCaptureKey, @(now),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

/// The guest covered itself with a privacy mask on
/// resigning (its word, see
/// LC_GUEST_PRIVACY_MASKED_NOTIFICATION_PREFIX in utils.h):
/// the clear still captured before the hold must not stand
/// on the card, or the mask was for nothing. The host --
/// the still's only capturer -- answers in this breath:
/// recapture the masked scene over the clone and its disk
/// still where the scene can still be pictured, and where
/// it cannot (parked, hidden, or a flat opaque mask the
/// sampler rightly refuses as no real picture) replace
/// every tier with a blurred rendering of the standing
/// picture, persisted the same way, so no tier -- clone,
/// zoom picture, disk, a later tombstone -- can hand the
/// clear interface back. The masked flag stands beside
/// that for the card's own blur, which covers the race a
/// card already standing clear when the word lands. One
/// answer per spell: the flag is the record, and the
/// clear (or the guest's own 0) takes it down.
static const void *LCGuestPrivacyMaskedKey =
    &LCGuestPrivacyMaskedKey;
static const void *LCGuestPrivacyListenerKey =
    &LCGuestPrivacyListenerKey;

- (BOOL)lc_guestPrivacyMasked {
    return [objc_getAssociatedObject(self,
        LCGuestPrivacyMaskedKey) boolValue];
}

- (void)lc_setGuestPrivacyMasked:(BOOL)masked {
    objc_setAssociatedObject(self, LCGuestPrivacyMaskedKey,
        masked ? @YES : nil,
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// The listener, stood once per window before the first
/// held word (lc_signalGuestBackgroundState) and read
/// standing at registration, so a mask word posted before
/// this window existed -- a guest relaunched into a hold,
/// say -- is still answered. Main queue, like every
/// capture door it may call.
- (void)lc_ensureGuestPrivacyMaskListener {
    if (!self.dataUUID.length
        || objc_getAssociatedObject(self,
               LCGuestPrivacyListenerKey)) {
        return;
    }
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_PRIVACY_MASKED_NOTIFICATION_PREFIX,
        self.dataUUID];
    __weak typeof(self) weakSelf = self;
    int token = 0;
    if (notify_register_dispatch(name.UTF8String, &token,
            dispatch_get_main_queue(), ^(int receivedToken) {
        uint64_t state = 0;
        if (notify_get_state(receivedToken, &state)
                == NOTIFY_STATUS_OK) {
            [weakSelf lc_guestPrivacyMaskWord:state != 0];
        }
    }) != NOTIFY_STATUS_OK) {
        LCNavLogF(@"[LCNav] guest privacy listener failed uuid=%@",
                  self.dataUUID);
        return;
    }
    objc_setAssociatedObject(self, LCGuestPrivacyListenerKey,
        @(token), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    uint64_t state = 0;
    if (notify_get_state(token, &state) == NOTIFY_STATUS_OK
        && state != 0) {
        [self lc_guestPrivacyMaskWord:YES];
    }
}

- (void)lc_guestPrivacyMaskWord:(BOOL)masked {
    if (!masked) {
        [self lc_setGuestPrivacyMasked:NO];
        return;
    }
    if ([self lc_guestPrivacyMasked]) return;
    [self lc_setGuestPrivacyMasked:YES];
    LCNavLogF(@"[LCNav] guest privacy masked uuid=%@ bundle=%@",
              self.dataUUID, self.appSceneVC.bundleId);
    [self lc_recaptureSwitcherStillForPrivacyMask];
}

/// A picture blurred past reading: shrunk to a thumbnail
/// and drawn back up with interpolation, which destroys
/// text and detail whole without a filter pipeline on the
/// capture breath. Same size and scale as it came in, so
/// every tier lays it out as it laid out the clear frame.
- (UIImage *)lc_blurredPrivacyImage:(UIImage *)image {
    CGSize size = image.size;
    if (size.width < 8 || size.height < 8) return nil;
    CGSize small = CGSizeMake(MAX(8, size.width / 24),
                              MAX(8, size.height / 24));
    UIGraphicsImageRendererFormat *smallFormat =
        [UIGraphicsImageRendererFormat preferredFormat];
    smallFormat.scale = 1;
    smallFormat.opaque = YES;
    UIImage *thumbnail = [[[UIGraphicsImageRenderer alloc]
        initWithSize:small format:smallFormat]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [UIColor.blackColor setFill];
            UIRectFill(CGRectMake(0, 0, small.width, small.height));
            [image drawInRect:CGRectMake(0, 0,
                                         small.width, small.height)];
        }];
    if (!thumbnail) return nil;
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = image.scale > 0 ? image.scale : 1;
    format.opaque = YES;
    return [[[UIGraphicsImageRenderer alloc]
        initWithSize:size format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextSetInterpolationQuality(context.CGContext,
                                             kCGInterpolationHigh);
            [thumbnail drawInRect:CGRectMake(0, 0,
                                             size.width, size.height)];
        }];
}

- (void)lc_recaptureSwitcherStillForPrivacyMask {
    if ([self lc_pictureWipeBlocked]) return;
    UIView *scene = self.appSceneVC.view;
    // The masked scene itself first, while it can still be
    // pictured: the mask the app stood is the honest card,
    // blur, logo and all. The store verifies the bitmap it
    // would keep, so a flat opaque cover answers NO here
    // and the blurred tier below stands instead -- never
    // the clear frame either way.
    if (scene && !self.view.hidden && !scene.hidden
        && scene.bounds.size.width >= 8
        && scene.bounds.size.height >= 8
        && [self lc_storeSwitcherCloneFromScene:scene
                                           door:@"privacyMask"
                                      gateStats:nil]) {
        // The zoom tier answers the same masked frame, so
        // a cover raised from memory cannot show clear
        // over the masked card.
        UIView *copy = lc_copyOfPicture(
            self.lc_switcherPictureView, NULL);
        if (copy) {
            self.lastZoomSnapshotView = copy;
            lc_setLastZoomCaptureTime(self,
                lc_cloneCaptureTime(self));
        }
        LCNavLogF(@"[LCNav] guest privacy recaptured uuid=%@ source=scene",
                  self.dataUUID);
        return;
    }
    UIImage *standing = lc_imageFromSwitcherPicture(
        self.lc_switcherPictureView)
        ?: lc_imageFromSwitcherPicture(
               self.lastZoomSnapshotView);
    UIImage *blurred = standing
        ? [self lc_blurredPrivacyImage:standing] : nil;
    if (!blurred) {
        // Nothing to blur and no scene to picture: the
        // tiers go whole rather than stand clear, and the
        // disk still with them. The card stands its dark
        // ground under its blur, which leaks nothing.
        self.lc_switcherPictureView = nil;
        self.lastZoomSnapshotView = nil;
        lc_setCloneCaptureTime(self, 0);
        lc_setLastZoomCaptureTime(self, 0);
        NSString *containerFolder = nil;
        NSString *expectedAppIdentifier = nil;
        LCSwitcherStillContainerState containerState =
            [self lc_switcherStillContainerState:&containerFolder
                           expectedAppIdentifier:&expectedAppIdentifier];
        [LCSwitcherStillStore lc_deleteStillForDataUUID:self.dataUUID
                                    containerFolderPath:containerFolder
                                         containerState:containerState
                                  expectedAppIdentifier:expectedAppIdentifier];
        LCNavLogF(@"[LCNav] guest privacy recaptured uuid=%@ source=none tiers=dropped",
                  self.dataUUID);
        return;
    }
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    for (int tier = 0; tier < 2; tier++) {
        UIImageView *picture = [[UIImageView alloc]
            initWithFrame:CGRectMake(0, 0, blurred.size.width,
                                     blurred.size.height)];
        picture.image = blurred;
        picture.contentMode = UIViewContentModeScaleToFill;
        picture.autoresizingMask = UIViewAutoresizingNone;
        if (tier == 0) {
            self.lc_switcherPictureView = picture;
            lc_setCloneCaptureTime(self, now);
        } else {
            self.lastZoomSnapshotView = picture;
            lc_setLastZoomCaptureTime(self, now);
        }
    }
    lc_dropLaunchScreenPicture(self);
    NSString *containerFolder = nil;
    NSString *expectedAppIdentifier = nil;
    LCSwitcherStillContainerState containerState =
        [self lc_switcherStillContainerState:&containerFolder
                       expectedAppIdentifier:&expectedAppIdentifier];
    [LCSwitcherStillStore lc_persistStillImage:blurred
                                 forDataUUID:self.dataUUID
                         containerFolderPath:containerFolder
                              containerState:containerState
                       expectedAppIdentifier:expectedAppIdentifier];
    LCNavLogF(@"[LCNav] guest privacy recaptured uuid=%@ source=blurred-standing",
              self.dataUUID);
}

/// The live scene's content read, sampled once for both
/// questions asked of it: the card handoff's dissolve gate
/// (`lc_liveSceneIsUniformBlack`) and the cover picture's hide
/// gate (`lc_liveSceneHasRealPicture`). A server snapshot of
/// the scene view, sampled by the one picture sampler: the
/// snapshot is the render server's own picture of the remote
/// layers, decoder layer included -- the black stretch
/// composites into it exactly as it composites onto the
/// glass, which is what makes this a content signal and not
/// a clock. NO where no usable picture can be taken at all
/// (a hidden scene, no contents): that proves nothing about
/// black, and it is not a real picture either.
- (BOOL)lc_sampleLiveSceneUniformBlack:(BOOL *)uniformBlack
                       hasRealPicture:(BOOL *)hasRealPicture
                               sample:(LCPictureSample *)sampleOut {
    if (uniformBlack) *uniformBlack = NO;
    if (hasRealPicture) *hasRealPicture = NO;
    if (sampleOut) *sampleOut = (LCPictureSample){0};
    UIView *scene = self.appSceneVC.view;
    if (!scene || self.view.hidden || scene.hidden
        || scene.bounds.size.width < 8 || scene.bounds.size.height < 8) {
        return NO;
    }
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    id contents = snapshot.layer.contents;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) {
        return NO;
    }
    LCPictureSample sample =
        lc_sampleCGImage((__bridge CGImageRef)contents);
    if (!sample.sampled) return NO;
    if (sampleOut) *sampleOut = sample;
    if (uniformBlack) *uniformBlack = sample.uniformBlack;
    if (hasRealPicture) *hasRealPicture = sample.hasRealPicture;
    return YES;
}

- (BOOL)lc_liveSceneIsUniformBlack {
    BOOL uniformBlack = NO;
    return [self lc_sampleLiveSceneUniformBlack:&uniformBlack
                                hasRealPicture:NULL
                                        sample:NULL] && uniformBlack;
}

- (BOOL)lc_liveSceneHasRealPicture {
    BOOL hasRealPicture = NO;
    return [self lc_sampleLiveSceneUniformBlack:NULL
                                hasRealPicture:&hasRealPicture
                                        sample:NULL]
        && hasRealPicture;
}

/// The live scene's content as one tri-state read, for the
/// card handoff's dissolve gate: 2 sampled-real (a picture
/// with variation in it), 1 sampled-blank (a frame was
/// pictured and it is uniform black, empty white or
/// transparent -- the decoder's stretch, proven), 0
/// unsampled (no usable picture could be taken at all: a
/// hidden scene, contents that are no plain CGImage).
/// The gate's old boolean folded the last two together, so
/// a guest whose scene simply cannot be sampled from the
/// host -- however real its picture on the glass -- held
/// the still to the gate's ceiling every open, the blurred
/// beat entering from a card. Unsampled proves nothing
/// about the frame and must not hold anything; only a
/// proven blank may. NSNumber because the one caller is
/// Swift across a header this file does not own; the
/// values are the contract, named at that call site.
- (NSNumber *)lc_liveSceneContentState {
    BOOL hasRealPicture = NO;
    BOOL sampled = [self lc_sampleLiveSceneUniformBlack:NULL
                                        hasRealPicture:&hasRealPicture
                                                sample:NULL];
    if (!sampled) return @0;
    return hasRealPicture ? @2 : @1;
}

/// The capture doors' gate: the same read, with the sample
/// handed back for the capture log line, so the frame the
/// gate judged and the bitmap actually stored can be read
/// against each other on device. Logs nothing itself.
- (BOOL)lc_liveSceneGateHasRealPicture:(NSString * _Nullable * _Nullable)statsOut {
    BOOL hasRealPicture = NO;
    LCPictureSample sample = {0};
    BOOL sampled = [self lc_sampleLiveSceneUniformBlack:NULL
                                        hasRealPicture:&hasRealPicture
                                                sample:&sample];
    if (statsOut) *statsOut = lc_pictureSampleDescription(sample);
    return sampled && hasRealPicture;
}

/// The app switcher's picture of this window: what comes
/// back is the caller's own copy, never the standing picture
/// itself, so no borrower geometry is ever written back onto
/// the clone and no view is ever lent into two hierarchies.
/// On stage it is a fresh capture of the guest scene, the
/// window's cached pictures left exactly as they were -- the
/// switcher looking in is neither a close nor a reopen. Out
/// of sight the guest cannot be pictured again (a snapshot
/// of a hidden remote scene can come back blank), so a copy
/// of the switcher clone stands in; failing that a copy of
/// the zoom's cached picture, then of the genie's flyer from
/// the trip into the icon. The standing pictures stay where
/// they stand: the old consuming take left the second card
/// raise to the disk tier alone, and where no file had landed
/// the card stood plain for a guest whose picture was
/// in memory all along. A copy shares the bitmap where the
/// picture carries one, so keeping the original costs the
/// view, not a second full-screen image. Nil is a perfectly
/// good answer -- a window never pictured, in picture in
/// picture since launch, say -- and the card stands plain.
- (UIView *)lc_takeSwitcherPicture {
    if ([self lc_pictureWipeBlocked]) {
        // The wiped state pictures nothing for a card, fresh
        // or cached; the card stands plain until relaunch.
        return nil;
    }
    UIView *scene = self.appSceneVC.view;
    // No fresh picture after the held word: a frame pictured
    // then may be the resign mask, however real it samples,
    // and the pre-hold clone below is the card's picture.
    if (scene && !self.view.hidden && self.view.alpha >= 0.1 && !scene.hidden
        && scene.bounds.size.width >= 8 && scene.bounds.size.height >= 8
        && ![self lc_guestIsBackgroundHeldForPictureCapture]) {
        NSString *gateStats = nil;
        if ([self lc_liveSceneGateHasRealPicture:&gateStats]) {
            UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
            // The fresh bitmap itself is verified before the
            // card may show it: the gate judged a different
            // frame, and a black fresh picture handed out here
            // stands in front of the icon and the disk still
            // both, which is the black card on device.
            LCPictureSample storedSample = lc_samplePictureView(snapshot);
            if (storedSample.hasRealPicture) {
                snapshot.autoresizingMask = UIViewAutoresizingNone;
                LCNavLogF(@"[LCNav] capture door=take uuid=%@ gateStats=%@ storedStats=%@ action=stored",
                          self.dataUUID, gateStats,
                          lc_pictureSampleDescription(storedSample));
                return snapshot;
            }
            LCNavLogF(@"[LCNav] capture door=take uuid=%@ gateStats=%@ storedStats=%@ action=refused reason=stored-not-real",
                      self.dataUUID, gateStats,
                      lc_pictureSampleDescription(storedSample));
            // Nothing fresh worth showing: the standing
            // picture below beats an empty card.
        }
    }
    // Copies, never the standing views: the card, the cover
    // and the cap's tombstone each put what they are handed
    // into a hierarchy and restyle it (transform, alpha,
    // shadow), and the next raise asks again. The tombstone
    // is the one caller whose window is about to die; a copy
    // serves it exactly as well, and one rule for every
    // caller is what keeps a picture out of two hierarchies.
    // A tier whose bitmap is not a real picture copies
    // nothing and the chain falls through it, so a black
    // clone cannot block the zoom picture, the genie, the
    // disk still or the icon behind it.
    LCPictureSample cloneSample = {0};
    UIView *own = lc_copyOfPicture(self.lc_switcherPictureView,
                                   &cloneSample);
    if (own) return own;
    if (lc_pictureIsUsable(self.lc_switcherPictureView)) {
        LCNavLogF(@"[LCNav] switcher picture skipped uuid=%@ layer=clone reason=not-real stats=%@",
                  self.dataUUID,
                  lc_pictureSampleDescription(cloneSample));
    }
    LCPictureSample cachedSample = {0};
    UIView *cached = lc_copyOfPicture(self.lastZoomSnapshotView,
                                      &cachedSample);
    if (cached) return cached;
    if (lc_pictureIsUsable(self.lastZoomSnapshotView)) {
        LCNavLogF(@"[LCNav] switcher picture skipped uuid=%@ layer=lastZoom reason=not-real stats=%@",
                  self.dataUUID,
                  lc_pictureSampleDescription(cachedSample));
    }
    UIView *genie = self.lc_geniePicture;
    if (genie && !genie.superview) {
        LCPictureSample genieSample = {0};
        UIView *copy = lc_copyOfPicture(genie, &genieSample);
        if (copy) return copy;
        if (lc_pictureIsUsable(genie)) {
            LCNavLogF(@"[LCNav] switcher picture skipped uuid=%@ layer=genie reason=not-real stats=%@",
                      self.dataUUID,
                      lc_pictureSampleDescription(genieSample));
        }
    }
    LCNavLogF(@"[LCNav] switcher picture MISSING uuid=%@ clone=%@ cached=%@ genie=%@",
              self.dataUUID,
              self.lc_switcherPictureView ? @"unusable" : @"none",
              self.lastZoomSnapshotView ? @"unusable" : @"none",
              genie ? @"unusable" : @"none");
    return nil;
}

/// The memory-warning shed (see the header): all three cached
/// stills go, because the card's fallback walks clone, then zoom
/// picture, then genie -- dropping only the clone would leave the
/// next card consuming the full-resolution picture instead, and
/// the footprint standing. A genie picture still flying in a
/// hierarchy is left where it is; it is on the glass, not cached.
/// The stills are refused while the cover is up (its still is
/// the zoom picture itself) or the window stands visible, so
/// the shed can never blank what the user is looking at; the
/// caller keeps the most recent guests and asks the rest. The
/// launch picture's cache is the one exception: it is only a
/// stand-in, and a cover showing it holds its own copy in its
/// hierarchy, so the window's reference goes even then.
- (BOOL)lc_dropCachedPictures {
    BOOL visible = self.view.window && !self.view.hidden && self.view.alpha >= 0.1;
    BOOL hasLaunch = self.lc_launchScreenPictureView != nil;
    BOOL hasCached = self.lc_switcherPictureView || self.lastZoomSnapshotView
        || hasLaunch
        || (self.lc_geniePicture && !self.lc_geniePicture.superview);
    if (self.zoomSnapshotVC || visible) {
        if (hasLaunch) {
            lc_dropLaunchScreenPicture(self);
            LCNavLogF(@"[LCNav] dropped launch picture cache uuid=%@ cover=%@ visible=%@",
                      self.dataUUID, self.zoomSnapshotVC ? @"yes" : @"no",
                      visible ? @"yes" : @"no");
        }
        BOOL hasRefused = self.lc_switcherPictureView
            || self.lastZoomSnapshotView
            || (self.lc_geniePicture && !self.lc_geniePicture.superview);
        if (hasRefused) {
            LCNavLogF(@"[LCNav] drop cached pictures refused uuid=%@ cover=%@ visible=%@",
                      self.dataUUID, self.zoomSnapshotVC ? @"yes" : @"no",
                      visible ? @"yes" : @"no");
        }
        return hasLaunch;
    }
    // A disk still load standing meanwhile loses its right to
    // put a picture back behind the shed, cached or not.
    self.lc_coverStillLoadGeneration++;
    if (!hasCached) return NO;
    self.lc_switcherPictureView = nil;
    self.lastZoomSnapshotView = nil;
    // The capture stamps go with the pictures: a stamp
    // standing over no picture would outrank the disk still
    // in a freshness comparison for a frame that is gone.
    lc_setCloneCaptureTime(self, 0);
    lc_setLastZoomCaptureTime(self, 0);
    lc_dropLaunchScreenPicture(self);
    if (!self.lc_geniePicture.superview) {
        self.lc_geniePicture = nil;
    }
    LCNavLogF(@"[LCNav] dropped cached pictures uuid=%@", self.dataUUID);
    return YES;
}

/// The data wipe (see the header): unconditional where the
/// shed above refuses. All three pictures go -- clone,
/// zoom picture, genie, flying or not -- the cover's
/// standing picture is replaced whole (the guest's own
/// launch picture where it shows and the guest has one, no
/// picture at all where it stands hidden under the live
/// window or the guest declared none, so no later door can
/// reinstall the wiped frame), a disk-still load standing
/// loses its right to install, and the window is blocked
/// from caching or persisting the wiped state again.
- (void)lc_wipeCachedPictures {
    [self lc_setPictureWipeBlocked];
    self.lc_coverStillLoadGeneration++;
    LCZoomSnapshotViewController *cover = self.zoomSnapshotVC;
    BOOL coverPictureHidden = cover.isSnapshotHidden;
    [self.lc_switcherPictureView removeFromSuperview];
    [self.lastZoomSnapshotView removeFromSuperview];
    [self.lc_geniePicture removeFromSuperview];
    self.lc_switcherPictureView = nil;
    self.lastZoomSnapshotView = nil;
    lc_setCloneCaptureTime(self, 0);
    lc_setLastZoomCaptureTime(self, 0);
    self.lc_geniePicture = nil;
    if (cover) {
        UIView *replacement = coverPictureHidden
            ? nil : [self lc_launchScreenPicture];
        [cover updateSnapshot:replacement
               isLaunchScreen:replacement != nil];
        self.lc_lastCoverPictureWasLaunchScreen = replacement != nil;
    }
    lc_dropLaunchScreenPicture(self);
    LCNavLogF(@"[LCNav] wiped cached pictures uuid=%@ cover=%@ visible=%@",
              self.dataUUID, cover ? @"yes" : @"no",
              self.view.window && !self.view.hidden ? @"yes" : @"no");
}

/// Puts the two sensors where they belong: inside this container, above the
/// scene, below the traffic lights and the resize handle, 16 points of each
/// edge for the whole height. The guest keeps everything between them, and the
/// left one never claims a touch the guest is confirmed able to go back from.
- (void)lc_installZoomEdgeStrips {
    // The current cover's strips, by identity, every
    // time: a count of two said nothing about whose
    // strips stood -- the previous cover's pair, left in
    // the container by a teardown that never ran, answered
    // this cover's install whole and its edges claimed
    // touches for a mirror that no longer stood. Asked of
    // the standing cover and replaced where they differ;
    // the same pair standing is simply re-laid out.
    NSArray<UIView *> *strips = [self.zoomSnapshotVC edgeSensorViews];
    if (strips.count != 2) return;
    if (self.zoomEdgeStrips.count == 2
        && self.zoomEdgeStrips.firstObject == strips.firstObject
        && self.zoomEdgeStrips.lastObject == strips.lastObject) {
        [self lc_layoutZoomEdgeStrips];
        [self lc_applyLeftEdgeStripVisibility];
        return;
    }
    for (UIView *strip in self.zoomEdgeStrips) {
        [strip removeFromSuperview];
    }
    for (UIView *strip in strips) {
        [self.view addSubview:strip];
    }
    self.zoomEdgeStrips = strips;
    if ([self.view isKindOfClass:LCWindowView.class]) {
        ((LCWindowView *)self.view).leftStrip = strips.firstObject;
        ((LCWindowView *)self.view).rightStrip = strips.lastObject;
    }
    [self lc_layoutZoomEdgeStrips];
    if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
    [self.view bringSubviewToFront:self.lightsView];
    if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
    // Also what registers the navigation dispatch handler, so changes
    // are heard from the presentation's first moment, not from the first
    // edge touch. Only a confirmed can-go-back starts with no left strip.
    [self lc_applyLeftEdgeStripVisibility];
}

- (void)lc_layoutZoomEdgeStrips {
    if (self.zoomEdgeStrips.count != 2) return;
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    self.zoomEdgeStrips.firstObject.frame = CGRectMake(0, 0, LCZoomEdgeStripWidth, height);
    self.zoomEdgeStrips.lastObject.frame = CGRectMake(MAX(0, width - LCZoomEdgeStripWidth), 0, LCZoomEdgeStripWidth, height);
}

- (void)lc_removeZoomEdgeStrips {
    for (UIView *strip in self.zoomEdgeStrips) {
        [strip removeFromSuperview];
    }
    self.zoomEdgeStrips = nil;
    if ([self.view isKindOfClass:LCWindowView.class]) {
        ((LCWindowView *)self.view).leftStrip = nil;
        ((LCWindowView *)self.view).rightStrip = nil;
    }
}

/// The guest's audio tier, resolved once per window from its own
/// bundle declaration (MultitaskManager -> LCAppInfo), never from
/// the host's. This window holds only the relative bundle path
/// (`appSceneVC.bundleId`, `<Name>.app`, not a
/// CFBundleIdentifier); the actual launched bundle path is not
/// handed to it, and `findBundleWithBundleId:` answers
/// private-first, so its path must never be dressed as exact
/// identity for a shared copy's window. The relative door is
/// the fail-closed one: private and shared copies that
/// disagree answer unknown. Unknown is not allowed and is
/// asked again on the next transition; a resolved answer
/// stands for the window's life, as the guest process in it
/// does.
- (BOOL)lc_guestAudioBackgroundAllowed {
    static const void *tierKey = &tierKey;
    NSNumber *cached = objc_getAssociatedObject(self, tierKey);
    if (cached) return cached.boolValue;
    NSNumber *resolved = [MultitaskManager
        guestAllowsBackgroundAudioWithRelativeBundlePath:self.appSceneVC.bundleId ?: @""];
    if (!resolved) {
        // Once per window: an unknown answer is retried on every
        // transition, and the clear door is named far oftener than
        // transitions happen, so the retry must not log each time.
        static const void *tierUnknownLoggedKey = &tierUnknownLoggedKey;
        if (!objc_getAssociatedObject(self, tierUnknownLoggedKey)) {
            objc_setAssociatedObject(self, tierUnknownLoggedKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [LC37ALog log:[NSString stringWithFormat:
                @"guest audio tier unknown, treating as not allowed bundle=%@ uuid=%@",
                self.appSceneVC.bundleId, self.dataUUID]];
        }
        return NO;
    }
    objc_setAssociatedObject(self, tierKey, resolved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [LC37ALog log:[NSString stringWithFormat:
        @"guest audio tier allowed=%@ bundle=%@ uuid=%@",
        resolved.boolValue ? @"yes" : @"no", self.appSceneVC.bundleId, self.dataUUID]];
    return resolved.boolValue;
}

/// The guest told, in so many words, that a maximized window is
/// being taken away (held: an edge gesture has the finger, then
/// the cards or the desktop if it commits; held inactive: that
/// same finger before any real deactivation reasons have been
/// observed on the scene, so the scene stays foreground and the
/// guest is told it resigns active instead -- see
/// lc_pauseGuestForZoomInteraction) or is coming back
/// (foreground: a spring-back standing, a card or icon tapped,
/// the live window shown again). The scene settings alone never
/// reached a player keeping its own time -- video and sound
/// played on under the finger, under the cards and at the
/// desktop -- so the guest itself pauses its players and
/// deactivates its audio session on this signal, and resumes what
/// it paused when the signal clears (TweakLoader's guest hooks) --
/// unless the audio-allowed bit rides the state, where the hold
/// is lifecycle only and its sound is left playing (see utils.h).
/// The state of a Darwin notification named for the container,
/// the guestNavState pattern in the other direction, so a guest
/// that missed the post can still read the hold standing. Only
/// transitions post -- held inactive to held at a commit is one,
/// retiring the guest's synthetic resign before the real
/// background transition -- and a small or split window never
/// posts held at all: its callers below are the maximized edge,
/// commit and reopen doors, and the held door checks
/// `isMaximized` itself.
- (void)lc_signalGuestBackgroundState:(uint64_t)state {
    if (state != LC_GUEST_BACKGROUND_STATE_FOREGROUND && !self.isMaximized) return;
    if (!self.dataUUID.length) return;
    // The privacy-mask listener stands before any held word
    // goes out, so the guest's mask word -- said in answer
    // to this very resign -- is never posted to nobody. On
    // the clear the masked flag comes down here too, beside
    // the guest's own 0, so a guest that died masked cannot
    // leave this window blurring its next spell.
    if (state == LC_GUEST_BACKGROUND_STATE_FOREGROUND) {
        [self lc_setGuestPrivacyMasked:NO];
    } else {
        [self lc_ensureGuestPrivacyMaskListener];
    }
    // The tier rides every post, foreground included, so the
    // standing state always carries it and a guest that only ever
    // reads that state still learns its tier; callers keep passing
    // the base state, and the wire state is what dedupes, posts
    // and stands. That is the whole wire: base state and tier,
    // nothing that downgrades, warns or freezes the guest as
    // the spell lengthens -- a background guest inside the cap
    // stands exactly as it was left, so its card opens onto a
    // live app, not a wake-up backlog.
    BOOL audioAllowed = [self lc_guestAudioBackgroundAllowed];
    uint64_t wireState = state
        | (audioAllowed ? LC_GUEST_BACKGROUND_STATE_AUDIO_ALLOWED : 0);
    NSNumber *standing =
        objc_getAssociatedObject(self, LCGuestBackgroundSignalKey);
    if (standing && standing.unsignedLongLongValue == wireState) return;
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_BACKGROUND_STATE_NOTIFICATION_PREFIX, self.dataUUID];
    static const void *tokenKey = &tokenKey;
    NSNumber *cachedToken = objc_getAssociatedObject(self, tokenKey);
    int token = cachedToken.intValue;
    if (!cachedToken) {
        // Standing is recorded only once the signal really went
        // out, below: a registration that fails here must not be
        // remembered as a transition the guest was told, or the
        // commit's reaffirming call would read it as already
        // standing and never post the one pause that matters.
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return;
        objc_setAssociatedObject(self, tokenKey, @(token),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    notify_set_state(token, wireState);
    notify_post(name.UTF8String);
    objc_setAssociatedObject(self, LCGuestBackgroundSignalKey,
                             @(wireState),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [LC37ALog log:[NSString stringWithFormat:
        @"guest background signal held=%@ audioAllowed=%@ bundle=%@ uuid=%@",
        state == LC_GUEST_BACKGROUND_STATE_HELD ? @"yes"
            : state == LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE ? @"inactive"
            : @"no", audioAllowed ? @"yes" : @"no",
        self.appSceneVC.bundleId, self.dataUUID]];
}

- (void)lc_signalGuestBackgroundHeld:(BOOL)held {
    [self lc_signalGuestBackgroundState:held
        ? LC_GUEST_BACKGROUND_STATE_HELD
        : LC_GUEST_BACKGROUND_STATE_FOREGROUND];
}

/// The guest's published playing state, read standing (see the
/// header): one check registration cached on the window, the
/// signal's own pattern in the other direction, and no dispatch
/// handler -- the cap asks at enforcement time, so there is no
/// change to hear. The publish is the guest's, and only as
/// complete as its AVPlayer-based hooks: playback no hooked
/// player carries publishes nothing, so NO here is no published
/// playback, never proof the guest is silent. Unknown -- no
/// container, a registration or read that fails -- is NO the same
/// way, and a failed registration is retried at the next ask.
- (uint64_t)lc_guestAudioPlayingState {
    if (!self.dataUUID.length) return 0;
    static const void *playingTokenKey = &playingTokenKey;
    NSNumber *cachedToken = objc_getAssociatedObject(self, playingTokenKey);
    int token = cachedToken.intValue;
    if (!cachedToken) {
        NSString *name = [NSString stringWithFormat:@"%s%@",
            LC_GUEST_AUDIO_PLAYING_NOTIFICATION_PREFIX, self.dataUUID];
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 0;
        objc_setAssociatedObject(self, playingTokenKey, @(token),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;
    return state;
}

- (BOOL)lc_guestAudioPlaying {
    // State 1 alone is sound actually made.
    return [self lc_guestAudioPlayingState] == 1;
}

- (BOOL)lc_guestAudioResumable {
    // State 2: nothing turning, but an audio-tier hold
    // stands over a wanted or hold-paused player -- the
    // paused video Control Center can restart. The cap
    // takes such a guest last, never before a silent one.
    return [self lc_guestAudioPlayingState] == 2;
}

/// The live window's own parts back on: scene, background, controls. The
/// window's hidden state is the caller's to decide.
- (void)lc_restoreLiveParts {
    [self lc_restoreLivePartsKeepingSceneHidden:NO];
}

/// `keepingSceneHidden` for a trip home: everything is put back as it
/// was except the one thing that must not happen — the scene showing
/// again, even for the turn before the window is hidden. A visible
/// scene back in a window is exactly what earns a foreground diff,
/// and cleanup used to stage the window, unhide the scene here, and
/// only then hide the window.
- (void)lc_restoreLivePartsKeepingSceneHidden:(BOOL)keepingSceneHidden {
    if (!keepingSceneHidden) {
        // No guest clear is sent here. The reopen wake has one
        // funnel, lc_clearSceneHoldForReopen, which every door
        // back on stage passes before its entrance; the gesture
        // pause's resume is lc_resumeGuestAfterZoomInteraction's
        // alone. This restore only puts the live parts back.
        // Every caller here means the live scene showing (an
        // entrance landed, a spring-back, a cover found still
        // up on a reopen), so a scene somehow still parked --
        // a reopen landing inside a teardown's last beat --
        // goes back into the shell rather than showing it
        // empty. The parked paths proper never reach this:
        // cleanup home keeps the scene hidden, and the cards'
        // and cross-page teardowns own their covers until it
        // runs. No-op whenever the scene stands in place.
        [self lc_unparkSceneVC];
        self.appSceneVC.view.hidden = NO;
    }
    // The live scene is what shows now; the entrance picture under
    // it leaves the render tree a few frames later, not in this
    // same transaction: showing the remote scene and hiding the
    // still under it in one breath left a frame with nothing
    // standing while the scene's layer composited. The still
    // stands under the live window until then. An edge swipe no
    // longer swaps the still in at all (lc_beginZoomInteraction),
    // so on a spring-back this hide finds it already hidden and
    // does nothing -- no second step at the landing.
    [self.zoomSnapshotVC hideSnapshotAfterLiveRestore];
    // The strips' faint tint back with the live window (clear while the
    // system scaled the cover). Every return passes here — spring-back,
    // entrance, cleanup — and a nil controller simply has no strips.
    [self.zoomSnapshotVC setEdgeSensorTintVisible:YES];
    // No ground is written here: the window's and the scene
    // view's backgrounds stand clear for the window's whole
    // life (setupDecoratedView), on the cover and off it.
    // A synthesised system-background ground under a guest
    // whose first frame has not come would be a launch
    // picture of ours standing in for the guest's own; the
    // cover's black ground where no picture stands is the
    // transition container's alone, and no flip lands a
    // few frames after a restore either.
    // The corners and border stand as the state says, on
    // every return: cleanup home leaves the hidden window
    // at the display radius for its next entrance picture,
    // and a reopen that never passed a state change used
    // to stand full screen with that radius still on, its
    // corners cut out of the picture. Full
    // screen at rest is square (see updateWindowCornerMask).
    [self updateWindowCornerMask];
    [self updateLightsVisibility];
    if (self.zoomEdgeStrips.count == 2) {
        // The sensors above the scene and under the lights,
        // re-asserted only where the order actually stands
        // wrong. A spring-back never moved them -- the swap
        // hid the scene and the controls, not the strips --
        // and re-inserting both strips and re-fronting the
        // scrim, lights and handle in the unhide's own
        // transaction reparented four layers in the frame
        // the remote scene composites back over the still:
        // a flash with no hierarchy change to show for it.
        // updateLightsVisibility above may itself have
        // re-ordered; the check reads the order as it
        // stands after it.
        NSArray<UIView *> *subviews = self.view.subviews;
        NSInteger sceneIndex =
            [subviews indexOfObject:self.appSceneVC.view];
        NSInteger lightsIndex = self.lightsView
            ? [subviews indexOfObject:self.lightsView] : NSNotFound;
        BOOL stripsPlaced = sceneIndex != NSNotFound;
        for (UIView *strip in self.zoomEdgeStrips) {
            NSInteger stripIndex = [subviews indexOfObject:strip];
            if (stripIndex == NSNotFound || stripIndex < sceneIndex
                || (lightsIndex != NSNotFound
                    && stripIndex > lightsIndex)) {
                stripsPlaced = NO;
            }
        }
        if (!stripsPlaced) {
            for (UIView *strip in self.zoomEdgeStrips) {
                [self.view insertSubview:strip aboveSubview:self.appSceneVC.view];
            }
            if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
            [self.view bringSubviewToFront:self.lightsView];
            if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
        }
        [self lc_layoutZoomEdgeStrips];
    }
}

/// Another window whose zoom presentation is up, if any. Only one can be: a
/// second would present from the first's picture and the two would tear each
/// other's host placement down.
- (DecoratedAppSceneViewController *)lc_otherZoomPresentedWindow {
    DecoratedAppSceneViewController *other = LCZoomPresentedWindow;
    return (other && other != self && other.zoomSnapshotVC) ? other : nil;
}

/// The guest held in the foreground for the length of a swap. The
/// one-shot pin this replaces was written after the damage and raced
/// the hosting controller's own diff: a window changing parents,
/// hiding, or waiting for the stage to come back under a dismissed
/// cover earned a background diff whoever wrote last, and a playing
/// video paused, then resumed when the pin landed. A hold opened
/// before anything moves answers that diff inside its own update
/// (UIKitHooks.m), so the guest is simply never told it left.
/// Geometry still flows, so the resize itself — and any hitch the
/// guest's own relayout makes of it — is untouched.
- (NSUInteger)lc_beginSceneForegroundHold {
    self.zoomForegroundHoldGeneration = LCSceneHoldForeground(self.appSceneVC.presenter.scene);
    if (self.zoomForegroundHoldGeneration == 0) {
        LCNavLogF(@"[LCNav] scene foreground hold: no scene yet bundleId=%@", self.appSceneVC.bundleId);
    }
    return self.zoomForegroundHoldGeneration;
}

/// The hold lifted a beat after the window stands where it is going,
/// long enough for the hosting controller's last word on the move to
/// have arrived and been answered. Only this generation: a newer
/// swap or a trip home in the meantime keeps its own hold. If
/// LiveContainer itself went to the background under the hold, the
/// background diff the hold swallowed is written once, unheld, so
/// the system's foreground diff on return still lands.
- (void)lc_scheduleSceneForegroundHoldReleaseAfter:(NSTimeInterval)delay {
    [self lc_scheduleSceneForegroundHoldReleaseGeneration:self.zoomForegroundHoldGeneration after:delay];
}

/// The same release, for a generation the caller took itself: a
/// green-dot switch whose cover then opens a newer hold must not
/// have its timer lift the cover's — this one simply finds its
/// generation gone and does nothing, and a switch no cover follows
/// (refused, Reduce Motion, a small window) is still released.
- (void)lc_scheduleSceneForegroundHoldReleaseGeneration:(NSUInteger)generation after:(NSTimeInterval)delay {
    if (generation == 0) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        // Generation-checked in the hold itself: a newer swap's
        // hold is not this timer's to lift. A guest put under a
        // background hold meanwhile keeps that hold (this timer
        // finds its generation gone), and the one background
        // write below is a no-op under any standing hold.
        FBScene *scene = strongSelf.appSceneVC.presenter.scene;
        if (!LCSceneReleaseForegroundHold(scene, generation)) return;
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
            LCSceneWriteBackgroundOnce(scene);
        }
    });
}

/// The scene controller out of this window whole, the shell
/// left standing on the stage. The one-turn replay, read off
/// the device logs whole: a window re-staged hidden is still
/// a view-controller appearance, so _UISceneHostingController
/// answers it with updateSettings: carrying a block, and
/// UIKit runs the activation half AFTER that block, inside
/// the same call -- the hold forced the block 1->0, the
/// door-exit reassert found 1 standing again and pushed it
/// back, and the guest had been told foreground for one turn
/// in between: a video playing a beat at home, and the same
/// beat as a card settled. No wrapping or reasserting can
/// govern what UIKit does after its own block, and rerouting
/// that call without activation is the run #66 door that took
/// the host down, never to be used again. What can be shown
/// safe is there being nothing to appear: with the scene
/// controller parked out of the shell, the shell's trip back
/// to the stage, the cover's spring-back and its teardown
/// are appearances of an empty window, and the hosting
/// controller is asked nothing at all. The FBScene, its
/// presenter and the background hold stand exactly as they
/// were -- nothing is invalidated, no process touched -- and
/// the shell keeps the window's place, frame and identity, so
/// every scan that finds windows by the host's subviews (the
/// cards above all) finds this one still. Pictures are safe
/// by the old guards: the scene view is hidden here and the
/// shell hidden on every parked path, so a snapshot asked for
/// answers the cache, never a blank. Idempotent: parked
/// already is a no-op, which the cards' teardown relies on
/// (parked at the cards, cleanup parks again on its way
/// home). Cost: one containment removal on a trip home, one
/// put back on a reopen; nothing resident, and a parked
/// scene joins no layout or appearance pass at all.
- (void)lc_parkSceneVC {
    AppSceneViewController *sceneVC = self.appSceneVC;
    if (!sceneVC) return;
    if (!sceneVC.parentViewController && !sceneVC.view.superview) return;
    // Hidden first, whatever the caller left: no snapshot
    // guard may ever read a parked scene as showing.
    sceneVC.view.hidden = YES;
    if (sceneVC.parentViewController) [sceneVC willMoveToParentViewController:nil];
    // Taking the view out takes its constraints to the shell
    // with it; the stored vertical pair is dropped below so
    // the way back builds a live one instead of trusting
    // deactivated objects.
    [sceneVC.view removeFromSuperview];
    if (sceneVC.parentViewController) [sceneVC removeFromParentViewController];
    self.activatedVerticalConstraints = nil;
    // viewDidMoveToWindow:nil cleared the delegate on the way
    // out. Put back in so many words: a guest that exits or is
    // killed while parked -- the red dot's close, a card
    // swiped up, a crash at home -- must still report its exit
    // to this window, or the corpse stays on the stage and
    // every later tap brings it back instead of launching.
    // (The delegate is strong, so this is a cycle while
    // parked; appSceneVCAppDidExit: breaks it for a window
    // that dies parked, and unparking returns to the ordinary
    // in-window state every build has shipped.)
    sceneVC.delegate = self;
    LCNavLogF(@"[LCNav] scene parked bundleId=%@ shellHidden=%@",
              sceneVC.bundleId, self.view.hidden ? @"yes" : @"no");
}

/// The scene controller back into the shell, in setup's own
/// order and shape: child first, its view under everything
/// (index 0, below strip, lights and handle), didMove, then
/// the same four pins setupDecoratedView and
/// updateVerticalConstraintsAnimated: build -- built directly
/// here rather than through that method, whose maximised
/// branch also writes scene settings and refreshes the
/// lights, neither of which a window still hidden on its way
/// back should be poked with; the frame sync below and the
/// reopen's own placement tell the guest its size. The
/// debounce is skipped once, so the layout this forces syncs
/// the frame in this turn instead of 50ms into an entrance.
/// Idempotent, and a stray parent is formally detached first
/// rather than added over, which is the crash itself.
- (void)lc_unparkSceneVC {
    AppSceneViewController *sceneVC = self.appSceneVC;
    if (!sceneVC) return;
    if (sceneVC.parentViewController == self && sceneVC.view.superview == self.view) return;
    if (sceneVC.parentViewController && sceneVC.parentViewController != self) {
        [sceneVC willMoveToParentViewController:nil];
        [sceneVC.view removeFromSuperview];
        [sceneVC removeFromParentViewController];
        self.activatedVerticalConstraints = nil;
    }
    if (sceneVC.view.superview && sceneVC.view.superview != self.view) {
        [sceneVC.view removeFromSuperview];
        self.activatedVerticalConstraints = nil;
    }
    sceneVC.shouldSkipDebounceOnce = YES;
    if (sceneVC.parentViewController != self) [self addChildViewController:sceneVC];
    if (sceneVC.view.superview != self.view) [self.view insertSubview:sceneVC.view atIndex:0];
    [sceneVC didMoveToParentViewController:self];
    sceneVC.view.translatesAutoresizingMaskIntoConstraints = NO;
    if (!self.activatedVerticalConstraints) {
        self.activatedVerticalConstraints = @[
            [sceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
            [sceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
        ];
        [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];
        [NSLayoutConstraint activateConstraints:@[
            [sceneVC.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [sceneVC.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
        ]];
    }
    sceneVC.delegate = self;
    [self.view layoutIfNeeded];
    LCNavLogF(@"[LCNav] scene unparked bundleId=%@ frame=%.0fx%.0f",
              sceneVC.bundleId, sceneVC.view.frame.size.width, sceneVC.view.frame.size.height);
}

/// Coming back: whatever hold stood over this window — the
/// background one a trip home left, above all — comes off, and the
/// guest is told it is in the foreground in so many words, since a
/// window merely unhidden may earn no diff of its own. No hold, no
/// write: a small window out of the dock keeps its old path exactly.
///
/// This is the one reopen door. Every door back on stage
/// passes here before its entrance -- the zoom door
/// (lc_openFullScreenWithZoomAnimated, which icon, dock, card,
/// banner, URL and live-swap opens all reach), restoreFromDock
/// and prepareToReturnToStage (small, split, Reduce Motion and
/// PiP returns) -- so the clear that resumes a held guest is
/// sent here and nowhere else on a reopen: one clear, in this
/// breath, to a guest that was never downgraded or frozen, so
/// nothing queued behind a wake stands between the card tap
/// and the live app. The only other clear sender is the
/// gesture pause's resume (lc_resumeGuestAfterZoomInteraction,
/// a visible window answering its own finger). A new reopen
/// door must pass here; it must not send its own clear.
- (void)lc_clearSceneHoldForReopen {
    // Never under a cover up or on its way: the hold standing then
    // is the swap's own foreground one.
    if (self.zoomSnapshotVC || self.zoomPresenting) return;
    // A trip home leaves the scene itself hidden (cleanup no longer
    // unhides it on the way) and now parked out of the shell whole
    // (lc_parkSceneVC), and not every way back passes
    // lc_restoreLiveParts — a refused zoom, Reduce Motion, the dock,
    // a tapped card all merely unhide the window. Coming back is the
    // one place they share, so the whole way back stands here, in
    // this order: the hold off FIRST, so the appearance unparking
    // earns is answered by nobody forcing it back to background;
    // the scene controller back into the shell, hold or no hold (a
    // window parked under a hold since lifted elsewhere must not
    // reopen as an empty shell); the scene unhidden; and only where
    // a hold really stood, the foreground pin in so many words, as
    // before. The shell is still hidden here on every path that
    // parked, so nothing shows early and the open's capture still
    // takes the last picture (its guard reads the shell). No cover
    // up (the guard above) means no close gesture is holding the
    // scene aside either. A URL scheme handed over just before this
    // (the dock passes it, then reopens in the same turn) went to
    // the FBScene itself, which parking never touched, under the
    // same background hold it always arrived under.
    BOOL cleared = LCSceneClearHold(self.appSceneVC.presenter.scene);
    // Coming back, whichever door: what a maximized commit paused
    // in the guest resumes (on its becoming active; the guest
    // holds the resume until then if this lands first).
    [self lc_signalGuestBackgroundHeld:NO];
    [self lc_unparkSceneVC];
    self.appSceneVC.view.hidden = NO;
    LCNavLogF(@"[LCNav] reopen: holdCleared=%@ shellHidden=%@ inWindow=%@ bundleId=%@",
              cleared ? @"yes" : @"no",
              self.view.hidden ? @"yes" : @"no",
              self.view.window ? @"yes" : @"no", self.appSceneVC.bundleId);
    // No foreground pin on reopen: unparking and unhiding earn
    // the hosting controller's own activation, and the pin here
    // was the run #100 crash attempt build 204 had already
    // removed. ClearHold above already repaid any activation a
    // background hold swallowed.
    (void)cleared;
}

/// A close gesture has the finger: the guest pauses now, the way iOS
/// deactivates an app under the home gesture — foreground but
/// inactive, so video and games pause on resigning active and resume
/// on becoming active, which a full backgrounding does not promise.
/// The picture was captured before this, so what the system scales
/// is the screen as the finger found it. This hold also supersedes
/// the opening's foreground hold, whose release timer then finds
/// its generation gone mid-gesture instead of lifting anything
/// under the finger.
///
/// The true pause is signalled first, here at the finger and not
/// at the commit, because the scene half of this pause cannot be
/// the first one: LCSceneHoldDeactivated refuses until the system
/// itself has been seen writing real deactivation reasons on this
/// scene, which before any host deactivation -- a fresh maximized
/// guest that has never been through an iOS swipe home and back --
/// has simply never happened. The background hold that used to
/// stand in for it paused the player (the log proved that half:
/// paused 1 player, deactivationReasons 0, background hold at
/// foreground 0) and still read wrong on the glass: a background
/// scene draws nothing, so the app never showed its paused UI
/// over the frozen frame -- no pause button -- and the
/// spring-back was a whole background/foreground cycle, the
/// flash sliding back. An iOS swipe home and back taught the
/// scene real reasons and every swipe after it was smooth,
/// which is the tell: what was missing was never the player
/// pause, it was resigning active while still foreground.
/// So where no real value is known the scene is held foreground
/// instead -- still drawn, still the picture the finger scales
/// -- and the signal is held *inactive*: the guest pauses its
/// players, then is told it resigns active in the public
/// lifecycle words, so its own UI pauses with it. Which of the
/// two pauses this is must be known before signalling (the
/// players are remembered before the app's own resign handler
/// can pause them unremembered), hence the query. A spring-back
/// clears the signal in lc_resumeGuestAfterZoomInteraction --
/// the guest becomes active again in the same words and resumes,
/// no scene cycle to flash, the pin below a no-op over a scene
/// that never left foreground. A commit signals plain held,
/// retiring the synthetic resign before the background hold
/// takes the scene home for real. Maximized only, checked in
/// the signal itself: a small window has no cover, never
/// reaches here, and keeps playing.
- (void)lc_pauseGuestForZoomInteraction {
    if (self.zoomPauseHoldGeneration || self.zoomPauseHoldIsBackground) return;
    // The card's still first, before the signal below tells
    // the guest to resign and pause: pictured after that word,
    // the scene is whatever the resign left -- a privacy mask,
    // a black video frame -- and the blank refusal quite
    // rightly keeps it off the card. See
    // lc_captureSwitcherStillBeforeBackgroundHold for the
    // spring-back cost this pays and why it is bounded.
    [self lc_captureSwitcherStillBeforeBackgroundHold];
    FBScene *scene = self.appSceneVC.presenter.scene;
    BOOL canDeactivate = LCSceneCanHoldDeactivated(scene);
    [self lc_signalGuestBackgroundState:canDeactivate || !scene
        ? LC_GUEST_BACKGROUND_STATE_HELD
        : LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE];
    if (!scene) return;
    // The pause supersedes any foreground hold still standing
    // (the cover open's, inside its half second): left standing,
    // the hold would force the pause's deactivation straight
    // back to zero on the next update through the door. Its
    // release timer then finds its generation gone and does
    // nothing.
    if (self.zoomForegroundHoldGeneration) {
        LCSceneReleaseForegroundHold(scene, self.zoomForegroundHoldGeneration);
        self.zoomForegroundHoldGeneration = 0;
    }
    if (canDeactivate) {
        self.zoomPauseHoldGeneration = LCSceneHoldDeactivated(scene);
        if (self.zoomPauseHoldGeneration) return;
        // Refused after all, between the query and the hold:
        // fall through to the inactive pause rather than the
        // background one, and say so to the guest -- its
        // players are already paused and remembered, the
        // resign is the half still owed.
        [self lc_signalGuestBackgroundState:LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE];
    }
    self.zoomPauseHoldGeneration = LCSceneHoldForeground(scene);
}

/// The gesture sprang back (or the window is staying by another
/// path): the pause comes off and the guest is told it is in front
/// and active in so many words — a merely unhidden scene may earn
/// no diff of its own, and the pin writes only when the scene really
/// stands deactivated or in the background. This clear answers
/// the gesture pause only: the window stood visible throughout.
/// Reopen clears belong to lc_clearSceneHoldForReopen alone.
- (void)lc_resumeGuestAfterZoomInteraction {
    // Staying, by spring-back or by a down-swap: no background
    // hold may outlive it in the guest either.
    [self lc_signalGuestBackgroundHeld:NO];
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (self.zoomPauseHoldIsBackground) {
        self.zoomPauseHoldIsBackground = NO;
        if (LCSceneClearHold(scene)) [self.appSceneVC lc_pinSceneForeground];
    } else if (self.zoomPauseHoldGeneration) {
        NSUInteger generation = self.zoomPauseHoldGeneration;
        self.zoomPauseHoldGeneration = 0;
        LCSceneReleaseForegroundHold(scene, generation);
        [self.appSceneVC lc_pinSceneForeground];
    }
}

/// The cards are up and this window is going home under them;
/// the pause becomes the background hold NOW, in the release's
/// own breath, before the driver hands the system its cancelled
/// (2026-12-20 device: paused under the finger, the guest
/// played again the moment the card formed, then paused). Read
/// off the hooks, that blip was guaranteed: the gesture pause
/// is foreground-with-deactivation-reasons, and
/// LCSceneSuppressActivation swallows activations only under a
/// BACKGROUND hold -- so the cancelled dismissal's spring-back
/// reappearing let the hosting controller activate the scene
/// in so many words, the settings still read inactive so the
/// door-exit reassert pushed nothing, and only the teardown's
/// background hold, a spring later, paused it again. Under the
/// background hold that same activation is suppressed whole
/// (its update block run without activation, the activation
/// remembered and repaid on reopen by LCSceneClearHold) --
/// the proven trip-home path, merely taken before the
/// spring-back instead of after it. Not the voided close-commit
/// upgrade: no system dismissal is in flight here, the cover
/// is hidden, the cards own the glass, and the teardown below
/// was going to take this exact hold either way. A spring-back
/// never reaches here (cards refused = ordinary release, pause
/// untouched, resume as accepted), and small/split windows
/// have no cover to pause.
- (void)lc_holdGuestBackgroundForSwitcher {
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (!scene) return;
    // Maximized only, said at the door itself: a small or
    // split window keeps its live picture and keeps playing
    // -- into the cards, into its icon, wherever it goes --
    // and no caller may pause one by reaching this by
    // mistake. The cover paths that call here are full
    // screen by construction; this guard is the rule, not
    // a second mechanism.
    if (!self.isMaximized) {
        [LC37ALog log:@"background hold refused: window not maximized, guest keeps playing"];
        return;
    }
    // The foreground hold and the gesture's deactivated
    // pause both end here, in so many words, before the
    // background hold stands: nothing foreground-shaped is
    // left for a release timer to lift under the cards, and
    // the guest is told background once, whole -- video and
    // sound stop, the card over it a still copy. Coming
    // back (card tap, icon, dock) clears this hold at
    // lc_clearSceneHoldForReopen, the one reopen door.
    if (self.zoomForegroundHoldGeneration) {
        LCSceneReleaseForegroundHold(scene, self.zoomForegroundHoldGeneration);
        self.zoomForegroundHoldGeneration = 0;
    }
    // The still is captured here, at the commit into the cards,
    // for the reopen entrance; the card's clone was already
    // taken at the finger, before the resign word (the pause's
    // pre-capture), and where the scene has since masked or
    // blacked itself this capture is blank-refused and that
    // clone stands whole. Then the true pause is told plain
    // held -- ordinarily standing since the finger, so no
    // second post; the retry for a signal whose first
    // registration failed, and the door for a commit no edge
    // gesture began. Where the finger's pause was held inactive
    // this is the transition that retires the guest's synthetic
    // resign, and it goes before the background hold so the
    // real background transition follows a resign already
    // retired, never a become-active beat under the cards.
    [self lc_captureZoomSnapshot];
    [self lc_signalGuestBackgroundHeld:YES];
    self.zoomPauseHoldGeneration = 0;
    self.zoomPauseHoldIsBackground = YES;
    LCSceneHoldBackground(scene);
    [LC37ALog log:@"maximized guest background-held for switcher; still card stands"];
    // And parked in the same breath (lc_parkSceneVC): the card
    // is already up over a copied picture and the cover is
    // about to be quarantined in this same turn, so nothing
    // visible moves -- and the spring-back, the settle and the
    // teardown under the cards are then appearances of an
    // empty shell, which is the whole point: the hosting
    // controller's updateSettings: activation has no scene
    // controller to arrive at, so the guest is never told it
    // is in front for the one turn that replayed it. The
    // cross-page close comes through here too, for the same
    // hold and the same parking before its cover hides.
    [self lc_parkSceneVC];
    LCNavLogF(@"[LCNav] guest hold: background hold taken and scene parked, before the spring-back");
}

/// Presents a snapshot of this window through the system's zoom transition. The
/// system does all of the animating — the curve, the spring, the interactive
/// dismissal — out of and back into the icon, exactly as it does for the
/// Settings and app-source pages. Unanimated is the same presentation put up
/// under a window already full screen (the green dot, a promoted split partner,
/// a cancelled split picker), so those get the edge swipes too instead of a
/// full screen with no way home but the dots.
- (void)lc_openFullScreenWithZoomAnimated:(BOOL)animated {
    // Every open door consumes the card tap's ask: a
    // bring that reached this door without the from-rect
    // one still spends its unanimated/card-gate flags
    // here, on this open, never a later one.
    if ([self lc_consumeNextZoomOpenFlags]) animated = NO;
    // Opening is coming back, whichever way it ends below — zoom,
    // plain, or refused: the background hold a trip home left comes
    // off first, or every foreground diff this open earns would be
    // forced straight back to background. Only with no cover up or
    // on its way: a second open landing mid-swap must not lift the
    // foreground hold that swap is standing under.
    if (!self.zoomSnapshotVC && !self.zoomPresenting) [self lc_clearSceneHoldForReopen];
    if (!self.isMaximized || self.zoomSnapshotVC || self.zoomPresenting) {
        if (!self.zoomSnapshotVC && !self.zoomPresenting) self.view.hidden = NO;
        // No presentation will finish behind this return, so the
        // settled report is this return's own -- unless one is
        // still presenting, whose finish/dismissal/watchdog
        // reports instead. A settled cover standing here finished
        // in the past, exactly as in the from-rect door above.
        if (!self.zoomPresenting) {
            if (self.zoomSnapshotVC && self.lc_currentZoomFromCard) {
                [self lc_reportCardGateSettledForCover:self.zoomSnapshotVC
                                                reason:@"zoom cover already up (animated door)"];
            } else {
                [self lc_reportOpenStandingOrFailed:
                    self.zoomSnapshotVC ? @"zoom cover already up (animated door)"
                                        : @"not maximized, shown plain"];
            }
        }
        return;
    }
    if (@available(iOS 18.0, *)) {
    } else {
        self.view.hidden = NO;
        [self lc_reportOpenStandingOrFailed:@"pre-iOS 18, shown plain"];
        return;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        // No zoom to drive and no picture to shrink: the window simply shows,
        // as it did before any of this, and the dots take it home.
        self.view.hidden = NO;
        [self lc_reportOpenStandingOrFailed:@"Reduce Motion, shown plain"];
        return;
    }
    DecoratedAppSceneViewController *other = [self lc_otherZoomPresentedWindow];
    if (other) {
        // That app goes home without an animation, then this one opens on a
        // clean stage rather than from inside its picture.
        self.zoomPresenting = YES;
        __weak typeof(self) weakSelf = self;
        [other lc_dismissZoomAnimated:NO goesHome:YES completion:^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.zoomPresenting = NO;
            [strongSelf lc_openFullScreenWithZoomAnimated:animated];
        }];
        return;
    }
    UIWindow *window = self.view.window;
    // The real desktop icon, by item id, noted at tap time. No icon on
    // screen (search, a link, the dock's quick switch) or a cover already
    // up: the window simply shows, as before any of this, rather than a
    // zoom from nowhere or two covers tearing each other down.
    NSString *sourceID = [[LCZoomCoverState shared] sourceIDForBundleId:self.appSceneVC.bundleId];
    if (!window || !sourceID.length || [LCZoomCoverState shared].isCoverUp) {
        self.view.hidden = NO;
        // Shown plain, and no finish is coming: standing read off
        // the glass (no window at all is the one failure here --
        // the stage was ready when this open was asked for, so a
        // window still out of every window is not coming back by
        // being asked again).
        [self lc_reportOpenStandingOrFailed:
            !window ? @"no window to stand in"
                    : (!sourceID.length ? @"no zoom source icon, shown plain"
                                        : @"another cover up, shown plain")];
        return;
    }
    self.zoomWindowSize = window.bounds.size;

    BOOL liveSwap = !animated && !self.view.hidden;
    // What the system scales on an entrance: the last picture
    // taken when reopening from home, and the guest's own
    // launch screen on a cold launch, as iOS shows it -- and
    // where the guest has none of those, no picture at all:
    // the cover's black container ground stands, never a
    // synthesised launch picture and never a clear frame
    // the desktop shows through.
    // A live swap is no entrance: the window already stands
    // full screen on the glass (the maximize landing, a
    // promoted partner), square at rest, and only the cover
    // is coming up under it for the edge swipes. It captures
    // nothing -- the capture's gate sample, snapshot and
    // clone sample were three remote reads on the landing
    // breath, and what they bought was a still (or, refused,
    // an old still or the black ground) standing over the
    // live window for the runloops before the finish adopted
    // it: the flash on maximizing again after a spell small,
    // a frame of picture that was not the live scene. The
    // cover stands transparent with no picture (see
    // LCZoomSnapshotViewController), the live window shows
    // through it untouched until adoption moves it inside at
    // the same full-screen frame, and no hide gate counts
    // over a still that never stood. The cached tiers are
    // left exactly as they were: a card or a trip home
    // captures at its own commit, as it always has.
    UIView *snapshot = liveSwap ? nil : [self lc_captureZoomSnapshot];

    LCZoomSnapshotViewController *vc = [[LCZoomSnapshotViewController alloc]
        initWithSnapshotView:snapshot
              isLaunchScreen:liveSwap ? NO
                                      : self.lc_lastCoverPictureWasLaunchScreen
                    liveSwap:liveSwap];
    __weak typeof(self) weakSelf = self;
    vc.liveSceneHasRealPicture = ^BOOL { return [weakSelf lc_liveSceneHasRealPicture]; };
    vc.leftEdgeShouldClaim = ^BOOL { return [weakSelf lc_guestLeftEdgeShouldGoHome]; };
    // A close gesture plainly started across: the controls and
    // siblings step aside and the guest pauses, but the live
    // scene stays exactly where it is for the system to scale.
    vc.onInteractionBegan = ^{ [weakSelf lc_beginZoomInteraction]; };
    vc.onInteractionCancelled = ^{ [weakSelf lc_resumeLiveAfterZoomCancel]; };
    // No still-did-hide report to answer: the ground
    // stays clear under the cover (lc_restoreLiveParts),
    // so the still leaving changes nothing visible.
    __weak LCZoomSnapshotViewController *weakVC = vc;
    vc.onDismissed = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC) return;
        strongSelf.zoomSnapshotVC = nil;
        [strongSelf lc_cleanupZoomGoesHome:YES];
        // The hand took this presentation home before (or instead
        // of) its finish: an open still waiting on it has ended
        // without the window standing, and is told so here --
        // the deferred-finish-under-a-gesture path lands exactly
        // here when the gesture dismisses rather than springs
        // back.
        [strongSelf lc_reportOpenSettled:NO
                                  reason:@"zoom cover dismissed by hand"];
    };

    vc.onPresented = ^{ [weakSelf lc_finishZoomPresentation:weakVC]; };
    self.zoomSnapshotVC = vc;
    LCZoomPresentedWindow = self;
    self.zoomPresenting = YES;
    if (!self.zoomCountedInManager) {
        self.zoomCountedInManager = YES;
        [MultitaskDockManager shared].zoomPresentationCount++;
    }
    [self lc_installZoomEdgeStrips];
    // A window already full screen and showing (the green dot, a promoted
    // partner, a cancelled split picker) is not opening — only its cover
    // is. Hiding it, adopting it into a controller not yet in any window
    // and waiting for SwiftUI to put that cover up took the guest out of
    // the window across runloops with its view hidden, and UIKit answered
    // with a background diff: the screen flashed and a playing video
    // paused. So the live window stays exactly where and as it is, the
    // transparent cover goes up over it unanimated -- nothing of
    // it covers the live scene, which never left the glass --
    // and lc_finishZoomPresentation adopts it in the same
    // turn the cover reports itself up. Siblings stay too: a full-screen
    // cover takes the stage out of the window anyway, a close gesture
    // hides them itself, and the finish has nothing to restore. The
    // strips are already in, as they must be — the mirror knows a guest
    // cover by them from viewWillAppear on, and its gate is shut until
    // the cover settles.
    // A live swap's finish waits for the cover's own presented
    // report (appearance or coordinator completion), like every
    // other entrance: finishing a runloop after the cover merely
    // reached a window adopted the live window while the
    // presentation transition was still standing up, and the
    // reparenting cascade landed inside it. The half-second
    // insurance below only answers a report that went missing.
    LCNavLogF(@"[LCNav] zoom open animated=%@ liveSwap=%@", animated ? @"yes" : @"no", liveSwap ? @"yes" : @"no");
    // Before anything that can earn a background diff — hiding,
    // adopting into a controller in no window yet, the cover taking
    // the stage out of the window, the adoption at the finish — and
    // held until half a second after that finish stands the live
    // window back in front.
    [self lc_beginSceneForegroundHold];
    if (!liveSwap) {
        [self lc_hideSiblingsForZoom];
        self.view.hidden = YES;
        // No adoption before the cover is in a window. Official
        // LiveContainer and open-source Ncontainer never reparent
        // the guest window at all; our zoom cover needs the live
        // window inside it only once the entrance lands, which is
        // where lc_finishZoomPresentation adopts it (the liveSwap
        // order, now every path). Adopting into a controller in
        // no window yet put a three-deep containment chain
        // (cover -> window -> scene -> hosting controller) through
        // an off-window appearance cascade on presentation, the
        // sequence in the 27.3.1 crash log. The window stays the
        // stage's child, hidden, under the growing picture.
    }
    if (![[LCZoomCoverState shared] presentController:vc sourceID:sourceID
                                             animated:animated
                                             cardGate:self.lc_currentZoomFromCard]) {
        // The cover refused (another landed first): tear this down and
        // simply show the window, never strand it adopted and hidden.
        self.zoomSnapshotVC = nil;
        [self lc_cleanupZoomGoesHome:NO];
        [self lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
        // Cleanup stood the window back on the stage plain; that
        // standing (or its absence) is the settled report.
        [self lc_reportOpenStandingOrFailed:@"zoom cover refused, shown plain"];
        return;
    }
    if (liveSwap) {
        // The live window is waiting under (or, full-screen cover up,
        // out of the window behind) the transparent cover, so its finish must
        // not wait on a three-second timeout if only the appearance
        // report went missing: half a second on, a cover in the window
        // still presenting is finished here. lc_finishZoomPresentation
        // is once-only, so a real report landing first makes this a
        // no-op, and a cover not in the window is the timeout's below.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            LCZoomSnapshotViewController *presented = weakVC;
            if (!strongSelf || !presented || strongSelf.zoomSnapshotVC != presented || !strongSelf.zoomPresenting) return;
            if (!presented.view.window) return;
            LCNavLogF(@"[LCNav] live swap finish insurance fired");
            [strongSelf lc_finishZoomPresentation:presented];
        });
    }
    // A presentation whose completion never lands must not wedge this
    // window: `zoomPresenting` stuck on refuses every later open, which
    // on device is an icon that takes tap after tap and does nothing.
    // Seconds after any real entrance, still presenting means either the
    // picture never reached a window — tear it down and simply show the
    // window, as every other unsound presentation here does — or it is
    // up and only the completion went missing, so finish the open.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LCZoomPresentationWatchdogDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *presented = weakVC;
        if (!strongSelf || !presented || strongSelf.zoomSnapshotVC != presented || !strongSelf.zoomPresenting) return;
        if (presented.view.window) {
            [strongSelf lc_finishZoomPresentation:presented];
            return;
        }
        strongSelf.zoomSnapshotVC = nil;
        [presented dismissZoomAnimated:NO completion:^{
            [strongSelf lc_cleanupZoomGoesHome:NO];
            [strongSelf lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
            // The presentation never landed and the window stands
            // plain instead: the watchdog is this open's last
            // signal, and it reports like every other ending.
            [strongSelf lc_reportOpenStandingOrFailed:
                @"zoom presentation watchdog, shown plain"];
        }];
    });
}

/// The entrance is over (or its completion went missing and the timeout
/// above found the picture up): the live window shows above the picture,
/// and the picture leaves the render tree. Idempotent by the callers'
/// `zoomPresenting` checks and by clearing it first here.
- (void)lc_finishZoomPresentation:(LCZoomSnapshotViewController *)vc {
    // Once only: a real completion landing after the timeout already
    // finished the open must not restore the live scene over a close
    // gesture the user has since begun.
    if (!self.zoomPresenting) return;
    if (self.zoomInteractionInFlight) {
        // The entrance landed under a swipe that interrupted it (or
        // a timeout found it up mid-gesture): showing the live scene
        // now would put a remote layer into the system's dismissal
        // and restore the window under the finger. The spring-back
        // runs this finish; a dismissal cleans up instead.
        self.zoomFinishPending = YES;
        return;
    }
    if (self.zoomSnapshotVC && self.zoomSnapshotVC != vc) {
        // A stale cover's report (an insurance/watchdog/onPresented
        // of a presentation already superseded): the cover standing
        // now is still presenting, and clearing `zoomPresenting`
        // here would make its own finish an early return above --
        // the settled signal lost whole, the exact hole a deadline
        // retry used to paper over. Touch nothing; the standing
        // cover's finish, dismissal or watchdog reports.
        LCNavLogF(@"[LCNav] zoom finish from a stale cover ignored; standing cover still presenting");
        return;
    }
    self.zoomPresenting = NO;
    if (self.zoomSnapshotVC != vc || !vc) {
        // The presentation is gone under its own finish (dismissed
        // between the report and here): siblings back, and the
        // settled report read off the glass as it stands.
        [self lc_restoreSiblingsAfterZoom];
        [self lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
        [self lc_reportOpenStandingOrFailed:@"zoom presentation gone at its finish"];
        return;
    }
    // The adoption itself, every path, now that the cover is in
    // a window. It lands before
    // the settled report below: that report's pan scan used to run
    // while the window was still on the stage, cache whatever part
    // of the system's dismissal existed then, and stand for every
    // later scan — the dismissal the adoption provoked was never
    // suppressed, and a left swipe had two drivers.
    [self lc_adoptIntoZoomPresentation];
    [self lc_restoreSiblingsAfterZoom];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    // Standing full screen and live again: a guest still wanting
    // landscape (a player left open across a trip home) gets its
    // host turn re-issued -- the cleanup on the way home undid
    // the last one, and no fresh diff names the ask again.
    [self lc_reapplyGuestOrientationIfNeeded];
    [self lc_layoutZoomEdgeStrips];
    [self lc_applyLeftEdgeStripVisibility];
    // The entrance is over by whichever report landed here, so the edge
    // driver comes off its transition gate even when viewDidAppear was
    // the report that went missing — now that the hierarchy the scan
    // reads is the finished one.
    [vc notePresentationSettled];
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
    // The window stands full screen and live; the foreground hold
    // covers the hosting controller's last word on the move, then goes.
    [self lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
    // Whoever waited on this finish -- the switcher's grown
    // card above all -- is told now the live window stands.
    // A card gate is told only once this cover's own
    // dismissal interaction stands attached to its driver:
    // settled before that handed the hand a live app whose
    // first edge swipe had no dismissal of its own to
    // drive, and the scan then found whatever dismissal
    // the previous presentation left. The attach itself
    // says so (`onDismissalAttached`); a touch-down scan
    // that lands it says so too. No clock stands here.
    [self lc_reportCardGateSettledForCover:vc
                                    reason:@"zoom presentation finished"];
    // Prewarm, a beat on, with no finger anywhere: the pan cache
    // and pinch targets asked for again, so the first swipe after
    // opening does not pay for cold scans inside the began the
    // system anchors on. No picture is captured or installed: an
    // edge swipe scales the live scene itself now, and the still
    // is only taken at a commit (into the cards, or home in
    // cleanup), so there is no snapshot path left to warm and no
    // stale frame standing under the guest. What cannot be
    // prewarmed is the system's own first dismissal anchor — a
    // synthetic pinch would start a real dismissal — so that much
    // stays the system's. Guarded whole: a gesture, a dismissal or
    // another cover meanwhile and this does nothing.
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *cover = weakVC;
        if (!strongSelf || !cover || strongSelf.zoomSnapshotVC != cover
            || strongSelf.zoomPresenting) return;
        if (!strongSelf.zoomInteractionInFlight && !strongSelf.view.hidden) {
            [cover prewarmInteraction];
        }
        // The prewarm is the final scan a deferred card
        // gate waits on: still unattached here, its
        // settled report goes out as it stands, so the
        // still and touch-live handoff never stick.
        if (strongSelf.lc_openSettledDeferredForDismissal) {
            LCNavLogF(@"[LCNav] card-gate settled reported at prewarm final scan, dismissal unattached");
            [strongSelf lc_reportOpenStandingOrFailed:
                @"zoom presentation finished, dismissal unattached at prewarm"];
        }
    });
}

- (void)lc_hideSiblingsForZoom {
    if (self.zoomHiddenSiblings) return;
    NSMutableArray<UIView *> *hidden = [NSMutableArray array];
    for (UIView *sibling in [MultitaskDockManager shared].windowHostingView.subviews) {
        if (sibling != self.view && !sibling.hidden) {
            sibling.hidden = YES;
            [hidden addObject:sibling];
        }
    }
    self.zoomHiddenSiblings = hidden;
}

- (void)lc_restoreSiblingsAfterZoom {
    for (UIView *sibling in self.zoomHiddenSiblings) {
        // Still in the host only: a window closed meanwhile stays gone.
        if (sibling.superview) sibling.hidden = NO;
    }
    self.zoomHiddenSiblings = nil;
}

/// A close gesture has the finger (armed on intent, before the
/// system's began, so nothing here lands in the event the system
/// anchors its dismissal on -- the first-swipe jump): the controls
/// and siblings step aside and the guest pauses, and that is all.
/// The live scene is never hidden and no still is swapped in: the
/// system scales the cover with the remote layer standing in it,
/// exactly as it scales Settings' own views. The swap this
/// replaces -- intent hiding the live scene for a still, the
/// settle unhiding it with the still hiding frames later -- was
/// the flash on sliding in and back out, however each step was
/// cushioned. The card's still is captured at the pause,
/// before the guest is told to resign (a still pictured after
/// that word is the mask or black frame the resign left, and
/// the card stood pictureless for it); the cover's own
/// picture still captures at a commit: into the cards in
/// lc_holdGuestBackgroundForSwitcher, home in cleanup.
/// The entrance picture, if it still stands under the live window
/// inside its first frames, hides here where nothing can see it
/// go, so no stale frame shows through a transparent region of
/// the guest while it scales. The strips stay in the container
/// carrying the touch -- hiding one would cancel it -- but their
/// tint goes clear, so no band scales along with the cover.
- (void)lc_beginZoomInteraction {
    if (!self.zoomSnapshotVC) return;
    self.zoomInteractionInFlight = YES;
    // Not mid-entrance: there the picture is the screen being
    // scaled and the live window is still hidden inside it.
    if (!self.zoomPresenting) {
        [self.zoomSnapshotVC setSnapshotHidden:YES];
    }
    // The guest pauses under the finger (told to truly pause,
    // and deactivated as iOS does under the home gesture where
    // a real deactivation value is known, told it resigns
    // active over a foreground scene where none is), its live
    // layer frozen as the picture the system scales. A
    // spring-back resumes it; a commit takes the background
    // hold over a guest already paused.
    [self lc_pauseGuestForZoomInteraction];
    [self.zoomSnapshotVC setEdgeSensorTintVisible:NO];
    [self lc_hideSiblingsForZoom];
    self.lightsView.hidden = YES;
    self.topStripView.hidden = YES;
    self.tapOutsideScrim.hidden = YES;
}

- (void)lc_resumeLiveAfterZoomCancel {
    self.zoomInteractionInFlight = NO;
    if (!self.zoomSnapshotVC) {
        [self lc_resumeGuestAfterZoomInteraction];
        return;
    }
    if (self.zoomFinishPending) {
        // The entrance landed under this gesture; its deferred
        // finish is the whole restore — live window, settled report,
        // prewarm — in the order an uninterrupted opening runs it.
        self.zoomFinishPending = NO;
        [self lc_finishZoomPresentation:self.zoomSnapshotVC];
        [self lc_resumeGuestAfterZoomInteraction];
        return;
    }
    if (self.zoomPresenting) {
        // Sprung back while the entrance is still growing: the
        // snapshot stays the picture and the live window stays hidden
        // inside it, exactly as the opening had them. The finish
        // shows the live scene when the entrance lands; a remote
        // layer shown mid-zoom is what the snapshot exists to avoid.
        // The strips' tint back on for that finish to inherit.
        [self.zoomSnapshotVC setEdgeSensorTintVisible:YES];
        [self lc_resumeGuestAfterZoomInteraction];
        return;
    }
    [LCEdgeFlashLog log:@"restore controls after spring-back settle (live scene never left)"];
    [self lc_restoreSiblingsAfterZoom];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    [self lc_adoptIntoZoomPresentation];
    // Whatever the guest published under the finger applies now.
    [self lc_applyLeftEdgeStripVisibility];
    // No status-bar fix re-ask here: the front app and
    // its maximised state never changed under the finger,
    // so the claim standing from the entrance is already
    // the right one. Re-asking read the front window off
    // siblings this same restore had just unhidden, and
    // a flip there landed a bar change on top of the
    // system's own status-bar restore at the landing --
    // the claim in the log right after the rebound. The
    // entrance finish and the cleanup home still ask,
    // where the front app really does change.
    // The guest plays again last, over the live window that
    // never left the glass: its first active frame -- redraw,
    // status-bar style, player controls -- lands on the same
    // layer the finger was scaling, with no still to swap
    // against and no unhide in the same breath.
    [self lc_resumeGuestAfterZoomInteraction];
}

/// The live window has to sit above the snapshot the system is presenting,
/// and the only legal place above a presented controller's picture is inside
/// that controller. Moving the whole window host into the UIWindow instead —
/// the first version — crashed on device the moment a maximized app opened:
/// every window in the host is a child of the SwiftUI root controller, and a
/// child controller's view may not live outside its parent's hierarchy
/// ("should have parent view controller:(null) but actual parent is
/// UIHostingController"). So this one window changes parents properly —
/// willMove, view out, removeFromParent, addChild, view in, didMove — and
/// changes back in lc_returnToStageFromZoom when the presentation comes down,
/// whichever way it comes down. The guest's remote layer is never touched;
/// only its container's parent changes. Idempotent: the open completion and
/// a cancelled gesture call it again just to re-front the window.
- (void)lc_adoptIntoZoomPresentation {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    if (!vc) return;
    if (self.parentViewController == vc) {
        // Already this cover's child; its view back inside it too if
        // anything took the view out on its own (an exit path removes
        // the view and leaves the containment standing).
        if (self.view.superview != vc.view) {
            [self.view removeFromSuperview];
            if (!CGRectIsEmpty(vc.view.bounds)) self.view.frame = vc.view.bounds;
            [vc.view addSubview:self.view];
        } else if (vc.view.subviews.lastObject == self.view) {
            // Already standing exactly where adoption puts
            // it -- every spring-back lands here. Re-fronting
            // it anyway reordered the layer tree in the
            // landing transaction for no change of place.
            self.appSceneVC.delegate = self;
            return;
        } else {
            [vc.view bringSubviewToFront:self.view];
        }
        self.appSceneVC.delegate = self;
        return;
    }
    // Only a real stage is remembered as the stage. A window reopened
    // while its last cover's teardown was still in flight is adopted
    // straight out of that old snapshot controller, and recording
    // *it* here is the red-dot crash: the return below then made the
    // window the old snapshot's child again and put its view in the
    // SwiftUI root's host -- "child view controller should have
    // parent view controller:<UIHostingController> but actual parent
    // is:<LCZoomSnapshotViewController>". Out of a cover, whatever
    // stage was remembered before it stands.
    UIViewController *parent = self.parentViewController;
    if (parent && ![parent isKindOfClass:LCZoomSnapshotViewController.class]) {
        self.zoomStageParent = parent;
    }
    [self lc_detachFromParentViewController];
    if (self.parentViewController) return; // never addChild over a standing parent
    [vc addChildViewController:self];
    if (!CGRectIsEmpty(vc.view.bounds)) self.view.frame = vc.view.bounds;
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:self.view];
    [self didMoveToParentViewController:vc];
    // Leaving a window for an instant clears the scene delegate (its way out
    // of a retain cycle when a window really closes); this window never left
    // the stage, so it goes straight back.
    self.appSceneVC.delegate = self;
    // No synchronous foreground pin here either: the foreground
    // hold standing over the swap answers the background diff,
    // and a pin written while the cover is not yet in a window
    // is part of the 27.3.1 crash sequence.
    LCNavLogF(@"[LCNav] zoom swap adopted into cover, coverInWindow=%@", vc.view.window ? @"yes" : @"no");
}

/// Out of whatever parent stands, in containment's one legal order --
/// willMove to nil, the view out, removeFromParent -- and nothing is
/// added anywhere until this has run. Idempotent: no parent only takes
/// the view out, and a second call does nothing at all.
- (void)lc_detachFromParentViewController {
    if (self.parentViewController) {
        [self willMoveToParentViewController:nil];
        [self.view removeFromSuperview];
        [self removeFromParentViewController];
    } else {
        [self.view removeFromSuperview];
    }
}

/// The nearest controller above a view -- the only parent UIKit accepts
/// for a child whose view lands in that view.
- (UIViewController *)lc_viewControllerOwningView:(UIView *)view {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    }
    return nil;
}

/// Who a window standing in the host must be the child of: the host's
/// own owner read off the hierarchy as it is now (the SwiftUI root,
/// in or out of the window -- a full-screen cover takes the root's
/// view out of the window, not the host out of the root), and only
/// with the host owned by nobody the stage remembered at adoption.
/// A zoom snapshot controller is never the answer, remembered or
/// read: that answer is what crashed.
- (UIViewController *)lc_stageViewControllerForHost:(UIView *)host {
    UIViewController *owner = [self lc_viewControllerOwningView:host];
    if (owner && owner != self && ![owner isKindOfClass:LCZoomSnapshotViewController.class]) {
        return owner;
    }
    UIViewController *saved = self.zoomStageParent;
    if (saved && saved != self && ![saved isKindOfClass:LCZoomSnapshotViewController.class]) {
        return saved;
    }
    return nil;
}

/// The presentation is gone: this window goes back to the Home Screen
/// controller and the window host, by the same containment steps. A window
/// whose app exited while presented had its view taken off the stage already
/// (appSceneVCAppDidExit:) — it is only detached from the snapshot, never
/// put back on a stage it left.
///
/// Every state a teardown can actually find, not just the tidy one,
/// and idempotent over all of them: already the stage's child in the
/// host is a no-op (a cover that never adopted, a second cleanup);
/// a cover's child, a stray view in a cover under some other parent,
/// a view in the host under the wrong parent -- each is formally
/// detached whole first (lc_detachFromParentViewController) and only
/// then made the stage's child and put in the host, the stage being
/// the host's own owner rather than a remembered name that can be a
/// snapshot controller (see lc_adoptIntoZoomPresentation for how it
/// once was, and the crash that followed on the red dot).
- (void)lc_returnToStageFromZoom {
    if (LCZoomPresentedWindow == self) LCZoomPresentedWindow = nil;
    UIView *host = [MultitaskDockManager shared].windowHostingView;
    BOOL parentIsCover = [self.parentViewController isKindOfClass:LCZoomSnapshotViewController.class];
    if (!self.view.superview) {
        // The app exited while presented and its view was taken off
        // already: out of the snapshot, never back on a stage it left.
        if (parentIsCover) [self lc_detachFromParentViewController];
        self.zoomStageParent = nil;
        return;
    }
    UIViewController *stage = [self lc_stageViewControllerForHost:host];
    if (!stage) {
        // Nowhere legal to land: a cover's child is detached rather
        // than left to crash a later add, anything else stands as is.
        if (parentIsCover) [self lc_detachFromParentViewController];
        self.zoomStageParent = nil;
        return;
    }
    if (self.parentViewController == stage && self.view.superview == host) {
        self.zoomStageParent = nil;
        return;
    }
    [self lc_detachFromParentViewController];
    self.zoomStageParent = nil;
    if (self.parentViewController) {
        // The detachment did not take; adding a child or its view
        // anywhere from here is the crash itself, so nothing is added.
        LCNavLogF(@"[LCNav] zoom return: window still parented after detach, left detached");
        return;
    }
    // The host must stand inside the stage's hierarchy before
    // a child of the stage is put in it; a host left outside
    // the root is the parent-mismatch shape itself. The host
    // is a plain view, so moving it back is legal, and the
    // delegates a trip out of the window cleared go back on.
    BOOL hostInStage = NO;
    for (UIView *ancestor = host; ancestor; ancestor = ancestor.superview) {
        if (ancestor == stage.view) { hostInStage = YES; break; }
    }
    if (!hostInStage) {
        [stage.view addSubview:host];
        [[MultitaskDockManager shared] lc_restoreSceneDelegates];
    }
    self.view.autoresizingMask = UIViewAutoresizingNone;
    [stage addChildViewController:self];
    if (self.isMaximized && !CGRectIsEmpty(host.bounds)) self.view.frame = host.bounds;
    [host addSubview:self.view];
    [self didMoveToParentViewController:stage];
    self.appSceneVC.delegate = self;
}

/// The one way a zoom presentation comes down by code. `goesHome` leaves the
/// stage (edge swipe, yellow dot, another app opening), and cleanup puts
/// the guest under a background hold before it is staged again, so it
/// stops instead of playing on at home. Otherwise the caller places the
/// window — a small window, a half, picture in picture — from the completion,
/// with the presentation, strips and source already gone.
- (void)lc_dismissZoomAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    // The still before the word, as at the edge finger: a
    // code dismissal that signals first and captures after
    // pictures the resign's mask or black frame, and the
    // blank refusal leaves the card the icon. An animated
    // shrink home captures its cover picture here, before
    // the signal, and that one capture stores the card clone
    // with it -- the pre-hold capture and the shrink capture
    // used to run back to back on this breath (four remote
    // snapshots and a downscale between the yellow dot and
    // the first animation frame, which is part of why the
    // desktop read late coming back). Every other door home
    // keeps the pre-hold capture alone.
    BOOL capturedForShrink = NO;
    if (goesHome && animated && vc) {
        UIView *snapshot = [self lc_captureZoomSnapshot];
        [vc updateSnapshot:snapshot
            isLaunchScreen:self.lc_lastCoverPictureWasLaunchScreen];
        [self lc_hideSiblingsForZoom];
        capturedForShrink = YES;
    } else if (goesHome) {
        [self lc_captureSwitcherStillBeforeBackgroundHold];
    }
    // Going home by code (the yellow dot, another app opening):
    // the guest is told to truly pause as the shrink begins, not
    // when cleanup lands after it. Maximized only, checked in
    // the signal itself; a small window going to its dock never
    // comes through here and keeps playing.
    if (goesHome) [self lc_signalGuestBackgroundHeld:YES];
    // Going home takes the background hold here, in the home
    // path itself, before any dismissal or spring-back can
    // reactivate the guest under the cards.
    if (goesHome && !animated && self.appSceneVC.presenter.scene) {
        self.zoomPauseHoldGeneration = 0;
        self.zoomPauseHoldIsBackground = YES;
        LCSceneHoldBackground(self.appSceneVC.presenter.scene);
    }
    if (!vc) {
        if (goesHome) [self lc_cleanupZoomGoesHome:YES];
        if (completion) completion();
        // No presentation to finish: an open waiting on this
        // window ends here, home or standing plain as the glass
        // reads after the caller's placement above.
        if (goesHome) {
            [self lc_reportOpenSettled:NO reason:@"dismissed home, no zoom cover"];
        } else {
            [self lc_reportOpenStandingOrFailed:@"zoom dismissal, no cover standing"];
        }
        return;
    }
    // Cleared before the dismissal runs, so a state change landing mid-animation
    // sees no presentation to tear down twice, and the picture's own
    // viewDidDisappear cannot report this a second time.
    self.zoomSnapshotVC = nil;
    self.zoomPresenting = NO;
    if (animated && !capturedForShrink) {
        // The yellow dot and its kin shrink the screen as it is now, not as it
        // was when the window opened. (Going home, that capture
        // already ran above, before the held signal.)
        UIView *snapshot = [self lc_captureZoomSnapshot];
        [vc updateSnapshot:snapshot
            isLaunchScreen:self.lc_lastCoverPictureWasLaunchScreen];
        [self lc_hideSiblingsForZoom];
    }
    UIWindow *window = vc.view.window ?: self.view.window;
    if (!animated && !goesHome && window) {
        // Full screen to a small window, a half or picture in picture:
        // the app never leaves, so nothing about this may look like
        // leaving. The old path hid the live window, dismissed the
        // cover and only cleaned up in a completion a runloop or more
        // later — the guest out of the window and hidden across that
        // gap, which UIKit answered with a background diff: a flash, a
        // hitch, a playing video paused. Here the swap is one turn:
        // the window is back on the stage, visible, before the cover is
        // even asked to go, the scene is pinned foreground, and the
        // caller's completion runs exactly once, from exactly one of
        // the two branches below (the cover's own dismissal is handed
        // no completion at all, so its onDismiss and its fallback have
        // nothing to run twice). Cleanup cannot re-enter this: the
        // snapshot controller was cleared above, so anything it calls
        // that asks for a dismissal finds no presentation.
        //
        // The foreground hold opens before cleanup moves anything,
        // because the same-turn swap alone did not stop the hosting
        // controller answering the re-parenting (or the stage's
        // absence) with a background diff — the video paused, then
        // the pin resumed it. Under the hold that diff is answered
        // inside its own update. It lifts about half a second after
        // the caller's placement animation lands (the wrapper below:
        // a small window or a half takes some 0.3s to get there),
        // and the placement's first frame sync skips the resize
        // debounce, so the guest is told its new size in the turn the
        // frame starts moving instead of 50ms into the animation.
        [self lc_beginSceneForegroundHold];
        __weak typeof(self) weakDownSelf = self;
        void (^placeAndRelease)(void) = ^{
            typeof(self) strongSelf = weakDownSelf;
            if (!strongSelf) {
                if (completion) completion();
                return;
            }
            strongSelf.appSceneVC.shouldSkipDebounceOnce = YES;
            if (completion) completion();
            // Placed by the caller above (a small window, a half,
            // picture in picture): standing read off the glass is
            // the settled report for an open this swap superseded.
            [strongSelf lc_reportOpenStandingOrFailed:@"zoom swapped down, window placed"];
            [strongSelf lc_scheduleSceneForegroundHoldReleaseAfter:0.8];
        };
        UIView *host = [MultitaskDockManager shared].windowHostingView;
        BOOL hostInWindow = host.window != nil;
        LCNavLogF(@"[LCNav] zoom swap down hostInWindow=%@ viewHidden=%@",
              hostInWindow ? @"yes" : @"no", self.view.hidden ? @"yes" : @"no");
        if (hostInWindow) {
            // The stage never left the window: the live window moves
            // onto it in this turn, the now-empty cover is hidden so
            // SwiftUI taking its time over the removal shows nothing,
            // and the caller places the window at once.
            [self lc_cleanupZoomGoesHome:NO];
            vc.view.hidden = YES;
            [vc dismissZoomAnimated:NO completion:nil];
            [self.appSceneVC lc_pinSceneForeground];
            placeAndRelease();
            return;
        }
        // A full-screen cover took the presenter — stage and all — out
        // of the window, so the stage only returns when SwiftUI takes
        // the cover down. A picture of the window as it is this instant
        // stands in the window for that gap (never a flash of desktop,
        // never the cover's older picture), the live window is put back
        // on the stage and pinned foreground in this same turn, and the
        // shield comes down the moment the stage is in the window again.
        UIView *shield = self.view.hidden ? nil : [self pictureOfWindow];
        if (shield) {
            if (self.view.superview) {
                shield.frame = [self.view.superview convertRect:self.view.frame toView:window];
            }
            shield.userInteractionEnabled = NO;
            [window addSubview:shield];
        }
        [self lc_cleanupZoomGoesHome:NO];
        [self.appSceneVC lc_pinSceneForeground];
        [vc dismissZoomAnimated:NO completion:nil];
        [self lc_settleZoomSwapShield:shield host:host deadline:CACurrentMediaTime() + 0.35 completion:placeAndRelease];
        return;
    }
    // Going home, or a down-swap with no window to swap in: the
    // latter still never leaves, so it stands under the same hold
    // until its placement has had its beat. Going home gets the
    // background hold in cleanup, before the window is put back on
    // the stage visible.
    if (!goesHome) [self lc_beginSceneForegroundHold];
    self.view.hidden = YES;
    __weak typeof(self) weakSelf = self;
    [vc dismissZoomAnimated:animated completion:^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf) [strongSelf lc_cleanupZoomGoesHome:goesHome];
        if (completion) completion();
        if (!goesHome) [strongSelf lc_scheduleSceneForegroundHoldReleaseAfter:0.8];
        // The dismissal is the ending an open waiting on this
        // window gets: home is standing NO, a down-swap with no
        // window to swap in reads the glass after cleanup and
        // the caller's placement.
        if (goesHome) {
            [strongSelf lc_reportOpenSettled:NO reason:@"zoom dismissed home"];
        } else {
            [strongSelf lc_reportOpenStandingOrFailed:@"zoom dismissed down, window placed"];
        }
    }];
}

/// The stage coming back under a dismissed full-screen cover, watched a
/// frame at a time: the snapshot shield comes down, the scene is pinned
/// foreground again now that its view is really in the window, and the
/// caller's completion runs — once, here or at the deadline, never
/// wedged behind a stage that does not return.
- (void)lc_settleZoomSwapShield:(UIView *)shield host:(UIView *)host deadline:(NSTimeInterval)deadline completion:(void (^)(void))completion {
    if (host.window || CACurrentMediaTime() >= deadline) {
        LCNavLogF(@"[LCNav] zoom swap settled hostInWindow=%@ deadlineIn=%.0fms",
              host.window ? @"yes" : @"no",
              MAX(0, (deadline - CACurrentMediaTime()) * 1000));
        [shield removeFromSuperview];
        [self.appSceneVC lc_pinSceneForeground];
        if (completion) completion();
        return;
    }
    __weak typeof(self) weakSelf = self;
    // Asked again next runloop turn, not 16ms later: the stage
    // returns when SwiftUI takes the cover down, and a fixed
    // frame-length sleep after that moment was dead time in
    // front of the shrink animation -- up to a whole frame of
    // the window standing still after everything was ready.
    // Each turn yields the main queue whole, so the dismissal
    // that returns the stage is never starved by the asking,
    // and the common case lands a turn after the stage does.
    // The bound is a deadline, not a turn count: turns can
    // pass faster than frames, and the wait this replaces
    // was 20 x 16ms of wall time.
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [shield removeFromSuperview];
            if (completion) completion();
            return;
        }
        [strongSelf lc_settleZoomSwapShield:shield host:host deadline:deadline completion:completion];
    });
}

/// Closes through the system: the picture shrinks into the icon, the same
/// transition played backwards, and the app goes home.
- (void)lc_closeFullScreenWithZoomAnimated:(BOOL)animated completion:(void (^)(void))completion {
    [self lc_dismissZoomAnimated:animated goesHome:YES completion:completion];
}

/// The presentation is gone: strips, source and this window's share of the
/// manager's count go with it, the live parts are put back as they were, and
/// the host returns under the Home Screen. Going home also leaves the stage —
/// process, state and the last snapshot kept, so tapping the icon again grows
/// that picture back out.
- (void)lc_cleanupZoomGoesHome:(BOOL)goesHome {
    // A newer cover owns this window: this teardown is an old
    // dismissal reporting late (its completion block, an onDismiss, a
    // timeout -- every caller clears zoomSnapshotVC before asking, so
    // a cover standing here can only be a later one). Running it would
    // tear the new presentation's window out of its snapshot, hold a
    // reopened guest in the background and uncount a presentation
    // still up; the new cover's own teardown does all of this, once.
    // The caller's completion still runs where it was handed one.
    if (self.zoomSnapshotVC) {
        LCNavLogF(@"[LCNav] zoom cleanup skipped: a newer cover owns the window");
        return;
    }
    // The cover is down, whichever way the window lands (home, a
    // small window, a half, picture in picture): a host turned
    // landscape for this guest turns back now, before the
    // desktop or the small window is read in landscape. A
    // reopen re-issues the guest's standing ask.
    [self lc_restoreHostOrientationIfForced:goesHome ? @"zoom cover down, going home"
                                                      : @"zoom cover down, staying"];
    if (goesHome) {
        // Leaving the hand is use: the background cap's
        // eviction reads this stamp, so a guest just sent home
        // is the most recently used, however long ago it opened.
        if (self.dataUUID.length > 0) {
            [HomeAppSwitcherGuestUse noteGuestUsedWithUUID:self.dataUUID];
        }
        // The still for the next entrance, captured at this
        // commit home while the live scene still stands as the
        // hand left it (an edge swipe scaled it whole; a code
        // dismissal already hid the window and this answers the
        // capture that dismissal took). And the guest told to
        // truly pause, maximized only: the settings hold below
        // alone left video and sound playing at the desktop.
        if (self.isMaximized) {
            // Only while still in a window: a cover already taken
            // down leaves the scene off-window, where a remote
            // layer can snapshot blank and would replace the
            // standing picture with nothing. The last capture
            // (the cards' commit, a code dismissal's) stands then.
            if (self.view.window) [self lc_captureZoomSnapshot];
            [self lc_signalGuestBackgroundHeld:YES];
        }
        // Background before the stage, and held there. Cleanup puts
        // the window back in the host visible, restores its live
        // parts, and only then hides it — and hidden revokes no
        // appearance, so the guest's last word was foreground active
        // and its video played on at the Home Screen, after the pause
        // the dismissal itself had earned it. The hold reads the
        // scene as it stands, forces foreground off with the
        // deactivation reasons the system was really last seen
        // writing (never an invented bit), and answers every
        // foreground diff the staging below provokes inside its own
        // update. It stands until a reopen clears it. Edge swipe and
        // the full-screen yellow dot both come through here; a small
        // window into the dock (hideInDock) does not, and keeps
        // playing exactly as it always has.
        LCSceneHoldBackground(self.appSceneVC.presenter.scene);
        // Hidden before the stage, window and scene alike: re-parenting
        // a visible window into the host is an appearance, and the
        // foreground diff it earns should never be provoked in the
        // first place, hold or no hold. The restore below keeps the
        // scene hidden too; a reopen unhides both on its own path.
        self.view.hidden = YES;
        self.appSceneVC.view.hidden = YES;
        // Hidden before the stage: hidden was
        // not enough, on device -- re-parenting even a hidden
        // window is an appearance, and the hosting controller
        // answered it with an activating updateSettings: whose
        // after-the-block half no hold can govern, one turn of
        // foreground and a beat of video at home. An empty
        // shell re-staged earns no such call. Already parked
        // (the cards, a cross-page close) is a no-op. Staying
        // -- a small window, a half, picture in picture,
        // goesHome NO -- never parks: that window never leaves
        // and its guest keeps playing exactly as accepted.
        [self lc_parkSceneVC];
    }
    // Back on the stage first: everything below (hidden, sent to back, the
    // caller's small window or half) is stage placement, and the snapshot
    // controller this window was a child of is already gone.
    [self lc_returnToStageFromZoom];
    [self lc_restoreSiblingsAfterZoom];
    [self lc_removeZoomEdgeStrips];
    self.zoomPresenting = NO;
    self.zoomInteractionInFlight = NO;
    self.zoomFinishPending = NO;
    self.lc_currentZoomFromCard = NO;
    self.lc_openSettledDeferredForDismissal = NO;
    // The next-open flags are not cleared here: they may
    // already name a successor open asked over this
    // teardown, and that open's own door consumes them.
    // Going home, cleanup's background hold above already replaced
    // the gesture's pause — the guest stays paused into the icon.
    // Staying (a small window, a half), no pause may outlive the
    // cover it was taken for.
    if (goesHome) {
        self.zoomPauseHoldGeneration = 0;
        self.zoomPauseHoldIsBackground = NO;
    } else {
        [self lc_resumeGuestAfterZoomInteraction];
    }
    if (self.zoomCountedInManager) {
        self.zoomCountedInManager = NO;
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        dock.zoomPresentationCount = MAX(0, dock.zoomPresentationCount - 1);
    }
    [self lc_restoreLivePartsKeepingSceneHidden:goesHome];
    self.view.alpha = 1;
    self.view.transform = CGAffineTransformIdentity;
    if (goesHome) {
        self.view.hidden = YES;
        self.view.layer.cornerRadius = self.isMaximized ? LCMaximizedCornerRadius() : LCWindowCornerRadius;
        [self setTapOutsideScrimVisible:NO];
        [self.view.superview sendSubviewToBack:self.view];
    } else {
        // The caller places it from here, on stage and running.
        self.view.hidden = NO;
    }
    // The host back above the desktop, as on every open: the presentation
    // that covered it is gone.
    [[MultitaskDockManager shared] ensureWindowHostingViewOnStage];
    // No last-word write after staging: going home, the
    // background hold taken above answers any activating diff
    // the re-staging provoked inside its own update, and the
    // parked shell earns no appearance to answer in the first
    // place.
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
    // No tap-outside scrim to re-sync here: the nc dock never raises one
    // (the window's own scrim is dropped with the window above).
}

/// A window that has just become full screen by some path other than opening —
/// green dot, promoted partner, cancelled split picker, back from picture in
/// picture — gets the presentation (and with it the edge swipes) put up under
/// it, unanimated, once its frame has settled.
- (void)lc_syncZoomPresentationForFullScreen {
    if (!self.isMaximized || self.view.hidden || self.zoomSnapshotVC || self.zoomPresenting) return;
    // Full screen again by a door that earns no fresh guest
    // diff (maximize landing, back from picture in picture):
    // the guest's standing landscape ask goes out again.
    [self lc_reapplyGuestOrientationIfNeeded];
    [self lc_openFullScreenWithZoomAnimated:NO];
}

@end
