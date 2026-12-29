#import "DecoratedAppSceneViewController+Internal.h"

@implementation DecoratedAppSceneViewController (Genie)

#pragma mark - Close / minimize / maximize

- (void)closeWindow {
    // Ncontainer 2.0's red dot: the window fades out shrinking a
    // touch, full screen and small alike. A picture of it, in the
    // window on top of everything, does the fading while the real
    // close below runs exactly as it always did and at once -- no
    // termination delayed behind an animation, no zoom teardown
    // raced, and the desktop is simply revealed as the picture
    // goes. Reduce Motion, or nothing to picture, closes plain.
    if (!_isAppTerminationRequested && !self.view.hidden
        && !UIAccessibilityIsReduceMotionEnabled() && self.view.window) {
        UIView *picture = [self pictureOfWindow];
        if (picture) {
            UIWindow *window = self.view.window;
            picture.frame = [self.view.superview convertRect:self.view.frame toView:window];
            [window addSubview:picture];
            [UIView animateWithDuration:0.28 delay:0
                                options:UIViewAnimationOptionCurveEaseIn
                             animations:^{
                picture.alpha = 0;
                picture.transform = CGAffineTransformMakeScale(0.94, 0.94);
            } completion:^(BOOL finished) {
                [picture removeFromSuperview];
            }];
        }
    }
    // The app is leaving: take its zoom presentation down at once, never
    // animating a picture of something that is about to stop existing —
    // and only then terminate. Terminating in the same breath raced the
    // presentation's asynchronous cleanup: the window was still out of
    // its window with the scene's delegate cleared, so a guest that died
    // quickly reported its exit to nobody, stayed in the dock's list,
    // and every later tap brought the corpse back instead of launching.
    // The unanimated completion is guaranteed (onDismiss, or its
    // fallback), with the window back on stage and the delegate restored.
    if (self.zoomSnapshotVC) {
        __weak typeof(self) weakSelf = self;
        [self lc_closeFullScreenWithZoomAnimated:NO completion:^{
            [weakSelf lc_finishCloseWindow];
        }];
        return;
    }
    [self lc_finishCloseWindow];
}

- (void)lc_finishCloseWindow {
    // Once: a second close landing while the first termination is in
    // flight must not promote partners or terminate twice.
    if (_isAppTerminationRequested) return;
    // Closing ends any open still waiting on this window: told
    // here, where the close is decided, not left for a deadline
    // in the switcher to guess at.
    [self lc_reportOpenSettled:NO reason:@"window closing"];
    if (self.stashTab) {
        [self.stashTab removeFromSuperview];
        self.stashTab = nil;
    }
    self.isStashed = NO;
    [self cancelLightsAutoDismiss];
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
    _isAppTerminationRequested = true;
    // Dead from here (lc_isDead), whatever the exit report's
    // timing: the green dot before its desktop name goes with
    // the close itself, not whenever the process is heard from.
    [[MultitaskDockManager shared] refreshWindowVisibility];
    if ([_appSceneVC isAppRunning]) {
        // A stand-down-suspended guest's threads are frozen:
        // SIGTERM would stand pending behind them until the
        // SIGKILL three seconds later, a corpse in the dock
        // meanwhile. Wake it with the clear first -- the same
        // word a reopen sends -- so terminate's SIGTERM is
        // answered at once; the SIGKILL behind it still stands
        // for a guest that does not go.
        if ([self lc_guestBackgroundSuspended]) {
            [self lc_signalGuestBackgroundHeld:NO];
        }
        [_appSceneVC terminate];
    } else {
        [self appSceneVCAppDidExit:self.appSceneVC];
    }
}

- (void)minimizeWindow {
    // The capsule stays as it was left -- expanded stays expanded
    // through the dock and back out; only its first-open timer
    // stops, so nothing shrinks it unseen. A touch anywhere else
    // still shrinks it, exactly as before.
    [self cancelLightsAutoDismiss];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.view.hidden || self.isMinimizing) return;
    // Still pouring out of its icon on a first open (the window
    // at alpha 0 under the picture): that trip ends here, whole,
    // or its superseded completion would never clear the flag and
    // no restore would ever bring this window back.
    if (self.lc_genieRestoring) {
        self.lc_genieRestoring = NO;
        [self.dockFlyer removeFromSuperview];
        self.dockFlyer = nil;
        self.view.alpha = 1;
    }
    // A full-screen window has an icon to go back to: it goes home the way the
    // edge swipe does, the system shrinking its picture into that icon.
    if (self.isMaximized && self.zoomSnapshotVC) {
        self.isOpeningIntoSplitSlot = NO;
        [self lc_closeFullScreenWithZoomAnimated:YES completion:nil];
        return;
    }
    self.isOpeningIntoSplitSlot = NO;
    // The window's one cached picture, taken while it still shows: a
    // full-screen window's cover captures its own on the way down
    // (the branch above), but a small or split window, or a full
    // screen with no cover up, used to hide with whatever picture an
    // earlier zoom left, or none — and hidden, the guest cannot be
    // pictured again. The app switcher's card is what reads it.
    [self lc_captureZoomSnapshot];
    // Minimizing one half: the other takes the whole screen until this
    // window comes back to its half.
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    // nc's minimize: a picture of the window goes into the dock in its
    // place, and the window itself hides at once, untouched — nothing that
    // moves or resizes the window meanwhile can throw the animation off, and
    // the app isn't scaled on the way.
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    self.view.alpha = 1;
    UIView *hostView = self.view.superview;
    CGRect icon = hostView ? [self lc_minimizeTargetRectInHost:hostView] : CGRectNull;
    // A floating small window whose icon plainly stands on
    // another page: the remembered rect is an empty slot (or
    // somebody else's icon) on the page showing, so the genie
    // is sucked to the middle of the glass, a third down, and
    // fades there instead -- iOS's own landing with the icon
    // nowhere on the glass, in this window's own motion. Null
    // for everything else (full screen, a split half, the quick
    // bar on, the dock, a folder, this page, nobody able to
    // swear), and those keep the target above whole.
    CGRect crossPageRect = hostView ? [self lc_crossPageGenieRectInHost:hostView] : CGRectNull;
    BOOL crossPage = !CGRectIsNull(crossPageRect);
    if (crossPage) icon = crossPageRect;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    // The quick bar off and a small or split window with its icon
    // showing: the macOS genie into that icon, below. The bar on
    // keeps nc's flyer into the bar exactly as it was, full screen
    // keeps the system's zoom (or, with no cover up, the flyer it
    // always had), and Reduce Motion and a missing icon keep the
    // fade in place.
    CGRect windowRect = self.view.frame;
    BOOL genie = hostView && !self.isMaximized && !reduceMotion
        && !CGRectIsNull(icon)
        && ![MultitaskDockManager shared].isQuickBarEnabled;
    // One snapshot picture either way -- the flyer's own. The genie
    // deforms that one quad (lc_animateGeniePicture:); it takes no
    // second capture, and nothing synchronous stands between the
    // tap and the first frame but the snapshot the flyer always took.
    UIView *flyer = hostView ? [self pictureOfWindow] : nil;
    genie = genie && flyer != nil;
    if (genie) {
        // Kept for the way back out: hidden, the guest scene cannot
        // be pictured again (lc_geniePicture).
        self.lc_geniePicture = flyer;
    }
    if (flyer) {
        // Over the other windows, under the dock it goes into.
        [hostView addSubview:flyer];
    }
    // Full screen with no cover up (the zoom never landed, or was
    // refused): the yellow dot still goes home, so it still gets the
    // background hold the cover path takes in cleanup — this branch
    // used to hide the window and leave the guest foreground active,
    // video playing on at the Home Screen. After the picture, so the
    // flyer is of the screen as it was; a small or split window into
    // the dock keeps playing exactly as it always has, and a reopen
    // clears the hold (restoreFromDock, the open path).
    if (self.isMaximized) {
        LCSceneHoldBackground(self.appSceneVC.presenter.scene);
    }
    [self hideInDock];
    if (!flyer) return;
    self.dockFlyer = flyer;

    void (^landed)(BOOL) = ^(BOOL finished) {
        [flyer removeFromSuperview];
    };
    // Not the system's .zoom, on any of these paths: that transition
    // maps a whole full-screen cover onto the source icon, so a small
    // window pictured inside one would land as a sliver at a
    // proportional offset inside the icon, never as the icon, and
    // putting the one guest cover up would also take the full-screen
    // state machine (siblings, edge strips, the scene background
    // hold a small window must not get) with it.
    if (genie) {
        // Into the Home Screen icon as a Mac window goes into the
        // Dock. The window is already hidden and untouched, exactly
        // as under the flyer: no hold, no resize, a video in a small
        // window plays on behind the picture as it always has.
        LCNavLogF(@"[LCNav] small genie minimize crossPage=%@ snap=%ld target=%.0f,%.0f %.0fx%.0f fade=%.2f uuid=%@",
                  crossPage ? @"yes" : @"no", (long)self.snapSlot,
                  icon.origin.x, icon.origin.y, icon.size.width, icon.size.height,
                  crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare, self.dataUUID);
        [self lc_animateGeniePicture:flyer
                          windowRect:windowRect
                            iconRect:icon
                             reverse:NO
                           fadeShare:crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare
                          completion:^{
            // Off the stage only: the picture stays in
            // lc_geniePicture for the way back out. A restore that
            // landed mid-flight superseded this trip, and the
            // generation guard in lc_animateGeniePicture: keeps
            // this completion from running at all then.
            [flyer removeFromSuperview];
        }];
        return;
    }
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

/// A picture of the window where it is, with its corners and shadow, to go
/// into the dock in its place. Nil when there's nothing to picture.
- (UIView *)pictureOfWindow {
    if (CGRectIsEmpty(self.view.bounds)) return nil;
    UIView *picture = [self.view snapshotViewAfterScreenUpdates:NO];
    if (!picture) return nil;
    UIView *flyer = [[UIView alloc] initWithFrame:self.view.frame];
    flyer.userInteractionEnabled = NO;
    picture.frame = flyer.bounds;
    // The window's own corners, on the picture itself: a snapshot of
    // a remote guest scene comes back square whatever the window
    // masked, and the red dot's fade -- shrinking in plain sight --
    // showed every square corner of it. Radius, continuous curve and
    // which corners (a split half rounds only its inner two) read
    // off the window as it stands. Full screen the window's radius
    // is 0 and its visible corners are the screen's, so the screen's
    // radius is what the picture shrinks with, as iOS's own does.
    // Clipped here, never on the flyer, whose shadow clipping would
    // take whole.
    CALayer *windowLayer = self.view.layer;
    CGFloat cornerRadius = windowLayer.cornerRadius;
    if (cornerRadius <= 0 && self.isMaximized) cornerRadius = LCDisplayCornerRadius();
    picture.layer.cornerRadius = cornerRadius;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    picture.layer.maskedCorners = windowLayer.maskedCorners;
    picture.clipsToBounds = YES;
    [flyer addSubview:picture];
    // The picture stops at the window's edges, so its shadow goes around it.
    flyer.layer.shadowColor = windowLayer.shadowColor;
    flyer.layer.shadowOpacity = windowLayer.shadowOpacity;
    flyer.layer.shadowRadius = windowLayer.shadowRadius;
    flyer.layer.shadowOffset = windowLayer.shadowOffset;
    flyer.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:flyer.bounds cornerRadius:cornerRadius].CGPath;
    return flyer;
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
    NSMutableArray<NSNumber *> *keyTimes = [NSMutableArray arrayWithCapacity:samples];

    for (NSInteger sample = 0; sample < samples; sample++) {
        CGFloat played = (CGFloat)sample / (samples - 1);
        // Where the picture stands between window (0) and icon (1),
        // whichever way it is travelling.
        CGFloat t = reverse ? 1 - played : played;
        [keyTimes addObject:@(played)];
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
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
}

- (void)restoreFromDock {
    // Back on stage is back in the foreground: a background hold
    // left by a trip home (a maximized window shrunk since, say)
    // comes off before the window shows.
    [self lc_clearSceneHoldForReopen];
    // Already pouring back out of its icon, the window still hidden
    // under the sheet: a second tap leaves that trip to land.
    if (self.lc_genieRestoring) return;
    // A window brought back before its picture reached the dock comes
    // straight back out.
    [self.dockFlyer removeFromSuperview];
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    UIView *hostView = self.view.superview;
    CGRect icon = hostView ? [self lc_minimizeTargetRectInHost:hostView] : CGRectNull;
    // The minimize's cross-page landing, asked afresh: brought
    // back while its icon is still on another page (the cards, a
    // search), the window pours back out of that same empty rect
    // a third down, the trip in reverse with the same wider fade
    // now at its start. Tapped on its own page the answer is
    // plainly no, and it comes out of the real icon as always.
    CGRect crossPageRect = hostView ? [self lc_crossPageGenieRectInHost:hostView] : CGRectNull;
    BOOL crossPage = !CGRectIsNull(crossPageRect);
    if (crossPage) icon = crossPageRect;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction;
    if (CGRectIsNull(icon) || reduceMotion) {
        // With nowhere showing to come from, or with Reduce Motion on, it
        // fades in where it is.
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
    // The quick bar off, and the picture this window went in as still
    // kept: back out of the icon the same way, the trip in reverse,
    // and the live window shown only where the picture lands
    // — shown under it any earlier, its whole rectangle would stand
    // where the neck has not reached yet. No picture (minimized
    // into the bar before it was turned off, out of picture in
    // picture, a first launch, whose guest has no frame to picture
    // yet) keeps the live window growing out of the icon below,
    // which needs no picture at all.
    if (!self.isMaximized && self.lc_geniePicture
        && ![MultitaskDockManager shared].isQuickBarEnabled) {
        UIView *picture = self.lc_geniePicture;
        [hostView addSubview:picture];
        self.dockFlyer = picture;
        self.lc_genieRestoring = YES;
        __weak typeof(self) weakSelf = self;
        LCNavLogF(@"[LCNav] small genie restore crossPage=%@ snap=%ld source=%.0f,%.0f %.0fx%.0f fade=%.2f uuid=%@",
                  crossPage ? @"yes" : @"no", (long)self.snapSlot,
                  icon.origin.x, icon.origin.y, icon.size.width, icon.size.height,
                  crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare, self.dataUUID);
        [self lc_animateGeniePicture:picture
                          windowRect:self.view.frame
                            iconRect:icon
                             reverse:YES
                           fadeShare:crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare
                          completion:^{
            // Only the current trip's completion runs (the
            // generation guard in lc_animateGeniePicture:), so a
            // trip that superseded this one is never undone here.
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [picture removeFromSuperview];
            if (!strongSelf) return;
            strongSelf.lc_genieRestoring = NO;
            strongSelf.lc_geniePicture = nil;
            // Gone from the stage meanwhile (the app exited under the
            // animation): nothing to show, and an open waiting on
            // this trip is told so instead of waiting forever.
            if (!strongSelf.view.superview) {
                [strongSelf lc_reportOpenSettled:NO
                                          reason:@"genie restore landed with no stage"];
                return;
            }
            strongSelf.view.alpha = 1;
            strongSelf.view.hidden = NO;
            [strongSelf lc_reportOpenStandingOrFailed:@"genie restore landed"];
            // The divider refresh prepareToReturnToStage scheduled
            // ran while the window was still hidden under the picture,
            // and the status bar was read the same way: both again,
            // now that it shows.
            [strongSelf refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
        return;
    }
    if (crossPage) {
        // No kept picture to pour (minimized into the bar, say):
        // the live window still grows from that same empty rect
        // rather than from a slot on this page that is not its.
        LCNavLogF(@"[LCNav] small restore crossPage=yes no picture, growing from %.0f,%.0f uuid=%@",
                  icon.origin.x, icon.origin.y, self.dataUUID);
    }
    [self lc_growLiveWindowFromRect:icon];
}

/// Out of an icon — the quick bar's, or the Home Screen's with the bar
/// off — the way the window went in: it leaves the icon small and grows
/// as it gets back to where it was. Its size stays as it is, so the app
/// isn't resized on the way; only the transform moves, never bounds, so
/// the guest scene is never re-laid out for an animation.
- (void)lc_growLiveWindowFromRect:(CGRect)icon {
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction;
    CGPoint center = self.view.center;
    self.view.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    CGFloat scale = [self scaleIntoRect:icon];
    self.view.transform = CGAffineTransformMakeScale(scale, scale);
    self.view.alpha = 0;
    self.view.hidden = NO;
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:options | UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.center = center;
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:options | UIViewAnimationOptionCurveEaseIn animations:^{
        self.view.transform = CGAffineTransformIdentity;
    } completion:nil];
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare delay:0 options:options | UIViewAnimationOptionCurveEaseOut animations:^{
        self.view.alpha = 1;
    } completion:^(BOOL finished) {
        // Grown out of its icon and faded up: the landing a
        // plain open settles by, reported like the fade above
        // -- and only where it landed, for the same reason.
        if (!finished) return;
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
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    [self refreshSplitDivider];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.alpha = 0;
    } completion:^(BOOL finished) {
        self.view.hidden = YES;
        [self setTapOutsideScrimVisible:NO];
        // Away into picture in picture: an open waiting on this
        // window ends here (its return reports afresh through
        // unminimize and the zoom sync behind it).
        [self lc_reportOpenSettled:NO reason:@"window minimized into PiP"];
    }];
}

- (void)unminimizeWindowPiP {
    self.view.layer.masksToBounds = YES;
    [self prepareToReturnToStage];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.hidden = NO;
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
/// held signal all read the form it will actually stand in.
/// Exceptions stand whole: a split member keeps its half, a
/// PiP window keeps its picture, a window under its zoom
/// presentation or frame transition is mid-flight, and a
/// window already visible on stage is the user's to look at,
/// not ours to reshape under them -- only a background
/// (hidden) window is re-formed. The scene is told its new
/// size in the same breath; a held or suspended guest reads
/// the diff when the reopen's clear wakes it, before its
/// first frame at the new size.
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
    // values maximizeWindow's animation would land on.
    self.splitLinkagePartnerUUID = nil;
    [self setLightsExpanded:NO animated:NO];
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
        if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
        self.view.layer.borderWidth = 0;
        self.resizeHandle.alpha = 0;
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf updateMaximizedFrameWithSettings:settings];
        }];
    } else {
        self.isMaximized = NO;
        self.view.frame = [self lc_floatingFrameFromOriginalFrame];
        self.view.layer.borderWidth = 1;
        self.resizeHandle.alpha = 1;
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
        self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
        [self updateOriginalFrame];
    }
    self.view.layer.cornerRadius = settingMaximized
        ? LCMaximizedCornerRadius() : LCWindowCornerRadius;
    [self updateVerticalConstraints];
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
// frame). The menu's 小窗 always lands on the small window.
//
// This is the shape that worked on device before the iOS 27.3.1
// round (the 2026-12-22 build): one live frame animation either
// way under a foreground hold, the guest told its new size
// inside that animation, and the zoom cover put up in the
// landing completion when growing -- so the first edge swipe
// after maximizing is already the zoom return, never a touch
// spent arming a cover. Shrinking dismisses the cover first
// and animates the live window on the stage. The layers added
// after that build (diff refusal, content size withheld,
// landing work stripped, lazy cover sensors) are gone; the
// cover swap at the landing stands under the hold exactly as
// it did then.
- (void)maximizeWindow {
    // Held in the foreground from before anything moves, either
    // way: growing, the resize and the cover swap after the
    // landing each earn hosting diffs, and unanswered a playing
    // guest paused and resumed across them. A hidden window is
    // not woken: whatever is placing it, it is not on stage.
    NSUInteger holdGeneration = self.view.hidden ? 0 : [self lc_beginSceneForegroundHold];
    [self cancelLightsAutoDismiss];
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
        self.isMaximized = NO;
        [self setLightsExpanded:NO animated:NO];
        CGRect newFrame = self.snapSlot != 0
            ? [self snapFrameForSlot:self.snapSlot]
            : [self lc_floatingFrameFromOriginalFrame];
        [self updateVerticalConstraints];
        [self refreshSplitDivider];
        __weak typeof(self) weakSelf = self;
        self.isWindowFrameTransitioning = YES;
        // The guest told its new size inside the animation, not 50ms
        // into it: skipping the debounce once runs the frame sync
        // from layoutIfNeeded inside the animation block, so the
        // guest's frame animates with the window's.
        self.appSceneVC.shouldSkipDebounceOnce = YES;
        [UIView animateWithDuration:LCWindowTransitionDuration delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.view.frame = newFrame;
            self.view.layer.borderWidth = 1;
            self.resizeHandle.alpha = self.snapSlot != 0 ? 0 : 1;
            [self updateWindowCornerMask];
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            self.isWindowFrameTransitioning = NO;
            // The guest's own corner radii land with the frame:
            // growing held them at the small window's while the
            // layers interpolated (see updateWindowCornerMask),
            // so this is the push that gives the scene the
            // display corners; shrinking already pushed and
            // this re-syncs the same values, pushing nothing.
            [self updateWindowCornerMask];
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
            [self lc_scheduleSceneForegroundHoldReleaseGeneration:holdGeneration after:0.5];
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
        self.isWindowFrameTransitioning = YES;
        // As shrinking above: the resize sync inside the animation,
        // never a debounced jump 50ms into it.
        self.appSceneVC.shouldSkipDebounceOnce = YES;
        [UIView animateWithDuration:LCWindowTransitionDuration delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            self.isMaximized = YES;
            [self setLightsExpanded:NO animated:NO];
            [self updateVerticalConstraints];
            [self refreshSplitDivider];
            self.view.layer.borderWidth = 0;
            self.resizeHandle.alpha = 0;
            [self updateWindowCornerMask];
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];
            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            self.isWindowFrameTransitioning = NO;
            // The guest's own corner radii land with the frame:
            // growing held them at the small window's while the
            // layers interpolated (see updateWindowCornerMask),
            // so this is the push that gives the scene the
            // display corners; shrinking already pushed and
            // this re-syncs the same values, pushing nothing.
            [self updateWindowCornerMask];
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
            // A cover that went up opened its own generation and
            // releases that; this timer then finds nothing of its
            // own. No cover and this is the release.
            [self lc_scheduleSceneForegroundHoldReleaseGeneration:holdGeneration after:0.5];
        }];
    }
}


@end
