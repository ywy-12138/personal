//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  One door only: _performUpdateWithoutActivation:, the door
//  upstream LiveContainer hooks for the safe-area fix. Standing
//  in that same wrapped block is the foreground hold (below):
//  while a window swap holds its guest in the foreground, an
//  update through this door has its foreground/deactivation
//  forced back to the held values after its own block ran, so
//  the hosting controller's resize diff cannot pause a playing
//  guest for the length of the swap. Nothing else of the old
//  lifecycle group is back -- no other update/activate/deactivate
//  doors, no background or deactivated hold, no park, no
//  watchdog, no swallowed activations. On iOS 27.3.1 the host
//  died inside that group's wrapped updateSettings; this door
//  has been hooked and verified on device throughout, and any
//  further door is added one at a time, each verified, never
//  as a group. Backgrounding stays one settings write
//  (foreground off) plus hiding, the way upstream does it.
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


#pragma mark - Foreground hold (one door)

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
@end

/// Hook to fix safe area scaling and orientation. We use superview's safeAreaInsets because self one tends to bug out with certain scaling, and also allows us to customize safe area while in PiP mode later on.
/// This hook applies across 18.0-27.0. 17.4+ is uncertain.
/// The one door upstream hooks; the foreground hold stands in
/// the same wrapped block, and no other door is hooked.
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

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        LCInstallFluidSliderInteractionFix();
        Class FBSceneClass = PrivClass(FBScene);
        if(!FBSceneClass) return;
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        SEL original = @selector(_performUpdateWithoutActivation:);
        SEL hook = @selector(hook__performUpdateWithoutActivation:);
        Method originalMethod = class_getInstanceMethod(FBSceneClass, original);
        if(!originalMethod) return;
        if(class_getInstanceMethod(FBSceneClass, hook)) return;
        // An inherited entry point is first copied onto this
        // class, so the exchange can never rewrite a superclass
        // every other scene class shares.
        unsigned int count = 0;
        Method *own = class_copyMethodList(FBSceneClass, &count);
        BOOL isOwn = NO;
        for(unsigned int i = 0; i < count; i++) {
            if(method_getName(own[i]) == original) { isOwn = YES; break; }
        }
        free(own);
        if(!isOwn) {
            class_addMethod(FBSceneClass, original,
                            method_getImplementation(originalMethod),
                            method_getTypeEncoding(originalMethod));
            originalMethod = class_getInstanceMethod(FBSceneClass, original);
        }
        class_addMethod(FBSceneClass, hook,
                        (IMP)hook_FBScene_performUpdateWithoutActivation,
                        method_getTypeEncoding(originalMethod));
        Method hookMethod = class_getInstanceMethod(FBSceneClass, hook);
        if(hookMethod) method_exchangeImplementations(originalMethod, hookMethod);
        LCNavLogF(@"[LCNav] scene safe-area + foreground-hold hook installed (one door)");
    }
}
