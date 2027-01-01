#import "DecoratedAppSceneViewController+Internal.h"

/// A copy of the standing still, where one stands in this
/// window's own shape: the temporary picture a maximized
/// or stashed minimize flies, over the shared guest
/// bitmap, and the genie minimize's fallback kept picture
/// where no transient snapshot could be taken. A close
/// flies nothing -- the live window itself fades
/// (closeWindow). A standing still of another shape (a
/// full-screen still over a small window), or a host-lent
/// snapshot, which is never copied, answers nil rather
/// than stretching or flying black, so the leaving
/// simply has no picture.
static UIView *lc_standingFlyer(DecoratedAppSceneViewController *window) {
    UIView *picture = [window lc_standingPictureCopy];
    if (!picture) return nil;
    CGSize standing = picture.bounds.size;
    CGSize shape = window.view.bounds.size;
    if (standing.width < 8 || standing.height < 8
            || shape.width < 8 || shape.height < 8) return nil;
    CGFloat standingAspect = standing.width / standing.height;
    CGFloat shapeAspect = shape.width / shape.height;
    if (fabs(standingAspect - shapeAspect) / shapeAspect > 0.10) {
        return nil;
    }
    picture.userInteractionEnabled = NO;
    return picture;
}

/// The kept genie picture in the window's own shape: the
/// standing copy clipped to the window's corners inside a
/// container carrying its shadow, framed at the window's
/// rect -- #97's flyer shape. The container is what flies
/// back out of the icon; the copy inside never stretches
/// past the rect it was captured at.
static UIView *lc_geniePictureContainer(
        DecoratedAppSceneViewController *window,
        UIView *picture, CGRect windowRect) {
    UIView *container = [[UIView alloc] initWithFrame:windowRect];
    container.userInteractionEnabled = NO;
    picture.frame = container.bounds;
    picture.autoresizingMask = UIViewAutoresizingFlexibleWidth
        | UIViewAutoresizingFlexibleHeight;
    CALayer *windowLayer = window.view.layer;
    picture.layer.cornerRadius = windowLayer.cornerRadius;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    picture.layer.maskedCorners = windowLayer.maskedCorners;
    picture.clipsToBounds = YES;
    [container addSubview:picture];
    container.layer.shadowColor = windowLayer.shadowColor;
    container.layer.shadowOpacity = windowLayer.shadowOpacity;
    container.layer.shadowRadius = windowLayer.shadowRadius;
    container.layer.shadowOffset = windowLayer.shadowOffset;
    container.layer.shadowPath = [UIBezierPath
        bezierPathWithRoundedRect:container.bounds
                     cornerRadius:windowLayer.cornerRadius].CGPath;
    return container;
}

@implementation DecoratedAppSceneViewController (Genie)

#pragma mark - Close / minimize / maximize

- (void)closeWindow {
    // The red dot, decided once: dead from this breath
    // (lc_isDead), so a second tap, a dock tap or a menu
    // row during the fade below asks for nothing, and the
    // green dot before its desktop name goes with the
    // decision, not with the exit report's timing.
    if (_isAppTerminationRequested) return;
    _isAppTerminationRequested = true;
    [[MultitaskDockManager shared] refreshWindowVisibility];
    // A flight still running -- pouring back out of its
    // icon, or into it -- is superseded whole before the
    // fade reads the window: generation moved on so its
    // landing cannot hide or report a closing window, its
    // keyframes off the layer so nothing else writes the
    // window's position, transform or opacity beside the
    // one fade, model values back at the standing frame.
    // The capsule, held clear of a flight back, is put
    // back whole inside the window that is about to fade.
    if (self.lc_genieRestoring || self.isMinimizing) {
        self.lc_genieRestoring = NO;
        self.isMinimizing = NO;
        self.lc_genieGeneration++;
        [self.dockFlyer removeFromSuperview];
        self.dockFlyer = nil;
        [self.view.layer removeAllAnimations];
        self.view.transform = CGAffineTransformIdentity;
        self.view.alpha = 1;
        // A picture restore kept the live window hidden
        // under the flying picture: shown whole again
        // before the fade, or there is nothing to fade.
        self.view.hidden = NO;
        if (!CGRectIsEmpty(self.lc_genieFlightRect)) {
            self.view.frame = self.lc_genieFlightRect;
        }
    }
    self.lc_geniePicture = nil;
    [self.lc_coldLaunchPicture removeFromSuperview];
    self.lc_coldLaunchPicture = nil;
    [self lc_releaseLightsAfterFlightAnimated:NO];
    // A maximize/small-window flight still running is
    // superseded the same way: its landing must not
    // collapse the capsule or sync a cover under the
    // fade. The fade below takes the layer's animations
    // off whole, this window's one remaining motion.
    if (self.isWindowFrameTransitioning) {
        // The fade below takes its animations off; its
        // completion reads finished NO and lands nothing.
        self.isWindowFrameTransitioning = NO;
    }
    // Full screen, the zoom cover comes down first and
    // unanimated, the staying way (goesHome:NO): the live
    // window is back on the stage visible in that same
    // turn, delegate restored, and only then does it fade
    // itself out below. Going home instead would hide the
    // shell whole at once -- there would be no live window
    // left to fade, which is how the close used to need a
    // picture copy standing in for it. Terminating before
    // this teardown landed raced its asynchronous cleanup
    // (guest out of its window, delegate cleared, exit
    // reported to nobody, corpse left in the dock), so the
    // fade -- and the termination behind it -- wait for
    // the guaranteed completion, exactly as the terminate
    // alone used to.
    if (self.zoomSnapshotVC) {
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf lc_fadeLiveWindowThenFinishClose];
        }];
        return;
    }
    [self lc_fadeLiveWindowThenFinishClose];
}

/// The live window itself fades out, shrinking a touch,
/// 0.28s, maximized and small alike -- no standing
/// picture copy, nothing captured, the resident capsule
/// glass fading inside it as part of the one view. Only
/// then does the real close run: promotion, termination,
/// the exit report. A window with nothing on the glass to
/// fade -- hidden in the dock, off the window, Reduce
/// Motion -- closes plain in this breath instead of
/// waiting out an unseen animation.
- (void)lc_fadeLiveWindowThenFinishClose {
    if (self.view.hidden || !self.view.window
            || UIAccessibilityIsReduceMotionEnabled()) {
        [self lc_finishCloseWindow];
        return;
    }
    // Leaving: nothing under the fade answers a touch,
    // and no earlier trip -- a grow back, a frame
    // transition -- writes this window beside the fade:
    // its animations come off, model values whole, and
    // the one fade below is the only motion left.
    self.view.userInteractionEnabled = NO;
    [self.view.layer removeAllAnimations];
    self.isWindowFrameTransitioning = NO;
    self.view.transform = CGAffineTransformIdentity;
    self.view.alpha = 1;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.28 delay:0
                        options:UIViewAnimationOptionCurveEaseIn
                               | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.view.alpha = 0;
        // A Slide Over arrow stands on the host, outside the
        // fading window; it leaves on the same clock.
        self.stashTab.alpha = 0;
        self.view.transform = CGAffineTransformMakeScale(0.94, 0.94);
    } completion:^(BOOL finished) {
        // Landed or interrupted, the close was decided at
        // the tap: the terminal half runs either way, once
        // (lc_closeFinished), never left for a fade that
        // something else cut short.
        (void)finished;
        [weakSelf lc_finishCloseWindow];
    }];
}

- (void)lc_finishCloseWindow {
    // Once: the fade's completion, a guest that died on
    // its own mid-fade and reported its exit already, a
    // second close -- whichever lands second must not
    // promote partners or terminate twice. The decision
    // flag was set at the tap (closeWindow); this is the
    // terminal half's own guard.
    if (self.lc_closeFinished) return;
    self.lc_closeFinished = YES;
    // Closing ends any open still waiting on this window: told
    // here, where the close is decided, not left for a deadline
    // in the switcher to guess at.
    [self lc_reportOpenSettled:NO reason:@"window closing"];
    if (self.stashTab) {
        [self.stashTab removeFromSuperview];
        self.stashTab = nil;
    }
    self.isStashed = NO;
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    // Closing one half: the other takes the whole screen, for
    // good — and no marker naming this window survives it.
    [self promoteSplitPartnerToFullScreenCanReturn:NO];
    [self clearSplitLinkageMarkersForPartnerUUID:self.dataUUID];
    // The divider goes with the pair; refresh once the window is
    // actually gone too (appSceneVCAppDidExit:).
    [self refreshSplitDivider];
    if ([_appSceneVC isAppRunning]) {
        // No wake before SIGTERM: nothing freezes a
        // minimized guest, so terminate's SIGTERM is answered at once;
        // the SIGKILL behind it still stands for a guest
        // that does not go.
        [_appSceneVC terminate];
    } else if (self.view.superview || !self.view.hidden) {
        // Dead with its exit unreported: report it here.
        // Dead, hidden and already detached is the exit
        // report having landed during the fade and done
        // this whole teardown itself -- not run twice.
        [self appSceneVCAppDidExit:self.appSceneVC];
    }
}

- (void)minimizeWindow {
    // The capsule's state is the reopen's to set (expanded,
    // at the one reopen door); nothing shrinks it unseen.
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.view.hidden || self.isMinimizing) return;
    // Still pouring out of its icon -- a first open (the live
    // window flying, its launch picture inside it) or a
    // restore (the kept picture, or the live window where
    // none stands): that trip ends here, whole,
    // or its superseded completion would never clear the flag and
    // no restore would ever bring this window back. The model
    // values go back at the standing frame before the minimize
    // below reads them, and the capsule stands whole again.
    if (self.lc_genieRestoring) {
        self.lc_genieRestoring = NO;
        self.lc_genieGeneration++;
        [self.dockFlyer removeFromSuperview];
        self.dockFlyer = nil;
        [self.lc_coldLaunchPicture removeFromSuperview];
        self.lc_coldLaunchPicture = nil;
        [self.view.layer removeAllAnimations];
        self.view.transform = CGAffineTransformIdentity;
        self.view.alpha = 1;
        self.view.hidden = NO;
        if (!CGRectIsEmpty(self.lc_genieFlightRect)) {
            self.view.frame = self.lc_genieFlightRect;
        }
        [self lc_releaseLightsAfterFlightAnimated:NO];
    }
    // A full-screen window has an icon to go back to: it goes home the way the
    // edge swipe does, the system shrinking its picture into that icon.
    if (self.isMaximized && self.zoomSnapshotVC) {
        self.isOpeningIntoSplitSlot = NO;
        [self lc_closeFullScreenWithZoomAnimated:YES completion:nil];
        return;
    }
    [self lc_minimizeWindowNow];
}

- (void)lc_minimizeWindowNow {
    if (self.view.hidden || self.isMinimizing) return;
    self.isOpeningIntoSplitSlot = NO;
    // A flight back interrupted by this minimize (the
    // quick-bar grow, whose trip no flag above names):
    // the capsule held clear of it stands whole again
    // for the trip out, as it always rode that one.
    [self lc_releaseLightsAfterFlightAnimated:NO];
    // Full screen with no cover up commits here: the still
    // asked for, the minimized word pausing the video --
    // the yellow dot is a trip home like any other
    // maximized leaving. A small or split window is never
    // committed and never told to pause: it keeps playing,
    // video included, wherever it goes, and its still is
    // asked for by capture request alone, so its hidden
    // card reads this leaving's frame and not an earlier
    // one's. Both asks land at the decision, before the
    // flight; the guest captures in its own process and
    // the bitmap lands when it lands.
    if (self.isMaximized) {
        [self lc_commitGuestMinimized];
    } else {
        [self lc_requestGuestStillCapture];
    }
    // Minimizing one half: the other takes the whole screen until this
    // window comes back to its half.
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    // A small or split window flies as itself, below; only a
    // maximized window with no cover up (or a stashed one)
    // still goes as a standing picture copy where one stands,
    // hiding at once under it.
    [self.view.layer removeAllAnimations];
    self.isWindowFrameTransitioning = NO;
    self.view.transform = CGAffineTransformIdentity;
    self.view.alpha = 1;
    UIView *hostView = self.view.superview;
    // Reduce Motion fades in place whatever the icon
    // says, so its rect and the cross-page question --
    // a walk of the desktop's layout -- are not asked
    // at all on that road.
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    CGRect icon = (hostView && !reduceMotion)
        ? [self lc_minimizeTargetRectInHost:hostView] : CGRectNull;
    // A floating small window whose icon plainly stands on
    // another page: the remembered rect is an empty slot (or
    // somebody else's icon) on the page showing, so the genie
    // is sucked to the middle of the glass, a third down, and
    // fades there instead -- iOS's own landing with the icon
    // nowhere on the glass, in this window's own motion. Null
    // for everything else (full screen, a split half, the quick
    // bar on, the dock, a folder, this page, nobody able to
    // swear), and those keep the target above whole.
    CGRect crossPageRect = (hostView && !reduceMotion)
        ? [self lc_crossPageGenieRectInHost:hostView] : CGRectNull;
    BOOL crossPage = !CGRectIsNull(crossPageRect);
    if (crossPage) icon = crossPageRect;
    CGRect windowRect = self.view.frame;
    // The live window itself is the flyer for a small or
    // split window going in: only its layer's position,
    // transform and opacity move, the guest is never
    // re-laid out and keeps playing (video included, as a
    // small window does wherever it goes), and the capsule
    // rides with it instead of vanishing at the first frame
    // and popping back at the landing. The shell hides
    // whole at the landing, as official LiveContainer
    // minimizes, and its model values are put back under
    // that hide so the reopen reads the frame the window
    // actually stands in. The way back out is #97's shape
    // instead: a genie minimize first takes the one
    // transient picture (`lc_geniePicture`, below) and the restore
    // flies that picture while the live shell stays hidden
    // until it lands -- unhiding the shell at the flight's
    // start, its remote layer re-compositing over the
    // neck, is the reopen flash.
    if (hostView && !self.isMaximized && !self.isStashed
            && !CGRectIsEmpty(windowRect)) {
        BOOL genie = !reduceMotion && !CGRectIsNull(icon)
            && ![MultitaskDockManager shared].isQuickBarEnabled;
        self.isMinimizing = YES;
        self.lc_genieFlightRect = windowRect;
        // The genie trip moves the generation on itself
        // (lc_animateGeniePicture:); the token is read back
        // after that call below, before any completion can
        // land. The plain trips keep the standing token:
        // an interrupting restore moves it on.
        __block NSUInteger generation = self.lc_genieGeneration;
        [hostView bringSubviewToFront:self.view];
        __weak typeof(self) weakSelf = self;
        void (^landed)(void) = ^{
            typeof(self) strongSelf = weakSelf;
            // A restore that landed mid-flight superseded
            // this trip (it moved the generation on) and
            // owns the window now.
            if (!strongSelf || strongSelf.lc_genieGeneration != generation
                    || !strongSelf.isMinimizing) return;
            strongSelf.isMinimizing = NO;
            [strongSelf hideInDock];
            strongSelf.view.transform = CGAffineTransformIdentity;
            strongSelf.view.alpha = 1;
            strongSelf.view.frame = windowRect;
            if (strongSelf.snapSlot != 0) {
                [strongSelf refreshSplitDivider];
            }
        };
        // Not the system's .zoom, on any of these paths: that
        // transition maps a whole full-screen cover onto the
        // source icon, so a small window inside one would land
        // as a sliver at a proportional offset inside the icon,
        // never as the icon, and putting the one guest cover up
        // would also take the full-screen state machine
        // (siblings, edge strips, the minimize a small window
        // must never get) with it.
        if (genie) {
            // The kept picture for the way back out, before
            // takeoff while the guest still shows: a
            // transient host snapshot, lent whole into the
            // flyer container and dropped when the restore
            // lands -- never copied, and never the card
            // still, which the capture request above asked
            // the guest for beside it. Fresh at this
            // minimize, as the flyer has always been, so
            // the restore flies this leaving's frame and
            // not the previous still's; where no snapshot
            // can be taken, a copy of the standing bitmap
            // in this window's shape stands instead, and
            // where neither answers the restore falls back
            // to flying the live window. The picture stands
            // in the window's corners and shadow at its
            // rect; the trip in itself still flies the
            // live window, and stands still under it.
            UIView *kept = [self lc_transientSceneSnapshot]
                ?: lc_standingFlyer(self);
            self.lc_geniePicture = kept
                ? lc_geniePictureContainer(self, kept, windowRect)
                : nil;
            // Into the Home Screen icon as a Mac window goes
            // into the Dock, the trip restoreFromDock reverses.
            [self lc_animateGeniePicture:self.view
                              windowRect:windowRect
                                iconRect:icon
                                 reverse:NO
                               fadeShare:crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare
                              completion:landed];
            generation = self.lc_genieGeneration;
            return;
        }
        // No genie trip, no kept picture: a picture an
        // earlier genie minimize kept does not outlive a
        // leaving it did not picture. The card still was
        // asked for above either way.
        self.lc_geniePicture = nil;
        if (CGRectIsNull(icon) || reduceMotion) {
            // With nowhere showing to go, or with Reduce
            // Motion on, it fades away where it is.
            [UIView animateWithDuration:0.25 delay:0
                                options:UIViewAnimationOptionCurveEaseOut
                             animations:^{
                self.view.alpha = 0;
                if (!reduceMotion) {
                    self.view.transform = CGAffineTransformMakeScale(0.85, 0.85);
                }
            } completion:^(BOOL finished) {
                (void)finished;
                landed();
            }];
            return;
        }
        // Into its icon in the quick bar, as a Mac window goes
        // into the Dock: it shrinks as it sets off, follows
        // into the icon, and fades there -- the trip
        // lc_growLiveWindowFromRect: reverses.
        CGFloat scale = [self scaleIntoRect:icon];
        [UIView animateWithDuration:LCDockAnimationDuration delay:0
                            options:UIViewAnimationOptionCurveEaseInOut
                         animations:^{
            self.view.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
        } completion:^(BOOL finished) {
            (void)finished;
            landed();
        }];
        [UIView animateWithDuration:LCDockAnimationDuration delay:0
                            options:UIViewAnimationOptionCurveEaseOut
                         animations:^{
            self.view.transform = CGAffineTransformMakeScale(scale, scale);
        } completion:nil];
        [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare
                              delay:LCDockAnimationDuration * (1 - LCDockFadeShare)
                            options:UIViewAnimationOptionCurveEaseIn
                         animations:^{
            self.view.alpha = 0;
        } completion:nil];
        return;
    }
    // The flyer is a copy of the standing still in this
    // window's shape, or there is none -- no still yet, a
    // still of another shape, a host-lent snapshot -- and
    // the window simply hides. The still this leaving
    // asked for lands behind the trip for the card; no
    // genie picture is kept from this road.
    self.lc_geniePicture = nil;
    UIView *flyer = hostView ? lc_standingFlyer(self) : nil;
    if (flyer) flyer.frame = windowRect;
    if (flyer) {
        // Over the other windows, under the dock it goes into.
        [hostView addSubview:flyer];
    }
    // The scene controller stays in the shell; hideInDock
    // hides the shell whole, as official LiveContainer
    // minimizes, maximized commit already landed above.
    [self hideInDock];
    if (!flyer) return;
    self.dockFlyer = flyer;

    void (^landed)(BOOL) = ^(BOOL finished) {
        [flyer removeFromSuperview];
    };
    if (CGRectIsNull(icon) || reduceMotion) {
        // With nowhere showing to go, or with Reduce Motion on, it fades away
        // where it is.
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            flyer.alpha = 0;
            if (!reduceMotion) {
                flyer.transform = CGAffineTransformMakeScale(0.85, 0.85);
            }
        } completion:landed];
        return;
    }
    // Into its app's icon, as a Mac window goes into the Dock: it shrinks
    // as it sets off, follows into the icon, and fades there.
    CGFloat scale = [self scaleIntoRect:icon];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        flyer.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    } completion:landed];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        flyer.transform = CGAffineTransformMakeScale(scale, scale);
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare delay:LCDockAnimationDuration * (1 - LCDockFadeShare) options:UIViewAnimationOptionCurveEaseIn animations:^{
        flyer.alpha = 0;
    } completion:nil];
}

#pragma mark - The genie into the Home Screen icon (quick bar off)

/// The window's one picture between the window's rect and the
/// icon's, deformed as a single quad -- into the icon, or in
/// reverse back out of it, the same samples read the other way, so
/// the way out is the way in undone and neither can drift from the
/// other. Keyframes in the render server rather than a display link
/// here: the desktop relayouts behind a minimize and a restore, and
/// a main thread busy with that must not be able to hold a frame.
///
/// The shape is worked out at the quad's two edges across the trip.
/// The edge nearest the icon sets off at once, is stretched out to
/// the icon by four fifths of the duration and stands there
/// icon-narrow as the neck; the far edge barely moves for the first
/// sixth, stays near the window's width while it stands, then
/// accelerates in, so the picture first stretches, then is sucked
/// through the neck rather than melted down evenly. Across the trip
/// an edge gives up the window's width by how far it has actually
/// travelled, the far edge later and sharper, and each edge's centre
/// bends toward the icon's by its own progress -- wide where it
/// still stands, icon-narrow at the neck, whichever way the icon
/// lies, since the trip's axis is whichever the icon is mostly
/// along and the leading end is whichever it is past. What one quad
/// cannot do is curve: the funnel's sides are straight lines from
/// the wide end to the neck where a Mac's bow inward. That is the
/// settled trade -- the curved sheet was the stutter.
///
/// The quad is the exact trapezoid between its two edges -- shear
/// for the centres standing apart, the perspective term for the
/// widths differing (the perspective also foreshortens the picture
/// toward the neck, which is most of the suck) -- and it ends as the
/// picture squeezed exactly onto the icon's rect, fading over
/// `fadeShare` of the trip -- the last tenth into a showing icon,
/// where the icon's own art takes over, wider across pages, where
/// nothing does; in reverse that share is the first of the trip,
/// out of the art (or out of the empty glass), the far edge shooting
/// out first the way a Mac's does. Only the one layer's position,
/// transform and opacity move: no bounds, no layout, the guest never
/// re-laid out, and the picture's own size stays the size it was
/// taken at, whatever rect it is poured between -- a window whose
/// frame changed while it was away still lands exactly on it.
///
/// A trip supersedes whatever trip the picture was on: the
/// generation moves first, so the old trip's completion, fired by
/// its animations being removed, runs into the guard and does
/// nothing.
- (void)lc_animateGeniePicture:(UIView *)picture windowRect:(CGRect)windowRect iconRect:(CGRect)icon reverse:(BOOL)reverse fadeShare:(CGFloat)fadeShare completion:(void (^)(void))completion {
    NSUInteger generation = ++self.lc_genieGeneration;
    if (!picture || CGRectIsEmpty(windowRect) || CGRectIsEmpty(icon)) {
        if (completion) completion();
        return;
    }
    // Along the trip (primary) and across it (secondary). Mostly
    // above or below is a vertical trip; mostly beside, a horizontal
    // one; a diagonal short of mostly-sideways keeps the axis a
    // Mac's genie has.
    BOOL vertical = fabs(CGRectGetMidY(icon) - CGRectGetMidY(windowRect))
        >= fabs(CGRectGetMidX(icon) - CGRectGetMidX(windowRect)) * 0.6;
    CGFloat windowPrimary = vertical ? CGRectGetMinY(windowRect) : CGRectGetMinX(windowRect);
    CGFloat windowPrimaryLength = vertical ? windowRect.size.height : windowRect.size.width;
    CGFloat windowSecondaryCenter = vertical ? CGRectGetMidX(windowRect) : CGRectGetMidY(windowRect);
    CGFloat windowSecondaryLength = vertical ? windowRect.size.width : windowRect.size.height;
    CGFloat iconPrimary = vertical ? CGRectGetMinY(icon) : CGRectGetMinX(icon);
    CGFloat iconPrimaryLength = vertical ? icon.size.height : icon.size.width;
    CGFloat iconSecondaryCenter = vertical ? CGRectGetMidX(icon) : CGRectGetMidY(icon);
    CGFloat iconSecondaryLength = vertical ? icon.size.width : icon.size.height;
    // Which end of the window the icon is past: that edge leads.
    BOOL leadingAtEnd = iconPrimary + iconPrimaryLength / 2
        >= windowPrimary + windowPrimaryLength / 2;
    CGSize natural = picture.bounds.size;
    CGFloat naturalWidth = MAX(natural.width, 0.5);
    CGFloat naturalHeight = MAX(natural.height, 0.5);

    const NSInteger samples = LCGenieSampleCount;
    CGFloat fade = MIN(MAX(fadeShare, 0.05), 0.90);
    NSMutableArray<NSValue *> *positions = [NSMutableArray arrayWithCapacity:samples];
    NSMutableArray<NSValue *> *transforms = [NSMutableArray arrayWithCapacity:samples];
    NSMutableArray<NSNumber *> *opacities = [NSMutableArray arrayWithCapacity:samples];
    // The same key times on every trip, built once: a
    // fresh array of boxed doubles per flight was churn
    // in front of the first frame.
    static NSArray<NSNumber *> *standingKeyTimes;
    static dispatch_once_t keyTimesOnce;
    dispatch_once(&keyTimesOnce, ^{
        NSMutableArray<NSNumber *> *times =
            [NSMutableArray arrayWithCapacity:LCGenieSampleCount];
        for (NSInteger i = 0; i < LCGenieSampleCount; i++) {
            [times addObject:@((double)i / (LCGenieSampleCount - 1))];
        }
        standingKeyTimes = [times copy];
    });
    NSArray<NSNumber *> *keyTimes = standingKeyTimes;

    for (NSInteger sample = 0; sample < samples; sample++) {
        CGFloat played = (CGFloat)sample / (samples - 1);
        // Where the picture stands between window (0) and icon (1),
        // whichever way it is travelling.
        CGFloat t = reverse ? 1 - played : played;
        [opacities addObject:@(1 - LCGenieSmooth((t - (1 - fade)) / fade))];
        // The two edges' windows of the duration: the leading edge
        // there by four fifths and standing as the neck, the far
        // edge late to leave and fast to land.
        CGFloat leadingProgress = LCGenieSmooth(t / 0.80);
        CGFloat farProgress = pow(LCGenieSmooth((t - 0.16) / 0.84), 1.25);

        CGFloat edgePrimary[2];
        CGFloat edgeCenter[2];
        CGFloat edgeLength[2];
        for (NSInteger j = 0; j < 2; j++) {
            BOOL leading = (j == 1) == leadingAtEnd;
            CGFloat q = leading ? leadingProgress : farProgress;
            CGFloat from = windowPrimary + j * windowPrimaryLength;
            CGFloat to = iconPrimary + j * iconPrimaryLength;
            edgePrimary[j] = from + (to - from) * q;
            edgeCenter[j] = windowSecondaryCenter
                + (iconSecondaryCenter - windowSecondaryCenter) * LCGenieSmooth(q);
            // Width by ground covered, the far edge keeping the
            // window's width longer and giving it up sharper.
            CGFloat narrowing = leading
                ? pow(LCGenieSmooth((q - 0.05) / 0.95), 1.1)
                : pow(LCGenieSmooth((q - 0.10) / 0.90), 1.3);
            edgeLength[j] = windowSecondaryLength
                + (iconSecondaryLength - windowSecondaryLength) * narrowing;
        }
        // An icon the window already covers can send the edges past
        // each other mid-flight; they keep their order, a point
        // apart. Both ends of the trip are ordered already, so
        // neither the window nor the icon rect is touched by this.
        edgePrimary[1] = MAX(edgePrimary[1], edgePrimary[0] + 1);

        CGFloat primaryCenter = (edgePrimary[0] + edgePrimary[1]) / 2;
        CGFloat primaryLength = MAX(edgePrimary[1] - edgePrimary[0], 1);
        CGFloat secondaryCenter = (edgeCenter[0] + edgeCenter[1]) / 2;
        CGFloat offset0 = edgeCenter[0] - secondaryCenter;
        CGFloat offset1 = edgeCenter[1] - secondaryCenter;
        CGFloat length0 = MAX(edgeLength[0], 1);
        CGFloat length1 = MAX(edgeLength[1], 1);
        // The trapezoid in one number: the perspective denominator
        // stands at 1 - taper across the first edge and 1 + taper
        // across the second, which is exactly the ratio of their
        // widths, and stays inside (-1, 1) however narrow the neck
        // gets.
        CGFloat ratio = length0 / length1;
        CGFloat taper = (ratio - 1) / (ratio + 1);
        CATransform3D transform = CATransform3DIdentity;
        if (vertical) {
            transform.m11 = length0 * (1 - taper) / naturalWidth;
            transform.m22 = primaryLength / naturalHeight;
            transform.m21 = (offset1 * (1 + taper) - offset0 * (1 - taper)) / naturalHeight;
            transform.m41 = (offset0 * (1 - taper) + offset1 * (1 + taper)) / 2;
            transform.m42 = primaryLength * taper / 2;
            transform.m24 = 2 * taper / naturalHeight;
        } else {
            transform.m22 = length0 * (1 - taper) / naturalHeight;
            transform.m11 = primaryLength / naturalWidth;
            transform.m12 = (offset1 * (1 + taper) - offset0 * (1 - taper)) / naturalWidth;
            transform.m42 = (offset0 * (1 - taper) + offset1 * (1 + taper)) / 2;
            transform.m41 = primaryLength * taper / 2;
            transform.m14 = 2 * taper / naturalWidth;
        }
        CGPoint center = vertical
            ? CGPointMake(secondaryCenter, primaryCenter)
            : CGPointMake(primaryCenter, secondaryCenter);
        [positions addObject:[NSValue valueWithCGPoint:center]];
        [transforms addObject:[NSValue valueWithCATransform3D:transform]];
    }

    CALayer *layer = picture.layer;
    [CATransaction begin];
    if (completion) {
        __weak typeof(self) weakSelf = self;
        [CATransaction setCompletionBlock:^{
            // Superseded trips do nothing (see above); a window gone
            // altogether still gets its completion, which only ever
            // takes the picture down or finds nothing to show.
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && strongSelf.lc_genieGeneration != generation) return;
            completion();
        }];
    }
    // Whatever trip the picture was last on ends here.
    [layer removeAllAnimations];
    // The model stands where the trip lands, so the animations can
    // simply be removed on completion (the default) and nothing
    // snaps back -- no fill mode, no removedOnCompletion to keep
    // alive past the trip.
    layer.position = positions.lastObject.CGPointValue;
    layer.transform = transforms.lastObject.CATransform3DValue;
    layer.opacity = opacities.lastObject.floatValue;
    NSDictionary<NSString *, NSArray *> *tracks = @{
        @"position": positions,
        @"transform": transforms,
        @"opacity": opacities,
    };
    for (NSString *keyPath in tracks) {
        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:keyPath];
        animation.values = tracks[keyPath];
        animation.keyTimes = keyTimes;
        animation.duration = LCGenieDuration;
        animation.calculationMode = kCAAnimationLinear;
        [layer addAnimation:animation forKey:[@"lcGenie." stringByAppendingString:keyPath]];
    }
    [CATransaction commit];
}

/// Hides the window as it goes into the dock, and sends it behind the
/// others, so the dock brings it back in front.
- (void)hideInDock {
    self.isMinimizing = NO;
    // In the dock nothing is flying: a capsule hold left
    // by a superseded trip back ends here, unseen, so
    // the next restore starts from a whole capsule.
    [self lc_releaseLightsAfterFlightAnimated:NO];
    // Leaving the hand is use, as at the zoom cover's goes-home
    // landing: the background cap reads this stamp.
    if (self.dataUUID.length > 0) {
        [HomeAppSwitcherGuestUse noteGuestUsedWithUUID:self.dataUUID];
    }
    // Into the dock is leaving the stage, full screen with no
    // cover up included: a host turned landscape for this
    // guest turns back, or the desktop stands landscape under
    // a portrait lock.
    [self lc_restoreHostOrientationIfForced:@"window hidden into the dock"];
    self.view.hidden = YES;
    // Into the dock is an ending: an open waiting on this window
    // (a grown card mid-handoff above all) is told standing NO
    // rather than left waiting on a restore nobody asked for.
    [self lc_reportOpenSettled:NO reason:@"window hidden into the dock"];
    // A window that leaves the stage drops its tap-outside scrim with it —
    // a hidden window must never carry one back in when it returns.
    [self setTapOutsideScrimVisible:NO];
    [self.view.superview sendSubviewToBack:self.view];
    // A tucked-away window comes back out while it's hidden, so it shows on
    // screen when the multitask dock brings it back.
    if (self.isStashed) {
        [self unstashAnimated:NO];
    }
    // Only a split half leaving changes the pair the
    // divider stands between; a floating window's
    // minimize re-asked the host to scan for a pair
    // that did not move.
    if (self.snapSlot != 0) {
        [self refreshSplitDivider];
    }
    [[MultitaskDockManager shared] updateStatusBarFix];
}

- (void)restoreFromDock {
    // Back on stage: a minimize left by a trip home (a
    // maximized window shrunk since, say) comes off before
    // the window shows.
    [self lc_clearGuestMinimizedForReopen];
    // Already pouring back out of its icon, the window still hidden
    // under the sheet: a second tap leaves that trip to land.
    if (self.lc_genieRestoring) return;
    // A window brought back before its picture reached the dock comes
    // straight back out.
    [self.dockFlyer removeFromSuperview];
    if (self.isMinimizing) {
        // Still flying into its icon as itself: that trip is
        // superseded whole -- generation moved on so its
        // landing cannot hide the window under this restore,
        // model values put back at the frame it left from --
        // and the way back below starts from there.
        self.isMinimizing = NO;
        self.lc_genieGeneration++;
        [self.view.layer removeAllAnimations];
        self.view.transform = CGAffineTransformIdentity;
        self.view.alpha = 1;
        if (!CGRectIsEmpty(self.lc_genieFlightRect)) {
            self.view.frame = self.lc_genieFlightRect;
        }
    }
    [self.view.layer removeAllAnimations];
    self.isWindowFrameTransitioning = NO;
    self.view.transform = CGAffineTransformIdentity;
    UIView *hostView = self.view.superview;
    // Reduce Motion fades in place whatever the icon
    // says, so its rect and the cross-page question --
    // a walk of the desktop's layout -- are not asked
    // at all on that road.
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    CGRect icon = (hostView && !reduceMotion)
        ? [self lc_minimizeTargetRectInHost:hostView] : CGRectNull;
    // The minimize's cross-page landing, asked afresh: brought
    // back while its icon is still on another page (the cards, a
    // search), the window pours back out of that same empty rect
    // a third down, the trip in reverse with the same wider fade
    // now at its start. Tapped on its own page the answer is
    // plainly no, and it comes out of the real icon as always.
    CGRect crossPageRect = (hostView && !reduceMotion)
        ? [self lc_crossPageGenieRectInHost:hostView] : CGRectNull;
    BOOL crossPage = !CGRectIsNull(crossPageRect);
    if (crossPage) icon = crossPageRect;
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction;
    if (CGRectIsNull(icon) || reduceMotion) {
        // With nowhere showing to come from, or with Reduce Motion on, it
        // fades in where it is. No flight, so no capsule
        // hold: a hold left by a superseded trip back is
        // released whole and the capsule fades in with the
        // window, the one alpha moving.
        [self lc_releaseLightsAfterFlightAnimated:NO];
        self.lc_geniePicture = nil;
        self.view.alpha = 0;
        if (!reduceMotion) {
            self.view.transform = CGAffineTransformMakeScale(0.85, 0.85);
        }
        self.view.hidden = NO;
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.25 delay:0 options:options | UIViewAnimationOptionCurveEaseOut animations:^{
            self.view.alpha = 1;
            self.view.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            // The plain restore's landing is its settled signal:
            // no zoom finish follows this path, ever. Interrupted,
            // this landing never happened: whatever superseded
            // the fade (a minimize, a close, a zoom open, another
            // restore) owns the report, and reading the glass
            // here would call a window standing on its model
            // values while its presentation is being taken away.
            if (!finished) return;
            [weakSelf lc_reportOpenStandingOrFailed:@"plain restore fade landed"];
        }];
        return;
    }
    // The quick bar off: back out of the icon the same way
    // it went in, on the genie's reverse trip. Where the
    // minimize kept its picture (`lc_geniePicture`, #97's
    // shape) and the window still stands in that picture's
    // shape, the picture flies and the live window stays
    // hidden whole until the landing breath swaps them:
    // unhiding the shell at the flight's start put its
    // whole rectangle, remote layer re-compositing, where
    // the neck had not reached yet -- the reopen flash.
    // No kept picture (quick-bar or fade minimize, a blank
    // capture, a shape changed while away) flies the live
    // window itself, alpha standing whole for the trip.
    // Either way the capsule does not ride the deforming
    // shape: held at alpha 0, it fades in whole at the
    // landing, resident glass unstretched. The quick bar
    // on keeps the live window growing out of the bar's
    // icon below.
    if (!self.isMaximized && !self.isStashed
            && !CGRectIsEmpty(self.view.frame)
            && ![MultitaskDockManager shared].isQuickBarEnabled) {
        CGRect windowRect = self.view.frame;
        self.lc_genieFlightRect = windowRect;
        UIView *picture = self.lc_geniePicture;
        if (picture) {
            CGSize kept = picture.bounds.size;
            CGFloat keptAspect = kept.height > 0
                ? kept.width / kept.height : 0;
            CGFloat shapeAspect = windowRect.size.height > 0
                ? windowRect.size.width / windowRect.size.height : 0;
            if (kept.width < 8 || kept.height < 8
                    || shapeAspect <= 0
                    || fabs(keptAspect - shapeAspect) / shapeAspect > 0.10) {
                picture = nil;
                self.lc_geniePicture = nil;
            }
        }
        self.lc_genieRestoring = YES;
        [self lc_holdLightsForFlight];
        __weak typeof(self) weakSelf = self;
        LCNavLogF(@"[LCNav] small genie restore crossPage=%@ snap=%ld picture=%@ source=%.0f,%.0f %.0fx%.0f fade=%.2f uuid=%@",
                  crossPage ? @"yes" : @"no", (long)self.snapSlot,
                  picture ? @"kept" : @"live",
                  icon.origin.x, icon.origin.y, icon.size.width, icon.size.height,
                  crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare, self.dataUUID);
        UIView *flyer = picture ?: self.view;
        if (picture) {
            // Hidden whole under the picture, alpha whole:
            // the landing unhide is the one reveal.
            self.view.alpha = 1;
            self.view.hidden = YES;
            picture.transform = CGAffineTransformIdentity;
            picture.alpha = 1;
            [hostView addSubview:picture];
            self.dockFlyer = picture;
        } else {
            self.view.alpha = 1;
            self.view.hidden = NO;
        }
        [self lc_animateGeniePicture:flyer
                          windowRect:windowRect
                            iconRect:icon
                             reverse:YES
                           fadeShare:crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare
                          completion:^{
            // Only the current trip's completion runs (the
            // generation guard in lc_animateGeniePicture:), so a
            // trip that superseded this one is never undone here.
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                [picture removeFromSuperview];
                return;
            }
            strongSelf.lc_genieRestoring = NO;
            if (picture) {
                // The picture leaves and the live window
                // stands in the same breath, below.
                [picture removeFromSuperview];
                if (strongSelf.dockFlyer == picture) {
                    strongSelf.dockFlyer = nil;
                }
                if (strongSelf.lc_geniePicture == picture) {
                    strongSelf.lc_geniePicture = nil;
                }
            }
            // Gone from the stage meanwhile (the app exited under the
            // animation): nothing to show, and an open waiting on
            // this trip is told so instead of waiting forever.
            if (!strongSelf.view.superview) {
                [strongSelf lc_releaseLightsAfterFlightAnimated:NO];
                [strongSelf lc_reportOpenSettled:NO
                                          reason:@"genie restore landed with no stage"];
                return;
            }
            // The model values the trip landed on, put back
            // whole: identity transform at the standing frame,
            // so no later layout reads the flight's leavings.
            strongSelf.view.transform = CGAffineTransformIdentity;
            strongSelf.view.alpha = 1;
            strongSelf.view.frame = windowRect;
            strongSelf.view.hidden = NO;
            // Landed whole: the capsule fades in over the
            // settled window, the one alpha moving.
            [strongSelf lc_releaseLightsAfterFlightAnimated:YES];
            [strongSelf lc_reportOpenStandingOrFailed:@"genie restore landed"];
            [strongSelf refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
        return;
    }
    if (crossPage) {
        // A maximized or stashed window has no genie trip:
        // the live window still grows from that same empty rect
        // rather than from a slot on this page that is not its.
        LCNavLogF(@"[LCNav] small restore crossPage=yes no picture, growing from %.0f,%.0f uuid=%@",
                  icon.origin.x, icon.origin.y, self.dataUUID);
    }
    self.lc_geniePicture = nil;
    [self lc_growLiveWindowFromRect:icon];
}

/// Out of an icon — the quick bar's, or the Home Screen's with the bar
/// off — the way the window went in: it leaves the icon small and grows
/// as it gets back to where it was. Its size stays as it is, so the app
/// isn't resized on the way; only the transform moves, never bounds, so
/// the guest scene is never re-laid out for an animation.
- (void)lc_growLiveWindowFromRect:(CGRect)icon {
    CGPoint center = self.view.center;
    self.view.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    CGFloat scale = [self scaleIntoRect:icon];
    self.view.transform = CGAffineTransformMakeScale(scale, scale);
    self.view.alpha = 0;
    // A small window flying back: the capsule stands
    // clear of the scaling window at alpha 0 and fades
    // in at the landing, as on the genie trip. Full
    // screen and stashed grows keep theirs whole.
    if (!self.isMaximized && !self.isStashed) {
        [self lc_holdLightsForFlight];
    }
    self.view.hidden = NO;
    // One keyframe animation owns the whole trip --
    // centre and transform over its full length, alpha
    // over its first share -- where three parallel
    // animations used to write the same view on three
    // clocks and the shortest of them reported the
    // landing a third of the way in. The completion
    // below is the landing itself.
    __weak typeof(self) weakSelf = self;
    [UIView animateKeyframesWithDuration:LCDockAnimationDuration delay:0
                                 options:UIViewKeyframeAnimationOptionAllowUserInteraction
                                        | UIViewKeyframeAnimationOptionBeginFromCurrentState
                              animations:^{
        [UIView addKeyframeWithRelativeStartTime:0 relativeDuration:1 animations:^{
            self.view.center = center;
            self.view.transform = CGAffineTransformIdentity;
        }];
        [UIView addKeyframeWithRelativeStartTime:0 relativeDuration:LCDockFadeShare animations:^{
            self.view.alpha = 1;
        }];
    } completion:^(BOOL finished) {
        // Grown out of its icon: the landing a plain open
        // settles by, reported like the fade above -- and
        // only where it landed, for the same reason. Cut
        // short, whatever superseded the trip owns the
        // capsule hold and the report alike.
        if (!finished) return;
        [weakSelf lc_releaseLightsAfterFlightAnimated:YES];
        [weakSelf lc_reportOpenStandingOrFailed:@"plain restore grow landed"];
    }];
}

/// This window's icon on the Home Screen, in the host's coordinates, or
/// null when there is none to aim at. The rect is the one last handed
/// over by a tap (launch, or any later icon tap on a small window —
/// MultitaskDockManager notes it afresh), checked whole the way the
/// zoom's is, but with no middle-of-the-screen stand-in: a flyer
/// shrinking into a square in the middle of nowhere reads as a bug,
/// where fading in place reads as a minimize. What it cannot know is
/// a desktop changed since that tap — another page, a moved icon, a
/// rotation the size check below does not catch — so it can aim at
/// where the icon was; a live lookup would have to come from the Home
/// Screen model, which this file cannot see.
- (CGRect)lc_desktopIconRectInHost:(UIView *)hostView {
    UIWindow *window = hostView.window ?: self.view.window;
    if (!hostView || !window) return CGRectNull;
    CGRect bounds = window.bounds;
    CGRect icon = self.zoomIconRect;
    BOOL valid = !CGRectIsNull(icon) && !CGRectIsEmpty(icon)
        && isfinite(icon.origin.x) && isfinite(icon.origin.y)
        && isfinite(icon.size.width) && isfinite(icon.size.height)
        && icon.size.width >= 8 && icon.size.height >= 8
        && icon.size.width <= 200 && icon.size.height <= 200
        && icon.size.width < bounds.size.width * 0.9
        && icon.size.height < bounds.size.height * 0.9
        && icon.size.width / icon.size.height > 0.5
        && icon.size.width / icon.size.height < 2.0
        && CGRectIntersectsRect(icon, bounds);
    if (!valid) return CGRectNull;
    icon.origin.x = MIN(MAX(icon.origin.x, 0), MAX(0, bounds.size.width - icon.size.width));
    icon.origin.y = MIN(MAX(icon.origin.y, 0), MAX(0, bounds.size.height - icon.size.height));
    return [hostView convertRect:icon fromView:window];
}

/// Where this window minimizes to and comes back from: its icon in the
/// quick bar while the bar is on (null while the bar is not showing,
/// exactly as before), its Home Screen icon while the bar is off.
- (CGRect)lc_minimizeTargetRectInHost:(UIView *)hostView {
    if (!hostView) return CGRectNull;
    if ([MultitaskDockManager shared].isQuickBarEnabled) {
        return [MultitaskDockManager.shared iconFrameForAppUUID:self.dataUUID in:hostView];
    }
    return [self lc_desktopIconRectInHost:hostView];
}

/// Where a floating small window's genie lands when its icon
/// plainly stands on another page, in the host's coordinates, or
/// null whenever that is not sworn to. The question is the
/// full-screen close's own, read through LCCrossPageBridge
/// (`HomeCrossPageClose.isCrossPage` over the desktop's layout
/// and page showing): the dock and its recents count as showing,
/// a folder's icon, an id no page holds and Reduce Motion all
/// answer no, so only a plain other page takes the landing away
/// from the remembered icon rect -- which, unasked, was the same
/// coordinates on the page showing, an empty slot or somebody
/// else's icon. The app is named the way the zoom names it, the
/// desktop item id noted at tap time for this window's bundle
/// (`sourceIDForBundleId:`), so a window no tap ever noted (a
/// link, a URL) simply keeps what it had. Floating only, and
/// the quick bar off only: full screen has the system's close
/// and its own cross-page shrink, a split half is not touched
/// here at all, and the bar on keeps its flyer into the bar.
/// The rect itself is iOS's measured landing with the icon
/// nowhere on the glass -- centred, 30 percent of the way down
/// -- 28 points square, since nothing stands there to become.
- (CGRect)lc_crossPageGenieRectInHost:(UIView *)hostView {
    if (!hostView || self.isMaximized || self.snapSlot != 0
        || [MultitaskDockManager shared].isQuickBarEnabled) return CGRectNull;
    UIWindow *window = hostView.window ?: self.view.window;
    if (!window || CGRectIsEmpty(window.bounds)) return CGRectNull;
    NSString *sourceID = [[LCZoomCoverState shared] sourceIDForBundleId:self.appSceneVC.bundleId];
    if (![LCCrossPageBridge isCrossPage:sourceID]) return CGRectNull;
    CGRect bounds = window.bounds;
    CGFloat side = LCGenieCrossPageSide;
    CGRect target = CGRectMake(CGRectGetMinX(bounds) + bounds.size.width * 0.50 - side / 2,
                               CGRectGetMinY(bounds) + bounds.size.height * 0.30 - side / 2,
                               side, side);
    return [hostView convertRect:target fromView:window];
}

/// How much to shrink the window for it to fit in `rect`.
- (CGFloat)scaleIntoRect:(CGRect)rect {
    CGSize size = self.view.bounds.size;
    return MIN(rect.size.width, rect.size.height) / MAX(MAX(size.width, size.height), 1);
}

- (void)minimizeWindowPiP {
    if (self.zoomSnapshotVC) {
        // Picture in picture keeps the guest running in the foreground; the
        // zoom picture, genie picture and drivers do not go with it.
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf minimizeWindowPiP];
        }];
        return;
    }
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    // Picture in picture is staying, never minimizing: no
    // minimized word may stand over it, whatever form the
    // window had. The cover dismissal above already cleared
    // it; this is the same door for a coverless window.
    [self lc_clearGuestMinimizedForStaying];
    [self lc_releaseLightsAfterFlightAnimated:NO];
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    [self refreshSplitDivider];
    // Gone now, not faded: willStart moves the content to
    // PiP this same turn, so a fade only faded the empty
    // shell. Alpha 0 under the hide for the return fade.
    self.view.alpha = 0;
    self.view.hidden = YES;
    [self setTapOutsideScrimVisible:NO];
    // Away into picture in picture: an open waiting on this
    // window ends here (its return reports afresh through
    // unminimize and the zoom sync behind it).
    [self lc_reportOpenSettled:NO reason:@"window minimized into PiP"];
}

- (void)unminimizeWindowPiP {
    if (!self.view.layer.masksToBounds) {
        self.view.layer.masksToBounds = YES;
    }
    [self lc_releaseLightsAfterFlightAnimated:NO];
    [self prepareToReturnToStage];
    // Content already handed back (PiPManager), so this
    // fade shows the picture; start at 0 either way.
    BOOL wasHidden = self.view.hidden;
    if (wasHidden) {
        self.view.alpha = 0;
        self.view.hidden = NO;
    }
    // Already standing whole -- a second return door
    // behind the restore tap's: no fade to run, and the
    // landing below (divider, zoom sync, the settled
    // report) is owed now, not a fade later. A fade that
    // does run starts from where the glass stands, so a
    // re-ask mid-fade cannot snap it whole first.
    if (!wasHidden && self.view.alpha == 1) {
        [self refreshSplitDivider];
        [self lc_syncZoomPresentationForFullScreen];
        if (!self.isMaximized || self.view.hidden) {
            [self lc_reportOpenStandingOrFailed:@"PiP unminimize landed"];
        }
        return;
    }
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.view.alpha = 1;
    } completion:^(BOOL finished) {
        if (!finished) return;
        [self refreshSplitDivider];
        // Back full screen from picture in picture: the edge swipes return
        // with it. A small or split window syncs to nothing.
        [self lc_syncZoomPresentationForFullScreen];
        // Full screen, the sync above either presents (its finish
        // reports) or already stands a cover (its finish did, or
        // the from-rect door reports it). Not full screen, no
        // zoom path exists to report at all, so the unminimize
        // landing itself is the settled signal. Hidden again
        // meanwhile (minimized back under the animation), the
        // glass read says so honestly.
        if (!self.isMaximized || self.view.hidden) {
            [self lc_reportOpenStandingOrFailed:@"PiP unminimize landed"];
        }
    }];
}

/// The launch-form setting, re-read at every reopen of a
/// background window: the form was decided once at window
/// creation (`LCLaunchMultitaskMaximized` in init), so a guest
/// opened maximized stayed maximized on every later open even
/// after the user changed the setting to small windows -- the
/// remembered form outranked the user's newest word forever.
/// The setting wins now, both ways: a hidden window is put in
/// the setting's form, synchronously and unseen, before
/// whichever door asked (icon, card, dock, banner) decides how
/// it comes forward, so the cover, the card growth and the
/// minimized signal all read the form it will actually stand in.
/// Exceptions stand whole: a split member keeps its half, a
/// PiP window keeps its picture, a window under its zoom
/// presentation or frame transition is mid-flight, and a
/// window already visible on stage is the user's to look at,
/// not ours to reshape under them -- only a background
/// (hidden) window is re-formed. The scene is told its new
/// size in the same breath. A hidden maximized window put
/// back to small clears its minimized word at the setter and
/// resumes playing unseen, as a small window should; a small
/// window put to maximized is sent nothing until it later
/// leaves while maximized.
- (void)lc_applyLaunchFormSettingForReopenFrom:(NSString *)source {
    BOOL settingMaximized = [NSUserDefaults.lcUserDefaults
        boolForKey:@"LCLaunchMultitaskMaximized"];
    BOOL rememberedMaximized = self.isMaximized;
    NSString *skip = nil;
    if (self.snapSlot != 0) {
        skip = @"split";
    } else if ([PiPManager sharedIfCreated]
            && [[PiPManager sharedIfCreated] isPiPWithDecoratedVC:self]) {
        skip = @"pip";
    } else if (self.zoomSnapshotVC || self.zoomPresenting
            || self.isWindowFrameTransitioning) {
        skip = @"zooming";
    } else if (!self.view.hidden && self.view.alpha >= 0.1) {
        skip = @"visible";
    }
    if (skip || settingMaximized == rememberedMaximized) {
        LCNavLogF(@"[LCNav] reopen form decision source=%@ setting=%@ remembered=%@ final=%@ skip=%@ uuid=%@",
                  source ?: @"unknown",
                  settingMaximized ? @"maximized" : @"small",
                  rememberedMaximized ? @"maximized" : @"small",
                  rememberedMaximized ? @"maximized" : @"small",
                  skip ?: @"none", self.dataUUID);
        return;
    }
    // Unseen, so no animation: the frame, the chrome and the
    // scene settings land whole in this breath, the same
    // values maximizeWindow's animation would land on. A
    // picture kept in the old form does not fly in the new.
    self.lc_geniePicture = nil;
    self.splitLinkagePartnerUUID = nil;
    // Re-formed unseen for a reopen, which opens expanded.
    [self setLightsExpanded:YES animated:NO];
    if (settingMaximized) {
        if (self.isStashed) {
            [self unstashAnimated:NO];
        }
        self.frameBeforeSnap = self.view.frame;
        // Before the flag flips: a maximized window keeps
        // where it last floated, and this is that place.
        [self updateOriginalFrame];
        self.isMaximized = YES;
        CGRect hostBounds = self.view.superview.bounds;
        if (!CGRectIsEmpty(hostBounds)
            && !CGRectEqualToRect(self.view.frame, hostBounds)) {
            self.view.frame = hostBounds;
        }
        if (self.view.layer.borderWidth != 0) {
            self.view.layer.borderWidth = 0;
        }
        if (self.resizeHandle.alpha != 0) self.resizeHandle.alpha = 0;
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf updateMaximizedFrameWithSettings:settings];
        }];
    } else {
        self.isMaximized = NO;
        CGRect floatingFrame = [self lc_floatingFrameFromOriginalFrame];
        if (!CGRectEqualToRect(self.view.frame, floatingFrame)) {
            self.view.frame = floatingFrame;
        }
        if (self.view.layer.borderWidth != 1) {
            self.view.layer.borderWidth = 1;
        }
        if (self.resizeHandle.alpha != 1) self.resizeHandle.alpha = 1;
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
        CGRect clampedFrame = [self lc_clampedFloatingFrame:self.view.frame];
        if (!CGRectEqualToRect(self.view.frame, clampedFrame)) {
            self.view.frame = clampedFrame;
        }
        [self updateOriginalFrame];
    }
    CGFloat cornerRadius = settingMaximized
        ? LCMaximizedCornerRadius() : LCWindowCornerRadius;
    if (self.view.layer.cornerRadius != cornerRadius) {
        self.view.layer.cornerRadius = cornerRadius;
    }
    // Hidden and unseen: synchronous, never a 0.3s
    // animation clock nobody sees on the reopen path.
    [self updateVerticalConstraintsAnimated:NO];
    [self updateWindowCornerMask];
    [self.view layoutIfNeeded];
    [self layoutTrafficLightsAnimated:NO];
    [self updateLightsVisibility];
    [self refreshSplitDivider];
    LCNavLogF(@"[LCNav] reopen form decision source=%@ setting=%@ remembered=%@ final=%@ skip=none uuid=%@",
              source ?: @"unknown",
              settingMaximized ? @"maximized" : @"small",
              rememberedMaximized ? @"maximized" : @"small",
              settingMaximized ? @"maximized" : @"small",
              self.dataUUID);
}

// The green button and the menu's 全屏: full screen from a small
// or split window, and back to exactly that state from full
// screen (a split window returns to its half, a small one to its
// frame). The menu's 小窗 always lands on the small window
// (`restoreSmallWindow`, the same mechanism).
//
// e304590's shape, the one that stood smooth on device: one
// 0.3s ease-in-out frame animation either way, the state
// decided inside that one block -- expanded growing, as an
// opening stands and with no timer to shrink it; the small
// dots shrinking, until a tap on the dots expands it or a
// touch elsewhere shrinks an expanded capsule -- the frame,
// constraints, border, handle, corners, the guest's one
// settings push and the capsule all writing together there.
// Nothing is pre-decided before the travel, no second clock
// re-writes the frame or the capsule, and the completion
// only writes the landed frame back, stands the capsule's
// visibility, the divider and the status bar, and puts the
// zoom cover up when growing -- so the first edge swipe
// after maximizing is already the zoom return, never a
// touch spent arming a cover. Shrinking dismisses the cover
// first and animates the live window on the stage. A travel
// reversed or superseded mid-flight lands nothing: its
// completion reads finished NO and the successor (or the
// close/minimize that took the window) owns the landing.
- (void)maximizeWindow {
    // No foreground hold either way: the guest is never told it
    // left, and whatever diff the resize or cover swap earns is
    // the system's own, as official LiveContainer leaves it.
    // Shrinking clears any minimized word at the isMaximized
    // setter, so a paused maximized guest resumes as a small
    // window; growing sends nothing, and only a later maximized
    // leave commits the pause.
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    [self.view layoutIfNeeded];
    if (self.isMaximized && self.zoomSnapshotVC) {
        // The green dot out of full screen (and a promoted partner put back in
        // its half, which comes through here): presentation down first, app
        // still running, then the frame animation below from a clean stage.
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf maximizeWindow];
        }];
        return;
    }
    if (self.isMaximized) {
        // Leaving full screen by hand ends any promotion: the
        // window it was promoted for no longer restores it.
        // (Restoring a promoted partner clears the marker
        // before calling this, so that path is unaffected.)
        self.splitLinkagePartnerUUID = nil;
        CGRect newFrame = self.snapSlot != 0
            ? [self snapFrameForSlot:self.snapSlot]
            : [self lc_floatingFrameFromOriginalFrame];
        [self refreshSplitDivider];
        __weak typeof(self) weakSelf = self;
        self.isWindowFrameTransitioning = YES;
        // The guest told its new size inside the animation, not 50ms
        // into it: skipping the debounce once runs the frame sync
        // from layoutIfNeeded inside the animation block, so the
        // guest's frame animates with the window's.
        self.appSceneVC.shouldSkipDebounceOnce = YES;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.isMaximized = NO;
            [self setLightsExpanded:NO animated:NO];
            self.view.frame = newFrame;
            self.view.layer.borderWidth = 1;
            self.view.layer.cornerRadius = LCWindowCornerRadius;
            self.resizeHandle.alpha = self.snapSlot != 0 ? 0 : 1;
            [self updateWindowCornerMask];
            [self updateVerticalConstraints];
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            if (!finished) return;
            self.isWindowFrameTransitioning = NO;
            if (self.isMaximized) {
                CGRect hostBounds = self.view.superview.bounds;
                if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
            } else if (self.snapSlot == 0) {
                self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
                [self updateOriginalFrame];
            }
            [self updateLightsVisibility];
            [self refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
    } else {
        if (self.isStashed) {
            [self unstashAnimated:NO];
        }
        if (self.snapSlot == 0) {
            // Where the small window returns to from full screen.
            self.frameBeforeSnap = self.view.frame;
            [self updateOriginalFrame];
        }
        CGRect hostBounds = self.view.superview ? self.view.superview.bounds : CGRectZero;
        CGRect newFrame = CGRectIsEmpty(hostBounds) ? self.view.window.frame : hostBounds;
        [self refreshSplitDivider];
        self.isWindowFrameTransitioning = YES;
        // As shrinking above: the resize sync inside the animation,
        // never a debounced jump 50ms into it.
        self.appSceneVC.shouldSkipDebounceOnce = YES;
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.isMaximized = YES;
            [self setLightsExpanded:YES animated:NO];
            self.view.frame = newFrame;
            self.view.layer.borderWidth = 0;
            self.view.layer.cornerRadius = 0;
            self.resizeHandle.alpha = 0;
            [self updateWindowCornerMask];
            [self updateVerticalConstraints];
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];
            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            if (!finished) return;
            self.isWindowFrameTransitioning = NO;
            if (self.isMaximized) {
                CGRect hostBounds = self.view.superview.bounds;
                if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
            } else if (self.snapSlot == 0) {
                self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
                [self updateOriginalFrame];
            }
            [self updateLightsVisibility];
            [self refreshSplitDivider];
            // Full screen however it was reached: the presentation
            // and its edge swipes go up under the settled window,
            // unanimated, in this landing -- the first edge swipe
            // is the return itself.
            [self lc_syncZoomPresentationForFullScreen];
            // One status-bar update for the landing: a cover on
            // its way up reports presented into the finish, which
            // updates it there; only a landing no cover follows
            // (refused, no source icon) updates it here.
            if (!self.zoomPresenting) {
                [[MultitaskDockManager shared] updateStatusBarFix];
            }
        }];
    }
}


@end
