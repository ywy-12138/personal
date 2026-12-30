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

/// One sampled read of a picture's own bitmap, behind two
/// questions only: whether the live scene has a real picture
/// yet (the good version's blank refusal at capture), and
/// whether a still may stand in the disk tier. The gate
/// answers at capture/persist alone: a frame already on
/// disk stands as kept, and no readback re-judges it. It
/// never judges a picture already standing in memory for
/// display either: the frame captured at a commit -- the
/// guest's own resigned interface, privacy mask included --
/// is the card's picture as captured. `sampled` NO is no
/// verdict at all (no bitmap, or one that would not draw):
/// not real, and not proven black either, and an unsampled
/// frame writes no tier at all (transient use alone), so a
/// black clone can never lock itself in as the standing
/// picture every later capture is refused against.
typedef struct {
    BOOL sampled;
    BOOL hasRealPicture;
    BOOL uniformBlack;
    BOOL uniformWhite;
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
/// here -- only the capture/store points log, with the
/// statistics this returns.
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
    // Uniform extremes, not merely dark or light: the whole
    // sampled middle at one flat extreme. These name only the
    // frame that must not overwrite a standing good still (a
    // transition's black, an empty white before the first
    // frame); they never refuse a picture where nothing better
    // stands, because a guest whose interface really is flat
    // black or white -- a dark video, a light page -- is
    // showing exactly that, and its card should too.
    sample.uniformBlack = sample.mean <= 6 && brightest <= 24;
    sample.uniformWhite = pictured > 0 && nearWhite == pictured
        && sample.mean >= 249;
    // A real picture is any pictured frame at all. Variation
    // is not required: requiring points clear of both extremes
    // refused legitimate dark, light and video interfaces and
    // left their cards to whatever older tier answered, or to
    // plain ground. Only a transparent/empty frame is not one.
    sample.hasRealPicture = sample.alphaMean > 8 && pictured > 0;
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
/// The sample as a signature, for the store's same-frame
/// skip: every statistic the sampler read, so a changed
/// interface -- a privacy mask arriving over part of the
/// screen moves the near-black/near-white counts and the
/// mean -- is a different signature and persists whole,
/// while the identical frame sent home round after round
/// encodes and writes nothing again.
static NSString *lc_pictureSampleSignature(LCPictureSample sample,
                                           CGSize size) {
    if (!sample.sampled) return nil;
    return [NSString stringWithFormat:
        @"%.0fx%.0f/%lu/%lu/%lu/%lu/%lu/%lu",
        size.width, size.height,
        (unsigned long)sample.mean,
        (unsigned long)sample.brightest,
        (unsigned long)sample.nearBlack,
        (unsigned long)sample.nearWhite,
        (unsigned long)sample.pictured,
        (unsigned long)sample.alphaMean];
}

static NSString *lc_pictureSampleDescription(LCPictureSample sample) {
    if (!sample.sampled) return @"(none)";
    return [NSString stringWithFormat:
        @"(mean:%lu,brightest:%lu,nearBlack:%lu,nearWhite:%lu,pictured:%lu,alphaMean:%lu)",
        (unsigned long)sample.mean, (unsigned long)sample.brightest,
        (unsigned long)sample.nearBlack, (unsigned long)sample.nearWhite,
        (unsigned long)sample.pictured, (unsigned long)sample.alphaMean];
}

/// The guest minimized signal's standing state on the window,
/// so the signal door posts transitions alone.
static const void *LCGuestMinimizedSignalKey =
    &LCGuestMinimizedSignalKey;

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
/// The sample signature of the still last written (or read
/// back whole) per uuid, under the class lock: a persist
/// whose signature matches encodes and writes nothing.
static NSMutableDictionary<NSString *, NSString *>
    *LCSwitcherStillSignatures;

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

@implementation LCSwitcherStillStore

+ (void)initialize {
    if (self == LCSwitcherStillStore.class) {
        LCSwitcherStillPending = [NSMutableDictionary dictionary];
        LCSwitcherStillGenerations = [NSMutableDictionary dictionary];
        LCSwitcherStillLoads = [NSMutableDictionary dictionary];
        LCSwitcherStillSignatures = [NSMutableDictionary dictionary];
    }
}

+ (void)lc_persistStillImage:(UIImage *)image
                 forDataUUID:(NSString *)dataUUID
         containerFolderPath:(NSString *)containerFolderPath
              containerState:(LCSwitcherStillContainerState)containerState
       expectedAppIdentifier:(NSString *)expectedAppIdentifier
             sampleSignature:(NSString *)sampleSignature
              persistAllowed:(BOOL)persistAllowed {
    if (!LCSwitcherStillUUIDIsFolderName(dataUUID)
        || image.size.width < 1 || image.size.height < 1) {
        LCNavLogF(@"[LCNav] switcher still persist refused uuid=%@ image=%@",
                  dataUUID, image ? @"unusable" : @"none");
        return;
    }
    if (!persistAllowed) {
        // The capture's own blank verdict: a uniform
        // black/white or empty frame must not overwrite the
        // still a tombstone card will read. The same frame
        // in memory still stands transiently as captured --
        // display is not this gate's to refuse.
        return;
    }
    NSString *uuid = [dataUUID copy];
    NSString *namedFolder = [containerFolderPath copy];
    NSString *expected = [expectedAppIdentifier copy];
    NSString *signature = [sampleSignature copy];
    NSUInteger sequence = 0;
    NSUInteger generation = 0;
    @synchronized (self) {
        if (signature
                && [LCSwitcherStillSignatures[uuid]
                        isEqualToString:signature]) {
            // The frame on disk is this frame, by its whole
            // sample: no encode, no write, no queue entry.
            return;
        }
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
            return;
        }
        // Sampled here only where the capture could not
        // sample (no signature handed over): the same
        // blank-frame gate, guarding the disk alone.
        NSString *standingSignature = signature;
        if (!standingSignature) {
            LCPictureSample sample = lc_sampleUIImage(standing);
            if (!sample.hasRealPicture || sample.uniformBlack
                    || sample.uniformWhite) {
                LCNavLogF(@"[LCNav] switcher still persist refused uuid=%@ reason=not-real stats=%@",
                          uuid, lc_pictureSampleDescription(sample));
                return;
            }
            standingSignature =
                lc_pictureSampleSignature(sample, standing.size);
            @synchronized (self) {
                if ([LCSwitcherStillSignatures[uuid]
                        isEqualToString:standingSignature]) {
                    return;
                }
            }
        }
        NSString *folder = LCSwitcherStillFolderFor(uuid, namedFolder,
                                                    containerState, expected);
        if (!folder) {
            LCNavLogF(@"[LCNav] switcher still persist skipped uuid=%@ reason=no-owning-container",
                      uuid);
            return;
        }
        NSString *path = [folder stringByAppendingPathComponent:LCSwitcherStillFileName];
        // No flatten pass: the clone is redrawn opaque at
        // the downscale, and a raw clone's alpha is the
        // encoder's to composite on black, the card's own
        // ground -- the extra full-bitmap redraw bought
        // nothing the JPEG did not already decide.
        NSData *jpeg = UIImageJPEGRepresentation(standing, 0.85);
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
        @synchronized (self) {
            if (standingSignature) {
                LCSwitcherStillSignatures[uuid] = standingSignature;
            }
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
    [self lc_loadStillImageForDataUUID:dataUUID
                   containerFolderPath:containerFolderPath
                        containerState:LCSwitcherStillContainerStateLegacyProbe
                 expectedAppIdentifier:nil
                            completion:completion];
}

+ (void)lc_loadStillImageForDataUUID:(NSString *)dataUUID
                 containerFolderPath:(NSString *)containerFolderPath
                      containerState:(LCSwitcherStillContainerState)containerState
               expectedAppIdentifier:(NSString *)expectedAppIdentifier
                          completion:(void (^)(UIImage * _Nullable))completion {
    if (!completion) return;
    if (!LCSwitcherStillUUIDIsFolderName(dataUUID)) {
        LCNavLogF(@"[LCNav] switcher still load miss uuid=%@ reason=not-a-folder-name",
                  dataUUID);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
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
        BOOL retired = NO;
        @synchronized (self) {
            retired = LCSwitcherStillGenerationLocked(uuid) != generation;
        }
        NSString *folder = retired ? nil
            : LCSwitcherStillFolderFor(uuid, namedFolder,
                                       containerState, expected);
        NSString *path = folder
            ? [folder stringByAppendingPathComponent:LCSwitcherStillFileName] : nil;
        if (!path) {
            LCNavLogF(@"[LCNav] switcher still load miss uuid=%@ reason=%@",
                      uuid, retired ? @"retired" : @"no-owning-container");
        } else if (!LCSwitcherStillStatIsPlausible(path, NULL)) {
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
            if (!decoded || decoded.size.width < 1
                    || decoded.size.height < 1) {
                // A file that will not decode is a miss, never
                // a blank card: the plain ground stands. The
                // file is removed on this same serial queue so
                // the corrupt frame is not read back at every
                // card, and so a still standing in a duplicate
                // folder can answer the next load. Only a file
                // whose bytes were actually read is removed --
                // an unreadable file (file protection, a
                // vanished folder) may still be a good still.
                // What decoded stands as kept, flat or not:
                // the blank gate is at capture/persist alone.
                BOOL removed = NO;
                if (jpeg.length) {
                    removed = [NSFileManager.defaultManager
                        removeItemAtPath:path error:nil];
                }
                LCNavLogF(@"[LCNav] switcher still load corrupt uuid=%@ bytes=%lu removed=%d",
                          uuid, (unsigned long)jpeg.length, removed);
            } else {
                // The standing file's signature, so a later
                // capture of the same frame persists nothing
                // again. Sampled here, off the main queue,
                // once per load -- never per round.
                LCPictureSample sample = lc_sampleUIImage(decoded);
                NSString *signature = lc_pictureSampleSignature(
                    sample, CGSizeMake(decoded.size.width / 2,
                                       decoded.size.height / 2));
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
                image = decoded;
                if (signature) {
                    @synchronized (self) {
                        LCSwitcherStillSignatures[uuid] = signature;
                    }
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
            completion(stillRetired ? nil : image);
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
        [LCSwitcherStillSignatures removeObjectForKey:uuid];
    }
    dispatch_async(LCSwitcherStillQueue(), ^{
        // Every root, not just the first that holds the folder:
        // a container that moved roots leaves the file in the
        // old one, and a delete that stops at the first root
        // leaves a still standing for a container that is gone.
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
            if (![NSFileManager.defaultManager removeItemAtPath:path error:&error]) {
                LCNavLogF(@"[LCNav] switcher still delete failed uuid=%@ error=%@",
                          uuid, error);
            }
        }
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
        @synchronized (self) {
            for (NSString *uuid in LCSwitcherStillPending.allKeys) {
                if (![keep containsObject:uuid]) {
                    LCSwitcherStillInvalidateLocked(uuid);
                    [LCSwitcherStillSignatures removeObjectForKey:uuid];
                }
            }
            for (NSString *uuid in LCSwitcherStillSignatures.allKeys) {
                if (![keep containsObject:uuid]) {
                    [LCSwitcherStillSignatures removeObjectForKey:uuid];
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
                if (![files removeItemAtPath:path error:&error]) {
                    LCNavLogF(@"[LCNav] switcher still sweep failed uuid=%@ error=%@",
                              name, error);
                }
            }
        }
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
    // As at the zoom door: a launch picture that misses
    // every cache renders a runloop into the trip instead
    // of in front of its first frame, and stands in the
    // body when it lands where the trip still flies.
    __weak typeof(self) weakGenieSelf = self;
    self.lc_deferLaunchPictureRender = YES;
    self.lc_launchPictureLateBlock = ^(UIView *picture) {
        typeof(self) strongSelf = weakGenieSelf;
        UIView *flyer = strongSelf.dockFlyer;
        if (!strongSelf || !flyer || picture.window) return;
        UIView *body = flyer.subviews.firstObject;
        if (!body || body.subviews.count) return;
        picture.frame = body.bounds;
        picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        [body addSubview:picture];
    };
    UIView *launchPicture = [self lc_launchScreenPicture];
    self.lc_deferLaunchPictureRender = NO;
    self.lc_launchPictureLateBlock = nil;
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
    // Opaque either way: the launch picture itself, or the
    // systemBackground ground where the guest declared none.
    body.backgroundColor = UIColor.systemBackgroundColor;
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
    // Opaque redraw: the scene is full-bleed on an opaque
    // ground, and where the guest drew nothing black is the
    // card's own ground. An opaque clone also ends the
    // store's flatten redraw whole -- the JPEG takes it as
    // it stands.
    format.opaque = YES;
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
    picture.opaque = YES;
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
    format.opaque = YES;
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

/// A copy of a standing picture the cover or a card may own:
/// the switcher clone itself stays where the card reads it, so
/// the borrower takes the same image in its own view (shared
/// bitmap, no redraw), or a snapshot of the picture where it
/// carries no image shape to share. Bounds are the whole
/// check: a picture already standing -- the app's own blur
/// cover included -- is handed out as captured, never refused
/// for sampling flat or dark. The black-frame gate guards
/// persisting to disk alone.
static UIView *lc_copyOfPicture(UIView *picture) {
    if (!lc_pictureIsUsable(picture)) return nil;
    UIImage *image = lc_imageFromSwitcherPicture(picture);
    if (image) {
        UIImageView *copy = [[UIImageView alloc] initWithFrame:picture.bounds];
        copy.image = image;
        copy.contentMode = UIViewContentModeScaleToFill;
        copy.backgroundColor = picture.backgroundColor;
        copy.opaque = picture.opaque;
        copy.autoresizingMask = UIViewAutoresizingNone;
        return copy;
    }
    UIView *copy = [picture snapshotViewAfterScreenUpdates:NO];
    return lc_pictureIsUsable(copy) ? copy : nil;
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
/// at all answers nil, and the cover's own opaque
/// systemBackground ground (not a launch picture) is what
/// stands until a real frame or still exists.
///
/// The dictionary's semantics are the system's: its mere
/// presence is a launch screen, an empty one included. The
/// ground is the declared colour, or `systemBackground`
/// where none is declared (or the named colour will not
/// resolve), resolved against this appearance either way,
/// and the declared image stands centred over it. A
/// storyboard's ground is its root view's background, or
/// black where the root declares none (a clear root is
/// none), as the system renders it; a legacy image stands
/// over systemBackground. A storyboard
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
    if (bundle && self.lc_deferLaunchPictureRender
        && self.lc_launchPictureLateBlock) {
        // An entrance asked and the render missed every
        // cache: resolving the guest's storyboard or launch
        // image here, on the main thread, stood in front of
        // the zoom's first frame. The entrance grows on the
        // systemBackground ground now and the picture renders a
        // runloop later, handed to the door that asked to
        // stand where that entrance still wants it. The
        // render itself is unchanged and caches as it
        // always did, so the next open is a hit.
        void (^lateBlock)(UIView *) = self.lc_launchPictureLateBlock;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            UIView *picture = [strongSelf lc_launchScreenPicture];
            if (picture) lateBlock(picture);
        });
        return nil;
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
                    // over systemBackground: the asset's own
                    // full-resolution bitmap is neither retained
                    // in the cache nor scaled by the compositor
                    // on every open.
                    UIGraphicsImageRendererFormat *format =
                        [UIGraphicsImageRendererFormat preferredFormat];
                    format.scale = 1.0;
                    format.opaque = YES;
                    UIGraphicsImageRenderer *renderer =
                        [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
                    UIImage *rendered = [renderer imageWithActions:
                        ^(UIGraphicsImageRendererContext *context) {
                            [UIColor.systemBackgroundColor setFill];
                            UIRectFill(CGRectMake(0, 0, size.width, size.height));
                            [best drawInRect:CGRectMake(0, 0, size.width, size.height)];
                        }];
                    cacheImage = rendered ?: best;
                    cacheGround = UIColor.systemBackgroundColor;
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
    // Cached whole once known (see the property): the probe
    // below -- bundle lookup, root lstats, plist read -- ran
    // on the main thread at every capture, every load and
    // every card ask. The store still verifies the named
    // folder where it stands before any read or write.
    if (self.lc_cachedContainerFolder.length
            && [self.lc_cachedContainerFolder.lastPathComponent
                    isEqualToString:self.dataUUID]) {
        if (folderOut) *folderOut = self.lc_cachedContainerFolder;
        if (expectedOut) {
            *expectedOut = self.lc_cachedContainerExpectedApp;
        }
        return LCSwitcherStillContainerStateKnown;
    }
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
    self.lc_cachedContainerFolder = found;
    self.lc_cachedContainerExpectedApp = plistApp ?: bundleIdentifier;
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

/// The disk still for the cover, asked for off the main queue
/// (the store decodes there) and installed on arrival only
/// where no zoom still stands: memory's picture, whatever
/// frame the app left standing, is never displaced by a file,
/// and no freshness arbitration runs between the tiers. The
/// launch picture stands meanwhile, exactly as iOS stands it
/// until the first frame, and a still that lands while it
/// stands takes its place under the live window. One load at
/// a time; a shed meanwhile retires it by generation, and a
/// still that lands after the guest's real picture already
/// hid the launch picture is cached for the next open instead
/// of being swapped in under a running guest.
- (void)lc_loadDiskStillForCoverIfNeeded {
    // Only a standing zoom still answers this load. The
    // switcher clone does not: this door is reached exactly
    // where copying the clone for the cover failed, and
    // refusing the disk tier for the clone's sake left the
    // launch picture standing over a still that was on disk.
    if (self.lc_coverStillLoadInFlight || !self.dataUUID.length
        || [self lc_pictureWipeBlocked]
        || lc_pictureIsUsable(self.lastZoomSnapshotView)) {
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
                                            completion:^(UIImage *image) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.lc_coverStillLoadInFlight = NO;
        if (!image || [strongSelf lc_pictureWipeBlocked]
            || generation != strongSelf.lc_coverStillLoadGeneration
            || lc_pictureIsUsable(strongSelf.lastZoomSnapshotView)) {
            return;
        }
        UIImageView *picture = [[UIImageView alloc]
            initWithFrame:CGRectMake(0, 0, image.size.width, image.size.height)];
        picture.image = image;
        picture.contentMode = UIViewContentModeScaleToFill;
        picture.autoresizingMask = UIViewAutoresizingNone;
        strongSelf.lastZoomSnapshotView = picture;
        // A real still stands now; the launch picture's cache
        // goes (a cover showing it holds its own copy until
        // the swap below, or the cover itself goes down).
        lc_dropLaunchScreenPicture(strongSelf);
        LCZoomSnapshotViewController *cover = strongSelf.zoomSnapshotVC;
        if (cover && strongSelf.zoomPresenting && cover.snapshotIsLaunchScreen && !cover.isSnapshotHidden) {
            strongSelf.lc_lastCoverPictureWasLaunchScreen = NO;
            [cover updateSnapshot:picture isLaunchScreen:NO];
            // Mid-entrance only: once landed, the live guest
            // is the screen and the cover picture is ground
            // under it; swapping then would cover the guest
            // with an older frame. Cached above instead.
        }
    }];
}

/// The cover picture when no fresh capture can be taken -- a
/// hidden scene (reopening, cold) or a capture that came back
/// blank: the last zoom still, then a copy of the switcher
/// clone (the clone itself stays for the card), then the disk
/// still on its way in, with the guest's own launch screen
/// standing until it lands. Bounds are the whole check on a
/// standing tier: the frame captured at the commit, the
/// guest's own resigned interface included, answers as
/// captured. Nil where no
/// tier answers and the guest declared no launch picture of
/// its own: no picture stands, never a synthesised ground.
- (UIView * _Nullable)lc_cachedCoverPicture {
    if ([self lc_pictureWipeBlocked]) {
        // Wiped: no cached tier answers, disk included --
        // the guest's own launch picture stands, as cold,
        // and where it has none, no picture stands.
        UIView *launch = [self lc_launchScreenPicture];
        self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
        return launch;
    }
    if (lc_pictureIsUsable(self.lastZoomSnapshotView)) {
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return self.lastZoomSnapshotView;
    }
    UIView *copy = lc_copyOfPicture(self.lc_switcherPictureView);
    if (copy) {
        self.lastZoomSnapshotView = copy;
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return copy;
    }
    [self lc_loadDiskStillForCoverIfNeeded];
    UIView *launch = [self lc_launchScreenPicture];
    self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
    return launch;
}

/// Whether the scene can be pictured at all this instant:
/// in a window, with no ancestor hidden or faded out. The
/// old guard read the window's and scene's own flags alone,
/// so a capture taken under a quarantined cover or a hidden
/// host -- the second commit behind the cards -- pictured
/// black and wrote it over the standing clone and disk
/// still. An off-window or covered scene answers no here,
/// and the standing tiers answer instead, whole.
static BOOL lc_sceneCanBePictured(UIView *scene) {
    if (!scene || !scene.window
        || scene.bounds.size.width < 8
        || scene.bounds.size.height < 8) {
        return NO;
    }
    for (UIView *view = scene; view; view = view.superview) {
        if (view.hidden || view.alpha < 0.1) return NO;
    }
    return YES;
}

/// A copy of the standing still for a borrower to own: the
/// switcher clone first (it is never lent whole), then the
/// zoom picture. Nil where no tier stands.
- (UIView * _Nullable)lc_standingPictureCopy {
    if ([self lc_pictureWipeBlocked]) return nil;
    UIView *copy = lc_copyOfPicture(self.lc_switcherPictureView);
    if (copy) return copy;
    return lc_copyOfPicture(self.lastZoomSnapshotView);
}

/// A picture of the guest scene as it is this instant. The
/// scene view alone, which is full-bleed in every state: no
/// traffic lights, no sensor strips, no scrim can be in it
/// by construction, and nothing has to be hidden to take it.
/// Capture timing: at the commit, after the resign word has
/// let the guest cover itself where it does -- its own
/// privacy mask standing in the picture exactly as iOS's
/// card shows it, no host mask, no detector -- and before
/// the minimized word and before hiding, with the scene
/// still in its window drawing. A hidden, covered or
/// off-window scene keeps the standing tiers whole rather
/// than replacing them with a blank. A blank frame --
/// uniform black/white, transparent, no contents -- and an
/// unsampled one write no tier at all (clone, cover cache
/// and disk alike): where a standing picture exists it
/// answers, and where none does the frame is transient
/// only, for the animation in hand, so a black frame can
/// never become the clone every later capture is refused
/// against. A pictured frame with variation stores as the
/// @2x clone and the disk still; the full-resolution
/// snapshot itself is the caller's transient (the shrink
/// in hand) and is not retained resident beside the clone
/// -- a reopen's entrance copies the clone, shared bitmap,
/// no redraw and no second full-screen bitmap standing
/// over every background guest.
- (UIView * _Nullable)lc_captureZoomSnapshot {
    UIView *scene = self.appSceneVC.view;
    if (!lc_sceneCanBePictured(scene)) {
        // Hidden, covered or off-window (a cold maximized
        // window before its cover adopts it, a second commit
        // under the cards): no guest frame can be pictured,
        // so the cached tiers answer -- the launch picture
        // on a cold open, never a snapshot of the opaque
        // ground or of a quarantined cover's black.
        return [self lc_cachedCoverPicture];
    }
    // One snapshot, sampled in place: the clone below is a
    // copy of this same bitmap, downscaled for the card,
    // and the sample's verdict and signature travel with
    // the persist, so the store re-samples nothing.
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    if (!lc_pictureIsUsable(snapshot)) {
        return [self lc_cachedCoverPicture];
    }
    id contents = snapshot.layer.contents;
    LCPictureSample sample = (contents
        && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID())
        ? lc_sampleCGImage((__bridge CGImageRef)contents)
        : (LCPictureSample){0};
    BOOL blankExtreme = sample.sampled
        && (!sample.hasRealPicture || sample.uniformBlack
            || sample.uniformWhite);
    BOOL standingTier = lc_pictureIsUsable(self.lastZoomSnapshotView)
        || lc_pictureIsUsable(self.lc_switcherPictureView);
    if ((blankExtreme || !sample.sampled) && standingTier) {
        // A uniform black/white, empty or unsampled frame
        // never overwrites a standing good still.
        return [self lc_cachedCoverPicture];
    }
    self.lc_lastCoverPictureWasLaunchScreen = NO;
    if ([self lc_pictureWipeBlocked] || blankExtreme
            || !sample.sampled) {
        // Transient only, for the animation in hand: never
        // cached, cloned or persisted (a wiped state, or a
        // frame no tier may keep -- see above).
        return snapshot;
    }
    // A fresh still stands; the launch picture's cache goes
    // with it (a cover showing it holds its own copy).
    lc_dropLaunchScreenPicture(self);
    // The switcher's clone, of this same bitmap (shared, no
    // second remote snapshot), never put in any hierarchy.
    // Only a usable one replaces the last, so a failed clone
    // cannot blank a card that had one.
    UIView *clone = lc_copyOfPicture(snapshot);
    if (lc_pictureIsUsable(clone)) {
        clone.autoresizingMask = UIViewAutoresizingNone;
        // Retained at card resolution, not the glass's (see
        // lc_downscaledSwitcherPicture); the full-resolution
        // snapshot above is not retained beside it.
        UIView *picture = lc_downscaledSwitcherPicture(clone);
        self.lc_switcherPictureView = picture;
        if (self.lastZoomSnapshotView != snapshot) {
            // The clone answers every later door; the zoom
            // picture tier lets go of whatever full-size
            // frame it held. A cover already showing that
            // view keeps its own reference until it goes.
            self.lastZoomSnapshotView = nil;
        }
        // The same clone, kept on disk under the memory tier
        // (LCSwitcherStillStore), for the tombstone card,
        // with this capture's sample verdict and signature.
        UIImage *still = lc_imageFromSwitcherPicture(picture);
        if (still) {
            NSString *containerFolder = nil;
            NSString *expectedAppIdentifier = nil;
            LCSwitcherStillContainerState containerState =
                [self lc_switcherStillContainerState:&containerFolder
                               expectedAppIdentifier:&expectedAppIdentifier];
            [LCSwitcherStillStore lc_persistStillImage:still
                                         forDataUUID:self.dataUUID
                                 containerFolderPath:containerFolder
                                      containerState:containerState
                               expectedAppIdentifier:expectedAppIdentifier
                                     sampleSignature:lc_pictureSampleSignature(
                                         sample, scene.bounds.size)
                                      persistAllowed:!blankExtreme];
        }
    } else {
        // No clone could be made: the snapshot itself is
        // the one standing tier, kept whole rather than
        // leaving the card and the reopen pictureless.
        self.lastZoomSnapshotView = snapshot;
    }
    return snapshot;
}

/// Whether the live scene's frame has arrived under the
/// entrance picture: one snapshot of the scene, sampled. A
/// pictured frame with any variation is the guest's. A
/// uniform black/white frame may be the host's opaque ground
/// before the first frame or a flat guest interface; the
/// caller bounds how long it waits on that ambiguity, so a
/// flat interface is covered only briefly, never for good,
/// and a missing frame never shows as black/white ground.
/// The ancestor guard stands here too: a scene under a
/// hidden host pictures nothing, whatever its own flags say.
- (BOOL)lc_liveFrameStands {
    UIView *scene = self.appSceneVC.view;
    if (!lc_sceneCanBePictured(scene)) return NO;
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    id contents = snapshot.layer.contents;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) {
        return NO;
    }
    LCPictureSample sample =
        lc_sampleCGImage((__bridge CGImageRef)contents);
    return sample.sampled && sample.hasRealPicture
        && !sample.uniformBlack && !sample.uniformWhite;
}

/// The entrance picture stays over the live window after the
/// zoom lands -- sinking it under the live window's opaque
/// ground at the finish exposed black in dark mode and white
/// in light for exactly the frames the picture exists to
/// cover. It sinks only once the guest's real frame stands
/// under it, checked at once and then at widening intervals
/// with a hard cap (about 0.75s), so a flat interface or a
/// guest that never frames cannot keep a stale picture for
/// good. Where the picture is the guest's own resigned
/// interface (its privacy mask), the sink also waits for
/// the become-active ack: the guest takes its mask down in
/// that handler, and sinking before it would show the mask
/// live, then clear -- the cover stands until the ack and
/// the frame under it is the unmasked one, bounded by the
/// same cap. One chain per cover, and a cover whose
/// picture already sank is never re-asked by the finish:
/// the cover-in-window chain succeeding used to clear its
/// flag and the finish started a second chain of scene
/// snapshots for the same answer, every reopen.
- (void)lc_sinkCoverPictureWhenLiveFrameStands:(LCZoomSnapshotViewController *)cover {
    if (self.lc_sinkDoneCover == cover) return;
    if (self.lc_sinkChainRunning && self.lc_sinkCover == cover) return;
    self.lc_sinkCover = cover;
    self.lc_sinkChainRunning = YES;
    [self lc_sinkCoverPicture:cover attempt:0];
}

- (void)lc_sinkCoverPicture:(LCZoomSnapshotViewController *)cover
                    attempt:(NSUInteger)attempt {
    if (!cover || self.zoomSnapshotVC != cover
            || self.zoomInteractionInFlight || self.view.hidden
            || cover.isSnapshotHidden || cover.snapshotIsGroundUnderLive) {
        // Stopped at a guard, not sunk: the finish may ask
        // once more where the entrance landed under a
        // gesture. A sunk cover is marked done below and
        // is never asked again.
        if (self.lc_sinkCover == cover) self.lc_sinkChainRunning = NO;
        if (cover.snapshotIsGroundUnderLive) {
            self.lc_sinkDoneCover = cover;
        }
        return;
    }
    static const NSTimeInterval delays[] = {0.05, 0.1, 0.2, 0.4};
    BOOL becomeActiveAcked = self.lc_becomeActiveSequence == 0
        || [self lc_guestLifecycleAckSequence]
            >= self.lc_becomeActiveSequence;
    if (attempt > 3
            || (becomeActiveAcked && [self lc_liveFrameStands])) {
        if (self.lc_sinkCover == cover) self.lc_sinkChainRunning = NO;
        self.lc_sinkDoneCover = cover;
        [cover hideSnapshotAfterLiveRestore];
        return;
    }
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakCover = cover;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(delays[attempt] * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
        [weakSelf lc_sinkCoverPicture:weakCover attempt:attempt + 1];
    });
}

/// The app switcher's picture of this window: what comes
/// back is the caller's own copy, never the standing picture
/// itself, so no borrower geometry is ever written back onto
/// the clone and no view is ever lent into two hierarchies.
/// Minimized standing -- the commit already captured this
/// leaving's one still, the guest's own resigned interface
/// -- the clone copy answers and nothing is pictured fresh:
/// a fresh capture here was the cards' second full-screen
/// snapshot of the round, and under the cards' quarantine
/// it pictured black over the clone. On stage and not
/// minimized (a small window's card) it is a fresh capture
/// of the guest scene; a blank or unsampled fresh frame is
/// refused where a standing picture exists, so a paused
/// video's black frame never becomes the card, and stands
/// transiently only where nothing better does. Out of
/// sight the guest cannot be pictured again, so a copy of
/// the switcher clone stands in; failing that a copy of
/// the zoom's cached picture, then of the genie's flyer
/// from the trip into the icon. Bounds are the whole check
/// on a standing tier. Nil is a perfectly good answer -- a
/// window never pictured -- and the card stands its plain
/// ground, no icon in the middle.
- (UIView *)lc_takeSwitcherPicture {
    if ([self lc_pictureWipeBlocked]) {
        // The wiped state pictures nothing for a card, fresh
        // or cached; the card stands plain until relaunch.
        return nil;
    }
    UIView *scene = self.appSceneVC.view;
    if (!self.lc_commitStanding && lc_sceneCanBePictured(scene)) {
        UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
        if (lc_pictureIsUsable(snapshot)) {
            id contents = snapshot.layer.contents;
            LCPictureSample sample = (contents
                && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID())
                ? lc_sampleCGImage((__bridge CGImageRef)contents)
                : (LCPictureSample){0};
            BOOL blankExtreme = sample.sampled
                && (!sample.hasRealPicture || sample.uniformBlack
                    || sample.uniformWhite);
            BOOL standingTier = lc_pictureIsUsable(self.lc_switcherPictureView)
                || lc_pictureIsUsable(self.lastZoomSnapshotView);
            if ((!blankExtreme && sample.sampled) || !standingTier) {
                snapshot.autoresizingMask = UIViewAutoresizingNone;
                return snapshot;
            }
        }
        // A blank or unsampled fresh frame with a standing
        // picture below: the standing picture beats a
        // black card.
    }
    UIView *own = lc_copyOfPicture(self.lc_switcherPictureView);
    if (own) return own;
    UIView *cached = lc_copyOfPicture(self.lastZoomSnapshotView);
    if (cached) return cached;
    UIView *genie = self.lc_geniePicture;
    if (genie && !genie.superview) {
        UIView *copy = lc_copyOfPicture(genie);
        if (copy) return copy;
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
    // A picture standing as ground under the live window is
    // not showing: replacing it with the launch picture
    // would install that picture over the live guest.
    BOOL coverPictureHidden = cover.isSnapshotHidden
        || cover.snapshotIsGroundUnderLive;
    [self.lc_switcherPictureView removeFromSuperview];
    [self.lastZoomSnapshotView removeFromSuperview];
    [self.lc_geniePicture removeFromSuperview];
    self.lc_switcherPictureView = nil;
    self.lastZoomSnapshotView = nil;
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
    if (self.lightsView) [self.view bringSubviewToFront:self.lightsView];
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

/// The guest told, in so many words, where a maximized
/// window stands in its leaving (see utils.h): resigned
/// (inactive alone -- the guest delivers the public resign
/// words and covers itself where it does, video and audio
/// untouched), minimized (true background -- the process
/// keeps running, nothing is suspended or frozen, video
/// alone stops in the guest and audio and the session are
/// never touched), or foreground again (the matching
/// become-active first, then the paused video resumes).
/// The state of a Darwin notification named for the
/// container, the guestNavState pattern in the other
/// direction, so a guest that missed the post can still
/// read the word standing; the sequence above the word
/// names this saying of it for the guest's ack. Only
/// transitions post. Only a maximized window ever posts
/// resigned or minimized: a small, split or
/// picture-in-picture window keeps playing wherever it
/// goes, and the doors check `isMaximized` themselves.
/// Answers the sequence said, or 0 where nothing was said
/// (already standing, not maximized, no container, or the
/// registration failed -- standing is recorded only once
/// the word really went out, so a failed registration is
/// never remembered as a transition the guest was told).
- (NSUInteger)lc_signalGuestLifecycle:(uint64_t)word {
    if (word != LC_GUEST_MINIMIZED_STATE_FOREGROUND
            && !self.isMaximized) {
        return 0;
    }
    if (!self.dataUUID.length) return 0;
    NSNumber *standing =
        objc_getAssociatedObject(self, LCGuestMinimizedSignalKey);
    if (standing
            && (standing.unsignedLongLongValue & 0xff) == word) {
        return 0;
    }
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_MINIMIZED_STATE_NOTIFICATION_PREFIX, self.dataUUID];
    int token = self.guestMinimizedNotifyToken;
    if (!self.hasGuestMinimizedNotifyToken) {
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 0;
        self.guestMinimizedNotifyToken = token;
        self.hasGuestMinimizedNotifyToken = YES;
    }
    NSUInteger sequence = ++self.lc_lifecycleSequence;
    uint64_t wireState = word | ((uint64_t)sequence << 8);
    notify_set_state(token, wireState);
    notify_post(name.UTF8String);
    objc_setAssociatedObject(self, LCGuestMinimizedSignalKey,
                             @(wireState),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    self.lc_resignStanding =
        word == LC_GUEST_MINIMIZED_STATE_RESIGNED
        || word == LC_GUEST_MINIMIZED_STATE_MINIMIZED;
    if (word == LC_GUEST_MINIMIZED_STATE_FOREGROUND
            && standing
            && (standing.unsignedLongLongValue & 0xff)
                != LC_GUEST_MINIMIZED_STATE_FOREGROUND) {
        // The sink waits on this ack before showing the
        // live frame the guest unmasked in its handler.
        // A clear with no resign behind it (a cold open)
        // waits on nothing.
        self.lc_becomeActiveSequence = sequence;
    }
    return sequence;
}

- (void)lc_signalGuestMinimized:(BOOL)minimized {
    [self lc_signalGuestLifecycle:minimized
        ? LC_GUEST_MINIMIZED_STATE_MINIMIZED
        : LC_GUEST_MINIMIZED_STATE_FOREGROUND];
}

/// The resign word alone, at a maximized leaving's start:
/// an edge swipe's began (the guest covers itself under
/// the finger, as iOS resigns an app under the home
/// gesture), or a code close before anything is captured
/// or hidden. Already resigned or minimized answers 0 --
/// the word standing is the one the guest acked or will.
- (NSUInteger)lc_signalGuestResigned {
    return [self lc_signalGuestLifecycle:
        LC_GUEST_MINIMIZED_STATE_RESIGNED];
}

/// The last lifecycle sequence the guest acked, read
/// standing off its ack channel; 0 where no channel
/// answers (no container, registration or read failed --
/// the wait below is bounded either way).
- (NSUInteger)lc_guestLifecycleAckSequence {
    if (!self.dataUUID.length) return 0;
    int token = self.guestLifecycleAckNotifyToken;
    if (!self.hasGuestLifecycleAckNotifyToken) {
        NSString *name = [NSString stringWithFormat:@"%s%@",
            LC_GUEST_LIFECYCLE_ACK_NOTIFICATION_PREFIX, self.dataUUID];
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) {
            return 0;
        }
        self.guestLifecycleAckNotifyToken = token;
        self.hasGuestLifecycleAckNotifyToken = YES;
    }
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;
    return (NSUInteger)state;
}

/// Waits for the guest to ack `sequence`, then one frame
/// for the redraw its handler asked for to stand in the
/// remote layer, and only then runs `completion` -- a code
/// close capturing or hiding in the resign's own breath
/// pictured the interface the guest was about to cover.
/// Bounded at about 150ms: a guest that never acks (hooks
/// absent, process wedged) delays the close by that much
/// and no more, and the capture then reads whatever frame
/// stands, guarded as every capture is. The poll is this
/// wait alone; it dies with the ack or the deadline.
- (void)lc_waitGuestLifecycleAck:(NSUInteger)sequence
                      completion:(void (^)(void))completion {
    if (!completion) return;
    if (sequence == 0
            || [self lc_guestLifecycleAckSequence] >= sequence) {
        completion();
        return;
    }
    __weak typeof(self) weakSelf = self;
    __block NSUInteger attempts = 0;
    __block void (^poll)(void);
    poll = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf
                || [strongSelf lc_guestLifecycleAckSequence] >= sequence
                || ++attempts > 18) {
            // One frame past the ack, so the mask the
            // handler stood is the frame the capture reads.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.017 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), completion);
            poll = nil;
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.008 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), poll);
    };
    poll();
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
    int token = self.guestAudioNotifyToken;
    if (!self.hasGuestAudioNotifyToken) {
        NSString *name = [NSString stringWithFormat:@"%s%@",
            LC_GUEST_AUDIO_PLAYING_NOTIFICATION_PREFIX, self.dataUUID];
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return 0;
        self.guestAudioNotifyToken = token;
        self.hasGuestAudioNotifyToken = YES;
    }
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return 0;
    return state;
}

- (BOOL)lc_guestAudioPlaying {
    // State 1 alone is audio actually turning.
    return [self lc_guestAudioPlayingState] == 1;
}

- (BOOL)lc_guestAudioResumable {
    // State 2: no audio turning, but a video player stands
    // paused by a minimize with its resume owed. The cap
    // takes such a guest last, never before a silent one.
    return [self lc_guestAudioPlayingState] == 2;
}

/// The live window's own parts back on: controls, corners, strips.
/// The scene controller never leaves this window and its view is
/// never hidden on its own -- minimizing hides the shell whole, as
/// official LiveContainer hides a minimized window, so the remote
/// layer keeps standing in the hierarchy and reopening is an
/// unhide, not a re-attach that has to composite from nothing.
/// The window's hidden state is the caller's to decide. The
/// entrance picture is not sunk here: it stands over the live
/// window until the guest's real frame is read under it
/// (`lc_sinkCoverPictureWhenLiveFrameStands`), because the live
/// window's own opaque ground would cover it whole and show
/// black or white for exactly the frames the picture exists for.
- (void)lc_restoreLiveParts {
    // The strips' faint tint back with the live window (clear while the
    // system scaled the cover). Every return passes here — spring-back,
    // entrance, cleanup — and a nil controller simply has no strips.
    [self.zoomSnapshotVC setEdgeSensorTintVisible:YES];
    // No ground is written here: the window's, the scene
    // view's and the cover's backgrounds stand opaque
    // systemBackground for their whole lives
    // (setupDecoratedView, the cover's viewDidLoad), the
    // official ground a guest's first frame lands on. It is
    // not a launch picture -- the guest's own, where it
    // declared one, stands over it; where it declared none,
    // this ground alone shows until its frame arrives, and
    // no flip lands a few frames after a restore either.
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
            if (self.lightsView) [self.view bringSubviewToFront:self.lightsView];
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

/// Coming back: the word cleared whole -- the guest
/// delivers the become-active answering its resign first
/// (its privacy mask comes down in that handler), and
/// only then resumes the video the minimize paused. The
/// process never stopped and its scene controller never
/// left this window, so there is no wake, no re-attach
/// and no foreground write between the tap and the live
/// app -- the caller unhides the shell or adopts it into
/// the zoom cover, exactly as official LiveContainer
/// unhides a minimized window. Every door back on stage
/// passes here before its entrance (the zoom door icon,
/// dock, card, banner, URL and live-swap opens all reach;
/// restoreFromDock; the split return), so the clear is
/// sent here and nowhere else on a reopen. A new reopen
/// door must pass here; it must not send its own clear.
/// The commit state clears with it: the next leaving
/// captures afresh, once.
- (void)lc_clearGuestMinimizedForReopen {
    // Never under a cover up or on its way: no minimize stands
    // over a window whose cover is up, and a second open landing
    // mid-entrance must not clear a word a close gesture just
    // committed under the finger.
    if (self.zoomSnapshotVC || self.zoomPresenting) return;
    self.lc_commitStanding = NO;
    [self lc_signalGuestMinimized:NO];
}

/// The maximized commit, whole, at the moment the hand or the
/// code decides this window is going away -- the cards' pause, a
/// cross-page close, the edge release past the commit line, the
/// yellow dot, another app opening, cleanup home.
///
/// In order: the still captured once, while the scene still
/// stands in its window drawing the guest's resigned
/// interface (the resign word went out at the swipe's began
/// or ahead of the code close, acked before any capture
/// there); the minimized word posted, which pauses video in
/// the guest and nothing else; the use noted for the
/// background cap. That is the whole minimize: the process
/// keeps running, audio keeps playing, no scene state is
/// written. Hiding the shell is the caller's: a shrink
/// animation still needs the live window, the cards hide it
/// under themselves. Truly idempotent over a second commit
/// door (the release's commit, then cleanup's; the cards',
/// then their teardown's): the standing picture is reused
/// and nothing is captured, sampled, downscaled, probed or
/// persisted a second time -- that repeat, every round, was
/// the leaving getting slower the more it was used.
/// Maximized only, said at the door itself: a small, split
/// or picture-in-picture window keeps its live picture and
/// keeps playing wherever it goes, and no caller may
/// minimize one by reaching this by mistake.
- (UIView * _Nullable)lc_commitGuestMinimized {
    if (!self.isMaximized) return nil;
    if (self.lc_commitStanding) {
        // Already captured and persisted for this leaving:
        // the standing picture answers, a copy where the
        // clone is the tier, so no borrower geometry lands
        // on it and no second capture runs under whatever
        // quarantine or teardown this door stands in.
        UIView *standing = [self lc_standingPictureCopy];
        return standing ?: self.lastZoomSnapshotView;
    }
    self.lc_commitStanding = YES;
    UIView *picture = [self lc_captureZoomSnapshot];
    [self lc_signalGuestMinimized:YES];
    if (self.dataUUID.length > 0) {
        [HomeAppSwitcherGuestUse noteGuestUsedWithUUID:self.dataUUID];
    }
    return picture;
}

/// The leaving taken back: the system sprang the cover back
/// after the release had already committed (or after the
/// resign alone), a code close was refused, or the window
/// stands visible in a smaller form after all. The word is
/// cleared -- become-active delivered, video resumed over
/// the live window that never left the glass -- and the
/// commit state with it, so the next leaving captures
/// afresh. A spring-back with nothing standing finds the
/// clear already there and the signal door dedupes it.
- (void)lc_clearGuestMinimizedForStaying {
    self.lc_commitStanding = NO;
    [self lc_signalGuestMinimized:NO];
}

/// The cards are up and this window is going home under them:
/// the commit lands NOW, in the release's own breath, before the
/// driver hands the system its cancelled, so the spring-back and
/// the teardown under the cards run over a window whose still is
/// captured and whose video is paused. The scene controller
/// stays in the shell and the shell is hidden by the teardown,
/// as official LiveContainer minimizes: nothing is detached, so
/// the card's picture and the reopen both read a layer that
/// never left the hierarchy. The cross-page close comes through
/// here too, for the same commit before its cover hides. A
/// spring-back never reaches here (cards refused is an ordinary
/// release, and its resign is answered by the become-active).
- (void)lc_minimizeGuestForSwitcher {
    if (!self.isMaximized) return;
    [self lc_commitGuestMinimized];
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
    // plain, or refused: the minimized word a trip home left is
    // cleared first and the video it paused resumes. Only with no
    // cover up or on its way: a second open landing mid-entrance
    // must not clear a word a close gesture just committed.
    if (!self.zoomSnapshotVC && !self.zoomPresenting) [self lc_clearGuestMinimizedForReopen];
    if (!self.isMaximized || self.zoomSnapshotVC || self.zoomPresenting) {
        if (!self.zoomSnapshotVC && !self.zoomPresenting) {
            [self lc_buildTrafficLightsIfNeeded];
            self.view.hidden = NO;
            self.view.alpha = 1;
        }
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
        [self lc_buildTrafficLightsIfNeeded];
        self.view.hidden = NO;
        self.view.alpha = 1;
        [self lc_reportOpenStandingOrFailed:@"pre-iOS 18, shown plain"];
        return;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        // No zoom to drive and no picture to shrink: the window simply shows,
        // as it did before any of this, and the dots take it home.
        [self lc_buildTrafficLightsIfNeeded];
        self.view.hidden = NO;
        self.view.alpha = 1;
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
        [self lc_buildTrafficLightsIfNeeded];
        self.view.hidden = NO;
        self.view.alpha = 1;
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
    // the cover's opaque systemBackground ground stands, the
    // official ground, never a synthesised launch picture
    // and never a clear frame the desktop shows through.
    // A live swap is no entrance: the window already stands
    // full screen on the glass (the maximize landing, a
    // promoted partner), square at rest, and only the cover
    // is coming up under it for the edge swipes. It captures
    // nothing -- the capture's gate sample, snapshot and
    // clone sample were three remote reads on the landing
    // breath, and what they bought was a still (or, refused,
    // an old still or the plain ground) standing over the
    // live window for the runloops before adoption moved it
    // inside: the flash on maximizing again after a spell
    // small, a frame of picture that was not the live scene.
    // The cover carries no picture and its opaque
    // systemBackground ground (see
    // LCZoomSnapshotViewController); the live window is
    // adopted into it the moment it reaches a window, at the
    // same full-screen frame, over that ground. The cached tiers are
    // left exactly as they were: a card or a trip home
    // captures at its own commit, as it always has.
    // A launch picture that misses every cache renders a
    // runloop into the entrance instead of in front of its
    // first frame (see lc_launchScreenPicture): the zoom
    // grows on the systemBackground ground and the picture stands on
    // the cover when it lands, where the entrance is still
    // growing and no still has taken its place.
    if (!liveSwap) {
        __weak typeof(self) weakEntranceSelf = self;
        self.lc_deferLaunchPictureRender = YES;
        self.lc_launchPictureLateBlock = ^(UIView *picture) {
            typeof(self) strongSelf = weakEntranceSelf;
            LCZoomSnapshotViewController *cover = strongSelf.zoomSnapshotVC;
            if (!strongSelf || !strongSelf.zoomPresenting
                || strongSelf.zoomInteractionInFlight
                || !cover || cover.entranceWasLiveSwap
                || !cover.isSnapshotHidden) return;
            strongSelf.lc_lastCoverPictureWasLaunchScreen = YES;
            [cover updateSnapshot:picture isLaunchScreen:YES];
        };
    }
    UIView *snapshot = liveSwap ? nil : [self lc_captureZoomSnapshot];
    self.lc_deferLaunchPictureRender = NO;
    self.lc_launchPictureLateBlock = nil;

    LCZoomSnapshotViewController *vc = [[LCZoomSnapshotViewController alloc]
        initWithSnapshotView:snapshot
              isLaunchScreen:liveSwap ? NO
                                      : self.lc_lastCoverPictureWasLaunchScreen
                    liveSwap:liveSwap];
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    vc.leftEdgeShouldClaim = ^BOOL { return [weakSelf lc_guestLeftEdgeShouldGoHome]; };
    // A close gesture plainly started across: the controls and
    // siblings step aside, but the live scene stays exactly
    // where it is for the system to scale, and the guest is
    // not told anything -- under the finger it keeps playing.
    vc.onInteractionBegan = ^{ [weakSelf lc_beginZoomInteraction]; };
    vc.onInteractionCancelled = ^{ [weakSelf lc_resumeLiveAfterZoomCancel]; };
    // The release committed to leaving: the minimize lands in
    // that breath (still captured, word posted), while the
    // shrink still has the live window to scale. Hiding the
    // shell waits for cleanup.
    vc.onInteractionCommitted = ^{ [weakSelf lc_commitGuestMinimized]; };
    // The cover reached a window: adopt the live window into
    // it now, unhidden over the opaque ground and under the
    // entrance picture, so the guest renders while the zoom
    // grows instead of its first frame queueing behind the
    // landing. Only this cover, still standing.
    vc.onCoverInWindow = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC) return;
        [strongSelf lc_adoptIntoZoomPresentation];
        strongSelf.view.hidden = NO;
        strongSelf.view.alpha = 1;
        [weakVC keepLiveWindowUnderSnapshot:strongSelf.view];
        // The picture sinks as soon as the guest's frame stands
        // under it, mid-zoom included: the first frame is not
        // held behind the cover's landing chain. The finish
        // asks again for a frame slower than this chain's cap.
        [strongSelf lc_sinkCoverPictureWhenLiveFrameStands:weakVC];
    };
    // No still-did-hide report to answer: the picture stands
    // over the live window until its real frame is read under
    // it (lc_sinkCoverPictureWhenLiveFrameStands), and its
    // leaving then changes nothing visible.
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
    // The strips' tint clear for the entrance: the live window
    // stands unhidden inside the cover from cover-in-window
    // on, and a tinted band scaling with the picture is no
    // part of the app. The finish restores it with the live
    // parts; a spring-back restores it in its own path.
    [vc setEdgeSensorTintVisible:NO];
    // A window already full screen and showing (the green dot, a promoted
    // partner, a cancelled split picker) is not opening — only its cover
    // is. Hiding it, adopting it into a controller not yet in any window
    // and waiting for SwiftUI to put that cover up took the guest out of
    // the window across runloops with its view hidden, and UIKit answered
    // with a background diff: the screen flashed and a playing video
    // paused. So the live window stays exactly where and as it is;
    // the opaque cover goes up over it unanimated and adopts it
    // the moment it reaches a window (onCoverInWindow above),
    // at the same full-screen frame. Siblings stay too: a full-screen
    // cover takes the stage out of the window anyway, a close gesture
    // hides them itself, and the finish has nothing to restore. The
    // strips are already in, as they must be — the mirror knows a guest
    // cover by them from viewWillAppear on, and its gate is shut until
    // the cover settles.
    // A live swap's finish waits for the cover's own presented
    // report (appearance or coordinator completion), like every
    // other entrance: the adoption already landed when the
    // cover reached a window, and the finish -- picture sinking,
    // settled report -- still waits for the cover's own word.
    // The half-second insurance below only answers a report
    // that went missing.
    LCNavLogF(@"[LCNav] zoom open animated=%@ liveSwap=%@", animated ? @"yes" : @"no", liveSwap ? @"yes" : @"no");
    if (!liveSwap) {
        [self lc_hideSiblingsForZoom];
        // Alpha 0, never hidden: the scene controller and its
        // hosting view stay in the hierarchy the whole time, as
        // official LiveContainer's window does, so the remote
        // layer never leaves the window and never has to
        // re-composite from nothing on reopen. The opaque cover
        // is what shows; onCoverInWindow restores alpha inside
        // it, under the growing picture, and the guest renders
        // while the zoom grows.
        // No adoption before that moment: adopting into a
        // cover already in a window is the containment shape
        // the finish always used, only earlier.
    }
    if (![[LCZoomCoverState shared] presentController:vc sourceID:sourceID
                                             animated:animated
                                             cardGate:self.lc_currentZoomFromCard]) {
        // The cover refused (another landed first): tear this down and
        // simply show the window, never strand it adopted and hidden.
        self.zoomSnapshotVC = nil;
        [self lc_cleanupZoomGoesHome:NO];
        // Cleanup stood the window back on the stage plain; that
        // standing (or its absence) is the settled report.
        [self lc_reportOpenStandingOrFailed:@"zoom cover refused, shown plain"];
        return;
    }
    if (liveSwap) {
        // The live window is adopted into the cover already, so its finish must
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
            // The presentation never landed and the window stands
            // plain instead: the watchdog is this open's last
            // signal, and it reports like every other ending.
            [strongSelf lc_reportOpenStandingOrFailed:
                @"zoom presentation watchdog, shown plain"];
        }];
    });
}

/// The entrance is over (or its completion went missing and the timeout
/// above found the picture up): the live window stands under the
/// picture, which sinks once the guest's real frame arrives.
/// Idempotent by the callers' `zoomPresenting` checks and by
/// clearing it first here.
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
        [self lc_reportOpenStandingOrFailed:@"zoom presentation gone at its finish"];
        return;
    }
    // The adoption, already landed when the cover reached a
    // window; this call is the idempotent safety for a cover
    // whose probe never fired. It lands before
    // the settled report below: that report's pan scan used to run
    // while the window was still on the stage, cache whatever part
    // of the system's dismissal existed then, and stand for every
    // later scan — the dismissal the adoption provoked was never
    // suppressed, and a left swipe had two drivers.
    [self lc_adoptIntoZoomPresentation];
    [self lc_restoreSiblingsAfterZoom];
    // Chrome deferred off the cold-open path is built at the
    // landing, before the live parts read it.
    [self lc_buildTrafficLightsIfNeeded];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    self.view.alpha = 1;
    // The picture stands over the live window until the
    // guest's real frame is under it (bounded; see there).
    [self lc_sinkCoverPictureWhenLiveFrameStands:vc];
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
/// and siblings step aside, and the guest is told the one word
/// iOS tells an app under the home gesture -- resign -- so it
/// covers itself where it does while it is still on the glass
/// drawing, and the commit's one capture reads that interface.
/// Video and audio keep playing under the finger; only the
/// commit's minimized word stops the video, and a spring-back's
/// become-active answers the resign whole. The live scene is
/// never hidden and no still
/// is swapped in: the system scales the cover with the remote
/// layer standing in it, exactly as it scales Settings' own
/// views. The entrance picture, if it still stands over the live
/// window inside its first frames, hides here where nothing can
/// see it go, so no stale frame shows through a transparent
/// region of the guest while it scales. The strips stay in the
/// container carrying the touch -- hiding one would cancel it
/// -- but their tint goes clear, so no band scales along with
/// the cover.
- (void)lc_beginZoomInteraction {
    if (!self.zoomSnapshotVC) return;
    self.zoomInteractionInFlight = YES;
    [self lc_signalGuestResigned];
    // Not mid-entrance: there the picture is the screen being
    // scaled and the live window renders under it.
    if (!self.zoomPresenting) {
        [self.zoomSnapshotVC setSnapshotHidden:YES];
    }
    [self.zoomSnapshotVC setEdgeSensorTintVisible:NO];
    [self lc_hideSiblingsForZoom];
    self.lightsView.hidden = YES;
    self.topStripView.hidden = YES;
    self.tapOutsideScrim.hidden = YES;
}

- (void)lc_resumeLiveAfterZoomCancel {
    self.zoomInteractionInFlight = NO;
    if (!self.zoomSnapshotVC) {
        [self lc_clearGuestMinimizedForStaying];
        return;
    }
    if (self.zoomFinishPending) {
        // The entrance landed under this gesture; its deferred
        // finish is the whole restore — live window, settled report,
        // prewarm — in the order an uninterrupted opening runs it.
        self.zoomFinishPending = NO;
        // Become-active before the finish's sink, so the
        // sink waits on this ack and never sinks the
        // entrance picture onto a still-masked live frame.
        [self lc_clearGuestMinimizedForStaying];
        [self lc_finishZoomPresentation:self.zoomSnapshotVC];
        return;
    }
    if (self.zoomPresenting) {
        // Sprung back while the entrance is still growing: the
        // picture stays over the live window rendering under it,
        // exactly as the opening had them. The finish sinks the
        // picture when the entrance lands. The strips' tint
        // stays clear for that finish to inherit.
        [self lc_clearGuestMinimizedForStaying];
        return;
    }
    [self lc_restoreSiblingsAfterZoom];
    [self lc_buildTrafficLightsIfNeeded];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    self.view.alpha = 1;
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
    // Ordinarily nothing was ever sent, and this does
    // nothing. A release that committed and then sprang back
    // anyway takes its minimize back here, video resumed
    // over the live window that never left the glass.
    [self lc_clearGuestMinimizedForStaying];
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
            if (self.zoomPresenting) {
                [vc keepLiveWindowUnderSnapshot:self.view];
            }
        } else if (self.zoomPresenting) {
            // Entrance still growing: the live window renders
            // under the picture, never over it.
            [vc keepLiveWindowUnderSnapshot:self.view];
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
    if (self.zoomPresenting) {
        // Entrance: under the picture, over the opaque ground,
        // rendering while the zoom grows. The picture sinks
        // once the guest's real frame stands under it.
        [vc keepLiveWindowUnderSnapshot:self.view];
    }
    [self didMoveToParentViewController:vc];
    // Leaving a window for an instant clears the scene delegate (its way out
    // of a retain cycle when a window really closes); this window never left
    // the stage, so it goes straight back.
    self.appSceneVC.delegate = self;
    // No foreground write here: adoption only ever lands with
    // the cover in a window (onCoverInWindow, or the finish's
    // safety call), and the scene settings stand as the system
    // leaves them, as official LiveContainer leaves them.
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
/// stage (edge swipe, yellow dot, another app opening): the commit
/// lands here -- still, minimized word -- and cleanup hides the
/// shell whole. Otherwise the caller places the
/// window — a small window, a half, picture in picture — from the completion,
/// with the presentation, strips and source already gone, and no
/// resign or minimize is ever sent: that window never leaves and
/// keeps playing, uncovered.
///
/// A code leaving with no resign standing (the yellow dot,
/// another app opening over this one) says resign first and
/// waits for the guest's ack and the frame its handler drew
/// before anything captures or hides: capturing in the
/// resign's own breath pictured the interface the guest was
/// about to cover, and hiding in it gave it no frame to
/// cover with. An edge leaving arrives already resigned and
/// committed, so it pays no wait. A second dismissal landing
/// during the wait queues its completion behind the first
/// and starts nothing of its own.
- (void)lc_dismissZoomAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion {
    if (self.lc_dismissWaitingForResignAck) {
        if (completion) {
            if (!self.lc_dismissPendingCompletions) {
                self.lc_dismissPendingCompletions = [NSMutableArray array];
            }
            [self.lc_dismissPendingCompletions addObject:[completion copy]];
        }
        return;
    }
    if (goesHome && self.isMaximized && !self.lc_commitStanding
            && !self.lc_resignStanding) {
        NSUInteger sequence = [self lc_signalGuestResigned];
        if (sequence > 0) {
            self.lc_dismissWaitingForResignAck = YES;
            __weak typeof(self) weakSelf = self;
            [self lc_waitGuestLifecycleAck:sequence completion:^{
                typeof(self) strongSelf = weakSelf;
                if (!strongSelf) {
                    if (completion) completion();
                    return;
                }
                strongSelf.lc_dismissWaitingForResignAck = NO;
                NSArray<void (^)(void)> *queued =
                    strongSelf.lc_dismissPendingCompletions;
                strongSelf.lc_dismissPendingCompletions = nil;
                [strongSelf lc_dismissZoomNowAnimated:animated
                                             goesHome:goesHome
                                           completion:^{
                    if (completion) completion();
                    for (void (^queuedCompletion)(void) in queued) {
                        queuedCompletion();
                    }
                }];
            }];
            return;
        }
    }
    [self lc_dismissZoomNowAnimated:animated
                           goesHome:goesHome
                         completion:completion];
}

- (void)lc_dismissZoomNowAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    // Going home: the commit's one capture is the shrink's
    // picture, the card's and the disk's alike -- the guest's
    // resigned interface as it stands on the glass. The old
    // door captured here for the shrink and again inside
    // the commit, two full-screen snapshots, samples,
    // downscales and persists for one leaving.
    UIView *homeSnapshot = nil;
    if (goesHome) homeSnapshot = [self lc_commitGuestMinimized];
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
    if (animated) {
        // The yellow dot and its kin shrink the screen as it
        // stood at the commit above, not as it was when the
        // window opened. No picture (a down-swap) leaves
        // the cover's own standing.
        if (homeSnapshot) {
            [vc updateSnapshot:homeSnapshot
                isLaunchScreen:self.lc_lastCoverPictureWasLaunchScreen];
        }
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
        // even asked to go, and the caller's completion runs exactly
        // once, from exactly one of
        // the two branches below (the cover's own dismissal is handed
        // no completion at all, so its onDismiss and its fallback have
        // nothing to run twice). Cleanup cannot re-enter this: the
        // snapshot controller was cleared above, so anything it calls
        // that asks for a dismissal finds no presentation.
        // No foreground hold and no pin: a diff the re-parenting
        // earns is the system's own, as official LiveContainer
        // leaves it, and the minimized word is cleared by
        // cleanup's staying door, so video keeps playing in the
        // small window. The placement's first frame sync skips
        // the resize debounce, so the guest is told its new size
        // in the turn the frame starts moving.
        __weak typeof(self) weakDownSelf = self;
        void (^placeWindow)(void) = ^{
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
        };
        UIView *host = [MultitaskDockManager shared].windowHostingView;
        BOOL hostInWindow = host.window != nil;
        if (hostInWindow) {
            // The stage never left the window: the live window moves
            // onto it in this turn, the now-empty cover is hidden so
            // SwiftUI taking its time over the removal shows nothing,
            // and the caller places the window at once.
            [self lc_cleanupZoomGoesHome:NO];
            vc.view.hidden = YES;
            [vc dismissZoomAnimated:NO completion:nil];
            placeWindow();
            return;
        }
        // A full-screen cover took the presenter — stage and all — out
        // of the window, so the stage only returns when SwiftUI takes
        // the cover down. A picture of the window as it is this instant
        // stands in the window for that gap (never a flash of desktop,
        // never the cover's older picture), the live window is put back
        // on the stage in this same turn, and the shield comes down
        // the moment the stage is in the window again.
        UIView *shield = self.view.hidden ? nil : [self pictureOfWindow];
        if (shield) {
            if (self.view.superview) {
                shield.frame = [self.view.superview convertRect:self.view.frame toView:window];
            }
            shield.userInteractionEnabled = NO;
            [window addSubview:shield];
        }
        [self lc_cleanupZoomGoesHome:NO];
        [vc dismissZoomAnimated:NO completion:nil];
        [self lc_settleZoomSwapShield:shield host:host deadline:CACurrentMediaTime() + 0.35 completion:placeWindow];
        return;
    }
    // Going home, or a down-swap with no window to swap in.
    // Going home already committed above; cleanup hides the
    // shell whole, scene controller inside it. A down-swap
    // clears any minimized word in cleanup's staying door.
    self.view.hidden = YES;
    __weak typeof(self) weakSelf = self;
    [vc dismissZoomAnimated:animated completion:^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf) [strongSelf lc_cleanupZoomGoesHome:goesHome];
        if (completion) completion();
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
/// frame at a time: the snapshot shield comes down and the
/// caller's completion runs — once, here or at the deadline, never
/// wedged behind a stage that does not return.
- (void)lc_settleZoomSwapShield:(UIView *)shield host:(UIView *)host deadline:(NSTimeInterval)deadline completion:(void (^)(void))completion {
    if (host.window || CACurrentMediaTime() >= deadline) {
        [shield removeFromSuperview];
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
    // tear the new presentation's window out of its snapshot, minimize a
    // reopened guest and uncount a presentation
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
        // The commit, if no earlier door took it (the release's
        // commit, the cards', a code dismissal's): still
        // captured while the live scene still stands as the
        // hand left it, minimized word posted, use noted for
        // the cap. A cover already taken down leaves the scene
        // off-window; the capture then answers the standing
        // picture and the word still lands.
        [self lc_commitGuestMinimized];
        // The shell hides whole, scene controller and hosting
        // view still inside it, exactly as official
        // LiveContainer minimizes: the remote layer never
        // leaves the hierarchy, so reopening is an unhide and
        // the last frame stands. Nothing is detached, parked
        // or hidden separately.
        self.view.hidden = YES;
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
    // Staying (a small window, a half, picture in picture), no
    // minimize may outlive the cover: a commit a spring-back
    // took back, or one a down-swap superseded, comes off here.
    // Ordinarily nothing stands and this does nothing.
    if (!goesHome) {
        [self lc_clearGuestMinimizedForStaying];
    }
    if (self.zoomCountedInManager) {
        self.zoomCountedInManager = NO;
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        dock.zoomPresentationCount = MAX(0, dock.zoomPresentationCount - 1);
    }
    [self lc_buildTrafficLightsIfNeeded];
    [self lc_restoreLiveParts];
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
    // No last-word write after staging: going home, the guest
    // stands minimized and running, true background, and any
    // diff the re-staging provoked is the system's own.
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
