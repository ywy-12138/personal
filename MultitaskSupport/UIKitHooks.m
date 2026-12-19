//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
@import ObjectiveC;
#import "utils.h"
#import "LCSharedUtils.h"
#import "UIKitPrivate+MultitaskSupport.h"

static BOOL LCHasRemoteSheetProviderSelector;

UIEdgeInsets LCUIEdgeInsetsRotateToOrientation(UIEdgeInsets insets, UIInterfaceOrientation orientation) {
    switch(orientation) {
        case UIInterfaceOrientationLandscapeLeft:
            return UIEdgeInsetsMake(insets.left, 0, insets.right, insets.bottom);
        case UIInterfaceOrientationLandscapeRight:
            return UIEdgeInsetsMake(insets.left, insets.bottom, insets.right, 0);
        default:
            return insets;
    }
}

// Fix _UIPrototypingMenuSlider not continually updating its value on iOS 17+
API_AVAILABLE(ios(17.0))
@implementation _UIFluidSliderInteraction(Hook)
- (NSInteger)_state {
    return 2;
}
@end

@interface FBScene(hooks)
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context completion:(id)completion;
- (void)hook_updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context;
- (void)hook_updateSettingsWithTransitionBlock:(UIApplicationSceneTransitionContext *(^)(id settings))transitionBlock;
@end

#pragma mark - Per-scene lifecycle hold

/// See the declaration in UIKitPrivate+MultitaskSupport.h. One of
/// these rides each FBScene as an associated object: the standing
/// hold, if any, and the deactivation reasons the system itself was
/// last seen writing — the only values a background hold may ever
/// force, since a deactivation bit invented here could mean anything
/// (occlusion, a phone call, the lock screen) to the guest.
@interface LCSceneHoldState : NSObject
@property(nonatomic) BOOL holdActive;
@property(nonatomic) BOOL holdForeground;
/// False only for a background hold taken with no real deactivation
/// value ever observed: foreground alone is forced, and the first
/// nonzero reasons any later update carries are adopted as the
/// held ones instead of being fought.
@property(nonatomic) BOOL holdHasDeactivation;
@property(nonatomic) NSUInteger holdDeactivationReasons;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) BOOL hasNonzeroDeactivation;
@property(nonatomic) NSUInteger lastNonzeroDeactivationReasons;
@property(nonatomic) BOOL hasBackgroundDeactivation;
@property(nonatomic) NSUInteger lastBackgroundDeactivationReasons;
/// generation|via pairs whose "hold already agrees" silence has been
/// logged once, so a resize under a hold does not fill the log with it.
@property(nonatomic) NSMutableSet<NSString *> *loggedSilentKeys;
@end

@implementation LCSceneHoldState
@end

static LCSceneHoldState *LCSceneHoldStateForScene(FBScene *scene, BOOL create) {
    if(!scene) return nil;
    static const char *key = "LCSceneHoldState";
    LCSceneHoldState *state = objc_getAssociatedObject(scene, key);
    if(!state && create) {
        // Scene updates are not promised to arrive on one queue.
        @synchronized(LCSceneHoldState.class) {
            state = objc_getAssociatedObject(scene, key);
            if(!state) {
                state = [LCSceneHoldState new];
                objc_setAssociatedObject(scene, key, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    return state;
}

/// Records what this update really carried, then, while a hold
/// stands, forces foreground/deactivation back to the held values.
/// Writes only what differs, so an update already agreeing with the
/// hold (every resize frame, in the normal case) gains no diff and
/// no log line. Idempotent, which it must be: one update can pass
/// through more than one hooked entry point on its way out.
static void LCSceneApplyHold(FBScene *scene, UIMutableApplicationSceneSettings *settings, NSString *via) {
    // The transition entry point is declared with the mutable
    // application settings, but nothing here trusts that: a settings
    // object without these setters is left exactly as it came.
    if(!scene) return;
    if(![settings respondsToSelector:@selector(setForeground:)]
       || ![settings respondsToSelector:@selector(isForeground)]) {
        // Silent no longer: a settings object this system shapes
        // differently would leave every hold a no-op with nothing in
        // the log to say so. Once per class and door, never per update.
        static NSMutableSet<NSString *> *logged;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
        NSString *key = [NSString stringWithFormat:@"%@|%@", NSStringFromClass([settings class]), via];
        @synchronized(logged) {
            if(![logged containsObject:key]) {
                [logged addObject:key];
                LCNavLogF(@"[LCNav] scene hold silent: settings class=%@ via=%@ has no foreground accessors, sceneClass=%@",
                          NSStringFromClass([settings class]), via, NSStringFromClass([scene class]));
            }
        }
        return;
    }
    BOOL hasDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
        && [settings respondsToSelector:@selector(setDeactivationReasons:)];
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    @synchronized(state) {
        BOOL foreground = [settings isForeground];
        NSUInteger deactivation = hasDeactivation ? settings.deactivationReasons : 0;
        if(deactivation != 0) {
            state.lastNonzeroDeactivationReasons = deactivation;
            state.hasNonzeroDeactivation = YES;
        }
        if(!foreground) {
            state.lastBackgroundDeactivationReasons = deactivation;
            state.hasBackgroundDeactivation = YES;
        }
        if(!state.holdActive) return;
        if(!state.holdForeground && !state.holdHasDeactivation && deactivation != 0) {
            state.holdDeactivationReasons = deactivation;
            state.holdHasDeactivation = YES;
            LCNavLogF(@"[LCNav] scene hold adopted real deactivationReasons=%lu scene=%p via=%@",
                  (unsigned long)deactivation, scene, via);
        }
        BOOL forceDeactivation = hasDeactivation && state.holdHasDeactivation
            && deactivation != state.holdDeactivationReasons;
        if(foreground == state.holdForeground && !forceDeactivation) {
            // The hold stood and the update already agreed — logged
            // once per generation and door, so a log separates "the
            // hold was never consulted" from "consulted, nothing to
            // force", which used to be the same silence.
            if(!state.loggedSilentKeys) state.loggedSilentKeys = [NSMutableSet set];
            NSString *key = [NSString stringWithFormat:@"%lu|%@", (unsigned long)state.generation, via];
            if(![state.loggedSilentKeys containsObject:key]) {
                [state.loggedSilentKeys addObject:key];
                LCNavLogF(@"[LCNav] scene hold silent (already agrees) scene=%p sceneClass=%@ via=%@ foreground=%d deactivationReasons=%lu generation=%lu",
                          scene, NSStringFromClass([scene class]), via, foreground,
                          (unsigned long)deactivation, (unsigned long)state.generation);
            }
            return;
        }
        [settings setForeground:state.holdForeground];
        if(forceDeactivation) settings.deactivationReasons = state.holdDeactivationReasons;
        LCNavLogF(@"[LCNav] scene hold forced scene=%p via=%@ foreground %d->%d deactivationReasons %lu->%lu",
              scene, via, foreground, state.holdForeground,
              (unsigned long)deactivation,
              (unsigned long)(state.holdHasDeactivation ? state.holdDeactivationReasons : deactivation));
    }
}

static BOOL LCSceneHasActiveHold(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) { return state.holdActive; }
}

/// The deactivation reasons a background write may carry, best real
/// value first: the scene's own right now, the last nonzero ones any
/// update carried, the ones its last background update carried
/// (zero included — that, too, was the system's own answer). NO when
/// none was ever observed; the caller then forces foreground only.
static BOOL LCSceneBackgroundDeactivation(LCSceneHoldState *state, UIMutableApplicationSceneSettings *current,
                                          NSUInteger *reasons, NSString **source) {
    if(current && [current respondsToSelector:@selector(deactivationReasons)]
       && current.deactivationReasons != 0) {
        *reasons = current.deactivationReasons;
        *source = @"current";
        return YES;
    }
    @synchronized(state) {
        if(state.hasNonzeroDeactivation) {
            *reasons = state.lastNonzeroDeactivationReasons;
            *source = @"last-nonzero";
            return YES;
        }
        if(state.hasBackgroundDeactivation) {
            *reasons = state.lastBackgroundDeactivationReasons;
            *source = @"last-background";
            return YES;
        }
    }
    *reasons = 0;
    *source = @"none-observed";
    return NO;
}

static void LCScenePushSettings(FBScene *scene, BOOL foreground, BOOL hasDeactivation, NSUInteger deactivation) {
    if(![scene respondsToSelector:@selector(updateSettingsWithBlock:)]) return;
    [scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        [settings setForeground:foreground];
        if(hasDeactivation) settings.deactivationReasons = deactivation;
    }];
}

/// A hold guards the doors we know; a diff that reaches the scene by
/// one we do not — or lands after the hold's own push and is never
/// followed by another update — would stand unanswered, and a video
/// would play on at home (or stay paused in front) with the log
/// showing a hold that did everything right. So the scene as it
/// actually stands is checked a beat, a moment and a second and a
/// half after the hold opens, and a foreground that disagrees is
/// written straight back. Generation-checked at every look: a newer
/// hold, a release or a clear stops this watchdog where it stands.
static void LCSceneScheduleHoldWatchdog(FBScene *scene, NSUInteger generation) {
    NSTimeInterval delays[] = {0.2, 0.6, 1.5};
    __weak FBScene *weakScene = scene;
    for(int i = 0; i < 3; i++) {
        NSTimeInterval delay = delays[i];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            FBScene *scene = weakScene;
            LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
            if(!scene || !state) return;
            BOOL holdForeground, hasDeactivation;
            NSUInteger deactivation;
            @synchronized(state) {
                if(!state.holdActive || state.generation != generation) return;
                holdForeground = state.holdForeground;
                hasDeactivation = state.holdHasDeactivation;
                deactivation = state.holdDeactivationReasons;
            }
            id settings = [scene settings];
            if(![settings respondsToSelector:@selector(isForeground)]) {
                LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs: settings class=%@ has no isForeground, sceneClass=%@",
                          delay, NSStringFromClass([settings class]), NSStringFromClass([scene class]));
                return;
            }
            BOOL foreground = [settings isForeground];
            if(foreground == holdForeground) {
                LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs ok scene=%p foreground=%d generation=%lu",
                          delay, scene, foreground, (unsigned long)generation);
                return;
            }
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs MISMATCH scene=%p sceneClass=%@ foreground %d->%d generation=%lu; writing it back directly",
                      delay, scene, NSStringFromClass([scene class]), foreground, holdForeground,
                      (unsigned long)generation);
            LCScenePushSettings(scene, holdForeground, hasDeactivation, deactivation);
        });
    }
}

NSUInteger LCSceneHoldForeground(FBScene *scene) {
    if(!scene) return 0;
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    NSUInteger generation;
    @synchronized(state) {
        state.holdActive = YES;
        state.holdForeground = YES;
        state.holdHasDeactivation = YES;
        state.holdDeactivationReasons = 0;
        state.generation++;
        if(state.generation == 0) state.generation++;
        generation = state.generation;
    }
    // The hold stands before the push, so the push itself — and
    // anything the hosting controller answers it with — is already
    // under it.
    LCNavLogF(@"[LCNav] scene foreground hold on scene=%p sceneClass=%@ generation=%lu",
              scene, NSStringFromClass([scene class]), (unsigned long)generation);
    LCScenePushSettings(scene, YES, YES, 0);
    LCSceneScheduleHoldWatchdog(scene, generation);
    return generation;
}

void LCSceneHoldBackground(FBScene *scene) {
    if(!scene) return;
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    UIMutableApplicationSceneSettings *current = [scene.settings mutableCopy];
    NSUInteger deactivation = 0;
    NSString *source = nil;
    BOOL hasDeactivation = LCSceneBackgroundDeactivation(state, current, &deactivation, &source);
    NSUInteger generation;
    @synchronized(state) {
        state.holdActive = YES;
        state.holdForeground = NO;
        state.holdHasDeactivation = hasDeactivation;
        state.holdDeactivationReasons = deactivation;
        state.generation++;
        if(state.generation == 0) state.generation++;
        generation = state.generation;
    }
    LCNavLogF(@"[LCNav] scene background hold on scene=%p sceneClass=%@ wasForeground=%d deactivationReasons=%lu (%@) generation=%lu",
          scene, NSStringFromClass([scene class]), current ? [current isForeground] : -1,
          (unsigned long)deactivation, source, (unsigned long)generation);
    LCScenePushSettings(scene, NO, hasDeactivation, deactivation);
    LCSceneScheduleHoldWatchdog(scene, generation);
}

BOOL LCSceneReleaseForegroundHold(FBScene *scene, NSUInteger generation) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state || generation == 0) return NO;
    @synchronized(state) {
        if(!state.holdActive || !state.holdForeground || state.generation != generation) return NO;
        state.holdActive = NO;
    }
    LCNavLogF(@"[LCNav] scene foreground hold released scene=%p generation=%lu", scene, (unsigned long)generation);
    return YES;
}

BOOL LCSceneClearHold(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) {
        if(!state.holdActive) return NO;
        state.holdActive = NO;
        state.generation++;
        if(state.generation == 0) state.generation++;
    }
    LCNavLogF(@"[LCNav] scene hold cleared scene=%p", scene);
    return YES;
}

void LCSceneWriteBackgroundOnce(FBScene *scene) {
    if(!scene || LCSceneHasActiveHold(scene)) return;
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    NSUInteger deactivation = 0;
    NSString *source = nil;
    BOOL hasDeactivation = LCSceneBackgroundDeactivation(state, [scene.settings mutableCopy], &deactivation, &source);
    LCNavLogF(@"[LCNav] scene background written once, no hold scene=%p deactivationReasons=%lu (%@)",
          scene, (unsigned long)deactivation, source);
    LCScenePushSettings(scene, NO, hasDeactivation, deactivation);
}

/// Hook to fix safe area scaling and orientation. We use superview's safeAreaInsets because self one tends to bug out with certain scaling, and also allows us to customize safe area while in PiP mode later on.
/// This hook applies across 18.0-27.0. 17.4+ is uncertain.
API_AVAILABLE(ios(17.0))
void hook_FBScene_performUpdateWithoutActivation(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    // We don't wanna mess up system extensions on iOS 26+
    if(LCHasRemoteSheetProviderSelector && self.ui_viewServiceComponent) {
        if(!LCSceneHasActiveHold(self) || !updateBlock) {
            [self hook__performUpdateWithoutActivation:updateBlock];
            return;
        }
        // A held scene is ours whatever else it carries: no safe-area
        // work here, only the hold after the update's own block.
        __weak FBScene *weakScene = self;
        [self hook__performUpdateWithoutActivation:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
            updateBlock(settings, context);
            LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
        }];
        return;
    }

    __weak FBScene *weakScene = self;
    _UISceneHostingController *controller = self.delegate;
    _UISceneHostingView *view = controller.sceneView;
    id wrappedBlock = ^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
        CGAffineTransform transform = view.transform;
        UIEdgeInsets orig = view.superview.safeAreaInsets;
        if(LCHasRemoteSheetProviderSelector && UIInterfaceOrientationIsLandscape(settings.interfaceOrientation)) {
            // apps with glass has an extra top safe area space, so clear it (will it cause inconsistencies?)
            orig.top = 0;
        }
        UIEdgeInsets insets = UIEdgeInsetsMake(orig.top / transform.d, orig.left / transform.a, orig.bottom / transform.d, orig.right / transform.a);
        if(@available(iOS 19.0, *)) {
            settings.safeAreaEdgeInsets = insets;
            // fix orientation
            settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(insets, settings.interfaceOrientation);
        } else {
            settings.safeAreaInsetsPortrait = insets;
        }
        // Last, after the update's own block and the safe area: the
        // hosting controller's background diff for a window changing
        // parents comes through here, and a standing hold answers it
        // inside the same update instead of a one-shot write racing it.
        LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
    };
    [self hook__performUpdateWithoutActivation:wrappedBlock];
}

/// The other two doors into the same scene, hooked for the hold
/// alone: which of the three the hosting controller uses for a given
/// diff is its own business, and a hold that guards only one of them
/// is the one-shot write again with extra steps. Applying the hold
/// is idempotent, so an update that passes through two doors is
/// forced once and then already agrees.
void hook_FBScene_updateSettingsWithBlock(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *)) {
    if(!updateBlock) {
        [self hook_updateSettingsWithBlock:updateBlock];
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        updateBlock(settings);
        LCSceneApplyHold(weakScene, settings, @"updateSettingsWithBlock");
    }];
}

void hook_FBScene_updateSettingsWithTransitionContext(FBScene* self, SEL _cmd, UIMutableApplicationSceneSettings *settings, id context, id completion) {
    // Settings arrive already filled here, so the hold lands before
    // the original ever sees them.
    LCSceneApplyHold(self, settings, @"updateSettings:withTransitionContext:");
    [self hook_updateSettings:settings withTransitionContext:context completion:completion];
}

/// The two remaining doors, same hold and nothing else. The
/// no-completion update and the transition block (the one our own
/// URL/status-bar actions use, and the hosting controller may too)
/// were unguarded: a foreground diff through either stood until some
/// other update happened to pass a hooked door. Either missing on a
/// given system is logged by the swizzle and simply left unguarded —
/// the watchdog behind every hold is the fallback that needs no
/// private name at all.
void hook_FBScene_updateSettingsWithTransitionContextNoCompletion(FBScene* self, SEL _cmd, UIMutableApplicationSceneSettings *settings, id context) {
    LCSceneApplyHold(self, settings, @"updateSettings:withTransitionContext: (no completion)");
    [self hook_updateSettings:settings withTransitionContext:context];
}

void hook_FBScene_updateSettingsWithTransitionBlock(FBScene* self, SEL _cmd, UIApplicationSceneTransitionContext *(^transitionBlock)(id settings)) {
    if(!transitionBlock) {
        [self hook_updateSettingsWithTransitionBlock:transitionBlock];
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_updateSettingsWithTransitionBlock:^UIApplicationSceneTransitionContext *(id settings) {
        UIApplicationSceneTransitionContext *context = transitionBlock(settings);
        LCSceneApplyHold(weakScene, settings, @"updateSettingsWithTransitionBlock");
        return context;
    }];
}

/// Swizzles only what this system really has: a private entry point
/// renamed or dropped is logged and left alone, never exchanged
/// against a nil method. The hook takes the original's own type
/// encoding, and a hook already in place is never swapped twice.
static void LCSwizzleSceneMethod(Class sceneClass, SEL original, SEL hook, IMP implementation) {
    Method method = class_getInstanceMethod(sceneClass, original);
    if(!method) {
        LCNavLogF(@"[LCNav] FBScene has no %@ on this system; scene hold guards the remaining entry points",
              NSStringFromSelector(original));
        return;
    }
    if(class_getInstanceMethod(sceneClass, hook)) return;
    // An inherited entry point is first copied onto this class, so
    // the exchange below can never rewrite a superclass every other
    // scene class shares.
    unsigned int count = 0;
    Method *own = class_copyMethodList(sceneClass, &count);
    BOOL isOwn = NO;
    for(unsigned int i = 0; i < count; i++) {
        if(method_getName(own[i]) == original) { isOwn = YES; break; }
    }
    free(own);
    if(!isOwn) {
        class_addMethod(sceneClass, original, method_getImplementation(method), method_getTypeEncoding(method));
    }
    if(!class_addMethod(sceneClass, hook, implementation, method_getTypeEncoding(method))) {
        LCNavLogF(@"[LCNav] scene hold hook FAILED to add %@ on %@",
                  NSStringFromSelector(original), NSStringFromClass(sceneClass));
        return;
    }
    swizzle(sceneClass, original, hook);
    LCNavLogF(@"[LCNav] scene hold hook installed %@ on %@",
              NSStringFromSelector(original), NSStringFromClass(sceneClass));
}

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        Class FBSceneClass = PrivClass(FBScene);
        if(!FBSceneClass) return;
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        LCSwizzleSceneMethod(FBSceneClass, @selector(_performUpdateWithoutActivation:),
                             @selector(hook__performUpdateWithoutActivation:),
                             (IMP)hook_FBScene_performUpdateWithoutActivation);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettingsWithBlock:),
                             @selector(hook_updateSettingsWithBlock:),
                             (IMP)hook_FBScene_updateSettingsWithBlock);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettings:withTransitionContext:completion:),
                             @selector(hook_updateSettings:withTransitionContext:completion:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionContext);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettings:withTransitionContext:),
                             @selector(hook_updateSettings:withTransitionContext:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionContextNoCompletion);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettingsWithTransitionBlock:),
                             @selector(hook_updateSettingsWithTransitionBlock:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionBlock);
    }
}
