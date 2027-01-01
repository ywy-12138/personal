#import "DecoratedAppSceneViewController+Internal.h"
#import <sys/stat.h>

/// The one timed backstop a zoom presentation keeps: seconds
/// after any real entrance, a presentation still standing
/// means a report went missing whole (the cover's own
/// signals -- appearance and coordinator completion -- are
/// the finish's ordinary doors; no shorter insurance timer
/// stands in front of this one).
static const NSTimeInterval LCZoomPresentationWatchdogDelay = 3.0;

static const void *LCPictureWipeBlockedKey = &LCPictureWipeBlockedKey;
static const void *LCGuestMinimizedSignalKey =
    &LCGuestMinimizedSignalKey;
static const void *LCBottomSwipeArmedSignalKey =
    &LCBottomSwipeArmedSignalKey;
static const void *LCBottomSwipeArmedTokenKey =
    &LCBottomSwipeArmedTokenKey;
static const void *LCBottomSwipeTriggerTokenKey =
    &LCBottomSwipeTriggerTokenKey;
static const void *LCBottomSwipeLastSequenceKey =
    &LCBottomSwipeLastSequenceKey;
static const void *LCBottomSwipeLastTriggerKey =
    &LCBottomSwipeLastTriggerKey;


@interface DecoratedAppSceneViewController (LCBottomSwipePrivate)
- (void)lc_installBottomSwipeTriggerListener;
- (void)lc_handleBottomSwipeTriggerWord:(uint64_t)word;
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
    [self lc_scheduleCoverLandingScanForCover:vc];
}

/// The one landing scan every open arms, a beat after the
/// finish: the pan cache and pinch targets asked for again
/// with no finger anywhere, so the first swipe does not pay
/// cold scans inside the began the system anchors on, and --
/// where a card gate's settled report still waits on the
/// dismissal attaching -- that report sent as it stands, so
/// the handoff cannot stick on an attach that never comes.
/// One scan point for both: a card gate that attaches inside
/// the beat still gets its prewarm here, and an ordinary
/// open's scan finds no deferral standing and reports
/// nothing. Guarded whole by cover identity: a gesture, a
/// dismissal or another cover meanwhile and the scan half
/// does nothing; a deferral still standing reports either
/// way, read off the glass as it stands.
- (void)lc_scheduleCoverLandingScanForCover:(LCZoomSnapshotViewController *)vc {
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *cover = weakVC;
        if (!strongSelf || !cover || strongSelf.zoomSnapshotVC != cover) return;
        if (cover.view.window && !strongSelf.zoomPresenting
            && !strongSelf.zoomInteractionInFlight && !strongSelf.view.hidden) {
            [cover prewarmInteraction];
        }
        if (!strongSelf.lc_openSettledDeferredForDismissal) return;
        LCNavLogF(@"[LCNav] card-gate settled reported at landing scan, dismissal unattached");
        [strongSelf lc_reportOpenStandingOrFailed:
            @"zoom presentation finished, dismissal unattached at landing scan"];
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
    // The live window itself pours out of the icon, on the
    // genie's reverse trip -- the same trip a warm restore
    // takes, so the first open and every later one read as
    // one motion, and the guest spawning inside it (already
    // under way from init; nothing synchronous stands in
    // front of this trip) is simply there when its first
    // frame lands. Inside it, above the scene and below the
    // drag strip, stands the guest's own launch picture
    // where it declared one, for the trip only: where it
    // declared none, no picture stands at all -- never the
    // app icon centred in a container, never a synthesised
    // ground; the window's own ground shows until the
    // guest's frame arrives, as iOS has it. A launch
    // picture that misses every cache renders a runloop
    // into the trip instead of in front of its first frame
    // and stands inside the window when it lands, only
    // while the trip still flies; after the landing it is
    // discarded whole, the live window already the picture.
    __weak typeof(self) weakSelf = self;
    void (^installLaunchPicture)(UIView *) = ^(UIView *picture) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !picture || picture.window
            || strongSelf.lc_coldLaunchPicture) return;
        picture.frame = strongSelf.view.bounds;
        picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        picture.userInteractionEnabled = NO;
        if (strongSelf.topStripView.superview == strongSelf.view) {
            [strongSelf.view insertSubview:picture
                              belowSubview:strongSelf.topStripView];
        } else if (strongSelf.appSceneVC.view.superview == strongSelf.view) {
            [strongSelf.view insertSubview:picture
                              aboveSubview:strongSelf.appSceneVC.view];
        } else {
            [strongSelf.view addSubview:picture];
        }
        strongSelf.lc_coldLaunchPicture = picture;
    };
    self.lc_deferLaunchPictureRender = YES;
    self.lc_launchPictureLateBlock = ^(UIView *picture) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.lc_genieRestoring) return;
        installLaunchPicture(picture);
        if (strongSelf.lc_coldLaunchPicture != picture) return;
        picture.alpha = 0;
        [UIView animateWithDuration:0.15 delay:0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{ picture.alpha = 1; }
                         completion:nil];
    };
    UIView *launchPicture = [self lc_launchScreenPicture];
    self.lc_deferLaunchPictureRender = NO;
    self.lc_launchPictureLateBlock = nil;
    // Standing on the glass already (a zoom cover's
    // picture): not this trip's to steal.
    if (!launchPicture.window) installLaunchPicture(launchPicture);
    // Said before the entrance's animations come off, so its
    // completion -- whenever it lands -- leaves the window to
    // this trip (see the entrance), and a second tap mid-flight
    // leaves the trip to land (restoreFromDock).
    self.lc_genieRestoring = YES;
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    CGRect windowRect = self.view.frame;
    self.lc_genieFlightRect = windowRect;
    // The capsule does not ride the deforming window: held
    // clear through the flight, it fades in where the
    // window lands, as on a warm restore. Held, not just
    // lowered: a visibility or rotation pass mid-flight
    // would otherwise raise it back over the trip.
    [self lc_holdLightsForFlight];
    self.view.alpha = 1;
    self.view.hidden = NO;
    [self lc_animateGeniePicture:self.view
                      windowRect:windowRect
                        iconRect:icon
                         reverse:YES
                       fadeShare:LCGenieIconFadeShare
                      completion:^{
        // Only the current trip's completion runs (the generation
        // guard in lc_animateGeniePicture:).
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.lc_genieRestoring = NO;
        // The launch picture was the trip's alone: it leaves
        // in the landing breath, first guest frame landed or
        // not, so nothing opaque can outstay that frame.
        [strongSelf.lc_coldLaunchPicture removeFromSuperview];
        strongSelf.lc_coldLaunchPicture = nil;
        // Gone or hidden meanwhile (the app exited, or was put
        // away under the animation): nothing to show here; the
        // way back sets its own alpha.
        if (!strongSelf.view.superview || strongSelf.view.hidden) {
            [strongSelf lc_releaseLightsAfterFlightAnimated:NO];
            [strongSelf lc_reportOpenSettled:NO
                                      reason:@"genie restore landed with no stage"];
            return;
        }
        // The model values the trip landed on, put back
        // whole, as a warm restore lands.
        strongSelf.view.transform = CGAffineTransformIdentity;
        strongSelf.view.alpha = 1;
        strongSelf.view.frame = windowRect;
        strongSelf.view.hidden = NO;
        // The landing fade it always had, through the hold's
        // release, so the stash keeps the capsule down
        // instead of this write standing it up.
        [strongSelf lc_releaseLightsAfterFlightAnimated:YES duration:0.18];
        [strongSelf lc_reportOpenStandingOrFailed:@"genie restore landed"];
        [strongSelf refreshSplitDivider];
        [[MultitaskDockManager shared] updateStatusBarFix];
    }];
    // The model alpha stands at 0 for the flight (the
    // keyframes drive the presentation), as on a warm
    // restore: a second tap reads the window as still away
    // and lands on the lc_genieRestoring guard above. The
    // landing puts it back.
    self.view.alpha = 0;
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
    // Every guest navigation change asks; the strip only
    // flips where the answer actually changed.
    BOOL stripHidden = ![self lc_guestLeftEdgeShouldGoHome];
    if (self.zoomEdgeStrips.firstObject.hidden != stripHidden) {
        self.zoomEdgeStrips.firstObject.hidden = stripHidden;
    }
}

/// The standing still's bitmap, for a borrower copy: an
/// image view's image whole (the guest-captured still), or
/// a raw picture's layer contents wrapped at the scale the
/// pixels stand at over the bounds. Wrapping only -- no
/// encode, no redraw -- so the copy pays a retain. There
/// is deliberately no render fallback: rendering a remote
/// scene's snapshot view into a bitmap is the trip that
/// came back black, and a picture with no bitmap to share
/// (a host-lent snapshot) answers nil here and is lent
/// whole by the doors that may, never copied.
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
    return nil;
}

static BOOL lc_pictureIsUsable(UIView *picture) {
    return picture.bounds.size.width >= 8 && picture.bounds.size.height >= 8;
}

/// A copy of a standing picture a borrower may own: the
/// same bitmap in its own view (shared, no redraw), at
/// the bounds the still was captured at. Bounds are the
/// whole check: a picture already standing -- the app's
/// own privacy mask included -- is handed out as
/// captured. Nil where the picture carries no bitmap to
/// share; nothing snapshots or renders it into one.
static UIView *lc_copyOfPicture(UIView *picture) {
    if (!lc_pictureIsUsable(picture)) return nil;
    UIImage *image = lc_imageFromSwitcherPicture(picture);
    if (!image) return nil;
    UIImageView *copy = [[UIImageView alloc] initWithFrame:picture.bounds];
    copy.image = image;
    copy.contentMode = UIViewContentModeScaleToFill;
    copy.backgroundColor = picture.backgroundColor;
    copy.opaque = picture.opaque;
    copy.autoresizingMask = UIViewAutoresizingNone;
    copy.userInteractionEnabled = NO;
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
/// a real still arrives (a fresh capture) or the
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
/// a real still stands in its place (a fresh capture) or
/// the cached pictures are shed.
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
                    if (drew && rendered.size.width >= 8
                        && rendered.size.height >= 8) {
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
                        LCNavLogF(@"[LCNav] cover launch storyboard render failed uuid=%@ name=%@ drew=%@",
                                  self.dataUUID, storyboardName,
                                  drew ? @"yes" : @"no");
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
                if (best.size.width >= 8 && best.size.height >= 8) {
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
                    LCNavLogF(@"[LCNav] cover launch image render failed uuid=%@",
                              self.dataUUID);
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

/// Whether a data wipe has retired this window's pictures:
/// set by `lc_wipeCachedPictures`, standing for the
/// window's life. The guest process in it still holds the
/// wiped state in memory, so no capture of it is cached
/// again -- a transient close picture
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

/// The cover picture for an entrance: a copy of the
/// standing still (the guest's own last frame, grown back
/// out of the icon), then the guest's own launch screen.
/// Bounds are the whole check on the standing tier. Nil
/// where no tier answers and the guest declared no launch
/// picture of its own: no picture stands, never a
/// synthesised ground. A host-lent snapshot answers no
/// copy here -- the launch picture or the plain ground
/// stands instead of a black extraction.
- (UIView * _Nullable)lc_cachedCoverPicture {
    if ([self lc_pictureWipeBlocked]) {
        // Wiped: no cached tier answers --
        // the guest's own launch picture stands, as cold,
        // and where it has none, no picture stands.
        UIView *launch = [self lc_launchScreenPicture];
        self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
        return launch;
    }
    UIView *copy = self.lc_switcherPictureIsHostLent
        ? nil : lc_copyOfPicture(self.lc_switcherPictureView);
    if (copy) {
        self.lc_lastCoverPictureWasLaunchScreen = NO;
        return copy;
    }
    UIView *launch = [self lc_launchScreenPicture];
    self.lc_lastCoverPictureWasLaunchScreen = launch != nil;
    return launch;
}

/// Whether the scene can be pictured host-side at all
/// this instant: in a window, with no ancestor hidden or
/// faded out. Only the transient flyer and the host-lent
/// fallback ask -- a guest that captures itself needs no
/// host picture of its scene. An off-window or covered
/// scene answers no, and the standing still answers
/// instead, whole: a snapshot taken under a quarantined
/// cover or a hidden host is exactly the black frame
/// that must never stand over a good still.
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

/// A copy of the standing still for a borrower to own,
/// over the shared guest bitmap. Nil where no bitmap
/// stands -- a host-lent snapshot is never copied.
- (UIView * _Nullable)lc_standingPictureCopy {
    if ([self lc_pictureWipeBlocked]
            || self.lc_switcherPictureIsHostLent) {
        return nil;
    }
    return lc_copyOfPicture(self.lc_switcherPictureView);
}

/// A transient picture of the scene as it stands, for the
/// genie minimize's kept flyer alone: the scene view
/// itself snapshotted while it stands in its window
/// drawing -- full-bleed in every state, so no traffic
/// lights, sensor strips or scrim can be in it -- and
/// the snapshot view lent whole to the flyer, which
/// composites whole as a whole-lent snapshot does. It is
/// never copied and never stands as the card still: the
/// card's picture is the guest's own bitmap, asked for
/// beside this at the same minimize, and the flyer is
/// dropped when the restore lands. Nil where the scene
/// cannot be pictured; the restore then flies the live
/// window, as it does with no kept picture.
- (UIView * _Nullable)lc_transientSceneSnapshot {
    UIView *scene = self.appSceneVC.view;
    if (!lc_sceneCanBePictured(scene)) return nil;
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    return lc_pictureIsUsable(snapshot) ? snapshot : nil;
}

/// Where a guest's transfer file can stand: the container
/// roots the dock's app-info search already walks (the
/// app group's Ncontainer, the group's Containers, and
/// this app's Documents), each with the guest's own
/// Library/Caches under it -- the guest wrote to its
/// $HOME, and which root that was is the launch's
/// business, not the still's. A bookmarked external
/// container stands under none of them; its still simply
/// never lands and the previous one stands.
static NSArray<NSString *> *lc_guestStillCandidatePaths(
        NSString *dataUUID, uint64_t generation) {
    NSString *leaf = [NSString stringWithFormat:
        @"Library/Caches/LCGuestStill-%llu.jpg", generation];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSString *appGroup = [LCSharedUtils appGroupPath].path;
    if (appGroup.length) {
        [paths addObject:[[appGroup stringByAppendingPathComponent:
            [NSString stringWithFormat:
                @"Ncontainer/Data/Application/%@", dataUUID]]
            stringByAppendingPathComponent:leaf]];
        [paths addObject:[[appGroup stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Containers/%@", dataUUID]]
            stringByAppendingPathComponent:leaf]];
    }
    NSString *documents = [NSFileManager.defaultManager
        URLsForDirectory:NSDocumentDirectory
               inDomains:NSUserDomainMask].firstObject.path;
    if (documents.length) {
        [paths addObject:[[documents stringByAppendingPathComponent:
            [NSString stringWithFormat:
                @"Data/Application/%@", dataUUID]]
            stringByAppendingPathComponent:leaf]];
    }
    return paths;
}

/// Transfer files deleted, off the main queue: the named
/// generation's candidates, or -- generation 0 -- every
/// LCGuestStill file under the candidate Caches folders,
/// which is the wipe/shed sweep for a write whose
/// generation nobody is waiting on any more. The still
/// is memory's; no transfer outlives its install, its
/// invalidation, or the window's pictures.
static void lc_deleteGuestStillTransferFiles(NSString *dataUUID,
                                             uint64_t generation) {
    if (!dataUUID.length) return;
    dispatch_async(dispatch_get_global_queue(
            QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *files = NSFileManager.defaultManager;
        if (generation != 0) {
            for (NSString *path in
                    lc_guestStillCandidatePaths(dataUUID,
                                                generation)) {
                [files removeItemAtPath:path error:nil];
            }
            return;
        }
        for (NSString *path in
                lc_guestStillCandidatePaths(dataUUID, 0)) {
            NSString *caches = path.stringByDeletingLastPathComponent;
            for (NSString *name in
                    [files contentsOfDirectoryAtPath:caches
                                               error:nil]) {
                if ([name hasPrefix:@"LCGuestStill-"]
                        && [name hasSuffix:@".jpg"]) {
                    [files removeItemAtPath:
                        [caches stringByAppendingPathComponent:name]
                                      error:nil];
                }
            }
        }
    });
}

/// A pending guest still invalidated whole -- the wipe,
/// the shed: the generation nobody waits on any more, so
/// a write already in flight installs nothing when it
/// lands, and its transfer file is swept with the rest.
- (void)lc_invalidatePendingGuestStill {
    self.lc_guestStillPendingGeneration = 0;
    self.lc_guestStillPendingSize = CGSizeZero;
    lc_deleteGuestStillTransferFiles(self.dataUUID, 0);
}

/// The still-written ear, stood before the first ask so
/// no answer can land unheard, and kept for the window's
/// life: the handler reads the generation standing in
/// the state, so a post delivered late still reads whole.
- (void)lc_installGuestStillWrittenListener {
    if (self.hasGuestStillWrittenNotifyToken
            || !self.dataUUID.length) {
        return;
    }
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_STILL_WRITTEN_NOTIFICATION_PREFIX, self.dataUUID];
    __weak typeof(self) weakSelf = self;
    int token = 0;
    uint32_t status = notify_register_dispatch(
        name.UTF8String, &token, dispatch_get_main_queue(),
        ^(int receivedToken) {
            uint64_t generation = 0;
            if (notify_get_state(receivedToken, &generation)
                    == NOTIFY_STATUS_OK) {
                [weakSelf lc_guestStillWritten:generation];
            }
        });
    if (status != NOTIFY_STATUS_OK) {
        LCNavLogF(@"[LCNav] guest still listener registration failed uuid=%@",
                  self.dataUUID);
        return;
    }
    self.guestStillWrittenNotifyToken = token;
    self.hasGuestStillWrittenNotifyToken = YES;
}

/// The guest says its still is written: the generation
/// checked against the one this leaving asked for (a
/// stale word -- an earlier leaving's write landing late,
/// a wipe's invalidation -- installs nothing and its file
/// is swept), the transfer decoded in the background so
/// neither the cards' entrance nor the shrink waits on
/// it, and the bitmap stood as the one still on the main
/// queue, the file deleted behind it. Cards already
/// standing are told by name and generation, so the
/// front card swaps its old copy for this still in place
/// instead of showing the previous leaving until the
/// next raise.
- (void)lc_guestStillWritten:(uint64_t)generation {
    if (generation == 0
            || generation != self.lc_guestStillPendingGeneration
            || [self lc_pictureWipeBlocked]) {
        LCNavLogF(@"[LCNav] guest still ignored gen=%llu pending=%llu uuid=%@",
                  generation, self.lc_guestStillPendingGeneration,
                  self.dataUUID);
        if (generation != 0) {
            lc_deleteGuestStillTransferFiles(self.dataUUID,
                                             generation);
        }
        return;
    }
    NSString *dataUUID = self.dataUUID;
    CGSize pendingSize = self.lc_guestStillPendingSize;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(
            QOS_CLASS_UTILITY, 0), ^{
        UIImage *image = nil;
        for (NSString *path in
                lc_guestStillCandidatePaths(dataUUID, generation)) {
            NSData *data = [NSData dataWithContentsOfFile:path];
            if (!data.length) continue;
            image = [UIImage imageWithData:data];
            if (image) break;
        }
        if (image) {
            // Decoded here, not on the card's first frame.
            UIGraphicsImageRendererFormat *format =
                [UIGraphicsImageRendererFormat preferredFormat];
            format.scale = image.scale;
            UIGraphicsImageRenderer *renderer =
                [[UIGraphicsImageRenderer alloc]
                    initWithSize:image.size format:format];
            UIImage *decoded = [renderer imageWithActions:^(
                UIGraphicsImageRendererContext *context) {
                [image drawInRect:(CGRect){CGPointZero, image.size}];
            }];
            if (decoded) image = decoded;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                lc_deleteGuestStillTransferFiles(dataUUID,
                                                 generation);
                return;
            }
            if (generation
                    != strongSelf.lc_guestStillPendingGeneration
                    || [strongSelf lc_pictureWipeBlocked]) {
                lc_deleteGuestStillTransferFiles(dataUUID,
                                                 generation);
                return;
            }
            strongSelf.lc_guestStillPendingGeneration = 0;
            strongSelf.lc_guestStillPendingSize = CGSizeZero;
            lc_deleteGuestStillTransferFiles(dataUUID, generation);
            if (!image || image.size.width < 8
                    || image.size.height < 8) {
                // No file under any root, or nothing
                // decodable in it: the previous still
                // stands whole, never a blank over it.
                LCNavLogF(@"[LCNav] guest still missing gen=%llu uuid=%@",
                          generation, dataUUID);
                return;
            }
            // Bounds are the size the still was captured
            // at: the scene's own size at the ask, where
            // its shape still matches the bitmap's, else
            // the bitmap at the guest's capture scale cap.
            CGSize boundsSize;
            CGFloat imageAspect = image.size.width / image.size.height;
            if (pendingSize.width >= 8 && pendingSize.height >= 8
                    && fabs(pendingSize.width / pendingSize.height
                            - imageAspect) / imageAspect < 0.10) {
                boundsSize = pendingSize;
            } else {
                boundsSize = CGSizeMake(image.size.width / 2,
                                        image.size.height / 2);
            }
            UIImageView *still = [[UIImageView alloc]
                initWithFrame:CGRectMake(0, 0, boundsSize.width,
                                         boundsSize.height)];
            still.image = image;
            still.contentMode = UIViewContentModeScaleToFill;
            still.opaque = YES;
            still.userInteractionEnabled = NO;
            still.autoresizingMask = UIViewAutoresizingNone;
            // A real still stands; the launch picture's
            // cache goes with it (a cover showing it holds
            // its own copy).
            lc_dropLaunchScreenPicture(strongSelf);
            [strongSelf.lc_switcherPictureView removeFromSuperview];
            strongSelf.lc_switcherPictureView = still;
            strongSelf.lc_switcherPictureIsHostLent = NO;
            strongSelf.lc_guestStillGeneration = generation;
            LCNavLogF(@"[LCNav] guest still installed uuid=%@ gen=%llu size=%.0fx%.0f",
                      dataUUID, generation,
                      boundsSize.width, boundsSize.height);
            [NSNotificationCenter.defaultCenter
                postNotificationName:@"LCGuestStillInstalled"
                              object:nil
                            userInfo:@{
                                @"dataUUID": dataUUID ?: @"",
                                @"generation": @(generation),
                            }];
        });
    });
}

/// The standing picture for a guest that cannot capture
/// itself: a host snapshot of the scene as it stands at
/// the leaving decision, stood whole-lent -- the card
/// takes the view itself and hands it back by unparenting
/// it, and no door copies it. A scene that cannot be
/// pictured keeps the previous standing picture whole.
- (void)lc_captureHostLentStill {
    if ([self lc_pictureWipeBlocked]) return;
    UIView *snapshot = [self lc_transientSceneSnapshot];
    if (!snapshot) return;
    lc_dropLaunchScreenPicture(self);
    [self.lc_switcherPictureView removeFromSuperview];
    snapshot.userInteractionEnabled = NO;
    snapshot.autoresizingMask = UIViewAutoresizingNone;
    self.lc_switcherPictureView = snapshot;
    self.lc_switcherPictureIsHostLent = YES;
    self.lc_guestStillGeneration = 0;
    LCNavLogF(@"[LCNav] guest still host-lent uuid=%@ size=%.0fx%.0f",
              self.dataUUID, snapshot.bounds.size.width,
              snapshot.bounds.size.height);
}

/// One leaving's still ask, whole. A guest that captures
/// itself is asked by generation: the next count set into
/// the capture-request word's state, posted only where
/// the post itself is the trigger (a small/split
/// minimize) and left standing where the minimized word
/// beside it triggers (a maximized commit). Nothing is
/// captured synchronously here, on any gesture or open:
/// the guest captures in its own process at the decision
/// and the bitmap lands when it lands. A guest that
/// cannot capture itself is snapshotted host-side,
/// whole-lent, in this same breath while its scene still
/// stands drawing.
- (void)lc_askGuestStillPostRequest:(BOOL)postRequest {
    if ([self lc_pictureWipeBlocked] || !self.dataUUID.length) {
        return;
    }
    if ([[MultitaskDockManager shared]
            lc_guestStillSelfCaptureUnavailableForUUID:self.dataUUID]) {
        [self lc_captureHostLentStill];
        return;
    }
    [self lc_installGuestStillWrittenListener];
    if (self.lc_guestStillNextGeneration == 0) {
        self.lc_guestStillNextGeneration =
            ((uint64_t)arc4random() << 16) | 1;
    }
    uint64_t generation = ++self.lc_guestStillNextGeneration;
    self.lc_guestStillPendingGeneration = generation;
    self.lc_guestStillPendingSize = self.appSceneVC.view.bounds.size;
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_STILL_CAPTURE_REQUEST_NOTIFICATION_PREFIX,
        self.dataUUID];
    int token = self.guestStillCaptureRequestNotifyToken;
    if (!self.hasGuestStillCaptureRequestNotifyToken) {
        if (notify_register_check(name.UTF8String, &token)
                != NOTIFY_STATUS_OK) {
            LCNavLogF(@"[LCNav] guest still ask registration failed uuid=%@",
                      self.dataUUID);
            return;
        }
        self.guestStillCaptureRequestNotifyToken = token;
        self.hasGuestStillCaptureRequestNotifyToken = YES;
    }
    notify_set_state(token, generation);
    if (postRequest) notify_post(name.UTF8String);
}

/// The small/split minimize's ask (see the header): the
/// post is the trigger, no minimized word rides it, and
/// the guest's video keeps playing wherever it goes.
- (void)lc_requestGuestStillCapture {
    [self lc_askGuestStillPostRequest:YES];
}

/// The entrance picture sinks at the zoom finish, directly:
/// no ack waited on, no frame probed, nothing sampled. The
/// live window stands under it by then; where the guest's
/// first frame has not landed yet its own ground shows
/// until it does, exactly as a plain open shows it.
- (void)lc_sinkCoverPictureAtZoomFinish:(LCZoomSnapshotViewController *)cover {
    if (!cover || self.zoomSnapshotVC != cover
            || self.zoomInteractionInFlight || self.view.hidden
            || cover.isSnapshotHidden
            || cover.snapshotIsGroundUnderLive) {
        return;
    }
    [cover hideSnapshotAfterLiveRestore];
}

/// The app switcher's picture of this window. A
/// guest-captured bitmap answers as the caller's own copy
/// over the shared bitmap, so no borrower geometry is
/// ever written back onto the standing still. A host-lent
/// snapshot is the one exception, lent whole because
/// copying it comes back black: the card hands it back
/// by unparenting it normalised at its teardown, and the
/// standing reference here never leaves. Nothing is
/// captured here, whatever stands: both card doors read
/// the same standing picture, or the plain ground. Nil
/// is a perfectly good answer -- a window never pictured
/// -- and the card stands its plain ground, no icon in
/// the middle.
- (UIView *)lc_takeSwitcherPicture {
    if ([self lc_pictureWipeBlocked]) return nil;
    if (self.lc_switcherPictureIsHostLent) {
        return lc_pictureIsUsable(self.lc_switcherPictureView)
            ? self.lc_switcherPictureView : nil;
    }
    return lc_copyOfPicture(self.lc_switcherPictureView);
}

/// The memory-warning shed (see the header): the standing
/// still goes whole, and a pending guest still with it --
/// invalidated, transfer file swept -- so a write landing
/// behind the shed cannot stand the footprint back up.
/// Refused while the cover is up or the window stands
/// visible, so the shed can never blank what the user is
/// looking at; the caller keeps the most recent guests
/// and asks the rest. The launch picture's cache is the
/// one exception: it is only a stand-in, and a cover
/// showing it holds its own copy in its hierarchy, so the
/// window's reference goes even then. A refused shed
/// keeps the pending still too: it is the leaving in
/// hand's picture, and deleting its transfer would blank
/// the card that leaving is raising.
- (BOOL)lc_dropCachedPictures {
    BOOL visible = self.view.window && !self.view.hidden && self.view.alpha >= 0.1;
    BOOL hasLaunch = self.lc_launchScreenPictureView != nil;
    // The kept genie picture sheds with the rest, unless it
    // is the thing flying right now.
    BOOL droppedGenie = NO;
    if (self.lc_geniePicture && !self.lc_genieRestoring
            && self.dockFlyer != self.lc_geniePicture) {
        self.lc_geniePicture = nil;
        droppedGenie = YES;
    }
    BOOL hasCached = self.lc_switcherPictureView
        || self.lc_guestStillPendingGeneration != 0
        || hasLaunch || droppedGenie;
    if (self.zoomSnapshotVC || visible) {
        if (hasLaunch) {
            lc_dropLaunchScreenPicture(self);
            LCNavLogF(@"[LCNav] dropped launch picture cache uuid=%@ cover=%@ visible=%@",
                      self.dataUUID, self.zoomSnapshotVC ? @"yes" : @"no",
                      visible ? @"yes" : @"no");
        }
        if (self.lc_switcherPictureView) {
            LCNavLogF(@"[LCNav] drop cached pictures refused uuid=%@ cover=%@ visible=%@",
                      self.dataUUID, self.zoomSnapshotVC ? @"yes" : @"no",
                      visible ? @"yes" : @"no");
        }
        return hasLaunch || droppedGenie;
    }
    if (!hasCached) return NO;
    [self.lc_switcherPictureView removeFromSuperview];
    self.lc_switcherPictureView = nil;
    self.lc_switcherPictureIsHostLent = NO;
    self.lc_guestStillGeneration = 0;
    [self lc_invalidatePendingGuestStill];
    lc_dropLaunchScreenPicture(self);
    LCNavLogF(@"[LCNav] dropped cached pictures uuid=%@", self.dataUUID);
    return YES;
}

/// The data wipe (see the header): unconditional where the
/// shed above refuses. The standing still goes, a pending
/// guest still is invalidated with its transfer file, the
/// cover's standing picture is replaced whole (the
/// guest's own launch picture where it shows and the
/// guest has one, no picture at all where it stands
/// hidden under the live window or the guest declared
/// none, so no later door can reinstall the wiped frame),
/// and the window is blocked from caching the wiped state
/// again.
- (void)lc_wipeCachedPictures {
    [self lc_setPictureWipeBlocked];
    [self lc_invalidatePendingGuestStill];
    LCZoomSnapshotViewController *cover = self.zoomSnapshotVC;
    // A picture standing as ground under the live window is
    // not showing: replacing it with the launch picture
    // would install that picture over the live guest.
    BOOL coverPictureHidden = cover.isSnapshotHidden
        || cover.snapshotIsGroundUnderLive;
    [self.lc_switcherPictureView removeFromSuperview];
    self.lc_switcherPictureView = nil;
    self.lc_switcherPictureIsHostLent = NO;
    self.lc_guestStillGeneration = 0;
    if (self.dockFlyer == self.lc_geniePicture) self.dockFlyer = nil;
    [self.lc_geniePicture removeFromSuperview];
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
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    if (self.zoomEdgeStrips.count != 2) return;
    // Every layout pass asks; only a changed window size
    // moves the strips.
    CGRect leftFrame = CGRectMake(0, 0, LCZoomEdgeStripWidth, height);
    if (!CGRectEqualToRect(self.zoomEdgeStrips.firstObject.frame, leftFrame)) {
        self.zoomEdgeStrips.firstObject.frame = leftFrame;
    }
    CGRect rightFrame = CGRectMake(MAX(0, width - LCZoomEdgeStripWidth), 0, LCZoomEdgeStripWidth, height);
    if (!CGRectEqualToRect(self.zoomEdgeStrips.lastObject.frame, rightFrame)) {
        self.zoomEdgeStrips.lastObject.frame = rightFrame;
    }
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
/// window stands (see utils.h): minimized (true background
/// -- the process keeps running, nothing is suspended or
/// frozen, video alone stops in the guest and audio and the
/// session are never touched), or foreground again (the
/// paused video resumes). No resign or become-active word
/// is sent: those are the system's alone. The state of a
/// Darwin notification named for the container, the
/// guestNavState pattern in the other direction, so a guest
/// that missed the post can still read the word standing.
/// Only transitions post. Only a maximized window ever
/// posts minimized: a small, split or picture-in-picture
/// window keeps playing wherever it goes, and the doors
/// check `isMaximized` themselves. Standing is recorded
/// only once the word really went out, so a failed
/// registration is never remembered as a transition the
/// guest was told.
- (void)lc_signalGuestMinimized:(BOOL)minimized {
    if (minimized && !self.isMaximized) return;
    if (!self.dataUUID.length) return;
    uint64_t word = minimized
        ? LC_GUEST_MINIMIZED_STATE_MINIMIZED
        : LC_GUEST_MINIMIZED_STATE_FOREGROUND;
    NSNumber *standing =
        objc_getAssociatedObject(self, LCGuestMinimizedSignalKey);
    if (standing && standing.unsignedLongLongValue == word) return;
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_MINIMIZED_STATE_NOTIFICATION_PREFIX, self.dataUUID];
    int token = self.guestMinimizedNotifyToken;
    if (!self.hasGuestMinimizedNotifyToken) {
        if (notify_register_check(name.UTF8String, &token) != NOTIFY_STATUS_OK) return;
        self.guestMinimizedNotifyToken = token;
        self.hasGuestMinimizedNotifyToken = YES;
    }
    notify_set_state(token, word);
    notify_post(name.UTF8String);
    objc_setAssociatedObject(self, LCGuestMinimizedSignalKey,
                             @(word),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// The experimental bottom swipe's host half (see
/// `LCBottomSwipeHome` in Swift for the gate and the
/// deferral, utils.h for the channel): the armed word out,
/// the trigger word in, per window because this window is
/// where the container's name and the maximized truth
/// already stand. The guest recognises the swipe on its
/// own windows and posts one packed verdict; everything
/// that could make that verdict stale is checked here
/// before the cover is asked to commit it -- the switch,
/// this window maximized under a cover in a window, the
/// host active, a sequence not heard before, and a short
/// cooldown behind the last accepted trigger, so a word
/// heard twice or a hand already leaving cannot commit
/// twice. A refused trigger changes nothing and is logged
/// with its reason; the cover's own guards are the second
/// opinion, never the only one.
- (void)lc_publishBottomSwipeArmed:(BOOL)armed {
    if (!self.dataUUID.length) return;
    // Listening before arming, in that order whole: a guest
    // armed over a host not yet listening would recognise
    // a swipe whose verdict nobody hears, and the first
    // swipe up would do nothing at all.
    if (armed) [self lc_installBottomSwipeTriggerListener];
    uint64_t word = armed
        ? LC_GUEST_BOTTOM_SWIPE_STATE_ARMED
        : LC_GUEST_BOTTOM_SWIPE_STATE_DISARMED;
    NSNumber *standing =
        objc_getAssociatedObject(self, LCBottomSwipeArmedSignalKey);
    if (standing && standing.unsignedLongLongValue == word) return;
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_BOTTOM_SWIPE_STATE_NOTIFICATION_PREFIX, self.dataUUID];
    NSNumber *tokenBox =
        objc_getAssociatedObject(self, LCBottomSwipeArmedTokenKey);
    int token = tokenBox.intValue;
    if (!tokenBox) {
        if (notify_register_check(name.UTF8String, &token)
                != NOTIFY_STATUS_OK) {
            return;
        }
        objc_setAssociatedObject(self, LCBottomSwipeArmedTokenKey,
                                 @(token),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    notify_set_state(token, word);
    notify_post(name.UTF8String);
    objc_setAssociatedObject(self, LCBottomSwipeArmedSignalKey,
                             @(word),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LCNavLogF(@"[LCNav] bottomSwipe armed=%@ uuid=%@",
              armed ? @"yes" : @"no", self.dataUUID);
}

/// One dispatch registration per window, for the window's
/// life: the handler reads the standing trigger word at
/// every post, so a verdict posted while this queue was
/// busy still reads whole. A failed registration is
/// retried at the next arming, never remembered as stood.
- (void)lc_installBottomSwipeTriggerListener {
    if (!self.dataUUID.length) return;
    if (objc_getAssociatedObject(self,
                                 LCBottomSwipeTriggerTokenKey)) {
        return;
    }
    NSString *name = [NSString stringWithFormat:@"%s%@",
        LC_GUEST_BOTTOM_SWIPE_TRIGGER_NOTIFICATION_PREFIX,
        self.dataUUID];
    __weak typeof(self) weakSelf = self;
    int token = 0;
    uint32_t status = notify_register_dispatch(
        name.UTF8String, &token, dispatch_get_main_queue(),
        ^(int receivedToken) {
            uint64_t word = 0;
            if (notify_get_state(receivedToken, &word)
                    == NOTIFY_STATUS_OK) {
                [weakSelf lc_handleBottomSwipeTriggerWord:word];
            }
        });
    if (status != NOTIFY_STATUS_OK) {
        LCNavLogF(@"[LCNav] bottomSwipe trigger registration failed uuid=%@",
                  self.dataUUID);
        return;
    }
    objc_setAssociatedObject(self, LCBottomSwipeTriggerTokenKey,
                             @(token),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)lc_handleBottomSwipeTriggerWord:(uint64_t)word {
    uint64_t travel = word & 0xFF;
    uint64_t velocityBucket = (word >> 8) & 0xFF;
    uint64_t kind = (word >> 16) & 0xFF;
    uint64_t sequence = (word >> 24) & 0xFFFF;
    NSNumber *lastSequence =
        objc_getAssociatedObject(self, LCBottomSwipeLastSequenceKey);
    if (lastSequence
            && lastSequence.unsignedLongLongValue == sequence) {
        LCNavLogF(@"[LCNav] bottomSwipe trigger refused: seq=%llu heard before",
                  sequence);
        return;
    }
    // Heard, whatever the verdict below: the same word
    // posted again is never a second swipe.
    objc_setAssociatedObject(self, LCBottomSwipeLastSequenceKey,
                             @(sequence),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL switchOn = [NSUserDefaults.standardUserDefaults
        boolForKey:@"LCBottomSwipeHomeEnabled"];
    BOOL coverUp = self.zoomSnapshotVC != nil
        && [LCZoomCoverState shared].isCoverUp
        && self.zoomSnapshotVC.view.window != nil;
    BOOL hostActive = UIApplication.sharedApplication.applicationState
        == UIApplicationStateActive;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSNumber *lastTrigger =
        objc_getAssociatedObject(self, LCBottomSwipeLastTriggerKey);
    BOOL coolingDown = lastTrigger
        && now - lastTrigger.doubleValue < 0.35;
    if (!switchOn || !self.isMaximized || !coverUp || !hostActive
            || coolingDown) {
        LCNavLogF(@"[LCNav] bottomSwipe trigger refused: seq=%llu kind=%llu "
                   "switch=%@ maximized=%@ cover=%@ active=%@ cooldown=%@",
                  sequence, kind,
                  switchOn ? @"on" : @"off",
                  self.isMaximized ? @"yes" : @"no",
                  coverUp ? @"yes" : @"no",
                  hostActive ? @"yes" : @"no",
                  coolingDown ? @"yes" : @"no");
        return;
    }
    objc_setAssociatedObject(self, LCBottomSwipeLastTriggerKey,
                             @(now),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat velocity = (CGFloat)velocityBucket * 10;
    LCNavLogF(@"[LCNav] bottomSwipe trigger seq=%llu kind=%llu "
               "velocity=%.0f travel=%llu uuid=%@",
              sequence, kind, velocity, travel, self.dataUUID);
    [self.zoomSnapshotVC
        lc_bottomSwipeCommittedWithVelocity:velocity
                                     travel:(CGFloat)travel
                                       kind:(NSInteger)kind];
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
/// entrance picture is not sunk here: the zoom finish sinks
/// it directly (`lc_sinkCoverPictureAtZoomFinish:`), because the live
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
        NSArray<UIView *> *sensors = self.zoomEdgeStrips;
        for (UIView *strip in sensors) {
            NSInteger stripIndex = [subviews indexOfObject:strip];
            if (stripIndex == NSNotFound || stripIndex < sceneIndex
                || (lightsIndex != NSNotFound
                    && stripIndex > lightsIndex)) {
                stripsPlaced = NO;
            }
        }
        if (!stripsPlaced) {
            for (UIView *strip in sensors) {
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

/// Coming back: the word cleared whole, and the video the
/// minimize paused resumes in the guest. The process never
/// stopped and its scene controller never left this window,
/// so there is no wake, no re-attach and no foreground
/// write between the tap and the live app -- the caller
/// unhides the shell or adopts it into the zoom cover,
/// exactly as official LiveContainer unhides a minimized
/// window. Every door back on stage passes here before its
/// entrance (the zoom door icon, dock, card, banner, URL
/// and live-swap opens all reach; restoreFromDock; the
/// split return), so the clear is sent here and nowhere
/// else on a reopen. A new reopen door must pass here; it
/// must not send its own clear. The commit state clears
/// with it: the next leaving commits afresh.
- (void)lc_clearGuestMinimizedForReopen {
    // Never under a cover up or on its way: no minimize stands
    // over a window whose cover is up, and a second open landing
    // mid-entrance must not clear a word a close gesture just
    // committed under the finger.
    if (self.zoomSnapshotVC || self.zoomPresenting) return;
    self.lc_commitStanding = NO;
    [self lc_signalGuestMinimized:NO];
    // Opening shows the controls expanded, maximized and
    // small alike, at this one reopen door every entrance
    // passes; a touch elsewhere shrinks them to the dots.
    [self setLightsExpanded:YES animated:NO];
}

/// The maximized commit, whole, at the moment the hand or
/// the code decides this window is going away -- a swipe
/// release decided home or cards, the slow slide's hold,
/// the yellow dot, cleanup, another app opening. Every
/// maximized leaving takes it, so no door leaves the card
/// reading a still from an earlier leaving.
///
/// In order: the still generation asked for, set into the
/// capture-request word's state with no post; the
/// minimized word posted, on which the guest captures its
/// own still before it pauses video; the use noted for
/// the background cap. Nothing is captured synchronously
/// here for a guest that captures itself -- no snapshot,
/// sample, encode or write stands in front of the shrink
/// or the cards -- and the bitmap lands when it lands,
/// swapping into a card already standing. A guest that
/// cannot capture itself is the one exception: its host
/// snapshot is taken in the ask, whole-lent, while its
/// scene still stands drawing. That is the whole
/// minimize: the process keeps running, audio keeps
/// playing, no scene state is written. Entering the cards
/// only reads the standing picture; both doors read the
/// same one. Hiding the shell is the caller's: a shrink
/// animation still needs the live window, the cards hide
/// it under themselves. Truly idempotent over a second
/// commit door (the release's commit, then cleanup's; the
/// cards', then their teardown's): nothing is asked or
/// posted a second time. Maximized only, said at the door
/// itself: a small, split or picture-in-picture window
/// keeps its live picture and keeps playing wherever it
/// goes, and no caller may minimize one by reaching this
/// by mistake.
- (void)lc_commitGuestMinimized {
    if (!self.isMaximized) return;
    if (self.lc_commitStanding) return;
    self.lc_commitStanding = YES;
    [self lc_askGuestStillPostRequest:NO];
    [self lc_signalGuestMinimized:YES];
    if (self.dataUUID.length > 0) {
        [HomeAppSwitcherGuestUse noteGuestUsedWithUUID:self.dataUUID];
    }
}

/// The leaving taken back: the system sprang the cover back
/// after the release had already committed, a code close
/// was refused, or the window stands visible in a smaller
/// form after all. The word is cleared -- video resumed
/// over the live window that never left the glass -- and
/// the commit state with it, so the next leaving commits
/// afresh. A spring-back with nothing standing finds the
/// clear already there and the signal door dedupes it.
- (void)lc_clearGuestMinimizedForStaying {
    self.lc_commitStanding = NO;
    [self lc_signalGuestMinimized:NO];
}

/// The cards are up and this window is going home under
/// them, by the slow slide: the commit lands NOW, in the
/// release's own breath, before the driver hands the system
/// its cancelled, so the spring-back and the teardown
/// under the cards run over a window whose still is asked
/// for and whose video is paused. The scene controller stays in
/// the shell and the shell is hidden by the teardown, as
/// official LiveContainer minimizes: nothing is detached,
/// so the card's picture and the reopen both read a layer
/// that never left the hierarchy. A spring-back never
/// reaches here (cards refused is an ordinary release).
- (void)lc_minimizeGuestForSwitcher {
    if (!self.isMaximized) return;
    // The hold decided cards: ask for the one still now,
    // at the decision, not during the follow. The card
    // reads the previous still until the guest's lands,
    // then swaps it in place.
    [self lc_commitGuestMinimized];
}

/// A cross-page close: the same commit, the one still
/// asked for at the release decision. The shrinking
/// picture is a standing copy the
/// caller already holds, or there is none and the close is
/// the system's.
- (void)lc_minimizeGuestHome {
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
            [self updateLightsVisibility];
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
        [self updateLightsVisibility];
        self.view.hidden = NO;
        self.view.alpha = 1;
        [self lc_reportOpenStandingOrFailed:@"pre-iOS 18, shown plain"];
        return;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        // No zoom to drive and no picture to shrink: the window simply shows,
        // as it did before any of this, and the dots take it home.
        [self updateLightsVisibility];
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
        [self updateLightsVisibility];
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

    // The zoom cover's picture and ground take over from
    // here; no entrance cover stands inside the window to
    // come down first or to be left over the guest when
    // the zoom picture sinks.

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
    // left exactly as they were: captures land at a
    // leaving's commit, never at an entrance.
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
    UIView *snapshot = liveSwap ? nil : [self lc_cachedCoverPicture];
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
    // The release committed to leaving home: the minimize
    // lands in that breath -- the one still asked for at
    // the release decision, word posted --
    // -- while the shrink still has the live window to
    // scale. Hiding the shell waits for cleanup.
    vc.onInteractionCommitted = ^{
        [weakSelf lc_commitGuestMinimized];
    };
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
    };
    // No still-did-hide report to answer: the finish sinks
    // the picture directly, and its leaving then changes
    // nothing visible.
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
    // A report that went missing whole is the one watchdog's
    // to answer, below.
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
        // the finish always used, only earlier. The write
        // itself, in this same breath before the cover is
        // asked to rise: without it the window -- capsule
        // expanded at its maximized place -- stood whole
        // on the stage for the frames before the cover
        // covered it, the traffic-lights flash on a
        // maximized open. Every way out restores alpha 1:
        // onCoverInWindow under the picture, the finish,
        // the cancel's resume, and cleanup on dismissal,
        // refusal and the watchdog alike; hidden is never
        // written here, so no path can strand it invisible
        // behind a hidden flag this door set.
        self.view.alpha = 0;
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
        // A stale cover's report (a watchdog/onPresented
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
        // between the report and here): siblings back, the
        // entrance's alpha 0 restored with them (no cover
        // stands to restore it under a picture), and the
        // settled report read off the glass as it stands.
        [self lc_restoreSiblingsAfterZoom];
        self.view.hidden = NO;
        self.view.alpha = 1;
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
    // The capsule was built with the window and stood under
    // the cover's picture through the entrance, glass already
    // composited; the landing only sinks the picture.
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    self.view.alpha = 1;
    // The entrance picture sinks here, directly: no ack
    // waited on, no frame probed.
    [self lc_sinkCoverPictureAtZoomFinish:vc];
    // Standing full screen and live again: a guest still wanting
    // landscape (a player left open across a trip home) gets its
    // host turn re-issued -- the cleanup on the way home undid
    // the last one, and no fresh diff names the ask again.
    [self lc_reapplyGuestOrientationIfNeeded];
    // No strip layout here: `lc_restoreLiveParts` above
    // already laid them out at this size.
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
    // The one landing scan, armed here for every open that
    // did not already arm it at the card gate above.
    if (!self.lc_openSettledDeferredForDismissal) {
        [self lc_scheduleCoverLandingScanForCover:vc];
    }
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
/// and siblings step aside, and the guest is told nothing --
/// video and audio keep playing under the finger, and only a
/// commit's minimized word stops the video. The live scene is
/// never hidden and no still is swapped in: the system scales
/// the cover with the remote layer standing in it, exactly as
/// it scales Settings' own views. The entrance picture, if it
/// still stands over the live window inside its first frames,
/// hides here where nothing can see it go, so no stale frame
/// shows through a transparent region of the guest while it
/// scales. The strips stay in the container carrying the
/// touch -- hiding one would cancel it -- but their tint
/// goes clear, so no band scales along with the cover.
- (void)lc_beginZoomInteraction {
    if (!self.zoomSnapshotVC) return;
    self.zoomInteractionInFlight = YES;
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
        // No cover stands: the window stays as it stands,
        // and an entrance alpha 0 no cover restored comes
        // back whole here rather than stranding it.
        self.view.alpha = 1;
        [self lc_clearGuestMinimizedForStaying];
        return;
    }
    if (self.zoomFinishPending) {
        // The entrance landed under this gesture; its deferred
        // finish is the whole restore — live window, settled report,
        // prewarm — in the order an uninterrupted opening runs it.
        self.zoomFinishPending = NO;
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
        // rendering while the zoom grows. The finish sinks
        // the picture directly.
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
/// stage (yellow dot, another app opening): the commit lands
/// here -- minimized word posted, nothing captured -- and
/// cleanup hides the shell whole.
/// Otherwise the caller places the window — a small window, a
/// half, picture in picture — from the completion, with the
/// presentation, strips and source already gone, and no
/// minimize is ever sent: that window never leaves and keeps
/// playing, uncovered. No resign word, no ack wait, no queue:
/// a code leaving goes now.
- (void)lc_dismissZoomAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    // Going home: the commit asks for the still, posts the
    // minimized word and notes the use. The shrink below
    // is the system's, over the live window itself; no
    // standing picture is put on the cover in its place.
    if (goesHome) [self lc_commitGuestMinimized];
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
        [self lc_hideSiblingsForZoom];
        if (goesHome) {
            // The yellow dot and its kin shrink the live
            // window as it stands, the edge swipe's own
            // shape: entrance picture hidden, controls and
            // strip tint aside, the system scaling the cover
            // with the remote layer in it. Nothing captured,
            // no old still swapped in.
            [vc setSnapshotHidden:YES];
            [vc setEdgeSensorTintVisible:NO];
            self.lightsView.hidden = YES;
            self.topStripView.hidden = YES;
            self.tapOutsideScrim.hidden = YES;
        }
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
        // the cover down. A copy of the standing picture, where
        // one stands, shields that gap; where none does, no
        // shield and nothing captured for one. The live window
        // is put back on the stage in this same turn, and the
        // shield comes down the moment the stage is in the
        // window again.
        UIView *shield = self.view.hidden
            ? nil : [self lc_standingPictureCopy];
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
    // Going home already committed above. An animated home
    // shrink keeps the live window on the glass for the
    // system to scale, and cleanup hides the shell whole
    // when it lands; every other door hides now. A down-swap
    // clears any minimized word in cleanup's staying door.
    self.view.hidden = !(animated && goesHome);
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
        // The commit, if no earlier door took it (the
        // release's, the cards', a code dismissal's):
        // still asked for, minimized word posted, use noted.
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
