//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  The named foreground-hold doors, and nothing else of the old
//  lifecycle group. _performUpdateWithoutActivation: is the door
//  upstream LiveContainer hooks for the safe-area fix; standing
//  in that same wrapped block is the foreground hold (below).
//  One door proved not to be the one the hosting controller's
//  maximize resize diff arrives through (the guest still paused
//  and flashed for the swap), so the remaining named update
//  doors the hold guarded are back beside it --
//  updateSettingsWithBlock:, updateSettings:withTransitionContext:
//  with and without completion, updateSettingsWithTransitionBlock:
//  and performUpdate: -- each applying the hold at the same place
//  it always did: after the update's own block, or before the
//  original when the settings arrive already filled. While a
//  window swap holds its guest in the foreground, an update
//  through any of them has its foreground/deactivation forced
//  back to the held values inside the same update, so the
//  hosting controller's resize diff cannot pause a playing
//  guest for the length of the swap. Still not back: the
//  background or deactivated hold, the park, the watchdog, the
//  suppressed activations, the generic door machinery that
//  hooked whatever update/activate name the class carried, and
//  the door-exit reassert (that one answered an activating
//  update flipping a background-held scene back to foreground
//  after its block; under a foreground hold the activation half
//  agrees with the hold, and the in-block apply is the whole
//  mechanism). On iOS 27.3.1 the host died inside the old
//  group's wrapped updateSettings, so every door here is
//  verified before it is exchanged: it must exist on this
//  system and its type encoding must be the void-and-objects
//  shape the hook is written for, or it is logged and left
//  alone. Backgrounding stays one settings write (foreground
//  off) plus hiding, the way upstream does it.
//

@import ObjectiveC;
#import <objc/message.h>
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
// _UIFluidSliderInteraction is private: no direct class reference (a
// category on it links a class symbol that may not exist on a future iOS,
// and a category override would silently replace whatever _state becomes).
// Installed dynamically from UIKitFixesInit only when the class and an
// integer-returning, argument-less -_state exist; otherwise the slider
// keeps the system's behaviour and nothing crashes.
static NSInteger LC_UIFluidSliderInteraction_state(id self, SEL _cmd) {
    return 2;
}

static void LCInstallFluidSliderInteractionFix(void) {
    Class interactionClass = PrivClass(_UIFluidSliderInteraction);
    if(!interactionClass) return;
    Method state = class_getInstanceMethod(interactionClass, @selector(_state));
    if(!state || method_getNumberOfArguments(state) != 2) return;
    char *returnType = method_copyReturnType(state);
    BOOL returnsInteger = returnType && returnType[0] &&
        strchr("cCsSiIlLqQB", returnType[0]) != NULL;
    free(returnType);
    if(!returnsInteger) return;
    if(method_getImplementation(state) == (IMP)LC_UIFluidSliderInteraction_state) return;
    // An inherited _state is first copied onto this class, so replacing it
    // can never rewrite a superclass other interactions share.
    if(!lc_class_has_own_method(interactionClass, @selector(_state))) {
        if(!class_addMethod(interactionClass, @selector(_state),
                            method_getImplementation(state),
                            method_getTypeEncoding(state))) return;
        state = class_getInstanceMethod(interactionClass, @selector(_state));
        if(!state) return;
    }
    method_setImplementation(state, (IMP)LC_UIFluidSliderInteraction_state);
}


#pragma mark - Foreground hold (the named doors)

/// See the declaration in UIKitPrivate+MultitaskSupport.h. One of
/// these rides each FBScene as an associated object: the standing
/// foreground hold, if any. Foreground only -- the background and
/// deactivated holds, the park and the watchdog of the old group
/// are not restored; a trip home is still the one background
/// write plus hiding, and the release timer lifts this hold
/// before that write is ever the last word.
@interface LCSceneHoldState : NSObject
@property(nonatomic) BOOL holdActive;
@property(nonatomic) BOOL holdForeground;
@property(nonatomic) BOOL holdHasDeactivation;
@property(nonatomic) NSUInteger holdDeactivationReasons;
@property(nonatomic) NSUInteger generation;
/// generation|via pairs whose "hold already agrees" silence has
/// been logged once, so a resize under a hold does not fill the
/// log with it.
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

/// While a hold stands, forces foreground/deactivation back to
/// the held values after the update's own block ran. Writes only
/// what differs, so an update already agreeing with the hold
/// (every resize frame, in the normal case) gains no diff and no
/// log line. Idempotent, which it must be: one update can pass
/// through more than one hooked entry point on its way out.
static void LCSceneApplyHold(FBScene *scene, UIMutableApplicationSceneSettings *settings, NSString *via) {
    // Nothing here trusts the declared settings type: a settings
    // object without these setters is left exactly as it came.
    if(!scene || !settings) return;
    if(![settings respondsToSelector:@selector(setForeground:)]
       || ![settings respondsToSelector:@selector(isForeground)]) {
        // Silent no longer: a settings object this system shapes
        // differently would leave every hold a no-op with nothing
        // in the log to say so. Once per class and door, never
        // per update.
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
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return;
    @synchronized(state) {
        if(!state.holdActive) return;
        BOOL foreground = [settings isForeground];
        NSUInteger deactivation = hasDeactivation ? settings.deactivationReasons : 0;
        BOOL forceDeactivation = hasDeactivation && state.holdHasDeactivation
            && deactivation != state.holdDeactivationReasons;
        if(foreground == state.holdForeground && !forceDeactivation) {
            // The hold stood and the update already agreed --
            // logged once per generation and door, so a log
            // separates "the hold was never consulted" from
            // "consulted, nothing to force", which used to be the
            // same silence.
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

static void LCScenePushSettings(FBScene *scene, BOOL foreground, BOOL hasDeactivation, NSUInteger deactivation) {
    if(![scene respondsToSelector:@selector(updateSettingsWithBlock:)]) return;
    // Already standing exactly there: no write at all. Opening a
    // foreground hold over a window that is foreground and active
    // used to send the guest a settings update for nothing, in
    // the same turn as the corner and resize diffs of a green-dot
    // switch -- one more layout pass in a guest that was already
    // hitching. A mismatch still writes, which is every case
    // that needs the diff.
    id current = [scene settings];
    if([current respondsToSelector:@selector(isForeground)]
       && [current isForeground] == foreground
       && (!hasDeactivation
           || ([current respondsToSelector:@selector(deactivationReasons)]
               && [current deactivationReasons] == deactivation))) {
        return;
    }
    [scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        [settings setForeground:foreground];
        if(hasDeactivation) settings.deactivationReasons = deactivation;
    }];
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
    // The hold stands before the push, so the push itself -- and
    // anything the hosting controller answers it with -- is
    // already under it.
    LCNavLogF(@"[LCNav] scene foreground hold on scene=%p sceneClass=%@ generation=%lu",
              scene, NSStringFromClass([scene class]), (unsigned long)generation);
    LCScenePushSettings(scene, YES, YES, 0);
    return generation;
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

@interface FBScene(hooks)
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context completion:(id)completion;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context;
- (void)hook_updateSettingsWithTransitionBlock:(UIApplicationSceneTransitionContext *(^)(id settings))transitionBlock;
/// The activating update, same block shape as the without-activation
/// one beside it in the class (mutable settings, transition context).
/// Declared here, not in the private header: only the hold names it,
/// and it is swizzled only if it exists with that encoding.
- (void)performUpdate:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_performUpdate:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
@end

/// Hook to fix safe area scaling and orientation. We use superview's safeAreaInsets because self one tends to bug out with certain scaling, and also allows us to customize safe area while in PiP mode later on.
/// This hook applies across 18.0-27.0. 17.4+ is uncertain.
/// The door upstream hooks; the foreground hold stands in the
/// same wrapped block. The other named doors below carry the
/// hold alone.
API_AVAILABLE(ios(17.0))
void hook_FBScene_performUpdateWithoutActivation(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    // We don't wanna mess up system extensions on iOS 26+
    if(LCHasRemoteSheetProviderSelector && self.ui_viewServiceComponent) {
        if(!LCSceneHasActiveHold(self) || !updateBlock) {
            [self hook__performUpdateWithoutActivation:updateBlock];
            return;
        }
        // A held scene is ours whatever else it carries: no
        // safe-area work here, only the hold after the update's
        // own block.
        __weak FBScene *weakScene = self;
        [self hook__performUpdateWithoutActivation:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
            updateBlock(settings, context);
            LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
        }];
        return;
    }
    if(!updateBlock) {
        [self hook__performUpdateWithoutActivation:updateBlock];
        return;
    }

    __weak FBScene *weakScene = self;
    _UISceneHostingController *controller = self.delegate;
    _UISceneHostingView *view = controller.sceneView;
    [self hook__performUpdateWithoutActivation:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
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
        // Last, after the update's own block and the safe area:
        // the hosting controller's background diff for a window
        // resizing or changing parents comes through here, and a
        // standing hold answers it inside the same update instead
        // of a one-shot write racing it.
        LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
    }];
}

/// The other doors into the same scene, hooked for the hold
/// alone: which of them the hosting controller uses for a given
/// diff is its own business, and a hold that guards only one of
/// them is the one-shot write again with extra steps. Applying
/// the hold is idempotent, so an update that passes through two
/// doors is forced once and then already agrees. No door-exit
/// reassert behind any of them: that answered an activating
/// update flipping a background-held scene after its block, and
/// there is no background hold for it to serve.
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
/// were unguarded: a foreground diff through either stood until
/// some other update happened to pass a hooked door. Either
/// missing on a given system -- or carrying an encoding this
/// hook is not written for -- is logged by the swizzle and
/// simply left unguarded.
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

/// The activating update. Everything above governs updates that
/// leave activation alone; a hosting controller hung back on the
/// host activates its scene a beat later, on its own, and that
/// activation is an update through this door. The hold lands
/// inside its own block, like every other door. Activation
/// itself is never swallowed: there is no background hold here
/// for an activation to offend.
void hook_FBScene_performUpdate(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    if(!updateBlock) {
        [self hook_performUpdate:updateBlock];
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_performUpdate:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
        LCSceneApplyHold(weakScene, settings, @"performUpdate");
    }];
}

/// Swizzles only what this system really has, in the shape the
/// hook is written for: a private entry point renamed, dropped,
/// or carrying a different type encoding is logged and left
/// alone, never exchanged against a nil method or called
/// through a signature it does not have. Every door here is
/// void-returning with object/block arguments only -- the count
/// is the door's own -- and the hook takes the original's own
/// type encoding. A hook already in place is never swapped
/// twice.
static void LCSwizzleSceneMethod(Class sceneClass, SEL original, SEL hook, IMP implementation, NSUInteger argumentCount) {
    Method method = class_getInstanceMethod(sceneClass, original);
    if(!method) {
        LCNavLogF(@"[LCNav] FBScene has no %@ on this system; scene hold guards the remaining entry points",
                  NSStringFromSelector(original));
        return;
    }
    if(class_getInstanceMethod(sceneClass, hook)) return;
    const char *encoding = method_getTypeEncoding(method);
    BOOL shapeMatches = NO;
    @try {
        NSMethodSignature *signature = encoding
            ? [NSMethodSignature signatureWithObjCTypes:encoding] : nil;
        if(signature && signature.methodReturnType[0] == 'v'
           && signature.numberOfArguments == argumentCount + 2) {
            shapeMatches = YES;
            for(NSUInteger i = 2; i < signature.numberOfArguments; i++) {
                // Objects and blocks alike encode as @ (a block
                // as @?); anything else is a door this hook was
                // not written for.
                if([signature getArgumentTypeAtIndex:i][0] != '@') {
                    shapeMatches = NO;
                    break;
                }
            }
        }
    } @catch(NSException *exception) {
        shapeMatches = NO;
    }
    if(!shapeMatches) {
        LCNavLogF(@"[LCNav] FBScene %@ encoding %s is not the void-and-%lu-objects shape the scene hold hook is written for; left unguarded",
                  NSStringFromSelector(original), encoding ?: "(null)",
                  (unsigned long)argumentCount);
        return;
    }
    // An inherited entry point is first copied onto this class, so
    // the exchange below can never rewrite a superclass every other
    // scene class shares.
    if(!lc_class_has_own_method(sceneClass, original)) {
        if(!class_addMethod(sceneClass, original,
                            method_getImplementation(method),
                            method_getTypeEncoding(method))) {
            LCNavLogF(@"[LCNav] scene hold hook FAILED to copy %@ onto %@",
                      NSStringFromSelector(original), NSStringFromClass(sceneClass));
            return;
        }
        method = class_getInstanceMethod(sceneClass, original);
        if(!method) return;
    }
    if(!class_addMethod(sceneClass, hook, implementation, method_getTypeEncoding(method))) {
        LCNavLogF(@"[LCNav] scene hold hook FAILED to add %@ on %@",
                  NSStringFromSelector(original), NSStringFromClass(sceneClass));
        return;
    }
    Method hookMethod = class_getInstanceMethod(sceneClass, hook);
    if(!hookMethod) return;
    method_exchangeImplementations(method, hookMethod);
    LCNavLogF(@"[LCNav] scene hold hook installed %@ on %@",
              NSStringFromSelector(original), NSStringFromClass(sceneClass));
}

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        LCInstallFluidSliderInteractionFix();
        Class FBSceneClass = PrivClass(FBScene);
        if(!FBSceneClass) return;
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        // The named foreground-hold doors, each verified on its
        // own: one missing or differently shaped on this system
        // is logged and skipped, the rest still stand. Nothing
        // beyond these names is hooked -- no generic door hunt.
        LCSwizzleSceneMethod(FBSceneClass, @selector(_performUpdateWithoutActivation:),
                             @selector(hook__performUpdateWithoutActivation:),
                             (IMP)hook_FBScene_performUpdateWithoutActivation, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettingsWithBlock:),
                             @selector(hook_updateSettingsWithBlock:),
                             (IMP)hook_FBScene_updateSettingsWithBlock, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettings:withTransitionContext:completion:),
                             @selector(hook_updateSettings:withTransitionContext:completion:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionContext, 3);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettings:withTransitionContext:),
                             @selector(hook_updateSettings:withTransitionContext:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionContextNoCompletion, 2);
        LCSwizzleSceneMethod(FBSceneClass, @selector(updateSettingsWithTransitionBlock:),
                             @selector(hook_updateSettingsWithTransitionBlock:),
                             (IMP)hook_FBScene_updateSettingsWithTransitionBlock, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(performUpdate:),
                             @selector(hook_performUpdate:),
                             (IMP)hook_FBScene_performUpdate, 1);
    }
}
