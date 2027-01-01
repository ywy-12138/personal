#import "DecoratedAppSceneViewController+Internal.h"

@implementation DecoratedAppSceneViewController (Split)

#pragma mark - Split screen

+ (CGFloat)splitRatio {
    return LCSplitRatio;
}

+ (CGFloat)splitGap {
    return LCSplitGap;
}

/// The visible window filling `slot` in `hostView`, if any. A
/// maximized window keeps its slot for the way back but does not
/// fill the half meanwhile.
+ (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot hostView:(UIView *)hostView excluding:(DecoratedAppSceneViewController *)excluded {
    for (UIView *subview in hostView.subviews) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *other = (id)subview.lc_windowController;
        if ([other isKindOfClass:DecoratedAppSceneViewController.class]
            && other != excluded && !other.isMaximized && other.snapSlot == slot) {
            return other;
        }
    }
    return nil;
}

- (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot {
    return [DecoratedAppSceneViewController windowInSnapSlot:slot hostView:[MultitaskDockManager shared].windowHostingView excluding:self];
}

/// Split-screen linkage: this window is leaving its half — it
/// closed, minimized, shrank to a small window or was dragged
/// out — so the window in the other half takes the whole screen
/// instead of staying in its half over the desktop. With
/// `canReturn`, the partner remembers whose leaving promoted it,
/// so this window coming back or snapping again restores the
/// pair; a close is final and leaves it plain full screen. A
/// partner already full screen, minimized or absent needs
/// nothing.
- (void)promoteSplitPartnerToFullScreenCanReturn:(BOOL)canReturn {
    if (self.snapSlot == 0 || self.suppressSplitLinkage) return;
    DecoratedAppSceneViewController *partner = [self windowInSnapSlot:3 - self.snapSlot];
    if (!partner) return;
    partner.splitLinkagePartnerUUID = canReturn ? self.dataUUID : nil;
    [partner maximizeWindow];
    // Plain full screen from here: the half it came from is the
    // pair's to restore through the marker above, not a slot it
    // still claims (the divider and the picker must not treat
    // the other half as filled meanwhile). frameBeforeSnap
    // survives, so 小窗 still returns it to its small window.
    partner.snapSlot = 0;
    [partner refreshSplitDivider];
}

/// The full-screen window this window's leaving promoted, if it
/// is still up.
- (DecoratedAppSceneViewController *)splitLinkagePartnerWindow {
    if (!self.dataUUID.length) return nil;
    for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
        if (other.view.hidden || other.view.alpha < 0.1) continue;
        if (other != self && other.isMaximized
            && [other.splitLinkagePartnerUUID isEqualToString:self.dataUUID]) {
            return other;
        }
    }
    return nil;
}

/// Puts the promoted partner back into `slot`, completing the
/// pair again. Returns whether there was one to restore.
- (BOOL)restoreSplitLinkagePartnerToSlot:(NSInteger)slot {
    DecoratedAppSceneViewController *partner = [self splitLinkagePartnerWindow];
    if (!partner || (slot != 1 && slot != 2)) return NO;
    partner.splitLinkagePartnerUUID = nil;
    partner.snapSlot = slot;
    // Toggling out of full screen lands in the half just set,
    // with the capsule showing again.
    [partner maximizeWindow];
    [partner refreshSplitDivider];
    return YES;
}

/// Drops every promotion marker naming `partnerUUID`: that
/// window is gone, so nothing may pull a full-screen window
/// back into a half for it later.
- (void)clearSplitLinkageMarkersForPartnerUUID:(NSString *)partnerUUID {
    if (!partnerUUID.length) return;
    for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
        if ([other.splitLinkagePartnerUUID isEqualToString:partnerUUID]) {
            other.splitLinkagePartnerUUID = nil;
        }
    }
}

/// Coming back from the dock into a half whose partner took the
/// whole screen when this window minimized: the partner returns
/// to its half and the pair is whole again.
- (void)prepareToReturnToStage {
    // Before the entrance animation grows the window back
    // in: the exit path turns masks-to-bounds off, and a
    // window returning with it still off shows square,
    // unclipped corners while it grows.
    self.view.layer.masksToBounds = YES;
    // A window coming back from home may carry a minimize;
    // it comes off here, before the entrance, whatever slot
    // the window returns to.
    [self lc_clearGuestMinimizedForReopen];
    if (self.snapSlot == 0) return;
    [self restoreSplitLinkagePartnerToSlot:3 - self.snapSlot];
    // The divider refreshes from layout (viewDidLayoutSubviews
    // below and the host's own pass) once this window shows
    // again; no delayed refresh.
}

/// The ratio kept so both halves get at least the least room a
/// half gets along the split.
+ (CGFloat)clampedSplitRatio:(CGFloat)ratio length:(CGFloat)length {
    if (length <= 0) return 0.5;
    CGFloat minimum = MIN(0.45, (LCSplitMinimumLength + LCSplitGap / 2) / length);
    return MAX(minimum, MIN(1 - minimum, ratio));
}

+ (void)setSplitRatio:(CGFloat)ratio inHostView:(UIView *)hostView animated:(BOOL)animated updateInsets:(BOOL)updateInsets {
    if (!hostView) return;
    BOOL stacksVertically = hostView.bounds.size.height >= hostView.bounds.size.width;
    CGFloat length = stacksVertically ? hostView.bounds.size.height : hostView.bounds.size.width;
    CGFloat clamped = [self clampedSplitRatio:ratio length:length];
    // The divider pushed past its clamp: the share stands
    // where it stood and both halves already stand in it,
    // so every further move re-laid both windows out and
    // re-refreshed the divider for nothing. An animated or
    // insets-carrying ask still runs whole -- its landing
    // is owed even where the share does not move.
    if (!animated && !updateInsets && clamped == LCSplitRatio) {
        BOOL standing = YES;
        for (NSInteger slot = 1; slot <= 2; slot++) {
            DecoratedAppSceneViewController *window = [self windowInSnapSlot:slot hostView:hostView excluding:nil];
            if (window && !CGRectEqualToRect(window.view.frame,
                                             [window snapFrameForSlot:slot])) {
                standing = NO;
                break;
            }
        }
        if (standing) return;
    }
    LCSplitRatio = clamped;
    for (NSInteger slot = 1; slot <= 2; slot++) {
        DecoratedAppSceneViewController *window = [self windowInSnapSlot:slot hostView:hostView excluding:nil];
        [window relayoutSplitFrameAnimated:animated updateInsets:updateInsets];
    }
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDividerAnimated:animated];
    }
}

+ (void)swapSplitWindowsInHostView:(UIView *)hostView {
    DecoratedAppSceneViewController *first = [self windowInSnapSlot:1 hostView:hostView excluding:nil];
    DecoratedAppSceneViewController *second = [self windowInSnapSlot:2 hostView:hostView excluding:nil];
    if (!first || !second) return;
    [first dismissLights];
    [second dismissLights];
    first.snapSlot = 2;
    second.snapSlot = 1;
    // Each window keeps the size it had; the split flips with them.
    LCSplitRatio = 1 - LCSplitRatio;
    [first relayoutSplitFrameAnimated:YES updateInsets:YES];
    [second relayoutSplitFrameAnimated:YES updateInsets:YES];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDividerAnimated:YES];
    }
}

/// Puts a snapped window in the frame its half now has — as the
/// divider moves, the halves swap, or the screen rotates — and
/// optionally tells the guest its new safe area.
- (void)relayoutSplitFrameAnimated:(BOOL)animated updateInsets:(BOOL)updateInsets {
    if (self.snapSlot == 0 || self.isMaximized) return;
    CGRect frame = [self snapFrameForSlot:self.snapSlot];
    void (^place)(void) = ^{
        if (!CGRectEqualToRect(self.view.frame, frame)) {
            self.view.frame = frame;
        }
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    };
    void (^finish)(void) = ^{
        // A divider move (unanimated, insets held for the
        // letting go) changes neither the capsule's state
        // nor its place beyond what place just laid out;
        // the visibility pass -- subview order scans and
        // all -- is owed at the landing, which is animated
        // or carries the insets, never per move.
        if (animated || updateInsets) {
            [self updateLightsVisibility];
        }
        if (updateInsets) {
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
        }
    };
    if (animated && !CGRectEqualToRect(self.view.frame, frame)) {
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:place completion:^(BOOL finished) {
            finish();
        }];
    } else {
        // Already in its half (a detent the divider was
        // let go on): no travel to animate, so the landing
        // -- visibility and the guests' insets -- is now,
        // not a spring later.
        place();
        finish();
    }
}

// The frame a snapped window fills: its share of the whole host
// view — edge to edge, status bar and Dynamic Island area
// included, nothing avoided — with the narrow split gap between
// the halves where the divider pill sits. The guest is told the
// safe area it covers (applyWindowedInsetsToSettings:), so its
// own layout keeps clear of the status bar.
- (CGRect)snapFrameForSlot:(NSInteger)slot {
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : self.view.window.bounds;
    // Clamped for this length too, so a rotation into a shorter
    // split never leaves a half below the least room.
    CGFloat length = host.size.height >= host.size.width ? host.size.height : host.size.width;
    CGFloat ratio = [DecoratedAppSceneViewController clampedSplitRatio:LCSplitRatio length:length];
    if (host.size.height >= host.size.width) {
        CGFloat split = round(host.size.height * ratio);
        if (slot == 1) {
            return CGRectMake(host.origin.x, host.origin.y, host.size.width, split - LCSplitGap / 2);
        }
        CGFloat y = host.origin.y + split + LCSplitGap / 2;
        return CGRectMake(host.origin.x, y, host.size.width, CGRectGetMaxY(host) - y);
    }
    CGFloat split = round(host.size.width * ratio);
    if (slot == 1) {
        return CGRectMake(host.origin.x, host.origin.y, split - LCSplitGap / 2, host.size.height);
    }
    CGFloat x = host.origin.x + split + LCSplitGap / 2;
    return CGRectMake(x, host.origin.y, CGRectGetMaxX(host) - x, host.size.height);
}

// Which half a finger at `location` (in the host view) would snap
// to, or 0 away from the edges: the top 44pt, the bottom 110pt
// (a finger holding the top strip of a tall window can't reach
// the bottom edge), 40pt at the sides in landscape. While a
// preview is already showing for a half, that half's zone
// stretches by the exit hysteresis, so the preview holds
// until the finger has clearly left — the same rule at
// drag end, where the preview is still up when this runs.
- (NSInteger)snapSlotForFingerLocation:(CGPoint)location {
    UIView *hostView = self.view.superview;
    if (!hostView) return 0;
    CGRect host = hostView.bounds;
    CGFloat topZone = LCSnapTopZone + (self.snapPreviewSlot == 1 ? LCSnapExitHysteresis : 0);
    CGFloat bottomZone = LCSnapBottomZone + (self.snapPreviewSlot == 2 ? LCSnapExitHysteresis : 0);
    CGFloat sideZoneFirst = LCSnapSideZone + (self.snapPreviewSlot == 1 ? LCSnapExitHysteresis : 0);
    CGFloat sideZoneSecond = LCSnapSideZone + (self.snapPreviewSlot == 2 ? LCSnapExitHysteresis : 0);
    if (host.size.height >= host.size.width) {
        if (location.y <= host.origin.y + topZone) return 1;
        if (location.y >= CGRectGetMaxY(host) - bottomZone) return 2;
    } else {
        if (location.x <= host.origin.x + sideZoneFirst) return 1;
        if (location.x >= CGRectGetMaxX(host) - sideZoneSecond) return 2;
    }
    return 0;
}

/// Builds the snap preview once, without putting it on
/// screen: a drag pre-creates it at its start, so the
/// first move into a snap zone does not pay for the blur
/// view's creation mid-drag.
- (void)lc_ensureSnapPreviewView {
    // The style Settings > Appearance picked (`LCSplitPreviewStyle`):
    // system glass (regular) where iOS 26 offers it, or the
    // ultra-thin blur it always was. Glass is the default, so
    // an unset key reads as glass and only a choice of the old
    // material, made in Settings, reads as ultra-thin -- the
    // same default the Settings picker declares, never written
    // here. Read here, once per drag start, so a changed
    // setting lands on the next drag without rebuilding the
    // cached preview mid-drag.
    UIVisualEffect *effect;
    if (@available(iOS 26.0, *)) {
        BOOL systemGlass = ![[NSUserDefaults.standardUserDefaults stringForKey:@"LCSplitPreviewStyle"] isEqualToString:@"ultraThin"];
        effect = systemGlass ? [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular]
                             : [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    } else {
        effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    }
    if (self.snapPreviewView) {
        UIVisualEffectView *glass = (UIVisualEffectView *)[self.snapPreviewView viewWithTag:2];
        // By kind, never by identity: a fresh effect of the
        // same kind is a different object every drag, and
        // re-assigning it reset the standing material --
        // the preview's glass rebuilt at every drag start.
        if ([glass.effect class] != [effect class]) glass.effect = effect;
        return;
    }
    UIView *preview = [[UIView alloc] initWithFrame:CGRectZero];
    preview.userInteractionEnabled = NO;
    preview.alpha = 0;
    preview.clipsToBounds = YES;
    preview.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.45].CGColor;
    preview.layer.borderWidth = 1;
    preview.layer.cornerRadius = LCWindowCornerRadius;
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:effect];
    glass.tag = 2;
    glass.frame = preview.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:glass];
    // A light wash, so it reads as a place for the window
    // rather than glass alone.
    UIView *wash = [[UIView alloc] initWithFrame:preview.bounds];
    wash.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    wash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:wash];
    self.snapPreviewView = preview;
}

/// The glass outline of where a dragged window would go, as
/// Ncontainer draws it: an ultra-thin material blur with a light
/// white wash over it, so the half reads as frosted glass rather
/// than a clear tint the desktop shows sharply through, and a
/// white border. It grows into place out of a little smaller,
/// under the dragged window and over the others. The frame
/// lands in one step and only transform and alpha animate:
/// animating the frame re-laid-out and re-blurred the whole
/// half on every animation frame, which is what stuttered.
- (void)showSnapPreviewForSlot:(NSInteger)slot {
    UIView *hostView = self.view.superview;
    if (!hostView) return;
    // Already showing for this half: every drag move inside
    // the zone lands here, and none of them may touch the
    // view hierarchy or restart anything.
    if (slot == self.snapPreviewSlot && self.snapPreviewView.superview == hostView) return;
    [self lc_ensureSnapPreviewView];
    UIView *preview = self.snapPreviewView;
    NSArray<UIView *> *subviews = hostView.subviews;
    if (preview.superview != hostView || [subviews indexOfObject:preview] > [subviews indexOfObject:self.view]) {
        [preview removeFromSuperview];
        [hostView insertSubview:preview belowSubview:self.view];
    }
    if (preview.hidden) preview.hidden = NO;
    BOOL isAppearing = self.snapPreviewSlot == 0;
    self.snapPreviewSlot = slot;
    // Caught mid-fade-out (model alpha already 0, the fade
    // still running): kill the fade outright rather than
    // letting begin-from-current-state blend two animations
    // over the blur.
    if (preview.alpha == 0 && preview.layer.animationKeys.count) {
        [preview.layer removeAllAnimations];
    }
    CGRect previewFrame = [self snapFrameForSlot:slot];
    if (!CGRectEqualToRect(preview.frame, previewFrame)) {
        preview.frame = previewFrame;
    }
    if (isAppearing) {
        preview.transform = CGAffineTransformMakeScale(0.92, 0.92);
        preview.alpha = 0;
    }
    // Switching halves with the preview already standing
    // whole: the frame above is the whole move, and a
    // spring to the alpha and transform it already has
    // only restarted over the glass.
    if (preview.alpha != 1
        || !CGAffineTransformIsIdentity(preview.transform)) {
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            preview.alpha = 1;
            preview.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

- (void)hideSnapPreview {
    // Not showing: nothing to fade. (A fade-out already
    // running has slot 0 too, and needs no second one.)
    if (self.snapPreviewSlot == 0) return;
    self.snapPreviewSlot = 0;
    UIView *preview = self.snapPreviewView;
    // Alpha only: the frame and transform stay where they
    // are while it fades, so hiding never re-blurs.
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        preview.alpha = 0;
    } completion:^(BOOL finished) {
        if (self.snapPreviewSlot == 0 && preview.alpha == 0) {
            [preview removeFromSuperview];
            if (!CGAffineTransformIsIdentity(preview.transform)) {
                preview.transform = CGAffineTransformIdentity;
            }
        }
    }];
}

// Snaps into a half, remembering the floating small-window frame
// first so restoreSmallWindow (and dragging the snapped window)
// can go back to it. With `showPicker`, the other half then
// offers the installed apps to open beside this one, unless a
// window already fills it.
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker {
    [self snapToSlot:slot showPicker:showPicker velocity:CGPointZero];
}

/// As above, with the dragging finger's release velocity
/// where a drag is what snapped it: the spring into the
/// half leaves at the throw's own speed. Every other door
/// -- the capsule menu, the picker -- throws nothing and
/// comes in from rest, as it always has.
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker velocity:(CGPoint)velocity {
    if (slot != 1 && slot != 2) return;
    if (self.zoomSnapshotVC) {
        // Out of full screen first, app still running, then the half as usual:
        // a split window under a zoom picture would keep the picture's strips
        // and source for a state that has no edges to swipe.
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf snapToSlot:slot showPicker:showPicker velocity:velocity];
        }];
        return;
    }
    // A window picked out of a side (the split picker's road)
    // leaves its handle behind before it takes the half, and
    // the frame it returns to is the one out of the side.
    if (self.isStashed) [self unstashAnimated:NO];
    self.isOpeningIntoSplitSlot = NO;
    // Snapping again ends any promotion this window itself was
    // under; the pair it forms now is the one that counts.
    self.splitLinkagePartnerUUID = nil;
    // A partner this window's leaving promoted to full screen
    // comes back into the other half, unless a window already
    // fills it — then the marker is dropped and that window is
    // the partner. Either way no picker is offered for a half
    // that is spoken for.
    DecoratedAppSceneViewController *linkagePartner = [self splitLinkagePartnerWindow];
    BOOL restoresLinkagePartner = linkagePartner && ![self windowInSnapSlot:3 - slot];
    if (linkagePartner && !restoresLinkagePartner) {
        linkagePartner.splitLinkagePartnerUUID = nil;
    }
    // A half already filled: from the other half this swaps with
    // its window; from a floating or full-screen window, that
    // window floats again to make room, as Ncontainer's snap
    // manager has it. Two windows never share a half. The
    // occupant floating to make room must not promote the other
    // half: this window is about to fill the half it leaves.
    DecoratedAppSceneViewController *occupant = [self windowInSnapSlot:slot];
    if (occupant) {
        if (self.snapSlot == 3 - slot && !self.isMaximized) {
            [DecoratedAppSceneViewController swapSplitWindowsInHostView:self.view.superview];
            return;
        }
        occupant.suppressSplitLinkage = YES;
        [occupant restoreSmallWindow];
        occupant.suppressSplitLinkage = NO;
    } else if (![self windowInSnapSlot:3 - slot] && !restoresLinkagePartner) {
        // No partner yet: a new split starts even, whatever share
        // a previous pair ended on. A restored pair keeps the
        // share it had.
        LCSplitRatio = 0.5;
    }
    if (restoresLinkagePartner) {
        [self restoreSplitLinkagePartnerToSlot:3 - slot];
        showPicker = NO;
    }
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.snapSlot == 0 && !self.isMaximized) {
        self.frameBeforeSnap = self.view.frame;
    }
    // Picked out of hiding: fade in on the spring instead
    // of standing whole at the old place first. Alpha 0.1
    // is the pair read's threshold, so divider/backdrop
    // below see the pair and start with the window.
    BOOL wasHidden = self.view.hidden || self.view.alpha < 0.1;
    // The transition stands before the slot and maximized
    // flips, as in maximizeWindow: no layout pass reads
    // the half with the old flag and snaps frame or
    // capsule ahead of the travel.
    self.isWindowFrameTransitioning = YES;
    NSUInteger generation = ++self.lc_windowFrameTransitionGeneration;
    self.snapSlot = slot;
    self.isMaximized = NO;
    self.view.hidden = NO;
    if (wasHidden) self.view.alpha = 0.1;
    if (self.view.superview.subviews.lastObject != self.view) {
        [self.view.superview bringSubviewToFront:self.view];
    }
    CGRect frame = [self snapFrameForSlot:slot];
    // Read off the centres: the half also resizes the
    // window, and the throw only ever moved its middle.
    CGPoint displacement = CGPointMake(CGRectGetMidX(frame) - CGRectGetMidX(self.view.frame),
                                       CGRectGetMidY(frame) - CGRectGetMidY(self.view.frame));
    // Damping whole on the transition's own clock: the
    // landing still overshoots nothing at rest, and a
    // thrown window carries its speed into the half
    // instead of stopping dead at the finger's lift.
    // Before the spring: backdrop/divider fade with the
    // travel, not a turn behind it.
    [self refreshSplitDivider];
    self.appSceneVC.shouldSkipDebounceOnce = YES;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:LCWindowTransitionDuration delay:0 usingSpringWithDamping:1.0 initialSpringVelocity:LCSpringVelocityForThrow(velocity, displacement) options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        if (!CGRectEqualToRect(self.view.frame, frame)) {
            self.view.frame = frame;
        }
        self.view.alpha = 1;
        self.resizeHandle.alpha = 0;
        [self updateWindowCornerMask];
        self.appSceneVC.additionalSafeAreaInsets = UIEdgeInsetsZero;
        // The guest's one settings push, in the block: the
        // safe area the half covers is known from the slot
        // already, and a second push at the landing only
        // re-told it a beat after the frame arrived.
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
        // The dots, decided in this block, morphing on the
        // travel's clock -- no spring started before it
        // for the travel to strip.
        [self setLightsExpanded:NO animated:NO];
        [self.view layoutIfNeeded];
    } completion:^(BOOL finished) {
        // Reversed mid-flight: the successor transition
        // owns the flag and the landing. No second frame,
        // corner or capsule write: the model already
        // stands where the travel landed, and a host that
        // changed size under it is answered by
        // viewDidLayoutSubviews pinning a snapped window
        // back to its half on the next layout.
        if (self.lc_windowFrameTransitionGeneration != generation) return;
        self.isWindowFrameTransitioning = NO;
    }];
    if (showPicker) {
        [self showSplitPickerForOtherHalf];
    }
}

/// Whether another visible window already fills `slot`.
- (BOOL)isSnapSlotOccupied:(NSInteger)slot {
    return [self windowInSnapSlot:slot] != nil;
}

// The other half while it waits for its app: a home-screen-style
// grid of the installed apps that can run with multitasking.
// Picking one opens it in that half — a running window moves
// there, a new one opens straight into it. The close button
// dismisses the picker and leaves this window in its half.
- (void)showSplitPickerForOtherHalf {
    // A picker already up goes down first; overwriting the
    // reference orphaned it as a child nobody could dismiss.
    [self dismissSplitPicker];
    NSInteger otherSlot = 3 - self.snapSlot;
    UIView *hostView = self.view.superview;
    if (!hostView || [self isSnapSlotOccupied:otherSlot]) return;
    __weak typeof(self) weakSelf = self;
    BOOL stacksVertically = hostView.bounds.size.height >= hostView.bounds.size.width;
    BOOL pickerIsFirst = otherSlot == 1;
    UIViewController *pickerVC = [MultitaskManager makeSplitScreenPickerWithExcludingContainer:self.dataUUID stacksVertically:stacksVertically pickerIsFirst:pickerIsFirst onPick:^(NSString * _Nullable container, NSString *bundlePath, NSString *name) {
        [weakSelf splitPickerPickedContainer:container bundlePath:bundlePath slot:otherSlot];
    } onCancel:^{
        [weakSelf cancelSplitPicker];
    }];
    self.splitPickerVC = pickerVC;
    self.splitPickerSlot = otherSlot;
    pickerVC.view.frame = [self snapFrameForSlot:otherSlot];
    pickerVC.view.layer.cornerRadius = LCWindowCornerRadius;
    pickerVC.view.layer.cornerCurve = kCACornerCurveContinuous;
    pickerVC.view.clipsToBounds = YES;
    // Rounded toward this window's half, as the app it waits for
    // will be; the outer corners run off the screen. The picker
    // shapes its own background to these same corners, so system
    // glass there arcs with the panel instead of against it.
    if (stacksVertically) {
        pickerVC.view.layer.maskedCorners = pickerIsFirst
            ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    } else {
        pickerVC.view.layer.maskedCorners = pickerIsFirst
            ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
    }
    // The controller that owns the view the picker lands in, by
    // construction -- never this window's parent read blind, which
    // is the zoom snapshot controller whenever a cover holds this
    // window, and a child of that may not stand in the stage's host.
    UIViewController *parentVC = [self lc_viewControllerOwningView:hostView]
        ?: self.parentViewController ?: self;
    [parentVC addChildViewController:pickerVC];
    // Built fresh each time: alpha 0 before joining the
    // host and first layout forced invisible, so glass and
    // icon cells don't materialize during the fade.
    pickerVC.view.alpha = 0;
    [hostView addSubview:pickerVC.view];
    [pickerVC didMoveToParentViewController:parentVC];
    [pickerVC.view layoutIfNeeded];
    // The picker fades in over the desktop behind the empty half.
    [UIView animateWithDuration:0.25 animations:^{
        pickerVC.view.alpha = 1;
    }];
}

- (void)dismissSplitPicker {
    UIViewController *pickerVC = self.splitPickerVC;
    if (!pickerVC) return;
    self.splitPickerVC = nil;
    self.splitPickerSlot = 0;
    [pickerVC willMoveToParentViewController:nil];
    [UIView animateWithDuration:0.2 animations:^{
        pickerVC.view.alpha = 0;
    } completion:^(BOOL finished) {
        [pickerVC.view removeFromSuperview];
        [pickerVC removeFromParentViewController];
    }];
}

/// The picker was cancelled with the other half still
/// empty: rather than leaving this window in its half over
/// the desktop, it takes the whole screen, in the same
/// order a partner promoted by the other half leaving
/// does — maximize, then drop the slot, then corners and
/// divider. frameBeforeSnap survives maximizeWindow while
/// a slot is held, so 小窗 still returns to the small
/// window. If the other half has since been filled, or
/// this window is not in a half any more, cancelling only
/// dismisses the picker.
- (void)cancelSplitPicker {
    [self dismissSplitPicker];
    if (self.snapSlot == 0 || self.isMaximized) return;
    if ([self windowInSnapSlot:3 - self.snapSlot]) return;
    [self maximizeWindow];
    self.snapSlot = 0;
    [self refreshSplitDivider];
}

- (void)splitPickerPickedContainer:(NSString *)container bundlePath:(NSString *)bundlePath slot:(NSInteger)slot {
    [self dismissSplitPicker];
    // Already running: its window moves into the half.
    if (container.length > 0) {
        for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
            if (other != self && [other.dataUUID isEqualToString:container]) {
                [other snapToSlot:slot showPicker:NO];
                return;
            }
        }
    }
    // Otherwise it opens there: the pending slot puts the new
    // window straight into the half.
    [MultitaskManager requestPendingSplitSlot:slot];
    [MultitaskManager launchSplitScreenCandidateWithBundlePath:bundlePath container:container];
}

// Back to the floating small window: the frame from before it
// snapped or maximized, or a default centred small window when
// there is none. The menu's 小窗 is the green dot's shrink by
// another name and runs the same mechanism whole: the
// transition flag before the flips, one animation block
// writing frame, handle, corners, insets, the guest's one
// settings push and the capsule's dots together, and a
// completion that rewrites none of them. Only the door
// differs -- this one always lands floating (a split partner
// is promoted first), where the green dot returns a half to
// its half.
- (void)restoreSmallWindow {
    // Leaving maximized clears any minimized word at the
    // setter below, so video resumes in the small window.
    if (self.zoomSnapshotVC) {
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf restoreSmallWindow];
        }];
        return;
    }
    if (self.isStashed) {
        [self unstashAnimated:NO];
    }
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    self.splitLinkagePartnerUUID = nil;
    // Shrinking out of a half: the other half takes the whole
    // screen (unless this window is only floating to make room
    // for another window snapping into its half).
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    self.isWindowFrameTransitioning = YES;
    NSUInteger generation = ++self.lc_windowFrameTransitionGeneration;
    self.snapSlot = 0;
    self.isMaximized = NO;
    CGRect frame = self.frameBeforeSnap;
    if (CGRectIsEmpty(frame)) {
        BOOL isLandscape = UIInterfaceOrientationIsLandscape(UIApp.statusBarOrientation);
        CGSize size = isLandscape ? CGSizeMake(423, 320 + LCWindowTopStripHeight) : CGSizeMake(320, 423 + LCWindowTopStripHeight);
        CGPoint center = self.view.superview ? self.view.superview.center : self.view.center;
        frame = CGRectMake(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height);
        if (!isLandscape) {
            // The same measured offset as a first-open
            // small window (see setupDecoratedView).
            frame.origin.x -= 2.7;
            frame.origin.y -= 10.8;
        }
    }
    frame = [self lc_clampedFloatingFrame:frame];
    if (self.view.superview.subviews.lastObject != self.view) {
        [self.view.superview bringSubviewToFront:self.view];
    }
    [self refreshSplitDivider];
    // The guest told its new size inside the animation, not
    // debounced into it (see maximizeWindow).
    self.appSceneVC.shouldSkipDebounceOnce = YES;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:LCWindowTransitionDuration delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        if (!CGRectEqualToRect(self.view.frame, frame)) {
            self.view.frame = frame;
        }
        self.resizeHandle.alpha = 1;
        [self updateWindowCornerMask];
        // The drag strip's inset moves with the frame, as
        // the green shrink writes it.
        self.appSceneVC.additionalSafeAreaInsets =
            UIEdgeInsetsMake(LCWindowTopStripHeight, 0, 0, 0);
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
        // The dots, decided in this block, as the green
        // shrink decides them.
        [self setLightsExpanded:NO animated:NO];
        [self.view layoutIfNeeded];
    } completion:^(BOOL finished) {
        // Reversed mid-flight: the successor transition
        // owns the flag, the capsule and the landing. The
        // landed frame is remembered, nothing rewritten.
        if (self.lc_windowFrameTransitionGeneration != generation) return;
        self.isWindowFrameTransitioning = NO;
        [self updateOriginalFrame];
        [self refreshSplitDivider];
        [[MultitaskDockManager shared] updateStatusBarFix];
    }];
}

// The window's mode, noted where it changes: the green dot before
// the app's desktop name (HomeIconDots) stands exactly while the
// window is a small one, and entering or leaving a split half —
// by the picker, a drag, a partner closing — refreshed nothing
// before, so a dot read only on the dock's other refreshes would
// have outlived the mode it named. Both setters ask for that same
// refresh on a real change and nothing more; it reads the windows
// on the next turn of the main run loop, so a change that sets the
// slot and the maximized flag together is read once, settled, and
// a mode that did not change costs nothing. Init writes the ivars
// directly, before the window is in the dock's list; being added
// there runs the refresh that first reads it.

- (void)setIsMaximized:(BOOL)isMaximized {
    if (_isMaximized == isMaximized) return;
    _isMaximized = isMaximized;
    // The minimized word's whole scope, at the one funnel every
    // form change passes: it may stand only while the window is
    // maximized and has left the foreground. Leaving maximized
    // by any door -- green dot, split half, restore-small, the
    // reopen-form setting on a hidden window -- clears it here,
    // so a small/split window always keeps playing, video
    // included, and a maximized pause resumes on conversion.
    // Entering maximized sends nothing: only a later maximized
    // leave commits the pause.
    if (!isMaximized) {
        [self lc_signalGuestMinimized:NO];
    }
    // Leaving full screen by any door that flips this flag
    // (green dot, split half, a partner restored): a host this
    // window turned landscape for its guest turns back, or the
    // small window and the desktop stand landscape under a
    // portrait lock. The guest's standing ask is remembered,
    // so maximizing again re-issues it.
    if (!isMaximized) {
        [self lc_restoreHostOrientationIfForced:@"window left full screen"];
    }
    [[MultitaskDockManager shared] refreshWindowVisibility];
    [[MultitaskDockManager shared] noteKeepAwakeInputsChanged];
}

- (void)setSnapSlot:(NSInteger)snapSlot {
    if (_snapSlot == snapSlot) return;
    _snapSlot = snapSlot;
    [[MultitaskDockManager shared] refreshWindowVisibility];
    [[MultitaskDockManager shared] noteKeepAwakeInputsChanged];
}


@end
