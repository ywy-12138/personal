#import "DecoratedAppSceneViewController+Internal.h"

@implementation DecoratedAppSceneViewController (TrafficLights)

#pragma mark - Landscape suppression

/// The host standing landscape -- a full-screen guest's video
/// turned it, or the phone itself did -- stands the capsule
/// down whole: not shown and not answering, so no tap, press,
/// menu row or clock tap can switch this window between full
/// screen and small while landscape stands. Turning back to
/// portrait restores the capsule closed, exactly where it
/// always stands. Read off the window scene the capsule is
/// actually in (the zoom cover's scene is the host's), falling
/// back to the status bar's orientation for a window off stage,
/// whose next visibility pass then already agrees with the
/// glass it returns to. A guest merely asking landscape inside
/// a portrait host suppresses nothing: the capsule is the
/// host's chrome, and the host is what turned.
- (BOOL)lc_lightsSuppressedForLandscape {
    UIWindowScene *scene = self.view.window.windowScene;
    UIInterfaceOrientation orientation = scene
        ? scene.interfaceOrientation : UIApp.statusBarOrientation;
    return UIInterfaceOrientationIsLandscape(orientation);
}

/// Inside a windowed rotation's alongside block. The turned
/// host's own bounds name the target class -- the standing
/// interface orientation can still name the old one here --
/// and alpha is the animatable share: hidden flips whole
/// whenever it is written, so it waits for the completion's
/// updateLightsVisibility. A capsule coming back was stood
/// at alpha 0, unhidden, when the turn registered, so this
/// write fades it in on the turn's curve; one going down
/// fades out the same way, collapsed and not answering
/// from the turn's first frame.
- (void)lc_applyLightsWindowedRotationAlongside {
    if (!self.lightsView || self.isStashed) return;
    CGRect hostBounds = self.view.superview.bounds;
    BOOL suppressed = hostBounds.size.width > hostBounds.size.height;
    if (suppressed) {
        [self cancelLightsAutoDismiss];
        [self clearTrafficLightPressHighlights];
        [self setLightsExpanded:NO animated:NO];
        if (self.lightsView.hidden) self.lightsView.hidden = NO;
        if (self.lightsView.userInteractionEnabled) {
            self.lightsView.userInteractionEnabled = NO;
        }
        [self lc_setLightsAlpha:0];
        return;
    }
    if (self.lightsView.hidden) self.lightsView.hidden = NO;
    if (!self.lightsView.userInteractionEnabled) {
        self.lightsView.userInteractionEnabled = YES;
    }
    [self lc_setLightsAlpha:1];
    [self layoutTrafficLightsAnimated:NO];
}

#pragma mark - Capsule alpha, one writer

/// The one write of the capsule's alpha (see the
/// declaration): a capsule held clear of a flight back
/// from its icon is never raised by a passing visibility
/// or rotation write -- only its landing, or whatever
/// supersedes the flight, releases it. Lowering always
/// runs: landscape stands it down mid-flight too, and
/// the release then leaves it down.
- (void)lc_setLightsAlpha:(CGFloat)alpha {
    if (!self.lightsView) return;
    if (self.lc_lightsHeldForFlight && alpha > 0) return;
    // The standing value writes nothing: visibility and
    // rotation passes ask for the alpha already standing
    // several times a landing, and each write invalidated
    // the capsule's glass backdrop behind it.
    if (self.lightsView.alpha == alpha) return;
    self.lightsView.alpha = alpha;
}

/// A small window flying back from its icon deforms
/// (genie) or scales (quick bar) whole, capsule and
/// resident glass included: stretched glass over a
/// pouring window is the one thing that must not show,
/// so the capsule stands at alpha 0 for the trip. The
/// glass itself is untouched -- no effect re-assigned,
/// no second glass, its frame and alpha stay the
/// layout's -- the capsule simply is not there until
/// the window stands whole again.
- (void)lc_holdLightsForFlight {
    // Lowered through the one writer first, then held:
    // from here its guard refuses every raise but the
    // release's.
    [self lc_setLightsAlpha:0];
    self.lc_lightsHeldForFlight = YES;
}

/// The flight landed or was superseded, so the hold ends
/// here and nowhere else. Animated is a landing: the
/// capsule fades in over the settled window, one
/// animation on the one alpha. Unanimated is a takeover
/// (minimize, close, plain restore, the dock): the
/// capsule is put back whole in that breath, unseen or
/// riding whatever animation the takeover runs. Either
/// way landscape or the stash keeps it down -- the
/// release never stands a capsule up against them.
- (void)lc_releaseLightsAfterFlightAnimated:(BOOL)animated {
    [self lc_releaseLightsAfterFlightAnimated:animated duration:0.25];
}

- (void)lc_releaseLightsAfterFlightAnimated:(BOOL)animated
                                   duration:(NSTimeInterval)duration {
    if (!self.lc_lightsHeldForFlight) return;
    self.lc_lightsHeldForFlight = NO;
    CGFloat target = ([self lc_lightsSuppressedForLandscape] || self.isStashed)
        ? 0 : 1;
    if (!animated || UIAccessibilityIsReduceMotionEnabled()
            || target == 0) {
        [self lc_setLightsAlpha:target];
        return;
    }
    [UIView animateWithDuration:duration delay:0
                        options:UIViewAnimationOptionCurveEaseOut
                               | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        [self lc_setLightsAlpha:target];
    } completion:nil];
}

#pragma mark - Window menu

// The long-press menu on the capsule, as Ncontainer's screenshot:
// titled "App name (PID: n)", then full screen / the halves /
// small window as the current state calls for, copy PID, picture
// in picture, and the scale slider. Built fresh each time it
// opens, so the PID, the state and the scale are current.
- (NSArray<UIMenuElement *> *)windowMenuElements {
    if (!self.appSceneVC.isAppRunning) {
        UIAction *terminated = [UIAction actionWithTitle:NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", nil) image:nil identifier:nil handler:^(UIAction * _Nonnull action) {}];
        terminated.attributes = UIMenuElementAttributesDisabled;
        return @[terminated];
    }
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    // No full-screen/small-window switch while landscape stands
    // (see lc_lightsSuppressedForLandscape): the rows are not
    // offered, and a menu already up when the host turned
    // landscape finds its handler refusing the same switch.
    if (!self.isMaximized && ![self lc_lightsSuppressedForLandscape]) {
        [items addObject:[UIAction actionWithTitle:@"全屏" image:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"] identifier:nil handler:^(UIAction * _Nonnull action) {
            if (![weakSelf lc_lightsSuppressedForLandscape]) {
                [weakSelf maximizeWindow];
            }
        }]];
    }
    if ((self.isMaximized || self.snapSlot != 0)
        && ![self lc_lightsSuppressedForLandscape]) {
        [items addObject:[UIAction actionWithTitle:@"小窗" image:[UIImage systemImageNamed:@"pip"] identifier:nil handler:^(UIAction * _Nonnull action) {
            if (![weakSelf lc_lightsSuppressedForLandscape]) {
                [weakSelf restoreSmallWindow];
            }
        }]];
    }
    // The halves: top/bottom in portrait, left/right in landscape.
    // Picking one puts this window there and offers the apps for
    // the other half.
    [items addObject:[UIAction actionWithTitle:@"上半屏" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction * _Nonnull action) {
        [weakSelf snapToSlot:1 showPicker:YES];
    }]];
    [items addObject:[UIAction actionWithTitle:@"下半屏" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction * _Nonnull action) {
        [weakSelf snapToSlot:2 showPicker:YES];
    }]];
    [items addObject:[UIAction actionWithTitle:@"lc.multitask.copyPid".loc image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction * _Nonnull action) {
        UIPasteboard.generalPasteboard.string = @(weakSelf.appSceneVC.pid).stringValue;
    }]];
    [items addObject:[UIAction actionWithTitle:@"lc.multitask.enablePip".loc image:[UIImage systemImageNamed:@"pip.enter"] identifier:nil handler:^(UIAction * _Nonnull action) {
        AppSceneViewController *appSceneVC = weakSelf.appSceneVC;
        if ([PiPManager.shared isPiPWithVC:appSceneVC]) {
            [PiPManager.shared stopPiP];
        } else {
            [PiPManager.shared startPiPWithVC:appSceneVC];
        }
    }]];
    [items addObject:[UICustomViewMenuElement elementWithViewProvider:^UIView *(UICustomViewMenuElement *element) {
        NSString *title = [NSString stringWithFormat:@"%@ %.2f", @"lc.multitask.scale".loc, weakSelf.scaleRatio];
        return [weakSelf scaleSliderViewWithTitle:title min:0.5 max:2.0 value:weakSelf.scaleRatio stepInterval:0.01];
    }]];
    return items;
}

/// The window menu itself, built fresh for the press that
/// opens it, in every window state the same title, rows and
/// slider.
- (UIMenu *)windowMenu {
    NSString *title = [NSString stringWithFormat:@"%@ (PID: %d)", self.title ?: @"", self.pid];
    return [UIMenu menuWithTitle:title children:[self windowMenuElements]];
}

/// The menu is coming up: the controls are held for its
/// life, in every window state the same way.
- (void)lightsMenuWillDisplay {
    // Using the menu is interacting with the controls: no timed
    // first-open collapse while it is up.
    [self cancelLightsAutoDismiss];
    self.lightsMenuUp = YES;
    // The long press already cancelled the button's touch, which
    // unlit its dot; unlight once more here, so the capsule never
    // stands over its menu with a dot still bright from the press
    // that opened it.
    [self clearTrafficLightPressHighlights];
    [self raiseWindowForTouch];
}

#pragma mark - The capsule's control menu

/// The long press begins wherever the capsule stands -- it
/// is the press's one recognition now -- but never under a
/// menu already up. A standing anchor button is NOT a
/// reason to refuse: an anchor whose presentation the
/// system declined reports neither menu callback, so it
/// stands forever, and gating on it here meant the handler
/// that takes a stale anchor back (lightsCapsuleLongPressed:)
/// could never run again -- one declined menu, in full
/// screen above all where the anchor rides inside the zoom
/// cover, and every later long press did nothing at all.
/// The handler sorts a stale anchor from a live one by
/// lightsMenuUp, which is the state that actually says a
/// menu stands.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != self.lightsMenuLongPress) return YES;
    return !self.lightsMenuUp && self.lightsView.window != nil
        && ![self lc_lightsSuppressedForLandscape];
}

/// A finger landing on the capsule stops its shrink timer
/// where it stands. The timer was only cancelled when the
/// menu handler ran, 0.4s in; a timer firing inside that
/// window shrank the capsule under the resting finger --
/// full screen the frame travels some 15 points between
/// expanded and closed, past the press's 12-point
/// allowable movement -- and the long press failed whole,
/// sometimes, on the timer's schedule rather than the
/// hand's. Cancelling at touch-down costs a tap nothing:
/// expanding by hand already cancels the same timer, and
/// an outside touch re-arms the shrink as it always did.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.lightsMenuLongPress) {
        [self cancelLightsAutoDismiss];
    }
    return YES;
}

/// And nothing beside it may keep it from beginning: the
/// order the system asks recognizers in is not documented,
/// and a recognizer that began first -- an edge strip's, a
/// drag's -- would ordinarily fail this one, a long press
/// that did nothing at all. Running beside them costs
/// nothing, since a finger still enough for this press is
/// travelling for none of them. The closed capsule's expand
/// tap is the one exception: it must still lose to the long
/// press, or lifting the finger that opened the menu would
/// expand the capsule under it.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // The capsule's press runs beside anything but the
    // closed capsule's expand tap, as in #97: narrowing
    // this to the strip's drag alone let whichever
    // recognizer began first -- the window-level touch
    // observer on touch-down, an edge strip's -- fail the
    // menu press before its 0.4 seconds ran out, a long
    // press that did nothing. The strip's pan is the
    // opposite: beside the capsule's press only, never
    // beside a desktop scroll or menu, so dragging the
    // window cannot also page the desktop under it.
    if (gestureRecognizer == self.lightsMenuLongPress) {
        return otherGestureRecognizer != self.lightsTapGesture;
    }
    return gestureRecognizer == self.topStripGesture
        && otherGestureRecognizer == self.lightsMenuLongPress;
}

/// The strip and the capsule own their ground. The desktop's
/// icon menus and pick-up presses are driven by recognizers
/// outside this window that still see a stationary press on
/// the strip, and simultaneity granted from their side let
/// the icon's menu win after its half second even though
/// hit-testing had given the touch to the window. Every other
/// recognizer therefore waits for the strip's drag or the
/// capsule's menu press to fail;
/// either beginning fails it. No class filter: the menu
/// recognizer is not a plain long-press subclass, which is
/// why filtering on that class let it through. The
/// window-level touch observer is exempt: it only reports
/// the touch so other windows' controls can shrink. And
/// only recognizers outside this window wait: one inside
/// it (a button's own, the scrim's tap, an edge strip's)
/// is this window's own business and must never be held
/// for the strip's pan to fail, which for a stationary
/// finger is not until it lifts.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer != self.topStripGesture
        && gestureRecognizer != self.lightsMenuLongPress) {
        return NO;
    }
    UIView *otherView = otherGestureRecognizer.view;
    if (otherGestureRecognizer == self.topStripGesture
        || otherGestureRecognizer == self.lightsMenuLongPress
        || [otherView isKindOfClass:UIWindow.class]
        || (otherView && [otherView isDescendantOfView:self.view])) {
        return NO;
    }
    return YES;
}

/// The other half of the same agreement, asked from this
/// side: the strip and the capsule wait for nobody. Both
/// answers must agree, or the failure requirement above is
/// set up only when the system happens to ask that way
/// first.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

/// How far the capsule grows for its menu, by state.
- (CGFloat)lightsMenuLiftScale {
    return self.lightsExpanded ? LCLightsMenuLiftScaleExpanded : LCLightsMenuLiftScaleClosed;
}

/// And the peak it swells to first, before the rebound onto that
/// size (see the constants above for the geometry).
- (CGFloat)lightsMenuLiftPeakScale {
    return self.lightsExpanded ? LCLightsMenuLiftPeakScaleExpanded : LCLightsMenuLiftPeakScaleClosed;
}

/// The grown capsule, written in one place: the scale about its
/// centre (a transform, so the glass, dots and glyphs grow as
/// the one real capsule, live, with no snapshot and no second
/// blur) and the shadow's path at the bounds it now has.
- (void)applyLightsMenuLift {
    if (!self.lightsView) return;
    CGFloat scale = [self lightsMenuLiftScale];
    CGAffineTransform lift = CGAffineTransformMakeScale(scale, scale);
    if (!CGAffineTransformEqualToTransform(self.lightsView.transform, lift)) {
        self.lightsView.transform = lift;
    }
    // Layout under the menu re-applies the lift on every
    // pass: the shadow path is rebuilt only where the
    // bounds it was built for have actually changed, not
    // re-rasterized per pass.
    CGPathRef standingPath = self.lightsView.layer.shadowPath;
    if (!standingPath
        || !CGRectEqualToRect(CGPathGetBoundingBox(standingPath),
                              self.lightsView.bounds)) {
        self.lightsView.layer.shadowPath =
            [UIBezierPath bezierPathWithRoundedRect:self.lightsView.bounds
                                       cornerRadius:self.lightsView.bounds.size.height / 2].CGPath;
    }
}

/// The capsule grows as the press lands, wherever it
/// stands, as a plain interaction grew its copy: at the haptic,
/// not on the way to it, so a tap, a button's press light and
/// the closed capsule's expand are never touched by this. It
/// swells past its grown size and shrinks back onto it, the
/// glass rebound of a lifted copy, rather than growing straight
/// there: the peak is a named keyframe because no one spring
/// aimed at so short a travel can overshoot visibly without
/// wobbling (see the constants above). The swell eases out --
/// quick off the press, slowing into the peak -- and the rebound
/// eases both ways, leaving the peak gently and landing on the
/// grown size without a second crossing, as the dots' own pop is
/// timed. The shadow deepens a touch past its resting weight at
/// the same peak, so the capsule reads lifted highest where it
/// stands fattest. Two bounded keyframe animations on the one
/// real capsule; nothing runs per frame, no snapshot or second
/// blur is taken, and nothing is left resident once it is
/// lowered.
- (void)liftLightsCapsuleForMenu {
    if (!self.lightsView || self.lightsMenuLifted) return;
    self.lightsMenuLifted = YES;
    // The dot under the finger unlights as it lifts, as under
    // the interaction's own copy; the tap's fade is a different
    // path and is left alone by the clear, as always.
    [self clearTrafficLightPressHighlights];
    if (self.view.subviews.lastObject != self.lightsView) {
        [self.view bringSubviewToFront:self.lightsView];
    }
    CALayer *layer = self.lightsView.layer;
    if (!CGColorEqualToColor(layer.shadowColor, UIColor.blackColor.CGColor)) {
        layer.shadowColor = UIColor.blackColor.CGColor;
    }
    if (!CGSizeEqualToSize(layer.shadowOffset, CGSizeMake(0, 6))) {
        layer.shadowOffset = CGSizeMake(0, 6);
    }
    if (layer.shadowRadius != 12) layer.shadowRadius = 12;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [self applyLightsMenuLift];
        layer.shadowOpacity = 0.22;
        return;
    }
    // The grown capsule is the model from the first frame -- the
    // anchor, the layout that holds the transform out of itself
    // and every way out already speak that size -- and the
    // keyframes carry only the trip there, rest to peak to grown.
    // Both animations share their times and curves, so the shadow
    // cannot peak beside the capsule it belongs to. Rest is where
    // the capsule provably stands: a menu up, or one still
    // dismissing with its anchor standing, refuses the press that
    // would lift it again.
    [self applyLightsMenuLift];
    layer.shadowOpacity = 0.22;
    NSArray<NSNumber *> *keyTimes = @[@0.0, @(LCLightsMenuLiftPeakShare), @1.0];
    NSArray<CAMediaTimingFunction *> *curves = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]
    ];
    CAKeyframeAnimation *lift = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    lift.values = @[@1.0, @([self lightsMenuLiftPeakScale]), @([self lightsMenuLiftScale])];
    lift.keyTimes = keyTimes;
    lift.timingFunctions = curves;
    lift.duration = LCLightsMenuLiftDuration;
    [layer addAnimation:lift forKey:@"lcLightsMenuLift"];
    CAKeyframeAnimation *shadow = [CAKeyframeAnimation animationWithKeyPath:@"shadowOpacity"];
    shadow.values = @[@0.0, @0.26, @0.22];
    shadow.keyTimes = keyTimes;
    shadow.timingFunctions = curves;
    shadow.duration = LCLightsMenuLiftDuration;
    [layer addAnimation:shadow forKey:@"lcLightsMenuShadow"];
}

/// And home again, on every way out: the menu ending (a row
/// picked, a tap outside, rotation taking the presentation
/// away) hands over the system's own dismissal animator, so
/// the capsule settles in the menu's own timing instead of
/// beside it; a presentation the system declined has no
/// animator and gets a plain settling spring. No rebound is
/// drawn on the way home: the menu's own dismissal is the motion
/// there, a row may be moving the window under it, and a capsule
/// bouncing on a clock of ours beside either would read as a
/// second animation rather than the glass settling. The state
/// is cleared before either runs, and layout holds the
/// transform out of itself for as long as one stands (see
/// layoutTrafficLightsAnimated:); the completion
/// writes identity once more, so an animator that never ran
/// its animations cannot leave the capsule grown.
- (void)lowerLightsCapsuleFromMenuWithAnimator:(id<UIContextMenuInteractionAnimating>)animator {
    if (!self.lightsMenuLifted) return;
    self.lightsMenuLifted = NO;
    CALayer *layer = self.lightsView.layer;
    // A menu gone inside the lift's own 0.48 seconds -- a quick
    // tap outside, a presentation taken away -- finds the capsule
    // still travelling, perhaps at its peak. The keyframes come
    // off and the model is put where the glass actually stands,
    // scale and shadow alike, before the dismissal is handed
    // anything: left on, they would override the settle until
    // they ended and then snap; taken off bare, the capsule would
    // jump to its grown size first. The transform is only ever a
    // uniform scale here, so its first term is that scale. Settled
    // already, no animation stands and nothing is written.
    CALayer *presentation = layer.presentationLayer;
    CGFloat shadowFrom = presentation ? presentation.shadowOpacity : layer.shadowOpacity;
    if ([layer animationForKey:@"lcLightsMenuLift"]) {
        CGFloat standing = presentation ? presentation.transform.m11 : 0;
        [layer removeAnimationForKey:@"lcLightsMenuLift"];
        if (standing > 0) {
            self.lightsView.transform = CGAffineTransformMakeScale(standing, standing);
        }
    }
    CABasicAnimation *shadow = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
    shadow.fromValue = @(shadowFrom);
    shadow.toValue = @0;
    shadow.duration = 0.25;
    layer.shadowOpacity = 0;
    [layer addAnimation:shadow forKey:@"lcLightsMenuShadow"];
    __weak typeof(self) weakSelf = self;
    void (^changes)(void) = ^{ weakSelf.lightsView.transform = CGAffineTransformIdentity; };
    void (^finish)(void) = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.lightsMenuLifted) return;
        if (!CGAffineTransformIsIdentity(strongSelf.lightsView.transform)) {
            strongSelf.lightsView.transform = CGAffineTransformIdentity;
        }
        if (strongSelf.lightsView.layer.shadowPath) {
            strongSelf.lightsView.layer.shadowPath = NULL;
        }
    };
    if (animator && !UIAccessibilityIsReduceMotionEnabled()) {
        [animator addAnimations:changes];
        [animator addCompletion:finish];
    } else if (UIAccessibilityIsReduceMotionEnabled()) {
        changes();
        finish();
    } else {
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:changes
                         completion:^(BOOL finished) { finish(); }];
    }
}

/// About how tall this menu stands, for sorting which side
/// of the capsule its anchor strip goes on and nothing else:
/// the title, a row an action (both at the reader's text
/// size, as the system lays them out), the scale slider's
/// fixed custom view (its label, 40 of slider, its padding),
/// and the menu's own padding. Built from the menu actually
/// being presented, so a split half's extra row and a
/// terminated app's one row sort themselves. An estimate is
/// all UIKit leaves us: a control menu's direction has no
/// public say and its rect is the system's, so the strip is
/// placed where this height fits and the log below says what
/// was sorted, for the device to judge.
- (CGFloat)lightsMenuEstimatedHeight:(UIMenu *)menu {
    UIFontMetrics *metrics = [UIFontMetrics defaultMetrics];
    CGFloat height = [metrics scaledValueForValue:34] + 16;
    for (UIMenuElement *element in menu.children) {
        height += [element isKindOfClass:UICustomViewMenuElement.class]
            ? 76 : [metrics scaledValueForValue:44];
    }
    return height;
}

/// The long press landed, wherever the capsule stands: it
/// grows where it stands and the same menu comes up clear of
/// it, as a system control menu anchored to a thin clear
/// strip, so nothing of the system's is lifted, clamped or
/// relocated (see LCLightsMenuButton).
///
/// The strip's side is the whole of the direction handling,
/// because it is the whole of what UIKit gives us: a control
/// menu morphs out of its control toward the room it has --
/// down from the strip where it fits below, up from it where
/// it does not -- and no public API names a direction. So
/// the strip stands the accepted 12 points under the grown
/// capsule where the menu's estimated height fits in the
/// safe area below it (full screen, the top half, a small
/// window high or in the middle with room -- geometry
/// identical to the accepted top-band path), 12 points over
/// it where the menu only fits above (the bottom half, a
/// small window low), and on the larger side where it fits
/// neither (landscape, a very large text size), where the
/// system scrolls it in the room there is. Sorting by the
/// menu's height against both sides, not by the capsule's
/// half of the screen, is what keeps a menu that fits below
/// from being sent above and the other way round; the one
/// band no strip can promise is a capsule so near the middle
/// that the menu fits below a strip over it but not below a
/// strip under it, where the system's own choice decides --
/// the log line carries the estimate and both rooms, so a
/// screenshot of that case says exactly how it chose.
/// Sideways the strip keeps the capsule's x and width,
/// clamped on screen (a narrow small window flush right can
/// stand its capsule past the edge); the system keeps the
/// menu itself on screen from there.
- (void)lightsCapsuleLongPressed:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateEnded
        || sender.state == UIGestureRecognizerStateCancelled
        || sender.state == UIGestureRecognizerStateFailed) {
        // The finger left. If no menu ever stood for this
        // press -- the presentation was declined and neither
        // callback will ever come -- take the anchor and the
        // lift back a beat later, so nothing stands stranded
        // over the capsule. The beat is the presentation's:
        // a menu the system held until the touch ended gets
        // its chance to stand first, and lightsMenuUp then
        // keeps this from touching it.
        LCLightsMenuButton *anchor = self.lightsMenuButton;
        if (anchor && !self.lightsMenuUp) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                typeof(self) strongSelf = weakSelf;
                if (!strongSelf || strongSelf.lightsMenuButton != anchor
                    || strongSelf.lightsMenuUp) return;
                LCNavLogF(@"[LCNav] lights menu: anchor taken back, no menu stood maximized=%@",
                          strongSelf.isMaximized ? @"yes" : @"no");
                [strongSelf lowerLightsCapsuleFromMenuWithAnimator:nil];
                [anchor removeFromSuperview];
                strongSelf.lightsMenuButton = nil;
            });
        }
        return;
    }
    if (sender.state != UIGestureRecognizerStateBegan) return;
    UIWindow *window = self.lightsView.window;
    if (self.lightsMenuUp || !window
        || [self lc_lightsSuppressedForLandscape]) return;
    if (self.lightsMenuButton) {
        // A presentation the system declined reported neither
        // callback; its clear anchor is taken back here, at
        // the next press, instead of on a delayed look.
        [self lowerLightsCapsuleFromMenuWithAnimator:nil];
        [self.lightsMenuButton removeFromSuperview];
        self.lightsMenuButton = nil;
    }
    // The controls must not shrink on the first-open timer in
    // the beat between the press and the menu standing.
    [self cancelLightsAutoDismiss];
    // The press a plain interaction would have answered with
    // its own haptic; a menu asked for from code gets none.
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];

    // Sorted before the lift, from the resting frame, in the
    // window's points: a small window's capsule is only
    // placed on the screen by its window's frame, and the
    // safe area the menu must fit is the screen's.
    UIMenu *menu = [self windowMenu];
    CGRect capsule = [self.view convertRect:self.lightsView.frame toView:window];
    CGFloat liftScale = [self lightsMenuLiftScale];
    CGFloat grownHalf = CGRectGetHeight(capsule) * liftScale / 2;
    CGFloat grownTop = CGRectGetMidY(capsule) - grownHalf;
    CGFloat grownBottom = CGRectGetMidY(capsule) + grownHalf;
    CGFloat belowY = grownBottom + LCLightsMenuAnchorGap;
    CGFloat aboveY = grownTop - LCLightsMenuAnchorGap - LCLightsMenuAnchorHeight;
    UIEdgeInsets safe = window.safeAreaInsets;
    CGFloat safeTop = safe.top + 8;
    CGFloat safeBottom = CGRectGetHeight(window.bounds) - safe.bottom - 8;
    CGFloat roomBelow = safeBottom - belowY;
    CGFloat roomAbove = (aboveY + LCLightsMenuAnchorHeight) - safeTop;
    CGFloat estimated = [self lightsMenuEstimatedHeight:menu];
    BOOL menuBelow = roomBelow >= estimated
        || (roomAbove < estimated && roomBelow >= roomAbove);
    CGRect anchor = CGRectMake(CGRectGetMinX(capsule),
                               menuBelow ? belowY : aboveY,
                               CGRectGetWidth(capsule), LCLightsMenuAnchorHeight);
    anchor.origin.x = MIN(MAX(anchor.origin.x, 8),
                          MAX(8, CGRectGetWidth(window.bounds) - 8 - CGRectGetWidth(anchor)));
    anchor.origin.y = MIN(MAX(anchor.origin.y, 0),
                          MAX(0, CGRectGetHeight(window.bounds) - LCLightsMenuAnchorHeight));
    // In this view where the strip stands inside it -- full
    // screen and every menu under a capsule with a window
    // under it, exactly as the accepted path stood it. A
    // strip over the capsule is over the window's own top
    // edge too (the capsule stands a few points inside it),
    // and this view masks to its bounds, so that strip stands
    // in the window itself: clear, touchless, and taken back
    // on every way out below and in dealloc.
    CGRect anchorInView = [self.view convertRect:anchor fromView:window];
    BOOL anchorInOwnView = CGRectContainsRect(self.view.bounds, anchorInView);
    [self liftLightsCapsuleForMenu];
    LCLightsMenuButton *button = [LCLightsMenuButton buttonWithType:UIButtonTypeCustom];
    button.frame = anchorInOwnView ? anchorInView : anchor;
    // Clear, but neither hidden nor faded, and interaction
    // left ON: it is only the rect the menu hangs off, and a
    // source the system considers off screen -- or one that
    // cannot take touches, whose context-menu interaction
    // therefore never begins -- is a menu it may decline to
    // present, or hold until the pressing finger lifts,
    // which is how the small window's menu waited for the
    // release instead of standing at the long press. The
    // strip is 4 points of clear ground beside the capsule
    // and the menu is modal over it; nothing under it is
    // reachable while it stands, and it goes with the menu.
    button.backgroundColor = UIColor.clearColor;
    button.userInteractionEnabled = YES;
    button.isAccessibilityElement = NO;
    button.contextMenuInteractionEnabled = YES;
    button.showsMenuAsPrimaryAction = YES;
    // A menu opening upward is otherwise listed in reverse,
    // first row nearest the capsule and the slider at the
    // top; the capsule's menu reads the same way in every
    // window state instead. Downward this changes nothing.
    if (@available(iOS 16.0, *)) {
        button.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
    }
    button.menu = menu;
    __weak typeof(self) weakSelf = self;
    button.menuWillDisplay = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        // The capsule, the strip and the sorting, in the
        // window's own points: if the menu ever stands over a
        // button, this line and a screenshot say which side
        // the system chose against what room, instead of the
        // next round guessing.
        LCNavLogF(@"[LCNav] lights menu: control menu up %@, capsule %.0f,%.0f %.0fx%.0f scale %.2f grown %.0f..%.0f anchor %.0f,%.0f %.0fx%.0f inOwnView=%@ estimated %.0f roomBelow %.0f roomAbove %.0f safeTop %.0f maximized=%@ slot=%ld expanded=%@",
                  menuBelow ? @"below" : @"above",
                  capsule.origin.x, capsule.origin.y,
                  capsule.size.width, capsule.size.height,
                  liftScale, grownTop, grownBottom,
                  anchor.origin.x, anchor.origin.y,
                  anchor.size.width, anchor.size.height,
                  anchorInOwnView ? @"yes" : @"no",
                  estimated, roomBelow, roomAbove,
                  strongSelf.lightsView.window.safeAreaInsets.top,
                  strongSelf.isMaximized ? @"yes" : @"no",
                  (long)strongSelf.snapSlot,
                  strongSelf.lightsExpanded ? @"yes" : @"no");
        [strongSelf lightsMenuWillDisplay];
    };
    button.menuWillEnd = ^(id<UIContextMenuInteractionAnimating> animator) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        // Nothing to re-arm: expanded controls stay until
        // something else is touched. The capsule settles in
        // the dismissal's own timing, whichever way the menu
        // went -- a row that moves the window included: layout
        // through the move never meets the transform (see
        // layoutTrafficLightsAnimated:), and this lands it
        // identity either way.
        strongSelf.lightsMenuUp = NO;
        [strongSelf lowerLightsCapsuleFromMenuWithAnimator:animator];
        // The anchor outlives the dismissal it is anchoring,
        // then goes, from this view or the window alike:
        // between menus nothing of this stands anywhere, so
        // no snapshot, layout pass or hit test ever meets it.
        LCLightsMenuButton *ending = strongSelf.lightsMenuButton;
        void (^removeAnchor)(void) = ^{
            typeof(self) owner = weakSelf;
            if (owner.lightsMenuButton == ending) owner.lightsMenuButton = nil;
            [ending removeFromSuperview];
        };
        if (animator) {
            [animator addCompletion:removeAnchor];
        } else {
            dispatch_async(dispatch_get_main_queue(), removeAnchor);
        }
    };
    self.lightsMenuButton = button;
    [(anchorInOwnView ? self.view : (UIView *)window) addSubview:button];
    // The one public way to ask a control for its menu: its
    // primary action is the menu, set above. Asked on the
    // next turn of the run loop, not inside the recognizer's
    // began: in that same turn the pressing touch is still
    // being cancelled out of the button under the finger,
    // and a menu asked for mid-cancellation is a menu the
    // system queues behind the touch -- standing only when
    // the finger lifts, a beat the hand reads as the menu
    // answering the release, not the long press. One turn
    // later the cancellation has landed, the finger is
    // still down, and the menu stands at the press, as a
    // plain context-menu interaction's does. The anchor is
    // re-read then, so a press superseded meanwhile asks
    // for nothing.
    LCNavLogF(@"[LCNav] lights menu: long press began maximized=%@ expanded=%@ anchorInOwnView=%@",
              self.isMaximized ? @"yes" : @"no",
              self.lightsExpanded ? @"yes" : @"no",
              anchorInOwnView ? @"yes" : @"no");
    __weak typeof(self) weakAnchorSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakAnchorSelf;
        if (!strongSelf || strongSelf.lightsMenuButton != button
            || strongSelf.lightsMenuUp) return;
        [button performPrimaryAction];
    });
    // A presentation the system declined reports neither
    // callback; the clear anchor is taken back when this
    // press ends (above) or at the next long press.
}


#pragma mark - Traffic-light capsule

// One traffic-light button: a solid dot with no glyph, centred in
// its slot by layoutTrafficLightsAnimated:.
- (UIButton *)trafficLightButtonWithColor:(UIColor *)color action:(SEL)action {
    UIButton *button = [LCTrafficLightButton buttonWithType:UIButtonTypeCustom];
    // Load-bearing tint, as on the capsule itself: the button's
    // whole hit frame must claim its touches over the guest,
    // not just the dot drawn in its middle.
    button.backgroundColor = LCChromeClaimColor();
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
    dot.backgroundColor = color;
    dot.layer.cornerRadius = 3;
    dot.layer.cornerCurve = kCACornerCurveContinuous;
    dot.userInteractionEnabled = NO;
    // The press light, inside the dot and clear at rest: it
    // scales with the dot's pop, the glyph (a sibling added
    // later) stays dark on top of it, and the layout keeps its
    // frame and radius the dot's own. Three clear 18pt circles
    // for the window's life; nothing draws while they rest.
    UIView *pressLight = [[UIView alloc] initWithFrame:dot.bounds];
    pressLight.backgroundColor = UIColor.whiteColor;
    pressLight.alpha = 0;
    pressLight.layer.cornerRadius = 3;
    pressLight.layer.cornerCurve = kCACornerCurveContinuous;
    pressLight.userInteractionEnabled = NO;
    [dot addSubview:pressLight];
    [button addSubview:dot];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    // The press light, apart from the tap itself: bright the
    // moment the finger lands (or slides back in), home the
    // moment it slides out or is cancelled -- the long press
    // that opens the capsule's menu cancels the button's
    // touch, so the menu never fights it. Touch-up-inside is
    // deliberately NOT a release here: the tap handler fades
    // the light out instead (see there for why an instant
    // release was invisible on device). The tap above keeps
    // its own timing untouched: pop and action still run on
    // touch-up-inside, the window moving at once.
    [button addTarget:self action:@selector(trafficLightButtonPressed:)
     forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [button addTarget:self action:@selector(trafficLightButtonReleased:)
     forControlEvents:UIControlEventTouchUpOutside
                      | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    return button;
}

// iPadOS's press: the dot under the finger brightens at once
// and stays bright while it is held (until the long press's
// menu cancels the touch). Only the pressed dot, and only
// expanded -- closed, the buttons take no touches at all.
//
// Why the first version showed nothing on device, from the
// code alone: the light lived only while the finger was down
// and was removed in the touch-up-inside turn, but an 18pt
// dot is wholly under the finger that presses it, so no
// uncovered frame of it was ever drawn -- and on the next
// turn the action collapsed the capsule (green), pictured
// the window (red) or hid it (yellow), each already unlit.
// The touch path itself is clean: the capsule's hit test
// hands the touch to the nearest button, the glass is below
// the buttons and takes no touches, the tap recognizer is
// disabled while expanded, the window touch observer delays
// and cancels nothing, and no scroll view stands above. The
// log line below is the one device check of that: a press
// with no line would mean touch-down never arrives, and the
// tap's own fade (trafficLightButtonTapped:) lights the dot
// either way.
- (void)trafficLightButtonPressed:(UIButton *)sender {
    if (!self.lightsExpanded) return;
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficPressLights.count) return;
    // A fade from an earlier tap never dims a fresh press:
    // index first, so the fade's completion sees it superseded
    // and leaves this press alone.
    [self.trafficPressFadeIndexes removeIndex:(NSUInteger)index];
    UIView *light = self.trafficPressLights[index];
    [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
    if (light.alpha != LCTrafficPressLightAlpha) {
        light.alpha = LCTrafficPressLightAlpha;
    }
    // Grow on the way down, not only in the tap's pop: the
    // finger covers the dot, but its rim and glyph show the
    // swell around it. Released/cancelled puts it home; a
    // landed tap resets it before the pop (see there).
    if (!UIAccessibilityIsReduceMotionEnabled()
        && index < (NSInteger)self.trafficDots.count) {
        UIView *dot = self.trafficDots[index];
        [UIView animateWithDuration:0.12 delay:0
                            options:UIViewAnimationOptionCurveEaseOut
                                   | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            dot.transform = CGAffineTransformMakeScale(1.18, 1.18);
            if (index < (NSInteger)self.trafficGlyphs.count) {
                self.trafficGlyphs[index].transform =
                    CGAffineTransformMakeScale(1.18, 1.18);
            }
        } completion:nil];
    }
    LCNavLogF(@"[LCNav] traffic press down index=%ld", (long)index);
}

// The finger slid out, lifted outside or was cancelled (the
// long press's menu): that dot goes home at once. A tap that
// lands fades instead -- see trafficLightButtonTapped:.
- (void)trafficLightButtonReleased:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficPressLights.count) return;
    [self.trafficPressFadeIndexes removeIndex:(NSUInteger)index];
    UIView *light = self.trafficPressLights[index];
    [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
    if (light.alpha != 0) light.alpha = 0;
    if (index < (NSInteger)self.trafficDots.count) {
        UIView *dot = self.trafficDots[index];
        // Already home, model and presentation alike, or
        // Reduce Motion (the press never grew it): no
        // animation to run for a transform already standing.
        BOOL dotHome = CGAffineTransformIsIdentity(dot.transform)
            && (!dot.layer.presentationLayer
                || CATransform3DIsIdentity(dot.layer.presentationLayer.transform));
        if (UIAccessibilityIsReduceMotionEnabled()) {
            if (!CGAffineTransformIsIdentity(dot.transform)) {
                dot.transform = CGAffineTransformIdentity;
            }
            if (index < (NSInteger)self.trafficGlyphs.count
                && !CGAffineTransformIsIdentity(self.trafficGlyphs[index].transform)) {
                self.trafficGlyphs[index].transform = CGAffineTransformIdentity;
            }
        } else if (!dotHome) {
            [UIView animateWithDuration:0.12 delay:0
                                options:UIViewAnimationOptionCurveEaseOut
                                       | UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                self.trafficDots[index].transform = CGAffineTransformIdentity;
                if (index < (NSInteger)self.trafficGlyphs.count) {
                    self.trafficGlyphs[index].transform = CGAffineTransformIdentity;
                }
            } completion:nil];
        }
    }
}

/// The tap landed: the light the finger was covering stands
/// a beat after it lifts, then fades -- the first uncovered
/// frames are the whole effect, and they run beside the pop
/// and the window's own motion, delaying neither. Lit here
/// as well as on touch-down, so the paths that never send a
/// touch-down (the status-bar band sending touch-up-inside
/// alone) light the same. The model alpha stays lit until
/// the fade ends, so the picture red and yellow take of the
/// window on the next turn carries the bright dot into the
/// close/minimize animation; the completion then puts it
/// home. One short opacity animation on one small layer, no
/// timer, nothing running at rest.
- (void)fadeTrafficLightPressAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.trafficPressLights.count) return;
    UIView *light = self.trafficPressLights[index];
    [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
    if (light.alpha != LCTrafficPressLightAlpha) {
        light.alpha = LCTrafficPressLightAlpha;
    }
    [self.trafficPressFadeIndexes addIndex:(NSUInteger)index];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(LCTrafficPressLightAlpha);
    fade.toValue = @0;
    fade.beginTime = [light.layer convertTime:CACurrentMediaTime() fromLayer:nil] + 0.08;
    fade.duration = 0.34;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    fade.fillMode = kCAFillModeBoth;
    fade.removedOnCompletion = NO;
    __weak typeof(self) weakSelf = self;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        typeof(self) strongSelf = weakSelf;
        // Superseded by a fresh press or release (which took
        // the index, then the animation): not ours to unlight.
        if (!strongSelf || ![strongSelf.trafficPressFadeIndexes containsIndex:(NSUInteger)index]
            || ![light.layer animationForKey:@"lcTrafficPressFade"]) return;
        [strongSelf.trafficPressFadeIndexes removeIndex:(NSUInteger)index];
        [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
        light.alpha = 0;
    }];
    [light.layer addAnimation:fade forKey:@"lcTrafficPressFade"];
    [CATransaction commit];
}

/// Every resting dot home at once: the capsule's menu coming
/// up, or the controls changing state under a resting finger
/// (the first-open timer shrinking them, say), where no
/// button event is owed. A dot fading from the tap that
/// caused the state change is left to finish -- the green
/// tap collapses the capsule on the next turn, and clearing
/// it there was half of why the press never showed.
- (void)clearTrafficLightPressHighlights {
    for (NSInteger index = 0; index < (NSInteger)self.trafficPressLights.count; index++) {
        if ([self.trafficPressFadeIndexes containsIndex:(NSUInteger)index]) continue;
        if (self.trafficPressLights[index].alpha != 0) {
            self.trafficPressLights[index].alpha = 0;
        }
    }
}

// A tap on an expanded control gives that colour's dot (and the glyph
// inside it) an iPad-style rubbery pop before the action runs, so red
// closing or yellow minimizing still shows the press.
- (void)trafficLightButtonTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficButtons.count) {
        index = [self.trafficButtons indexOfObject:sender];
    }
    if (index == NSNotFound) return;
    if (!self.lightsExpanded
        || [self lc_lightsSuppressedForLandscape]) return;
    // The control acts on the tap itself: the pop is a flourish on the dot,
    // not a wait before the window closes or minimizes. The action runs on
    // the next turn of the run loop only so the pop has a frame to start in.
    // The press light fades from here, beside the pop and the
    // action below, never in front of either.
    [self fadeTrafficLightPressAtIndex:index];
    if (index < (NSInteger)self.trafficDots.count) {
        if (!CGAffineTransformIsIdentity(self.trafficDots[index].transform)) {
            self.trafficDots[index].transform = CGAffineTransformIdentity;
        }
        if (index < (NSInteger)self.trafficGlyphs.count
            && !CGAffineTransformIsIdentity(self.trafficGlyphs[index].transform)) {
            self.trafficGlyphs[index].transform = CGAffineTransformIdentity;
        }
    }
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        [self bounceTrafficLightAtIndex:index];
    }
    // At once, in this turn: the pop is a layer animation
    // already handed over, and a runloop of waiting here was
    // half the lag the dots were felt to have.
    [self performTrafficLightActionAtIndex:index];
}

- (void)bounceTrafficLightAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.trafficDots.count) return;
    UIView *dot = self.trafficDots[index];
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    // Swell quickly, overshoot smaller than rest, rebound past rest,
    // then settle: the q弹 feel of iPadOS's window controls.
    pop.values = @[@1.0, @1.34, @0.90, @1.08, @1.0];
    pop.keyTimes = @[@0.0, @0.26, @0.50, @0.74, @1.0];
    pop.duration = 0.42;
    pop.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]
    ];
    [dot.layer removeAnimationForKey:@"lcTrafficPop"];
    [dot.layer addAnimation:[pop copy] forKey:@"lcTrafficPop"];
    if (index < (NSInteger)self.trafficGlyphs.count) {
        UIImageView *glyph = self.trafficGlyphs[index];
        if (glyph.alpha > 0.01) {
            [glyph.layer removeAnimationForKey:@"lcTrafficPop"];
            [glyph.layer addAnimation:[pop copy] forKey:@"lcTrafficPop"];
        }
    }
}

- (void)performTrafficLightActionAtIndex:(NSInteger)index {
    // The dots' one door, refused whole in landscape however it
    // was reached -- a button event, the clock band's nearest
    // button, a press that began in portrait and landed after
    // the turn. Close and minimize go with the green switch:
    // the capsule does not answer at all while landscape stands.
    if ([self lc_lightsSuppressedForLandscape]) return;
    if (index == 0) {
        // The red dot is the person's own close: no tombstone
        // stands for this guest afterwards.
        [self closeWindow];
    } else if (index == 1) {
        LCNavLogF(@"[LCNav] yellow dot tap maximized=%@ uuid=%@",
                  self.isMaximized ? @"yes" : @"no", self.dataUUID);
        [self minimizeWindow];
    } else if (index == 2) {
        [self maximizeWindow];
    }
}

// Places the capsule and lays its dots out for the closed or open
// state, with Ncontainer's phone metrics: open 80x32 at (12, 10);
// closed 41x22 at (21, 15) — Ncontainer's iPad closed x, a little
// further left than the phone metrics' 31.5, which sat too far
// in from a small window's corner. A window filling the screen
// or the top half of it keeps the capsule just below the clock:
// its top a few points under the status bar's height, rather
// than a whole status bar plus the floating offset down, so the
// expanded capsule clears the app's own top bar. There the
// closed capsule keeps Ncontainer's phone metric x=31.5
// (plus the leading safe area) instead of aligning with
// the clock (54pt read too far right on device), and the
// expanded capsule sits at x=17: nc's x=12 read too far
// left against the guest's content once expanded, so it
// steps 5pt right and 2pt down from the phone metrics —
// its centre y then matches the closed capsule's, so
// expanding morphs around the same height. The split
// halves use the same x; the bottom half's y is not
// stepped down (no status bar above it). The small
// window's own origin (12, 10) is untouched.
/// The capsule's layout, with the band menu's lift held out of
/// it: while the capsule stands grown, its frame is the grown
/// bounding rect, and comparing or writing a frame through
/// that transform is how a layout pass under the menu -- the
/// slider's scene sync, a row moving the window, rotation --
/// would leave it the wrong size in the wrong place. So the
/// transform comes off, the resting capsule is laid out
/// exactly as always, and the lift goes back on at the bounds
/// it now has. Not lifted, this is the layout and nothing
/// else, which is every pass but the ones under that one menu.
- (void)layoutTrafficLightsAnimated:(BOOL)animated {
    if (!self.lightsView) return;
    // Judged by the transform itself, not the flag: between
    // the menu ending and the system's animator running the
    // settle we handed it, the flag is already down while the
    // capsule still stands grown, and a row that moves the
    // window lays out in exactly that beat.
    CGAffineTransform lift = self.lightsView.transform;
    if (CGAffineTransformIsIdentity(lift)) {
        [self lc_layoutTrafficLightsAnimated:animated];
        return;
    }
    self.lightsView.transform = CGAffineTransformIdentity;
    [self lc_layoutTrafficLightsAnimated:animated];
    if (self.lightsMenuLifted) {
        [self applyLightsMenuLift];
    } else {
        self.lightsView.transform = lift;
    }
}

- (void)lc_layoutTrafficLightsAnimated:(BOOL)animated {
    if (!self.lightsView) return;
    BOOL expanded = self.lightsExpanded;
    CGSize capsuleSize = expanded ? CGSizeMake(80, 32) : CGSizeMake(41, 22);
    CGPoint origin = expanded ? CGPointMake(12, 10) : CGPointMake(21, 15);
    BOOL fillsArea = self.isMaximized || self.snapSlot != 0;
    CGFloat statusBarClearance = 0;
    if (fillsArea) {
        CGFloat windowTop = CGRectGetMinY([self.view convertRect:self.view.bounds toView:nil]);
        UIStatusBarManager *statusBar = self.view.window.windowScene.statusBarManager;
        // Full screen and both split halves: expanded
        // x=17, closed x=31.5 (nc's phone metric),
        // clear of the leading safe area. A maximized
        // window counts wherever its frame's top sits
        // — the safe-area inset can hold it below 1.
        origin.x = (expanded ? 17 : 31.5) + self.view.safeAreaInsets.left;
        if (windowTop < 1 && statusBar && !statusBar.isStatusBarHidden) {
            // Full screen / top half: expanded top =
            // status-bar height - 12, closed = height
            // - 7, just under the clock without
            // touching it. The expanded capsule's
            // centre (height + 4) then matches the
            // closed one's, so the morph grows around
            // one height. The drag strip keeps its
            // old clearance so its touch band does
            // not slide up under the status bar.
            CGFloat stripTop = CGRectGetHeight(statusBar.statusBarFrame) - (expanded ? 8 : 1);
            statusBarClearance = MAX(stripTop - origin.y, 0);
            origin.y = CGRectGetHeight(statusBar.statusBarFrame) - (expanded ? 12 : 7);
        } else if (self.snapSlot != 0 && windowTop >= 1) {
            // Bottom half of a split: no status bar
            // above it, so lift the capsule 4pt
            // toward the divider instead. A floating
            // small window keeps its origin untouched.
            origin.y -= 4;
        }
    }
    CGFloat dotSide = expanded ? 18 : 6;
    CGFloat pitch = expanded ? 24 : 10.25;
    CGFloat inset = expanded ? 7 : 7.25;
    // Built once: this runs on layout passes, and three
    // fresh colours plus an array per pass was pure churn.
    static NSArray<UIColor *> *expandedColors;
    static NSArray<UIColor *> *closedColors;
    static dispatch_once_t colorsOnce;
    dispatch_once(&colorsOnce, ^{
        expandedColors = @[
            [UIColor colorWithRed:1.000 green:0.045 blue:0.096 alpha:1],
            [UIColor colorWithRed:1.000 green:0.790 blue:0.000 alpha:1],
            [UIColor colorWithRed:0.000 green:0.794 blue:0.281 alpha:1],
        ];
        closedColors = @[
            [UIColor colorWithRed:0.878 green:0.451 blue:0.400 alpha:1],
            [UIColor colorWithRed:0.933 green:0.761 blue:0.380 alpha:1],
            [UIColor colorWithRed:0.478 green:0.765 blue:0.380 alpha:1],
        ];
    });
    NSArray<UIColor *> *colors = expanded ? expandedColors : closedColors;
    // The green glyph's direction, before the unchanged-
    // layout return below can skip it: full screen points
    // inward (the tap puts the window back, small or in its
    // half), a small or split window points outward (the
    // tap fills the screen). Two cached images, compared by
    // identity, so a layout pass that changes nothing
    // writes nothing. Mid frame-transition it waits for
    // the landing: the capsule only translates in flight,
    // glyph included, and the direction it lands with is
    // written by the landing's own layout pass.
    if (self.trafficGlyphs.count > 2 && !self.isWindowFrameTransitioning) {
        UIImage *green = LCTrafficGreenGlyph(self.isMaximized);
        if (self.trafficGlyphs[2].image != green) {
            self.trafficGlyphs[2].image = green;
        }
    }
    // The drag strip runs the window's whole top edge under the
    // capsule, full screen nowhere.
    // In the top half the strip sits below the status bar with
    // the capsule, where a finger can actually reach it; the
    // guest's top inset covers both.
    CGRect topStripFrame = CGRectMake(0, statusBarClearance, self.view.bounds.size.width, LCWindowTopStripHeight);
    CGRect capsuleFrame = CGRectMake(origin.x, origin.y, capsuleSize.width, capsuleSize.height);
    // A window frame transition -- maximized to small or
    // back, into a half -- owns the capsule's travel: it
    // only translates, at the size it stands, inside the
    // window's one animation. No size, dot, glyph or
    // glass write runs beside that animation, and the
    // collapse is not started here: where the state is
    // still expanded the landing springs it shut
    // (maximizeWindow's completion), where a caller
    // already collapsed it (the menu's small window, a
    // snap) its spring is taken off whole below, snapped
    // to the closed model in this first frame, rather
    // than left shrinking through the flight as a second
    // animation fighting the window's for the same frame.
    // The resident glass rides as it is: effect assigned
    // once at build, never re-assigned or replaced for a
    // trip. Writes are guarded by inequality, so a pass
    // mid-flight that finds the model already at the
    // target writes nothing and cannot snap the travel.
    if (self.isWindowFrameTransitioning) {
        // A frame transition taking over from a flight
        // back (a partner promoted, a snap): the capsule
        // stands whole for the travel, released here at
        // the one funnel every such transition lays out
        // through, or its hold would outlive the trip it
        // was held for. Inside the window's animation
        // block this alpha rides that same animation.
        [self lc_releaseLightsAfterFlightAnimated:NO];
        if (!expanded) {
            // No arrays built for this: it runs on every
            // layout pass of a frame transition, and the
            // parts and keys it walked were allocated whole
            // each pass. An animation is taken off only
            // where one actually stands.
            static NSArray<NSString *> *capsuleKeys;
            static dispatch_once_t capsuleKeysOnce;
            dispatch_once(&capsuleKeysOnce, ^{
                capsuleKeys = @[@"bounds", @"position", @"opacity",
                                @"backgroundColor", @"cornerRadius"];
            });
            void (^stripPart)(UIView *) = ^(UIView *part) {
                for (NSString *key in capsuleKeys) {
                    if ([part.layer animationForKey:key]) {
                        [part.layer removeAnimationForKey:key];
                    }
                }
            };
            stripPart(self.lightsView);
            if (self.lightsGlassView) stripPart(self.lightsGlassView);
            for (UIView *part in self.trafficButtons) stripPart(part);
            for (UIView *part in self.trafficDots) stripPart(part);
            for (UIView *part in self.trafficGlyphs) stripPart(part);
        }
        self.hasLaidOutLights = YES;
        self.lastLightsLayoutExpanded = expanded;
        if (self.topStripView) {
            if (!CGRectEqualToRect(self.topStripView.frame, topStripFrame)) {
                self.topStripView.frame = topStripFrame;
            }
            if (self.topStripView.hidden != self.isMaximized) {
                self.topStripView.hidden = self.isMaximized;
            }
        }
        CGRect frame = self.lightsView.frame;
        if (!CGPointEqualToPoint(frame.origin, origin)) {
            frame.origin = origin;
            self.lightsView.frame = frame;
        }
        return;
    }
    // Nothing the capsule or the strip depends on has
    // changed since the last layout — same state, same
    // frames, same glass: writing the same frames, colours
    // and corner radius again only invalidated layout and
    // the glass's backdrop. A capsule spring already
    // running toward this frame is left to finish, too:
    // its model frame already stands here.
    if (self.hasLaidOutLights && self.lastLightsLayoutExpanded == expanded
        && CGRectEqualToRect(self.lightsView.frame, capsuleFrame)
        && CGRectEqualToRect(self.lightsGlassView.frame, self.lightsView.bounds)
        && self.lightsGlassView.alpha == (expanded ? 1 : 0.85)
        && (!self.topStripView
            || (CGRectEqualToRect(self.topStripView.frame, topStripFrame)
                && self.topStripView.hidden == self.isMaximized))) {
        return;
    }
    self.hasLaidOutLights = YES;
    self.lastLightsLayoutExpanded = expanded;
    if (self.topStripView) {
        if (!CGRectEqualToRect(self.topStripView.frame, topStripFrame)) {
            self.topStripView.frame = topStripFrame;
        }
        if (self.topStripView.hidden != self.isMaximized) {
            self.topStripView.hidden = self.isMaximized;
        }
    }
    // Every write below is guarded by inequality: a pass
    // that moved only the origin (a rotation, a split
    // share) used to re-write every dot, glyph and glass
    // value into the spring, and a same-value write inside
    // an animation block re-registers that property's
    // animation for nothing.
    void (^changes)(void) = ^{
        CGRect capsule = CGRectMake(origin.x, origin.y, capsuleSize.width, capsuleSize.height);
        if (!CGRectEqualToRect(self.lightsView.frame, capsule)) {
            self.lightsView.frame = capsule;
        }
        if (!CGRectEqualToRect(self.lightsGlassView.frame, self.lightsView.bounds)) {
            self.lightsGlassView.frame = self.lightsView.bounds;
        }
        CGFloat glassAlpha = expanded ? 1 : 0.85;
        if (self.lightsGlassView.alpha != glassAlpha) {
            self.lightsGlassView.alpha = glassAlpha;
        }
        if (@available(iOS 26.0, *)) {
            // The capsule corner configuration set at creation
            // follows the frame on its own.
        } else if (self.lightsGlassView.layer.cornerRadius != capsuleSize.height / 2) {
            self.lightsGlassView.layer.cornerRadius = capsuleSize.height / 2;
        }
        for (NSInteger index = 0; index < (NSInteger)self.trafficButtons.count; index++) {
            UIButton *button = self.trafficButtons[index];
            UIView *dot = self.trafficDots[index];
            CGFloat dotX = inset + index * pitch;
            CGRect buttonFrame;
            CGRect dotFrame;
            if (expanded) {
                // A 32x44 hit frame centred on each 18pt dot —
                // wider than the 24pt pitch, so neighbours
                // overlap and the capsule's nearest-centre hit
                // test splits them, and taller than the capsule,
                // so a finger a little high or low is still on
                // the button. The dot stays where it was drawn.
                CGFloat centerX = dotX + dotSide / 2;
                buttonFrame = CGRectMake(centerX - LCLightsButtonHitSize.width / 2,
                                         (capsuleSize.height - LCLightsButtonHitSize.height) / 2,
                                         LCLightsButtonHitSize.width, LCLightsButtonHitSize.height);
                dotFrame = CGRectMake((LCLightsButtonHitSize.width - dotSide) / 2,
                                      (LCLightsButtonHitSize.height - dotSide) / 2, dotSide, dotSide);
            } else {
                buttonFrame = CGRectMake(dotX, (capsuleSize.height - dotSide) / 2, dotSide, dotSide);
                dotFrame = CGRectMake(0, 0, dotSide, dotSide);
            }
            if (!CGRectEqualToRect(button.frame, buttonFrame)) {
                button.frame = buttonFrame;
            }
            if (!CGRectEqualToRect(dot.frame, dotFrame)) {
                dot.frame = dotFrame;
            }
            if (dot.backgroundColor != colors[index]) {
                dot.backgroundColor = colors[index];
            }
            if (dot.layer.cornerRadius != dotSide / 2) {
                dot.layer.cornerRadius = dotSide / 2;
            }
            if (index < (NSInteger)self.trafficPressLights.count) {
                // The press light is the dot, in both states and
                // all the way between: same frame, same radius,
                // in the one spring, so a light fading through
                // the green tap's collapse never shows a corner.
                UIView *light = self.trafficPressLights[index];
                if (!CGRectEqualToRect(light.frame, dot.bounds)) {
                    light.frame = dot.bounds;
                }
                if (light.layer.cornerRadius != dotSide / 2) {
                    light.layer.cornerRadius = dotSide / 2;
                }
            }
            if (index < (NSInteger)self.trafficGlyphs.count) {
                UIImageView *glyph = self.trafficGlyphs[index];
                // Centred on the dot in BOTH states, sized to
                // it, clear while closed. Closed used to hide
                // the glyph and leave its frame wherever the
                // last expanded layout (or its own creation)
                // put it -- in the expanded hit frame's
                // coordinates, far past the closed 6pt button
                // -- so the spring unhid it there and every
                // glyph grew in from its dot's bottom-right
                // corner. Now dot and glyph frames animate in
                // the one spring from concentric to concentric,
                // so each glyph scales and fades about its own
                // dot's centre the whole way, either direction.
                CGFloat glyphSide = expanded ? 9.5 : 9.5 * dotSide / 18.0;
                CGFloat glyphAlpha = expanded ? 0.78 : 0;
                if (glyph.alpha != glyphAlpha) glyph.alpha = glyphAlpha;
                CGRect glyphFrame = CGRectMake(CGRectGetMidX(dot.frame) - glyphSide / 2,
                                               CGRectGetMidY(dot.frame) - glyphSide / 2,
                                               glyphSide, glyphSide);
                if (!CGRectEqualToRect(glyph.frame, glyphFrame)) {
                    glyph.frame = glyphFrame;
                }
            }
        }
    };
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        changes();
        return;
    }
    // Ncontainer's capsule spring: 0.45s, damping 0.82.
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:nil];
}

- (void)setLightsExpanded:(BOOL)expanded animated:(BOOL)animated {
    // Expanding is refused in landscape at the state itself, so
    // no door -- tap, clock, a timer, another window's touch --
    // can stand the dots up under a hidden capsule and hand
    // portrait back an expanded one. Collapsing always runs.
    // Expanding is likewise refused mid frame-transition:
    // the capsule only translates in flight, at its
    // standing size, and a state change there would hand
    // the landing a size to pop to instead of spring from.
    if (expanded && ([self lc_lightsSuppressedForLandscape]
                     || self.isWindowFrameTransitioning)) return;
    if (self.lightsExpanded == expanded) return;
    // A state change under a resting finger (the first-open
    // timer shrinking the controls it holds, say) owes the
    // button no event, so no dot carries its press light into
    // the other state. The pop's own animations stay.
    [self clearTrafficLightPressHighlights];
    self.lightsExpanded = expanded;
    self.lightsView.expanded = expanded;
    self.lightsTapGesture.enabled = !expanded;
    for (UIButton *button in self.trafficButtons) {
        button.userInteractionEnabled = expanded;
    }
    self.lastLightsTransitionTime = NSDate.timeIntervalSinceReferenceDate;
    [self layoutTrafficLightsAnimated:animated];
}

- (void)lightsCapsuleTapped {
    // Only the closed capsule takes this tap (open, the buttons
    // take theirs, and the nearest-button hit test routes taps
    // near the capsule to a button). Expanding by hand cancels
    // the first-open timer: it stays open until something else
    // is touched or a button runs.
    if ([self lc_lightsSuppressedForLandscape]) return;
    [self raiseWindowForTouch];
    if (!self.lightsExpanded) {
        [self cancelLightsAutoDismiss];
        [self setLightsExpanded:YES animated:YES];
    }
}

/// The capsule always shows in portrait — over a small or split
/// window, and full screen as the small capsule below the clock.
/// Landscape stands it down whole (see
/// lc_lightsSuppressedForLandscape): hidden, taking no touches
/// -- the window view's hit test already routes past a hidden
/// capsule, and interaction off says the same to every other
/// reader -- collapsed, so portrait gets it back closed. The
/// drag strip and the guest's top inset follow the window's
/// state either way: both are there whenever the window is not
/// full screen, so the app keeps the strip clear; full screen
/// there is no strip and the capsule alone floats over the
/// app's top-left, below the time.
- (void)updateLightsVisibility {
    BOOL suppressed = [self lc_lightsSuppressedForLandscape];
    BOOL suppressionFlipped =
        suppressed != self.lc_lightsLandscapeSuppressedApplied;
    self.lc_lightsLandscapeSuppressedApplied = suppressed;
    if (suppressionFlipped) {
        LCNavLogF(@"[LCNav] lights landscape suppression=%@ maximized=%@ slot=%ld",
                  suppressed ? @"on, capsule down" : @"off, capsule back",
                  self.isMaximized ? @"yes" : @"no", (long)self.snapSlot);
    }
    if (self.isStashed) {
        // Tucked into a side: the handle covers the sliver the controls
        // would sit on; they come back with the window. A
        // flight-back hold ends here too (alpha stays down
        // for the stash), or the unstash's visibility pass
        // would be refused the raise that brings them back.
        [self lc_releaseLightsAfterFlightAnimated:NO];
        if (self.topStripView && !self.topStripView.hidden) {
            self.topStripView.hidden = YES;
        }
        if (!self.lightsView.hidden) self.lightsView.hidden = YES;
        if (self.resizeHandle.alpha != 0) self.resizeHandle.alpha = 0;
        if (self.stashTab && self.stashTab.superview == self.view
            && self.view.subviews.lastObject != self.stashTab) {
            [self.view bringSubviewToFront:self.stashTab];
        }
        return;
    }
    if (self.topStripView
        && self.topStripView.hidden != self.isMaximized) {
        self.topStripView.hidden = self.isMaximized;
    }
    if (self.appSceneVC) {
        // Only a floating window adds the drag strip to the
        // guest's safe area. In a half, the guest already keeps
        // clear of the status bar the half covers (see
        // applyWindowedInsetsToSettings:), and adding the strip
        // on top pushed the top half's content a strip's height
        // too far down, as Ncontainer's phone split has it.
        BOOL addsStrip = !self.isMaximized && self.snapSlot == 0;
        UIEdgeInsets insets = UIEdgeInsetsMake(addsStrip ? LCWindowTopStripHeight : 0, 0, 0, 0);
        if (!UIEdgeInsetsEqualToEdgeInsets(self.appSceneVC.additionalSafeAreaInsets, insets)) {
            self.appSceneVC.additionalSafeAreaInsets = insets;
        }
    }
    // The tap-outside scrim, while up, stays over the strip (its
    // tap collapses the dock instead of dragging the window) and
    // under the controls.

    if (!self.lightsView) return;
    if (suppressed) {
        // Down whole, in this pass: no first-open timer left to
        // shrink what is not showing, no press light carried
        // into portrait, and the state collapsed before the
        // glass hides it, so the return is the closed capsule.
        [self cancelLightsAutoDismiss];
        [self clearTrafficLightPressHighlights];
        [self setLightsExpanded:NO animated:NO];
        if (!self.lightsView.hidden) self.lightsView.hidden = YES;
        if (self.lightsView.userInteractionEnabled) {
            self.lightsView.userInteractionEnabled = NO;
        }
        if (self.resizeHandle && self.view.subviews.lastObject != self.resizeHandle) {
            [self.view bringSubviewToFront:self.resizeHandle];
        }
        return;
    }
    if (self.lightsView.hidden) self.lightsView.hidden = NO;
    [self lc_setLightsAlpha:1];
    if (!self.lightsView.userInteractionEnabled) {
        self.lightsView.userInteractionEnabled = YES;
    }
    // Reorder only where the standing order is wrong: this
    // runs on every landing, and four unconditional
    // bringSubviewToFront calls re-laid the shell each round.
    NSArray<UIView *> *order = self.view.subviews;
    NSUInteger stripIndex = self.topStripView
        ? [order indexOfObject:self.topStripView] : 0;
    NSUInteger scrimIndex = self.tapOutsideScrim
        ? [order indexOfObject:self.tapOutsideScrim] : stripIndex;
    NSUInteger lightsIndex = [order indexOfObject:self.lightsView];
    NSUInteger handleIndex = self.resizeHandle
        ? [order indexOfObject:self.resizeHandle] : lightsIndex;
    if (!(stripIndex <= scrimIndex && scrimIndex <= lightsIndex
            && lightsIndex <= handleIndex)) {
        if (self.topStripView) [self.view bringSubviewToFront:self.topStripView];
        if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
        [self.view bringSubviewToFront:self.lightsView];
        if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
    }
    [self layoutTrafficLightsAnimated:NO];
}

/// Brings the window to the front for a touch on it, keeping the
/// split divider above both halves.
- (void)raiseWindowForTouch {
    if (self.view.hidden || !self.view.superview) return;
    // Already frontmost and no split pair to keep the
    // divider over: every guest touch re-raised and
    // re-scanned for a z-order that already stood.
    NSArray<UIView *> *siblings = self.view.superview.subviews;
    if (siblings.lastObject == self.view && self.snapSlot == 0) {
        return;
    }
    // Frontmost window with only the divider (no window
    // controller of its own) standing over it: the order
    // a touch asks for already stands, and raising then
    // re-refreshing the divider re-laid both out per touch.
    if (self.snapSlot != 0 && siblings.count >= 2
        && siblings[siblings.count - 2] == self.view
        && !siblings.lastObject.lc_windowController) {
        return;
    }
    if (siblings.lastObject != self.view) {
        [self.view.superview bringSubviewToFront:self.view];
    }
    if (self.snapSlot != 0) {
        [self refreshSplitDivider];
    }
}

/// Asks the host view to show, hide or reposition the divider
/// between the snapped windows.
- (void)refreshSplitDivider {
    UIView *hostView = self.view.superview;
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDivider];
    }
}

/// Something else was touched: expanded controls shrink back to
/// the small capsule, full screen included — the small capsule
/// itself never hides.
- (void)dismissLights {
    [self cancelLightsAutoDismiss];
    if (self.lightsExpanded) {
        [self setLightsExpanded:NO animated:YES];
    }
}

- (void)scheduleLightsAutoDismissAfter:(NSTimeInterval)duration {
    NSUInteger generation = ++self.lightsTimerGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.lightsTimerGeneration) return;
        if (strongSelf.view.hidden) return;
        // Only the first-open expansion is timed, full screen
        // included. Controls opened by hand never shrink on a
        // timer (opening them cancels the pending one).
        if (strongSelf.lightsExpanded) {
            [strongSelf setLightsExpanded:NO animated:YES];
        }
    });
}

- (void)cancelLightsAutoDismiss {
    self.lightsTimerGeneration++;
}

/// Listens for the guest app's touch notification (see the prefix
/// above). A touch inside the app is the one touch the host can
/// never see itself: it goes straight to the guest's scene, past
/// the host view, its hit test and any window-level gesture. The
/// guest posting this is what lets expanded controls collapse
/// when the app itself is touched, with the touch reaching the
/// app untouched.
- (void)listenForGuestTouches {
    // Once: a second registration leaked the first token
    // and delivered every touch twice.
    if (self.isListeningForGuestTouches) return;
    if (!self.dataUUID.length) return;
    NSString *name = [NSString stringWithFormat:@"%s%@", LCWindowTouchedNotificationPrefix, self.dataUUID];
    __weak typeof(self) weakSelf = self;
    int token = 0;
    uint32_t status = notify_register_dispatch(name.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
        [weakSelf guestAppWasTouched];
    });
    if (status == NOTIFY_STATUS_OK) {
        self.guestTouchNotifyToken = token;
        self.isListeningForGuestTouches = YES;
    }
}

/// The guest app was touched: its window comes to the front and
/// every window's expanded controls shrink back to the small
/// capsule, since something else was touched for them. The touch
/// itself already reached the app; nothing here consumes or moves
/// it.
- (void)guestAppWasTouched {
    // A touch inside the guest is a frame landed, whatever the
    // activation words did: the entrance cover hands over here
    // rather than standing over a guest already in use.
    [self lc_noteGuestFrameLanded:@"guest-touch"];
    if (self.view.hidden || self.view.alpha < 0.1) return;
    // The touch that just expanded the capsule may also reach
    // the guest under it; it must not shrink it again in the
    // same instant.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) return;
    for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
        // A window off stage is not touched by this: its capsule
        // keeps the state it went into the dock with.
        if (other != self && !other.view.hidden && !other.lightsMenuUp) {
            [other dismissLights];
        }
    }
    if (!self.lightsMenuUp) {
        [self dismissLights];
    }
    [self raiseWindowForTouch];
}

/// A touch anywhere else, reported by the host view's hit test and
/// by its window-level touch observer (which sees the desktop, the
/// dock and other windows, and consumes nothing). Expanded
/// controls shrink back to the small capsule, full screen
/// included; the small capsule itself stays. Touches inside the
/// guest app arrive through guestAppWasTouched instead. A touch
/// on the strip or the capsule never arrives here as an outside
/// touch and never reaches the desktop under the window: both
/// stand in the window's own subtree above the guest scene, and
/// the window view's hit test claims their ground -- the
/// capsule's slop past the window's edges included -- for the
/// window itself (see LCWindowView).
- (void)hostViewDidReceiveTouchAtPoint:(CGPoint)point isFrontmost:(BOOL)isFrontmost {
    if (self.view.hidden || self.view.alpha < 0.1 || !self.lightsView || self.lightsMenuUp) return;
    if (!self.lightsExpanded) return;
    // One touch can be hit-tested more than once; the transition
    // it just caused must not be undone by its own second look.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) return;
    UIView *hostView = self.view.superview;
    if (!hostView) return;
    CGRect capsuleRect = [hostView convertRect:self.lightsView.frame fromView:self.view];
    // The capsule's whole hit ground, slop included: a touch
    // the capsule is about to route to a button must not shrink
    // the controls on its way down.
    CGRect capsuleGround = CGRectMake(CGRectGetMinX(capsuleRect) - LCLightsExpandedSlopX,
                                      CGRectGetMinY(capsuleRect) - LCLightsExpandedSlopY,
                                      CGRectGetWidth(capsuleRect) + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                                      CGRectGetHeight(capsuleRect) + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
    if (!self.lightsView.hidden && CGRectContainsPoint(capsuleGround, point)) {
        return;
    }
    [self setLightsExpanded:NO animated:YES];
    [self cancelLightsAutoDismiss];
}

/// A status bar tap never reaches this window as a touch —
/// the system intercepts the whole status bar band, which
/// the capsule overlaps (its top sits a few points inside
/// the band, just under the clock). So the tap is sorted
/// out here. Full screen, or in the first half of a split
/// (the top half in portrait, the left in landscape), the
/// band's clock stretch — x up to the leading safe area
/// plus 119 — toggles the capsule and nothing else: the
/// expanded controls shrink, the small capsule expands,
/// the tap is consumed, and it never maximizes and never
/// scrolls the guest. That is the whole of the clock's
/// job; the buttons keep their precise ground below the
/// band (and in it, when the tap carries a y — see below).
/// Past the clock stretch the tap is not ours at all: it
/// forwards to the guest as scroll-to-top, as in a plain
/// full-screen app, neither expanding nor shrinking.
///
/// Telling a tap on a button's sliver inside the band from
/// a tap on the clock above it needs the tap's y: the two
/// share their x stretch. The action is known to carry
/// xPosition (the private key the old tap-the-clock reveal
/// read); a yPosition, if the system sends one, is read
/// the same guarded way. The x is required — without it
/// nothing is claimed and the guest scrolls. The y is
/// optional: with one, a tap inside the capsule's ground
/// (its frame, horizontal slop included — 16 left and 22
/// right expanded, 12 closed) runs the nearest button or
/// expands the small capsule, exactly as the same tap a
/// few points lower would; without one, or outside that
/// ground, the clock-stretch rule above decides by x
/// alone. Guessing a button from x alone is what once ran
/// the green button for a clock tap, so x alone only ever
/// toggles the capsule.
- (BOOL)handleStatusBarTapAction:(UIAction *)action {
    if (self.view.hidden || !self.lightsView) return NO;
    // While the capsule's menu is up a band tap is neither
    // the guest's scroll-to-top nor an outside tap shrinking
    // the controls under the menu; it is simply swallowed, as
    // before.
    if (self.lightsMenuUp) return YES;
    // Landscape: the capsule stands down whole, clock stretch
    // included -- the band tap is not ours at all and forwards
    // to the guest as scroll-to-top, as in a plain full-screen
    // app. Nothing here may toggle or run a dot (the green
    // switch above all) while landscape stands.
    if ([self lc_lightsSuppressedForLandscape]) return NO;
    // Only a capsule standing under the clock owns the band:
    // full screen, or the first half of a split. For any
    // other window — floating, or the second half — the band
    // is simply outside its capsule, so expanded controls
    // shrink for the tap as they do for any outside touch
    // below the band, and the guest does not scroll.
    if (!self.isMaximized && self.snapSlot != 1) {
        if (!self.lightsExpanded) return NO;
        [self dismissLights];
        return YES;
    }
    CGFloat windowTop = CGRectGetMinY([self.view convertRect:self.view.bounds toView:nil]);
    UIStatusBarManager *statusBar = self.view.window.windowScene.statusBarManager;
    if (windowTop >= 1 || !statusBar || statusBar.isStatusBarHidden) return NO;
    NSNumber *tapX = nil;
    NSNumber *tapY = nil;
    @try {
        id value = [action valueForKey:@"xPosition"];
        if ([value isKindOfClass:NSNumber.class]) tapX = value;
    } @catch (NSException *exception) {
    }
    @try {
        id value = [action valueForKey:@"yPosition"];
        if ([value isKindOfClass:NSNumber.class]) tapY = value;
    } @catch (NSException *exception) {
    }
    // No x, no claim: there is nothing to sort the tap by,
    // and it belongs to the guest.
    if (!tapX) return NO;
    if (tapY) {
        CGRect capsule = [self.view convertRect:self.lightsView.frame toView:nil];
        // The capsule's own frame vertically — the clock sits
        // above it — with the same horizontal slop its hit
        // test allows below the band: 16 left / 22 right
        // expanded, 12 closed.
        CGFloat slopLeft = self.lightsExpanded ? LCLightsExpandedSlopX : 12;
        CGFloat slopRight = self.lightsExpanded ? LCLightsExpandedSlopRight : 12;
        CGRect capsuleGround = CGRectMake(CGRectGetMinX(capsule) - slopLeft, CGRectGetMinY(capsule),
                                          CGRectGetWidth(capsule) + slopLeft + slopRight, CGRectGetHeight(capsule));
        if (CGRectContainsPoint(capsuleGround, CGPointMake(tapX.doubleValue, tapY.doubleValue))) {
            if (!self.lightsExpanded) {
                [self lightsCapsuleTapped];
                return YES;
            }
            // Expanded: the nearest button by centre x, as the
            // capsule's hit test splits them below the band. The
            // buttons' own actions run, so close / minimize / full
            // screen behave exactly as a tap on the dot itself.
            [self raiseWindowForTouch];
            UIButton *nearest = nil;
            CGFloat nearestDistance = CGFLOAT_MAX;
            for (UIButton *button in self.trafficButtons) {
                CGFloat centerX = [self.lightsView convertPoint:button.center toView:nil].x;
                CGFloat distance = fabs(tapX.doubleValue - centerX);
                if (distance < nearestDistance) {
                    nearestDistance = distance;
                    nearest = button;
                }
            }
            if (nearest) {
                [nearest sendActionsForControlEvents:UIControlEventTouchUpInside];
                return YES;
            }
        }
    }
    // The clock stretch toggles the capsule only — expanded
    // shrinks, closed expands — consumed either way, never
    // a maximize and never forwarded. Past it, the guest's
    // scroll-to-top, untouched.
    CGFloat safeLeft = self.view.window ? self.view.window.safeAreaInsets.left : self.view.safeAreaInsets.left;
    if (tapX.doubleValue <= safeLeft + 119) {
        if (self.lightsExpanded) {
            [self dismissLights];
        } else {
            [self lightsCapsuleTapped];
        }
        return YES;
    }
    return NO;
}


@end
