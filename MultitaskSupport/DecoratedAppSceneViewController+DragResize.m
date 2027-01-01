#import "DecoratedAppSceneViewController+Internal.h"

@implementation DecoratedAppSceneViewController (DragResize)

#pragma mark - App scene delegate

- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc {
    // A guest that dies landscape must not leave the desktop
    // landscape under a portrait lock.
    [self lc_restoreHostOrientationIfForced:@"guest exited"];
    // The ask died with the guest: a relaunch in this window starts
    // from unknown, not from the dead run's landscape.
    self.appSceneVC.lcGuestDesiredOrientation = UIInterfaceOrientationUnknown;
    self.hasGuestOrientationState = NO;
    BOOL skipTerminationScreen = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCSkipTerminatedScreen"];
    BOOL isManual = _isAppTerminationRequested;
    if (self.zoomSnapshotVC) {
        // A crash that shows the terminated screen keeps its window on stage,
        // plain, as it always has; only a window really leaving goes home.
        [self lc_dismissZoomAnimated:NO goesHome:isManual || skipTerminationScreen completion:nil];
    }
    if (isManual || skipTerminationScreen) {
        // Really leaving: an open still waiting on this window
        // (a grown card whose guest died under the handoff) is
        // told standing NO at the exit report itself. The
        // terminated-screen branch below keeps the window
        // standing plain, and its dismissal/restore reports
        // that standing instead.
        [self lc_reportOpenSettled:NO reason:@"guest exited"];
        // The app leaving its half — closed by hand (already
        // promoted in closeWindow, so this finds no partner) or
        // exited on its own — leaves the other half the whole
        // screen.
        [self promoteSplitPartnerToFullScreenCanReturn:NO];
        [self clearSplitLinkageMarkersForPartnerUUID:self.dataUUID];
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        [dock removeRunningApp:self.dataUUID];
        if (self.stashTab) {
            [self.stashTab removeFromSuperview];
            self.stashTab = nil;
        }
        self.isStashed = NO;
        self.dockFlyer = nil;
        [self.lc_geniePicture removeFromSuperview];
        self.lc_geniePicture = nil;

        [self dismissSplitPicker];
        [self hideSnapPreview];
        self.view.layer.masksToBounds = NO;
        // No exit animation: whether the red dot closed it or the
        // app exited on its own, the window is simply removed.
        self.view.hidden = YES;
        UIView *hostView = self.view.superview;
        // View and controller leave together. Only the view was
        // removed here, leaving this window the stage's child
        // with no view, retained by the root for the process's
        // life. If a zoom dismissal is still in flight, its
        // cleanup finds no superview and no cover parent and
        // returns without re-staging a dead window.
        [self lc_detachFromParentViewController];
        if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
            [(VirtualWindowsHostView *)hostView refreshSplitDivider];
        }

        if (skipTerminationScreen) {
            [MultitaskRelaunchManager scheduleRelaunchIfNeededWithBundleId:self.appSceneVC.bundleId dataUUID:self.dataUUID isManualTermination:isManual];
        }
    } else {
        UILabel *label = [[UILabel alloc] initWithFrame:self.view.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.numberOfLines = 0;
        label.text = NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", @"");
        label.textAlignment = NSTextAlignmentCenter;
        [self.view insertSubview:label atIndex:0];
    }
    // Died hidden: the scene view is in no window, so no
    // viewDidMoveToWindow:nil will ever clear the strong
    // delegate restored for exactly this
    // report. The report has landed; the cycle goes with it,
    // or every window killed at home or in the cards would
    // stand in memory for the process's life.
    if (!vc.parentViewController && !vc.view.superview) vc.delegate = nil;
}

- (void)appSceneVC:(AppSceneViewController*)vc didInitializeWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (error) {
            // The guest never stood: this window is leaving,
            // whole -- dock entry out, open settled NO, all
            // through the exit report the cleanup earns --
            // and the launch waiting on the pid is told the
            // error itself, once: the launch layer reports
            // it, so no alert stands here. Only a launch
            // nobody waits on alerts, as before.
            _isAppTerminationRequested = true;
            void (^handler)(NSNumber *, NSError *) = self.pidAvailableHandler;
            self.pidAvailableHandler = nil;
            [vc appTerminationCleanUp];
            if (handler) {
                handler(nil, error);
            } else {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"lc.common.error".loc message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleCancel handler:nil]];
                [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.copy".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                    UIPasteboard.generalPasteboard.string = error.localizedDescription;
                }]];
                [self presentViewController:alert animated:YES completion:nil];
            }
        } else {
            self.pid = vc.pid;
            [self updateOriginalFrame];
            if (self.pidAvailableHandler) {
                void (^handler)(NSNumber *, NSError *) = self.pidAvailableHandler;
                self.pidAvailableHandler = nil;
                handler(@(self.pid), nil);
            }
        }
    });
}

#pragma mark - Guest orientation (full screen, portrait lock)

/// One host geometry request, logged either way: the error
/// handler is the only word on a refusal (a windowing mode that
/// will not rotate, a top controller whose supported mask does
/// not include the ask), and a refused landscape must not leave
/// lc_forcedHostLandscape standing to be "restored" later.
- (void)lc_requestHostOrientationMask:(UIInterfaceOrientationMask)mask reason:(NSString *)reason {
    UIWindowScene *scene = self.view.window.windowScene;
    if (!scene || UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) return;
    if (@available(iOS 16.0, *)) {
        LCNavLogF(@"[LCNav] orientation request mask=%lu host=%ld reason=%@ bundleId=%@",
                  (unsigned long)mask, (long)scene.interfaceOrientation, reason, self.appSceneVC.bundleId);
        UIWindowSceneGeometryPreferencesIOS *preferences =
            [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask];
        NSUInteger generation = ++self.lc_orientationRequestGeneration;
        __weak typeof(self) weakSelf = self;
        [scene requestGeometryUpdateWithPreferences:preferences errorHandler:^(NSError *error) {
            LCNavLogF(@"[LCNav] orientation request refused mask=%lu reason=%@ error=%@",
                      (unsigned long)mask, reason, error);
            // A newer request superseded this one: its own
            // outcome owns the flag, and this refusal must
            // not rewrite it under the newer ask.
            if (generation != weakSelf.lc_orientationRequestGeneration) return;
            // A refused landscape was never forced; a refused
            // portrait still stands forced, so the next way out
            // (or the guest's next portrait diff) asks again
            // instead of leaving the desktop landscape for good.
            weakSelf.lc_forcedHostLandscape = mask != UIInterfaceOrientationMaskLandscape;
        }];
    }
}

- (void)lc_noteGuestDesiredOrientation:(UIInterfaceOrientation)orientation source:(NSString *)source {
    if (orientation == UIInterfaceOrientationUnknown) return;
    BOOL changed = orientation != self.appSceneVC.lcGuestDesiredOrientation;
    // The one storage: the scene sync reads the same ask
    // where the host's standing orientation lags the
    // turned bounds (see AppSceneViewController's frame
    // sync), and this window reads it back from there.
    self.appSceneVC.lcGuestDesiredOrientation = orientation;
    if (changed) {
        LCNavLogF(@"[LCNav] guest desired orientation=%ld maximized=%@ host=%ld source=%@ bundleId=%@",
                  (long)orientation, self.isMaximized ? @"YES" : @"NO",
                  (long)self.view.window.windowScene.interfaceOrientation,
                  source, self.appSceneVC.bundleId);
    }
    if (!self.isMaximized || self.view.hidden) return;
    UIInterfaceOrientation host = self.view.window.windowScene.interfaceOrientation;
    if (UIInterfaceOrientationIsLandscape(orientation)) {
        if (UIInterfaceOrientationIsLandscape(host)) return;
        // Diffs arrive in bursts while a rotation is in flight;
        // one ask per turn of the screen is enough.
        NSTimeInterval now = CACurrentMediaTime();
        if (now - self.lc_lastOrientationRequestTime < 1.0) return;
        self.lc_lastOrientationRequestTime = now;
        self.lc_forcedHostLandscape = YES;
        [self lc_requestHostOrientationMask:UIInterfaceOrientationMaskLandscape
                                     reason:@"guest asked landscape full screen"];
    } else if (self.lc_forcedHostLandscape) {
        // The guest is done with landscape (player closed): undo
        // only the turn this window asked for.
        [self lc_restoreHostOrientationIfForced:@"guest back to portrait"];
    }
}

- (void)lc_reapplyGuestOrientationIfNeeded {
    // Read the guest's standing ask first: it may have gone
    // landscape while this window was home or small, with no
    // fresh post left to hear.
    [self lc_listenForGuestOrientation];
    if (!self.isMaximized || self.view.hidden) return;
    if (UIInterfaceOrientationIsLandscape(self.appSceneVC.lcGuestDesiredOrientation)) {
        // The standing ask, re-issued: a reopen earns no fresh
        // diff naming it, and the restore on the way home turned
        // the host back under the guest still wanting landscape.
        self.lc_lastOrientationRequestTime = 0;
        [self lc_noteGuestDesiredOrientation:self.appSceneVC.lcGuestDesiredOrientation source:@"reapply"];
    }
}

- (void)lc_restoreHostOrientationIfForced:(NSString *)reason {
    if (!self.lc_forcedHostLandscape) return;
    self.lc_forcedHostLandscape = NO;
    self.lc_lastOrientationRequestTime = 0;
    if (!UIInterfaceOrientationIsLandscape(self.view.window.windowScene.interfaceOrientation)) return;
    [self lc_requestHostOrientationMask:UIInterfaceOrientationMaskPortrait reason:reason];
}

/// The guest's own desired-orientation channel: the player asks
/// inside its process (a geometry request, a landscape-only
/// supported mask), the guest hooks publish the ask as this
/// notification's state, and the post lands here. The state, not
/// the post, is the record -- an ask made while this window was
/// small or home is still standing to be read on maximize/reopen.
/// This is the signal the settings diff never carried: the diff
/// echoes the orientation the host already gave the guest, so
/// under a portrait lock it said portrait for ever.
- (void)lc_listenForGuestOrientation {
    if (!self.dataUUID.length) return;
    if (!self.hasGuestOrientationNotifyToken) {
        NSString *name = [NSString stringWithFormat:@"%s%@",
                          LC_GUEST_ORIENTATION_STATE_NOTIFICATION_PREFIX, self.dataUUID];
        __weak typeof(self) weakSelf = self;
        int token = 0;
        uint32_t status = notify_register_dispatch(name.UTF8String, &token,
                                                   dispatch_get_main_queue(), ^(int receivedToken) {
            [weakSelf lc_readGuestOrientationState];
        });
        if (status != NOTIFY_STATUS_OK) {
            LCNavLogF(@"[LCNav] guest orientation listen failed status=%u uuid=%@",
                      status, self.dataUUID);
            return;
        }
        self.guestOrientationNotifyToken = token;
        self.hasGuestOrientationNotifyToken = YES;
        LCNavLogF(@"[LCNav] guest orientation listening uuid=%@ bundleId=%@",
                  self.dataUUID, self.appSceneVC.bundleId);
    }
    [self lc_readGuestOrientationState];
}

- (void)lc_readGuestOrientationState {
    if (!self.hasGuestOrientationNotifyToken) return;
    uint64_t state = 0;
    if (notify_get_state(self.guestOrientationNotifyToken, &state) != NOTIFY_STATUS_OK) return;
    UIInterfaceOrientation orientation = (UIInterfaceOrientation)(state & 0xff);
    if (orientation == UIInterfaceOrientationUnknown) return;
    BOOL first = !self.hasGuestOrientationState;
    self.hasGuestOrientationState = YES;
    if (first) {
        LCNavLogF(@"[LCNav] guest orientation channel live mask=%llu uuid=%@",
                  state >> 8, self.dataUUID);
    }
    // Read on every diff, noted on a change -- plus the one retry
    // that matters: landscape standing, full screen, host still
    // portrait and no turn of ours in flight (a refused request
    // cleared the flag), where noting it again re-asks, throttled
    // inside. Everything else standing is already acted on.
    BOOL retry = UIInterfaceOrientationIsLandscape(orientation)
        && self.isMaximized && !self.lc_forcedHostLandscape
        && !UIInterfaceOrientationIsLandscape(self.view.window.windowScene.interfaceOrientation);
    if (orientation != self.appSceneVC.lcGuestDesiredOrientation || retry) {
        [self lc_noteGuestDesiredOrientation:orientation source:@"guest-darwin"];
    }
}

- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc {
    // Set up initial settings such as frame, safe area, etc
    [self appSceneVC:vc didUpdateFromSettings:vc.presenter.scene.settings.mutableCopy transitionContext:nil lifecycleActionType:0];
}

- (void)appSceneVC:(AppSceneViewController*)vc didUpdateFromSettings:(UIMutableApplicationSceneSettings *)baseSettings transitionContext:(id)newContext lifecycleActionType:(uint32_t)actionType {
    // No minimize guard here: answering a settings diff is
    // the official shape, and a minimized guest's video stays
    // paused by its own minimized word, not by any scene
    // state this update could undo.
    // Hear the guest's own orientation ask from the first diff
    // on, so a player going landscape in a small window is
    // remembered for the maximize. Once that channel has spoken
    // it outranks this diff, which only echoes the orientation
    // the host already gave the guest (portrait, under a portrait
    // lock, however hard the player asks) -- letting the diff
    // overwrite the guest's ask is what kept full-screen video
    // portrait. The diff stays as the fallback for a guest whose
    // hooks never publish.
    [self lc_listenForGuestOrientation];
    if (!self.hasGuestOrientationState) {
        [self lc_noteGuestDesiredOrientation:baseSettings.interfaceOrientation source:@"settings-diff"];
    }
    // Every diff is answered, maximize in flight included,
    // as the reference window answers them: refusing them
    // let the size and safe-area changes pile up and land
    // on the guest in one jump at the end.
    [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        settings.userInterfaceStyle = baseSettings.userInterfaceStyle;
        settings.deviceOrientation = baseSettings.deviceOrientation;
        settings.foreground = YES;

        if (self.isMaximized) {
            [self updateMaximizedFrameWithSettings:settings];
        } else {
            [self updateWindowedFrameWithSettings:settings];
        }
        // One orientation decides both the orientation handed
        // to the guest and the frame's axes: the host's, read
        // once. The scene frame is in unrotated display
        // coordinates, so it is this window's bounds swapped
        // exactly when the host stands landscape. Keying the
        // swap on the guest's orientation as well made the
        // answer depend on which side of the turn each signal
        // stood: guest already landscape, host landed
        // landscape, bounds landscape -- but a diff still
        // echoing portrait (or, coming back, one already
        // echoing portrait while the host still stood
        // landscape) skipped the swap, and the guest was told
        // a transposed size anchored top-left: portrait-sized
        // sideways in the left half of a landscape window, or
        // shrunk to the left on the way back to portrait, for
        // as long as no later diff happened to agree. The
        // guest's ask still turns the host (above); it never
        // sizes the scene. Echoing the guest's orientation
        // back as the scene's had the same split: landscape
        // orientation over a portrait frame.
        UIInterfaceOrientation hostOrientation =
            self.view.window.windowScene.interfaceOrientation;
        if (hostOrientation == UIInterfaceOrientationUnknown) {
            hostOrientation = baseSettings.interfaceOrientation;
        }
        CGSize boundsSize = self.view.bounds.size;
        // The widening half of that split, which the host
        // signal alone still made: bounds already turned
        // landscape while the standing orientation still
        // named portrait, so the answer below handed over
        // the landscape bounds unswapped under a portrait
        // orientation. A player that sends no diff after
        // the turn (the Mango shape) never got a corrected
        // answer and its fullscreen never committed, however
        // whole the widening door answered. Where this
        // window stands maximized at landscape bounds and
        // the guest's own ask is landscape, the orientation
        // handed over is that ask, on its side, and the
        // frame swaps with it: one class, both halves.
        // The ask still never sizes the scene -- the bounds
        // do -- it only names the orientation the turned
        // bounds already stand in. Narrowing keeps its
        // gate below whole.
        if (self.isMaximized
            && boundsSize.width > boundsSize.height
            && UIInterfaceOrientationIsLandscape(
                   self.appSceneVC.lcGuestDesiredOrientation)) {
            hostOrientation = self.appSceneVC.lcGuestDesiredOrientation;
        }
        // Mid-rotation, by direction (see
        // viewWillTransitionToSize). Narrowing: this
        // window's model bounds already stand at the
        // turned size while the standing interface
        // orientation may still name the old one, so the
        // swap below would hand the guest a transposed
        // frame under the old orientation -- the
        // shrink-to-the-left on the way back to portrait,
        // sent by whichever diff landed first in the turn.
        // The diff still answers everything else
        // (foreground, insets, style); frame and
        // orientation stand until the landing sync.
        // Widening must answer whole: withholding the
        // landscape frame and orientation for the whole
        // turn is what left the guest portrait-sized in
        // the left of a landscape window (right half
        // white) and a player's fullscreen uncommitted --
        // the guest is handed landscape at the first diff
        // that sees the turned bounds, as before the gate.
        // The standing bounds' class names the direction:
        // landscape standing is the widening turn (or a
        // half-turn, where answering is writing the size
        // already standing), portrait standing the
        // narrowing one. A width comparison against the
        // content would read equal after the alongside
        // write and gate the widening diffs that follow it.
        BOOL rotationNarrowing = self.isMaximized
            && [self.appSceneVC lc_rotationNarrowingInFlight];
        if (rotationNarrowing) {
        } else {
            settings.interfaceOrientation = hostOrientation;
            settings.frame = LCFrameTransposedForOrientation(
                CGRectMake(0, 0, boundsSize.width, boundsSize.height),
                hostOrientation);
        }
        if (UIInterfaceOrientationIsLandscape(hostOrientation)
            || UIInterfaceOrientationIsLandscape(baseSettings.interfaceOrientation)
            || self.appSceneVC.lcRotationTransitionInFlight) {
            LCNavLogF(@"[LCNav] frame-sync diff guest=%ld host=%ld bounds=%@ settingsFrame=%@ maximized=%@ rotation=%@ bundleId=%@",
                      (long)baseSettings.interfaceOrientation,
                      (long)hostOrientation,
                      NSStringFromCGSize(boundsSize),
                      NSStringFromCGRect(settings.frame),
                      self.isMaximized ? @"YES" : @"NO",
                      self.appSceneVC.lcRotationTransitionInFlight ? @"YES" : @"NO",
                      self.appSceneVC.bundleId);
        }
    }];
}

#pragma mark - Tap-outside scrim

- (void)setTapOutsideScrimVisible:(BOOL)visible {
    if (visible) {
        UIView *standing = self.tapOutsideScrim;
        if (standing) {
            // Standing or fading in: nothing to do. Fading
            // out (interaction off, model alpha 0): the same
            // scrim comes back from where its fade stands,
            // instead of a second scrim fading in over the
            // first one's fade-out -- two dims at once read
            // as a darker flash on a quick dock toggle, and
            // the new view and recognizer were built for it.
            if (standing.hidden) standing.hidden = NO;
            if (standing.userInteractionEnabled && standing.alpha == 1) return;
            standing.userInteractionEnabled = YES;
            [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
                standing.alpha = 1;
            } completion:nil];
            return;
        }
        UIView *scrim = [[UIView alloc] initWithFrame:self.view.bounds];
        scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // Fade in with the dock's expansion instead of snapping
        // on: an instant full-screen dim reads as a black flash.
        scrim.alpha = 0;
        // The scrim must carry a slight tint: fully clear views
        // do not claim touches in this window stack. Black 0.20
        // while the dock is expanded, matching the quick
        // switch's dim.
        scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.20];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapOutsideScrimTapped)];
        [scrim addGestureRecognizer:tap];
        // Above the scene view, below the window controls and the
        // resize handle, which must stay interactive.
        NSInteger targetIndex = (NSInteger)self.view.subviews.count;
        for (UIView *above in @[self.lightsView ?: [NSNull null], self.resizeHandle ?: [NSNull null]]) {
            if ([above isKindOfClass:UIView.class]) {
                NSInteger index = [self.view.subviews indexOfObject:above];
                if (index != NSNotFound) {
                    targetIndex = MIN(targetIndex, index);
                }
            }
        }
        [self.view insertSubview:scrim atIndex:targetIndex];
        self.tapOutsideScrim = scrim;
        ((LCWindowView *)self.view).tapOutsideScrim = scrim;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 1;
        } completion:nil];
    } else {
        UIView *scrim = self.tapOutsideScrim;
        if (!scrim) return;
        // Already fading out: its completion takes it down.
        if (!scrim.userInteractionEnabled && scrim.alpha == 0) return;
        // The reference stands until the fade lands, so a
        // show inside the fade revives this scrim (above)
        // instead of stacking a second one over it. Every
        // reader already declines it meanwhile: interaction
        // off below, and the model alpha is 0 from the
        // fade's first frame.
        // Out of the touch path before it fades: left
        // interactive, the fading scrim still stood over
        // the strip and the guest in super's hit test for
        // its 0.25 seconds, swallowing their touches --
        // and a tap landing in the fade ran
        // tapOutsideScrimTapped again, toggling the dock
        // back open.
        scrim.userInteractionEnabled = NO;
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
            scrim.alpha = 0;
        } completion:^(BOOL finished) {
            // Revived meanwhile (interaction back on, alpha
            // headed up): not this fade's to take down.
            if (scrim.userInteractionEnabled || scrim.alpha != 0) return;
            if (self.tapOutsideScrim == scrim) {
                self.tapOutsideScrim = nil;
                ((LCWindowView *)self.view).tapOutsideScrim = nil;
            }
            [scrim removeFromSuperview];
        }];
    }
}

- (void)tapOutsideScrimTapped {
    // The tap is consumed by the scrim (the guest app never sees
    // it); all it does is collapse the dock.
    [[MultitaskDockManager shared] toggleDockCollapse];
}

#pragma mark - Tucking away

/// The mode Settings picked for the next tuck. Anything but the
/// Slide Over value -- unset included -- is the standing label.
- (BOOL)lc_stashSlideOverSelected {
    return [[NSUserDefaults.standardUserDefaults
        stringForKey:@"LCSmallWindowStashMode"] isEqualToString:@"slideOver"];
}

/// The screen's safe area, in the view the windows are in.
- (CGRect)lc_screenSafeArea {
    UIView *hostView = self.view.superview;
    CGRect bounds = hostView ? hostView.bounds : self.view.window.bounds;
    if (CGRectIsEmpty(bounds)) {
        bounds = UIScreen.mainScreen.bounds;
    }
    return UIEdgeInsetsInsetRect(bounds, self.view.window.safeAreaInsets);
}

/// The part of the screen a window tucks against: its safe area.
- (CGRect)stashArea {
    return [self lc_screenSafeArea];
}

/// Which side to tuck the window into as it's let go: the side it's flung
/// toward, or the one it's past half way. -1 for the left, 1 for the right,
/// 0 for neither.
- (NSInteger)stashSideForVelocity:(CGPoint)velocity flung:(BOOL)flung {
    if (flung) {
        return velocity.x < 0 ? -1 : 1;
    }
    CGRect area = [self stashArea];
    CGRect frame = self.view.frame;
    if (frame.size.width <= 0) {
        return 0;
    }
    if ((CGRectGetMinX(area) - CGRectGetMinX(frame)) / frame.size.width >= LCStashOffscreenShare) {
        return -1;
    }
    if ((CGRectGetMaxX(frame) - CGRectGetMaxX(area)) / frame.size.width >= LCStashOffscreenShare) {
        return 1;
    }
    return 0;
}

/// Where a tucked window sits. The label mode leaves its handle's
/// width inside the safe area; Slide Over leaves nothing on the
/// host at all, as iPad's window leaves nothing but its arrow.
- (CGRect)stashedFrameIntoLeftSide:(BOOL)left fromFrame:(CGRect)frame {
    CGRect area = [self stashArea];
    if (self.stashSlideOver) {
        CGRect host = self.view.superview ? self.view.superview.bounds : area;
        frame.origin.x = left ? CGRectGetMinX(host) - frame.size.width
                              : CGRectGetMaxX(host);
    } else {
        frame.origin.x = left ? CGRectGetMinX(area) - frame.size.width + LCStashTabWidth
                              : CGRectGetMaxX(area) - LCStashTabWidth;
    }
    frame.origin.y = MAX(CGRectGetMinY(area), MIN(frame.origin.y, CGRectGetMaxY(area) - frame.size.height));
    return frame;
}

/// Where a window brought back out of a side sits: fully on screen, against
/// that side, at the same height.
- (CGRect)frameOutOfStash:(CGRect)frame {
    CGRect area = [self stashArea];
    if (frame.size.width >= area.size.width - LCStashReturnMargin * 2) {
        frame.origin.x = CGRectGetMinX(area);
    } else {
        frame.origin.x = self.stashesLeft ? CGRectGetMinX(area) + LCStashReturnMargin : CGRectGetMaxX(area) - frame.size.width - LCStashReturnMargin;
    }
    frame.origin.y = MAX(CGRectGetMinY(area), MIN(frame.origin.y, CGRectGetMaxY(area) - frame.size.height));
    return frame;
}

/// Tucks the window into a side. The spring leaves at the throw's
/// own speed where the hand flung it there; a window let go past
/// half way with the finger already travelling back reads zero
/// and settles in from rest (LCSpringVelocityForThrow).
- (void)stashIntoLeftSide:(BOOL)left velocity:(CGPoint)velocity {
    self.stashSlideOver = [self lc_stashSlideOverSelected];
    self.stashPullActive = NO;
    self.stashPullDistance = 0;
    self.isStashed = YES;
    self.stashesLeft = left;
    [self showStashTab];
    CGRect frame = [self stashedFrameIntoLeftSide:left fromFrame:self.view.frame];
    CGPoint displacement = CGPointMake(frame.origin.x - self.view.frame.origin.x,
                                       frame.origin.y - self.view.frame.origin.y);
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:LCSpringVelocityForThrow(velocity, displacement) options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.view.frame = frame;
        self.stashTab.alpha = 1;
        self.resizeHandle.alpha = 0;
    } completion:^(BOOL finished) {
        // Capsule rides out, stands down at the landing
        // (off glass / under handle); inside the animation
        // its hidden flipped frame one, popping it off.
        if (self.isStashed) [self updateLightsVisibility];
    }];
}

- (void)unstashAnimated:(BOOL)animated {
    if (!self.isStashed) {
        return;
    }
    self.isStashed = NO;
    self.stashPullActive = NO;
    self.stashPullDistance = 0;
    // A pull's travel rides the transform; bake it before the
    // frame out is read, so an outside door mid-pull (the dock
    // minimizing every window) lands from where the glass is.
    if (!CGAffineTransformIsIdentity(self.view.transform)) {
        CGRect standing = CGRectMake(
            self.view.center.x - self.view.bounds.size.width / 2
                + self.view.transform.tx,
            self.view.center.y - self.view.bounds.size.height / 2
                + self.view.transform.ty,
            self.view.bounds.size.width, self.view.bounds.size.height);
        self.view.transform = CGAffineTransformIdentity;
        self.view.frame = standing;
    }
    CGRect frame = [self frameOutOfStash:self.view.frame];
    UIView *tab = self.stashTab;
    // Capsule fades back on the window's spring (unhidden
    // at alpha 0, alpha 1 inside it, visibility pass at
    // the landing), not a hidden flip onto the sliver.
    if (animated) {
        self.lightsView.hidden = NO;
        [self lc_setLightsAlpha:0];
    }
    void (^changes)(void) = ^{
        self.view.frame = frame;
        tab.alpha = 0;
        if (self.stashSlideOver) {
            // The arrow gives way inward as the window lands.
            tab.transform = CGAffineTransformMakeTranslation(
                tab.transform.tx + (self.stashesLeft ? 14 : -14), 0);
        }
        self.resizeHandle.alpha = self.isMaximized ? 0 : 1;
        [self lc_setLightsAlpha:1];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        if (!self.isStashed) {
            [tab removeFromSuperview];
            tab.transform = CGAffineTransformIdentity;
            [self updateLightsVisibility];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:completion];
    } else {
        changes();
        completion(YES);
    }
    [self updateOriginalFrame];
    [self layoutTrafficLightsAnimated:NO];
}

/// A drag on the label pulls the window out wherever the finger
/// takes it, as it always has. Slide Over's pull is its own
/// finger-following road below.
- (void)leaveStashForDrag {
    self.isStashed = NO;
    UIView *tab = self.stashTab;
    // Capsule fade as in unstashAnimated: above.
    self.lightsView.hidden = NO;
    [self lc_setLightsAlpha:0];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        tab.alpha = 0;
        self.resizeHandle.alpha = 1;
        [self lc_setLightsAlpha:1];
    } completion:^(BOOL finished) {
        if (!self.isStashed) {
            [tab removeFromSuperview];
            [self updateLightsVisibility];
        }
    }];
}

- (void)stashTabTapped {
    if (self.stashPullActive) return;
    [self unstashAnimated:YES];
}

/// The handle's place and shape for the mode this tuck captured.
/// The label stands inside the window over its exposed sliver;
/// the arrow stands on the host at the physical edge, centred on
/// the tucked window, its glass pill flush with the edge and
/// rounded toward the desktop. Layout only: alpha and transform
/// belong to whoever is animating or pulling.
- (void)lc_layoutStashHandle {
    UIView *tab = self.stashTab;
    if (!tab || !self.isStashed) return;
    UIVisualEffectView *glass =
        (UIVisualEffectView *)[tab viewWithTag:2];
    BOOL left = self.stashesLeft;
    CGRect tabFrame;
    CGRect glassFrame;
    CGFloat radius;
    if (self.stashSlideOver) {
        UIView *host = self.view.superview;
        if (!host) return;
        CGRect hostBounds = host.bounds;
        CGFloat y = CGRectGetMidY(self.view.frame) - LCStashArrowHeight / 2;
        y = MAX(CGRectGetMinY(hostBounds),
                MIN(y, CGRectGetMaxY(hostBounds) - LCStashArrowHeight));
        tabFrame = CGRectMake(left ? CGRectGetMinX(hostBounds)
                                   : CGRectGetMaxX(hostBounds) - LCStashArrowHitWidth,
                              y, LCStashArrowHitWidth, LCStashArrowHeight);
        glassFrame = CGRectMake(left ? 0 : LCStashArrowHitWidth - LCStashArrowWidth,
                                0, LCStashArrowWidth, LCStashArrowHeight);
        radius = 18;
        tab.autoresizingMask = UIViewAutoresizingNone;
    } else {
        CGRect bounds = self.view.bounds;
        tabFrame = left ? CGRectMake(bounds.size.width - LCStashTabWidth, 0,
                                     LCStashTabWidth, bounds.size.height)
                        : CGRectMake(0, 0, LCStashTabWidth, bounds.size.height);
        glassFrame = CGRectMake(0, 0, tabFrame.size.width, tabFrame.size.height);
        radius = LCWindowCornerRadius;
        tab.autoresizingMask = UIViewAutoresizingFlexibleHeight
            | (left ? UIViewAutoresizingFlexibleLeftMargin
                    : UIViewAutoresizingFlexibleRightMargin);
    }
    if (!CGRectEqualToRect(tab.frame, tabFrame)) tab.frame = tabFrame;
    if (!CGRectEqualToRect(glass.frame, glassFrame)) glass.frame = glassFrame;
    CACornerMask corners = left
        ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner)
        : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
    BOOL shapeChanged = glass.layer.maskedCorners != corners
        || glass.layer.cornerRadius != radius;
    if (shapeChanged) {
        glass.layer.maskedCorners = corners;
        glass.layer.cornerRadius = radius;
    }
    if (@available(iOS 26.0, *)) {
        // Glass takes its shape from cornerConfiguration, not
        // the layer: mirror the masked corners exactly, the
        // desktop side rounded and the edge side square.
        if (shapeChanged) {
            UICornerRadius *outer = [UICornerRadius fixedRadius:radius];
            glass.cornerConfiguration = left
                ? [UICornerConfiguration configurationWithUniformRightRadius:outer topLeftRadius:nil bottomLeftRadius:nil]
                : [UICornerConfiguration configurationWithUniformLeftRadius:outer topRightRadius:nil bottomRightRadius:nil];
        }
        BOOL glassClips = ![glass.effect isKindOfClass:UIGlassEffect.class];
        if (glass.clipsToBounds != glassClips) glass.clipsToBounds = glassClips;
    }
    UIImageView *chevron = (UIImageView *)[glass.contentView viewWithTag:1];
    NSString *symbol = left ? @"chevron.compact.right" : @"chevron.compact.left";
    if (!chevron.image || shapeChanged) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:22
                                                            weight:UIImageSymbolWeightSemibold];
        chevron.image = [[UIImage systemImageNamed:symbol]
            imageWithConfiguration:configuration];
    }
    // The label stands over the guest's remote scene, whose
    // pixels the glass backdrop cannot sample the way it
    // samples the desktop under the arrow -- the label read
    // transparent whole where the arrow's same glass reads
    // frosted. So the label carries the split preview's
    // visible frost source, the part that never depended
    // on the backdrop: its white wash and white border,
    // the preview's own values, and no dark override, as
    // the preview has none. The arrow over the desktop is
    // unchanged whole: no wash, no border, the dark
    // override and white chevron it has always stood with.
    UIView *wash = [glass.contentView viewWithTag:3];
    BOOL label = !self.stashSlideOver;
    if (wash.hidden == label) wash.hidden = !label;
    if (wash.layer.cornerRadius != radius) {
        wash.layer.cornerRadius = radius;
    }
    if (wash.layer.maskedCorners != corners) {
        wash.layer.maskedCorners = corners;
    }
    CGFloat borderWidth = label ? 1 : 0;
    if (wash.layer.borderWidth != borderWidth) {
        wash.layer.borderWidth = borderWidth;
    }
    UIUserInterfaceStyle override = label
        ? UIUserInterfaceStyleUnspecified : UIUserInterfaceStyleDark;
    if (glass.overrideUserInterfaceStyle != override) {
        glass.overrideUserInterfaceStyle = override;
    }
    // The label's chevron reads in either appearance: the
    // dynamic label colour over the adaptive glass, white
    // where the standing effect is the dark material
    // itself (the ultra-thin choice and pre-iOS 26), which
    // no appearance lightens. The arrow's stays white.
    UIColor *tint = (label && ![glass.effect isKindOfClass:UIBlurEffect.class])
        ? [UIColor.labelColor colorWithAlphaComponent:0.9]
        : [UIColor colorWithWhite:1.0 alpha:0.9];
    if (![chevron.tintColor isEqual:tint]) {
        chevron.tintColor = tint;
    }
}

/// The standing handle, built once and cached between tucks:
/// a touch container carrying the glass and its chevron. The
/// style is Settings > Appearance's (`LCSplitPreviewStyle`,
/// shared with the split preview): system glass regular where
/// iOS 26 offers it, or the thin dark material, read at every
/// tuck so a changed setting lands on the next one.
- (void)showStashTab {
    UIVisualEffect *effect;
    if (@available(iOS 26.0, *)) {
        BOOL systemGlass = ![[NSUserDefaults.standardUserDefaults stringForKey:@"LCSplitPreviewStyle"] isEqualToString:@"ultraThin"];
        effect = systemGlass ? [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular]
                             : [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
    } else {
        effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
    }
    if (!self.stashTab) {
        UIView *tab = [[UIView alloc] init];
        tab.alpha = 0;
        UIVisualEffectView *glass =
            [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.tag = 2;
        glass.clipsToBounds = YES;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        [tab addSubview:glass];

        // The split preview's wash and border, stood in the
        // glass under the chevron and switched by mode in
        // the layout: the label over the guest scene shows
        // them, the arrow over the desktop never does. The
        // appearance override is the layout's too, per
        // mode, so nothing dark stands here by default.
        UIView *wash = [[UIView alloc] initWithFrame:glass.bounds];
        wash.tag = 3;
        wash.hidden = YES;
        wash.userInteractionEnabled = NO;
        wash.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        wash.autoresizingMask = UIViewAutoresizingFlexibleWidth
            | UIViewAutoresizingFlexibleHeight;
        wash.clipsToBounds = YES;
        wash.layer.cornerCurve = kCACornerCurveContinuous;
        wash.layer.borderColor =
            [UIColor.whiteColor colorWithAlphaComponent:0.45].CGColor;
        [glass.contentView addSubview:wash];

        UIImageView *chevron = [[UIImageView alloc] init];
        chevron.translatesAutoresizingMaskIntoConstraints = NO;
        chevron.tintColor = [UIColor colorWithWhite:1.0 alpha:0.9];
        chevron.tag = 1;
        [glass.contentView addSubview:chevron];
        [NSLayoutConstraint activateConstraints:@[
            [chevron.centerXAnchor constraintEqualToAnchor:glass.contentView.centerXAnchor],
            [chevron.centerYAnchor constraintEqualToAnchor:glass.contentView.centerYAnchor],
        ]];

        [tab addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(stashTabTapped)]];
        UIPanGestureRecognizer *pull = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(stashHandlePanned:)];
        pull.maximumNumberOfTouches = 1;
        pull.delegate = self;
        [tab addGestureRecognizer:pull];
        self.stashPullGesture = pull;

        tab.isAccessibilityElement = YES;
        tab.accessibilityTraits = UIAccessibilityTraitButton;
        tab.accessibilityLabel = @"Show Window";
        self.stashTab = tab;
    }
    UIView *tab = self.stashTab;
    UIVisualEffectView *glass =
        (UIVisualEffectView *)[tab viewWithTag:2];
    // Swapped only when the picked kind changed: a fresh effect
    // of the same kind would reset the standing material for
    // nothing, mid-fade if a tuck follows a pull straight back.
    if ([glass.effect class] != [effect class]) {
        glass.effect = effect;
        // The corner shape is re-mirrored for the new effect
        // kind by forcing the layout's shape check.
        glass.layer.cornerRadius = -1;
    }
    tab.transform = CGAffineTransformIdentity;
    [self lc_layoutStashHandle];
    if (self.stashSlideOver) {
        UIView *host = self.view.superview;
        if (host) [host insertSubview:tab aboveSubview:self.view];
    } else if (tab.superview != self.view) {
        [self.view addSubview:tab];
    } else if (self.view.subviews.lastObject != tab) {
        [self.view bringSubviewToFront:tab];
    }
}

/// The handle's pan. In label mode it is the standing window
/// drag whole. In Slide Over mode the window follows the finger
/// in from the edge on its transform -- no frame, layout or
/// scene writes per move -- and letting go past the distance,
/// or flicking inward, lands it out; anything less springs it
/// back behind its arrow.
- (void)stashHandlePanned:(UIPanGestureRecognizer *)sender {
    if (!self.stashSlideOver) {
        [self moveWindow:sender];
        return;
    }
    if (!self.isStashed || !self.view.superview) return;
    UIView *host = self.view.superview;
    BOOL left = self.stashesLeft;
    if (sender.state == UIGestureRecognizerStateBegan) {
        // Grabbed mid-tuck, the window is taken over where it
        // stands on the glass, not where the spring was headed.
        CALayer *presentation = self.view.layer.presentationLayer;
        if (presentation && self.view.layer.animationKeys.count) {
            CGRect standing = presentation.frame;
            [self.view.layer removeAllAnimations];
            self.isWindowFrameTransitioning = NO;
            [self.stashTab.layer removeAllAnimations];
            self.view.transform = CGAffineTransformIdentity;
            self.view.frame = standing;
        }
        self.stashPullActive = YES;
        self.stashPullDistance = 0;
        CGRect out = [self frameOutOfStash:self.view.frame];
        self.stashPullMaxDistance = fabs(out.origin.x - self.view.frame.origin.x);
        [self raiseWindowForTouch];
        // The arrow rides over the window it is pulling out.
        [host insertSubview:self.stashTab aboveSubview:self.view];
        self.stashTab.alpha = 1;
        self.stashTab.transform = CGAffineTransformIdentity;
        [self lc_layoutStashHandle];
        return;
    }
    if (!self.stashPullActive) return;
    CGPoint translation = [sender translationInView:host];
    CGFloat inward = left ? translation.x : -translation.x;
    CGFloat distance = MAX(0, MIN(inward, self.stashPullMaxDistance));
    if (sender.state == UIGestureRecognizerStateChanged) {
        self.stashPullDistance = distance;
        CGFloat travel = left ? distance : -distance;
        self.view.transform = CGAffineTransformMakeTranslation(travel, 0);
        self.stashTab.transform = CGAffineTransformMakeTranslation(travel, 0);
        self.stashTab.alpha =
            1 - MIN(distance / LCStashPullDistance, 1) * 0.85;
        return;
    }
    if (sender.state != UIGestureRecognizerStateEnded
        && sender.state != UIGestureRecognizerStateCancelled
        && sender.state != UIGestureRecognizerStateFailed) {
        return;
    }
    CGPoint velocity = [sender velocityInView:host];
    CGFloat inwardVelocity = left ? velocity.x : -velocity.x;
    BOOL landsOut = sender.state == UIGestureRecognizerStateEnded
        && (distance >= LCStashPullDistance
            || (distance >= LCStashPullFlickDistance
                && inwardVelocity >= LCStashPullFlickVelocity));
    // Bake the finger's travel into the frame; the spring
    // below is then the one writer of frame and arrow alike.
    CGRect standing = CGRectMake(
        self.view.center.x - self.view.bounds.size.width / 2
            + self.view.transform.tx,
        self.view.center.y - self.view.bounds.size.height / 2,
        self.view.bounds.size.width, self.view.bounds.size.height);
    self.view.transform = CGAffineTransformIdentity;
    self.view.frame = standing;
    self.stashPullActive = NO;
    self.stashPullDistance = 0;
    UIView *tab = self.stashTab;
    if (landsOut) {
        self.isStashed = NO;
        self.lightsView.hidden = NO;
        [self lc_setLightsAlpha:0];
        CGRect frame = [self frameOutOfStash:standing];
        CGPoint displacement = CGPointMake(frame.origin.x - standing.origin.x, 0);
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85
            initialSpringVelocity:LCSpringVelocityForThrow(
                CGPointMake(velocity.x, 0), displacement)
            options:UIViewAnimationOptionBeginFromCurrentState
                | UIViewAnimationOptionAllowUserInteraction
            animations:^{
                self.view.frame = frame;
                tab.alpha = 0;
                tab.transform = CGAffineTransformMakeTranslation(
                    tab.transform.tx + (left ? 14 : -14), 0);
                self.resizeHandle.alpha = 1;
                [self lc_setLightsAlpha:1];
            } completion:^(BOOL finished) {
                if (!self.isStashed) {
                    [tab removeFromSuperview];
                    tab.transform = CGAffineTransformIdentity;
                    [self updateLightsVisibility];
                }
            }];
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
    } else {
        CGRect frame = [self stashedFrameIntoLeftSide:left fromFrame:standing];
        CGPoint displacement = CGPointMake(frame.origin.x - standing.origin.x, 0);
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85
            initialSpringVelocity:LCSpringVelocityForThrow(
                CGPointMake(velocity.x, 0), displacement)
            options:UIViewAnimationOptionBeginFromCurrentState
                | UIViewAnimationOptionAllowUserInteraction
            animations:^{
                self.view.frame = frame;
                tab.transform = CGAffineTransformIdentity;
                tab.alpha = 1;
            } completion:^(BOOL finished) {
                if (self.isStashed) [self updateLightsVisibility];
            }];
    }
}

#pragma mark - Drag and resize

// The window drags by the transparent strip along its top edge
// (topStripView, above the guest scene and below the capsule, so
// capsule taps still reach the buttons and everything below the
// strip is the app's). Dragging to the top or bottom of the
// screen previews the half it would fill; letting go there snaps
// it into that half and offers the apps for the other half.
// Full screen the strip is hidden and there is no drag.
- (void)moveWindow:(UIGestureRecognizer*)sender {
    if (_isMaximized) return;
    // A window on its way out — minimizing, or fading into
    // picture in picture (model alpha already 0) — is not
    // grabbed back by its strip: the exit finishes and the
    // drag never starts. An entrance's model alpha is
    // already 1, so a window grabbed while it grows in
    // still drags (below).
    if (self.isMinimizing || self.view.alpha < 0.99) return;

    CGPoint finger = [sender locationInView:self.view.superview];
    if (sender.state == UIGestureRecognizerStateBegan) {
        // The finger takes the window over from whatever
        // transition was running — entrance, snap, restore,
        // settle: finish it now (their completions write
        // the settled frame unconditionally) rather than
        // fighting its animation for the transform the
        // drag is about to drive.
        if (self.view.layer.animationKeys.count) {
            [self.view.layer removeAllAnimations];
            // The drag owns the frame now; the transition it
            // interrupted lands nothing (finished NO).
            self.isWindowFrameTransitioning = NO;
        }
        if (self.isStashed) {
            // Pulling a tucked-away window out: it comes fully on screen
            // under the finger, and the handle goes away.
            self.view.frame = [self frameOutOfStash:self.view.frame];
            [self leaveStashForDrag];
        }
        [self dismissLights];
        [self dismissSplitPicker];
        [self raiseWindowForTouch];
        // Built now, inserted only if a snap zone is
        // reached: creating the blur view on the first
        // move into a zone stuttered the drag.
        [self lc_ensureSnapPreviewView];
        self.isDraggingFloatingWindow = YES;
        self.dragOriginSlot = self.snapSlot;
        self.dragLastFingerLocation = finger;
        self.dragTranslation = CGPointZero;
        self.dragLastMoveTime = CACurrentMediaTime();
        self.dragVelocity = CGPointZero;
        self.dragBaseTransform = self.view.transform;
        self.dragSnapSlot = -1;
        // The resize arc's luminance sampling watches the
        // guest corner under it, which travels with the
        // window: sampling it again on every move is work
        // for a colour that cannot change by moving.
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:YES];
        if (self.snapSlot == 0) {
            // The floating frame this drag started from, so a
            // snap at the end of it can return here.
            self.frameBeforeSnap = self.view.frame;
        } else {
            // Dragging a snapped window takes it out of its half,
            // back at its small-window size under the finger at
            // the same point along its top strip; letting go at
            // an edge snaps it again (below), so split and small
            // window are both reachable by drag. The other half
            // takes the whole screen behind the drag; letting go
            // at an edge snaps this window back in and restores
            // the pair (or swaps the halves) in snapToSlot:.
            self.isOpeningIntoSplitSlot = NO;
            [self promoteSplitPartnerToFullScreenCanReturn:YES];
            CGRect snapped = self.view.frame;
            CGSize size = CGRectIsEmpty(self.frameBeforeSnap) ? snapped.size : self.frameBeforeSnap.size;
            CGFloat along = snapped.size.width > 0 ? (finger.x - CGRectGetMinX(snapped)) / snapped.size.width : 0.5;
            along = MAX(0, MIN(1, along));
            self.snapSlot = 0;
            self.resizeHandle.alpha = 1;
            [self updateWindowCornerMask];
            self.view.frame = CGRectMake(finger.x - along * size.width,
                                         finger.y - LCWindowTopStripHeight / 2,
                                         size.width, size.height);
            [self refreshSplitDivider];
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
        }
        if (self.dragOriginSlot == 0) {
            // The pan began after its travel threshold:
            // that travel is the drag's first step, applied
            // whole here so the window does not lag the
            // finger by the threshold for the rest of the
            // drag (the stash tab's pan the same).
            if ([sender isKindOfClass:UIPanGestureRecognizer.class]) {
                self.dragTranslation = [(UIPanGestureRecognizer *)sender translationInView:self.view.superview];
                [self lc_applyDragTranslation];
            }
        }
        // The finger may already stand in a snap zone (a
        // snapped window grabbed by its strip at the top
        // edge): preview that half from the first moment,
        // as the old frame-writing drag did.
        [self lc_updateSnapPreviewForFingerLocation:finger];
        return;
    }

    if (!self.isDraggingFloatingWindow) return;

    if (sender.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = CGPointMake(finger.x - self.dragLastFingerLocation.x,
                                    finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        // A move that went nowhere (coalesced touch
        // samples repeat) writes nothing and re-judges
        // nothing: the snap zone cannot have changed
        // under a still finger.
        if (delta.x == 0 && delta.y == 0) return;
        NSTimeInterval now = CACurrentMediaTime();
        NSTimeInterval elapsed = now - self.dragLastMoveTime;
        if (elapsed > 0.001) {
            self.dragVelocity = CGPointMake(delta.x / elapsed, delta.y / elapsed);
            self.dragLastMoveTime = now;
        }
        self.dragTranslation = CGPointMake(self.dragTranslation.x + delta.x,
                                           self.dragTranslation.y + delta.y);
        [self lc_applyDragTranslation];
        // The remembered frame updates once, when the drag
        // ends — not on every move.
        [self lc_updateSnapPreviewForFingerLocation:finger];
    } else if (sender.state == UIGestureRecognizerStateEnded) {
        // The finger's last step, between the final move
        // and lifting, is travel too.
        self.dragTranslation = CGPointMake(self.dragTranslation.x + finger.x - self.dragLastFingerLocation.x,
                                           self.dragTranslation.y + finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        // Judged while the preview is still up, so the
        // exit hysteresis applies to letting go too.
        CGPoint velocity = [sender isKindOfClass:UIPanGestureRecognizer.class]
            ? [(UIPanGestureRecognizer *)sender velocityInView:self.view.superview]
            : self.dragVelocity;
        NSInteger slot = [self snapSlotForFingerLocation:finger];
        BOOL isFlungSideways = fabs(velocity.x) > LCStashFlingVelocity && fabs(velocity.x) > fabs(velocity.y) * 1.5;
        [self hideSnapPreview];
        self.isDraggingFloatingWindow = NO;
        [self lc_bakeDragTranslation];
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:NO];
        if (slot != 0 && !isFlungSideways) {
            // frameBeforeSnap must stay the floating frame from
            // before this drag reached the edge.
            CGRect floatingFrame = self.frameBeforeSnap;
            if (self.dragOriginSlot == 3 - slot && [self windowInSnapSlot:slot]) {
                // Dragged from one half onto the other: the two
                // windows swap halves instead of one floating.
                self.snapSlot = self.dragOriginSlot;
            }
            [self snapToSlot:slot showPicker:YES velocity:velocity];
            if (!CGRectIsEmpty(floatingFrame)) {
                self.frameBeforeSnap = floatingFrame;
            }
        } else {
            // Flung to a side, or mostly past it: tuck into the edge like
            // Ncontainer. Otherwise it settles wholly back on screen.
            NSInteger side = [self stashSideForVelocity:velocity flung:isFlungSideways];
            if (side != 0) {
                [self stashIntoLeftSide:side < 0 velocity:velocity];
            } else {
                [self lc_settleFloatingWindowAfterDragWithVelocity:velocity];
            }
        }
        self.dragOriginSlot = 0;
        self.dragSnapSlot = -1;
    } else if (sender.state == UIGestureRecognizerStateCancelled || sender.state == UIGestureRecognizerStateFailed) {
        self.dragTranslation = CGPointMake(self.dragTranslation.x + finger.x - self.dragLastFingerLocation.x,
                                           self.dragTranslation.y + finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        [self hideSnapPreview];
        self.isDraggingFloatingWindow = NO;
        [self lc_bakeDragTranslation];
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:NO];
        // A cancelled drag hands over no throw: the window
        // settles back inside from rest.
        [self lc_settleFloatingWindowAfterDragWithVelocity:CGPointZero];
        self.dragOriginSlot = 0;
        self.dragSnapSlot = -1;
    }
}

/// Puts the drag's travel on the view's transform. The
/// travel rides there, not on the frame: writing the
/// centre every move made UIKit recompute the window's
/// safe area as it crossed the screen's edges — a layout
/// pass through the whole window, the guest's layout
/// callback and its debounced scene sync behind it —
/// exactly where the snap zones are. A transform is the
/// compositor's alone: no layout, no safe area, no scene
/// geometry until the drop bakes it into the frame once.
/// Rounded to the pixel grid, so the guest's layer is
/// never resampled at a fractional offset while it
/// travels.
- (void)lc_applyDragTranslation {
    static CGFloat screenScale;
    static dispatch_once_t scaleOnce;
    dispatch_once(&scaleOnce, ^{
        screenScale = UIScreen.mainScreen.scale;
    });
    CGPoint applied = CGPointMake(round(self.dragTranslation.x * screenScale) / screenScale,
                                  round(self.dragTranslation.y * screenScale) / screenScale);
    self.view.transform = CGAffineTransformConcat(self.dragBaseTransform,
                                                  CGAffineTransformMakeTranslation(applied.x, applied.y));
}

/// Shows or hides the snap preview for where the finger
/// stands, only when the half it stands in has changed
/// since the last move: inside one zone every move used
/// to re-ask, and each ask walked the host's subviews to
/// confirm the preview was already where it belonged.
- (void)lc_updateSnapPreviewForFingerLocation:(CGPoint)finger {
    NSInteger slot = [self snapSlotForFingerLocation:finger];
    if (slot == self.dragSnapSlot) return;
    self.dragSnapSlot = slot;
    if (slot != 0) {
        [self showSnapPreviewForSlot:slot];
    } else {
        [self hideSnapPreview];
    }
}

/// Lands the drag's travel in the frame, once, where the
/// finger let go: the transform goes back to what it was
/// when the drag began and the centre takes the travel,
/// pixel-rounded as it was applied, so the window does
/// not jump by the rounding at the drop. Everything
/// after the drag — snap, settle, the remembered frame,
/// the guest's safe area — reads the frame as it always
/// did.
- (void)lc_bakeDragTranslation {
    CGPoint translation = self.dragTranslation;
    self.dragTranslation = CGPointZero;
    self.view.transform = self.dragBaseTransform;
    if (translation.x == 0 && translation.y == 0) return;
    CGFloat screenScale = UIScreen.mainScreen.scale;
    CGPoint applied = CGPointMake(round(translation.x * screenScale) / screenScale,
                                  round(translation.y * screenScale) / screenScale);
    self.view.center = CGPointMake(self.view.center.x + applied.x,
                                   self.view.center.y + applied.y);
}

/// A floating drag ended without snapping: the window may
/// have been pulled partly off screen, so it settles
/// wholly back inside over 0.25s, and only then is its
/// remembered frame updated and the capsule re-placed
/// (layout skipped both while the drag ran). The stash's
/// own spring, fed the throw's speed where the hand was
/// already travelling back inside; a window still headed
/// out reads zero and starts from rest against the edge.
- (void)lc_settleFloatingWindowAfterDragWithVelocity:(CGPoint)velocity {
    CGRect settled = [self lc_clampedFloatingFrame:self.view.frame];
    if (CGRectEqualToRect(settled, self.view.frame)) {
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
        return;
    }
    CGPoint displacement = CGPointMake(settled.origin.x - self.view.frame.origin.x,
                                       settled.origin.y - self.view.frame.origin.y);
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:LCSpringVelocityForThrow(velocity, displacement) options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.view.frame = settled;
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:settled];
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
    }];
}

- (void)resizeWindow:(UILongPressGestureRecognizer*)sender {
    if (_isMaximized || self.snapSlot != 0) return;
    // The finger in the host's coordinates: the window's
    // top-left stays put while it resizes, so the finger's
    // delta is the size's delta, with no rounding and no
    // threshold to travel first.
    CGPoint location = [sender locationInView:self.view.superview];
    if (sender.state == UIGestureRecognizerStateBegan) {
        self.lastResizeLocation = location;
        [self dismissLights];
        [self hideSnapPreview];
        [self raiseWindowForTouch];
        return;
    }
    if (sender.state == UIGestureRecognizerStateEnded
        || sender.state == UIGestureRecognizerStateCancelled
        || sender.state == UIGestureRecognizerStateFailed) {
        [self updateOriginalFrame];
        return;
    }
    if (sender.state != UIGestureRecognizerStateChanged) return;

    CGPoint delta = CGPointMake(location.x - self.lastResizeLocation.x,
                                location.y - self.lastResizeLocation.y);
    self.lastResizeLocation = location;
    // A move that went nowhere resizes nothing: writing
    // the same frame re-laid the window and re-synced the
    // guest for a still finger.
    if (delta.x == 0 && delta.y == 0) return;

    CGRect frame = self.view.frame;
    // At least 50, and never past the host's right or
    // bottom edge: the corner the finger holds stays on
    // screen, so the window cannot grow off it.
    CGRect host = self.view.superview ? self.view.superview.bounds : CGRectZero;
    CGFloat maxWidth = CGRectIsEmpty(host) ? CGFLOAT_MAX : MAX(50, CGRectGetMaxX(host) - frame.origin.x);
    CGFloat maxHeight = CGRectIsEmpty(host) ? CGFLOAT_MAX : MAX(50, CGRectGetMaxY(host) - frame.origin.y);
    frame.size.width = MIN(maxWidth, MAX(50, frame.size.width + delta.x));
    frame.size.height = MIN(maxHeight, MAX(50, frame.size.height + delta.y));
    // Clamped at the least size or the host's edge, the
    // frame stands where it stood however far the finger
    // travels past it.
    if (!CGRectEqualToRect(self.view.frame, frame)) {
        self.view.frame = frame;
    }
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    // A touch on the window but not its controls — the drag strip
    // included — closes them, as a touch on the app does. The
    // host's touch observer runs for the same touch too, so a
    // transition it just made is not undone here.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) {
        [self raiseWindowForTouch];
        return;
    }
    for (UITouch *touch in touches) {
        CGPoint location = [touch locationInView:self.view];
        CGRect capsuleGround = CGRectMake(CGRectGetMinX(self.lightsView.frame) - LCLightsExpandedSlopX,
                                          CGRectGetMinY(self.lightsView.frame) - LCLightsExpandedSlopY,
                                          CGRectGetWidth(self.lightsView.frame) + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                                          CGRectGetHeight(self.lightsView.frame) + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
        if (!self.lightsView || self.lightsView.hidden
            || !CGRectContainsPoint(capsuleGround, location)) {
            [self dismissLights];
            break;
        }
    }
    [self raiseWindowForTouch];
}

#pragma mark - Layout and scene settings

- (void)updateVerticalConstraints {
    [self updateVerticalConstraintsAnimated:YES];
}

// The content is full-bleed in every state — small, split and
// full screen alike — with the capsule floating over it. This
// only re-pins the scene view to the window and refreshes the
// controls' visibility; the name is the one callers already use.
- (void)updateVerticalConstraintsAnimated:(BOOL)animated {
    // Hidden, there is no scene view in this
    // window to pin: activating constraints between views
    // with no common ancestor throws, and a hidden window at
    // home has no layout to refresh either. The reopen builds
    // the pins as it puts the scene back.
    if (self.appSceneVC && self.appSceneVC.parentViewController != self) return;
    void (^changes)(void) = ^{
        // Mid frame-transition the travel's own animation
        // block is the one clock and its one settings push
        // already went there: this pass only re-pins and
        // lays out synchronously inside whatever block
        // called it, never a second 0.3s animation writing
        // the frame beside the travel, and never a second
        // settings push. The landing refreshes the lights.
        if (self.isMaximized && !self.isWindowFrameTransitioning) {
            self.appSceneVC.shouldSkipDebounceOnce = YES;
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];
        }

        // The scene view is pinned to the window's top and
        // bottom in every state, so the pair is built once
        // and left active: tearing it down and rebuilding
        // the same two constraints on every state change
        // only invalidated the layout it then forced.
        if (!self.activatedVerticalConstraints) {
            self.activatedVerticalConstraints = @[
                [self.appSceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
                [self.appSceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
            ];
            [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];
        }

        [self.view layoutIfNeeded];
    };
    // Nothing for the block to change -- not maximized, so
    // no settings to answer, and the pins already stand:
    // its whole work was a layout pass, and wrapping that
    // in a 0.3s animation (a second layout forced before
    // it) animated pending layout beside whatever frame
    // transition called this. The layout itself still runs.
    if (self.isWindowFrameTransitioning) {
        changes();
        return;
    }
    if (!self.isMaximized && self.activatedVerticalConstraints) {
        [self.view layoutIfNeeded];
    } else if (animated) {
        [UIView animateWithDuration:0.3 animations:changes];
    } else {
        // Initial layout is not animated: a maximized window
        // would otherwise slide in from the top of the screen.
        [UIView performWithoutAnimation:^{
            changes();
        }];
    }
    [self updateLightsVisibility];
}

// Full screen the guest gets the screen's safe area as its
// periphery insets and the window fills the screen edge to edge.
- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings {
    UIEdgeInsets safeAreaInsets = self.view.window.safeAreaInsets;
    settings.peripheryInsets = safeAreaInsets;

    // scale peripheryInsets to match the scale ratio
    settings.peripheryInsets = UIEdgeInsetsMake(settings.peripheryInsets.top/_scaleRatio, settings.peripheryInsets.left/_scaleRatio, settings.peripheryInsets.bottom/_scaleRatio, settings.peripheryInsets.right/_scaleRatio);
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        UIInterfaceOrientation currentOrientation =
            self.view.window.windowScene.interfaceOrientation;
        if (currentOrientation == UIInterfaceOrientationUnknown) {
            currentOrientation = UIApp.statusBarOrientation;
        }
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(settings.peripheryInsets, currentOrientation);
    } else {
        settings.safeAreaInsetsPortrait = UIEdgeInsetsMake(settings.peripheryInsets.top, settings.peripheryInsets.left, settings.peripheryInsets.bottom, settings.peripheryInsets.right);
    }

    return UIEdgeInsetsZero;
}

- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    // The host's bounds, not the window's frame: the host
    // is the area windows actually live in, and the two
    // disagreeing (rotation, a host not yet full size) put
    // the maximized window off its own stage. The safe
    // area still goes to the guest as periphery insets.
    [self updateMaximizedSafeAreaWithSettings:settings];
    // Mid-rotation the coordinator owns the frame and is
    // animating it alongside the turn; a diff answering
    // here used to write the turned host bounds instantly,
    // anchored top-left, over that animation -- the
    // picture shrank to the left and the right side
    // flashed. The safe area above still answers. An
    // unchanged frame writes nothing either: re-writing
    // the model value a presentation animation is flying
    // to can cut the flight short.
    if (self.appSceneVC.lcRotationTransitionInFlight) return;
    CGRect hostBounds = self.view.superview ? self.view.superview.bounds : CGRectZero;
    CGRect frame = CGRectIsEmpty(hostBounds) ? self.view.window.frame : hostBounds;
    if (!CGRectEqualToRect(self.view.frame, frame)) {
        self.view.frame = frame;
    }
}

/// What a windowed guest is told about the screen around it: a
/// floating window's drag strip along its top, which its layout
/// keeps clear so the capsule floats over empty space and the
/// strip never covers its top UI; or, in a half of a split
/// screen, only the status bar or home indicator that half
/// covers — no strip on top of it, so the top half's content
/// starts just below the clock with the capsule floating over
/// that clear space, as Ncontainer's phone split has it. The
/// halves themselves still fill the screen edge to edge,
/// Dynamic Island area included — only the guest's own layout
/// keeps clear.
- (void)applyWindowedInsetsToSettings:(UIMutableApplicationSceneSettings *)settings {
    UIEdgeInsets insets = UIEdgeInsetsZero;
    if (self.snapSlot != 0 && !self.isMaximized) {
        insets = self.view.safeAreaInsets;
    } else if (!self.isMaximized) {
        insets.top = LCWindowTopStripHeight;
    }
    insets = UIEdgeInsetsMake(insets.top/_scaleRatio, insets.left/_scaleRatio, insets.bottom/_scaleRatio, insets.right/_scaleRatio);
    settings.peripheryInsets = insets;
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        UIInterfaceOrientation currentOrientation =
            self.view.window.windowScene.interfaceOrientation;
        if (currentOrientation == UIInterfaceOrientationUnknown) {
            currentOrientation = UIApp.statusBarOrientation;
        }
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(insets, currentOrientation);
    } else {
        settings.safeAreaInsetsPortrait = insets;
    }
}

- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    if (self.lcWindowedRotationInFlight) {
        // The rotation coordinator's alongside block owns
        // the frame, the picker and the capsule for the
        // turn; a diff answering here used to animate the
        // window to its turned place on its own 0.3s clock
        // beside the rotation, or write a split half
        // instantly ahead of it. The insets still answer.
        [self applyWindowedInsetsToSettings:settings];
        return;
    }
    if (self.isWindowFrameTransitioning || self.isDraggingFloatingWindow) {
        // A restore / maximize / settle animation owns the
        // frame right now — or the finger does, through
        // the drag's transform, with the frame still
        // standing where the drag began. A settings sync
        // arriving mid-flight applies its insets and
        // leaves the frame to the animation's completion,
        // or to the drop that bakes the travel into it;
        // animating the frame to the remembered place
        // under the finger would fight the drag.
        [self applyWindowedInsetsToSettings:settings];
        return;
    }
    if (self.snapSlot != 0 && !self.isMaximized) {
        // A snapped window keeps to its half, as when the screen
        // rotates; the picker in the other half follows.
        // Every guest diff lands here: a frame already in
        // its half writes nothing and forces no layout --
        // the insets and capsule below still answer.
        CGRect snapFrame = [self snapFrameForSlot:self.snapSlot];
        BOOL frameMoved = !CGRectEqualToRect(self.view.frame, snapFrame);
        if (frameMoved) self.view.frame = snapFrame;
        [self updateWindowCornerMask];
        if (self.splitPickerVC) {
            CGRect pickerFrame = [self snapFrameForSlot:self.splitPickerSlot];
            if (!CGRectEqualToRect(self.splitPickerVC.view.frame, pickerFrame)) {
                self.splitPickerVC.view.frame = pickerFrame;
            }
        }
        if (frameMoved) [self.view layoutIfNeeded];
        [self applyWindowedInsetsToSettings:settings];
        [self layoutTrafficLightsAnimated:NO];
        return;
    }
    [self applyWindowedInsetsToSettings:settings];
    if (self.isStashed) {
        // A tucked-away window stays tucked into its side
        // through settings syncs. Placed whole, as a split
        // half is: a rotation's placement is the
        // coordinator's alongside block, and any other
        // sync has no clock of its own to travel on.
        CGRect stashedFrame = [self stashedFrameIntoLeftSide:self.stashesLeft
                                                  fromFrame:self.view.frame];
        if (!CGRectEqualToRect(self.view.frame, stashedFrame)) {
            self.view.frame = stashedFrame;
        }
        [self lc_layoutStashHandle];
        return;
    }
    // Back where it floated, by travel ratio, wholly on
    // screen — no out-of-bounds allowance: a window the
    // settings sync places is never placed off the edge.
    // Placed whole for the same reason as above, and only
    // where it is not already standing there: a diff that
    // changed nothing else re-wrote the same frame and
    // re-laid the window out behind it.
    CGRect floatingFrame = [self lc_floatingFrameFromOriginalFrame];
    if (!CGRectEqualToRect(self.view.frame, floatingFrame)) {
        self.view.frame = floatingFrame;
    }
}

- (void)updateOriginalFrame {
    // A maximized or snapped window keeps where it last floated.
    if (_isMaximized || self.snapSlot != 0 || self.isStashed) return;
    if (!self.view.superview || CGRectIsEmpty(self.view.superview.bounds)) return;
    // Clamped first, then stored as travel ratios, so the
    // remembered frame is always one that fits on screen.
    self.originalFrame = [self lc_originalFrameForFloatingFrame:self.view.frame];
}


@end
