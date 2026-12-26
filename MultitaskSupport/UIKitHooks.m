//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  Official level only: the safe-area fix on
//  _performUpdateWithoutActivation:, exactly the one door upstream
//  LiveContainer hooks. The FBScene lifecycle hold that used to
//  live here — every update/activate/deactivate door swizzled,
//  blocks wrapped, activations swallowed, a watchdog reasserting —
//  is gone. On iOS 27.3.1 the host died right after that hook
//  group installed, and before that inside its wrapped
//  updateSettings; official LiveContainer and open-source
//  zContainer, which never intercept the scene, open fine.
//  Backgrounding is now one settings write (foreground off) plus
//  hiding, the way upstream does it; reopening unhides and the
//  hosting controller activates on its own. Nothing here answers
//  a system update after the fact, so a guest may be told
//  foreground for a beat on a trip home — the still picture
//  covers the screen for that beat, and the write below is the
//  last word we send.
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
API_AVAILABLE(ios(17.0))
@implementation _UIFluidSliderInteraction(Hook)
- (NSInteger)_state {
    return 2;
}
@end

@interface FBScene(hooks)
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
@end

#pragma mark - One-shot scene state

/// What is left of the hold: a flag per scene saying it was sent
/// home and not yet reopened, so frame syncs that arrive while it
/// is home do not write foreground back on (see
/// appSceneVC:didUpdateFromSettings:), a flag saying a foreground
/// hold is standing over a swap — the delegate answers a
/// deactivation diff that lands in that window with a foreground
/// pin after the fact, since no door is intercepted to answer it
/// inside its own update — and a generation so a stale release
/// timer cannot lift a newer foreground mark.
@interface LCSceneState : NSObject
@property(nonatomic) BOOL backgroundHeld;
@property(nonatomic) BOOL foregroundHoldActive;
@property(nonatomic) NSUInteger foregroundGeneration;
/// Last nonzero deactivation reasons a settings diff really
/// carried, noted by the delegate path — the only reasons a
/// deactivated pause may write, never an invented bit.
@property(nonatomic) NSUInteger lastNonzeroDeactivationReasons;
@end

@implementation LCSceneState
@end

static LCSceneState *LCSceneStateForScene(FBScene *scene, BOOL create) {
    if(!scene) return nil;
    static const char *key = "LCSceneState";
    LCSceneState *state = objc_getAssociatedObject(scene, key);
    if(!state && create) {
        @synchronized(LCSceneState.class) {
            state = objc_getAssociatedObject(scene, key);
            if(!state) {
                state = [LCSceneState new];
                objc_setAssociatedObject(scene, key, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
    return state;
}

/// One settings write, only where it changes something. Settings
/// shape is private: a renamed setter degrades to no write,
/// never a crash.
static void LCSceneWriteOnce(FBScene *scene, BOOL foreground, BOOL writeDeactivation, NSUInteger deactivation) {
    if(![scene respondsToSelector:@selector(updateSettingsWithBlock:)]) return;
    id current = [scene settings];
    if([current respondsToSelector:@selector(isForeground)]
       && [current isForeground] == foreground
       && (!writeDeactivation
           || ([current respondsToSelector:@selector(deactivationReasons)]
               && [current deactivationReasons] == deactivation))) {
        return;
    }
    [scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        if([settings respondsToSelector:@selector(setForeground:)]) {
            [settings setForeground:foreground];
        }
        if(writeDeactivation && [settings respondsToSelector:@selector(setDeactivationReasons:)]) {
            settings.deactivationReasons = deactivation;
        }
    }];
}

/// The deactivation reasons a background write may carry: only
/// ones the scene itself is standing in right now, never an
/// invented bit (it could mean occlusion, a call, the lock
/// screen to the guest). NO when it stands in none.
static BOOL LCSceneCurrentDeactivation(FBScene *scene, NSUInteger *reasons) {
    id current = [scene settings];
    if([current respondsToSelector:@selector(deactivationReasons)]
       && [current deactivationReasons] != 0) {
        *reasons = [current deactivationReasons];
        return YES;
    }
    LCSceneState *state = LCSceneStateForScene(scene, NO);
    if(state) {
        @synchronized(state) {
            if(state.lastNonzeroDeactivationReasons != 0) {
                *reasons = state.lastNonzeroDeactivationReasons;
                return YES;
            }
        }
    }
    *reasons = 0;
    return NO;
}

void LCSceneNoteDeactivationReasons(FBScene *scene, NSUInteger reasons) {
    if(!scene || reasons == 0) return;
    LCSceneState *state = LCSceneStateForScene(scene, YES);
    @synchronized(state) { state.lastNonzeroDeactivationReasons = reasons; }
}

NSUInteger LCSceneHoldForeground(FBScene *scene) {
    if(!scene) return 0;
    LCSceneState *state = LCSceneStateForScene(scene, YES);
    NSUInteger generation;
    @synchronized(state) {
        state.backgroundHeld = NO;
        state.foregroundHoldActive = YES;
        state.foregroundGeneration++;
        if(state.foregroundGeneration == 0) state.foregroundGeneration++;
        generation = state.foregroundGeneration;
    }
    LCSceneWriteOnce(scene, YES, YES, 0);
    return generation;
}

/// Foreground but deactivated, iOS's own home-gesture pause —
/// only with reasons the scene really stands in or a diff
/// really carried (noted by the delegate path). None seen:
/// refuses, and the caller falls back to the background
/// write; the resume pin brings the guest back.
NSUInteger LCSceneHoldDeactivated(FBScene *scene) {
    if(!scene) return 0;
    NSUInteger deactivation = 0;
    if(!LCSceneCurrentDeactivation(scene, &deactivation)) return 0;
    LCSceneState *state = LCSceneStateForScene(scene, YES);
    NSUInteger generation;
    @synchronized(state) {
        state.backgroundHeld = NO;
        state.foregroundHoldActive = YES;
        state.foregroundGeneration++;
        if(state.foregroundGeneration == 0) state.foregroundGeneration++;
        generation = state.foregroundGeneration;
    }
    LCSceneWriteOnce(scene, YES, YES, deactivation);
    return generation;
}

/// Sent home: flag it, write foreground off once. The caller
/// hides the window; staging after may provoke an activating
/// diff, answered by the caller's last-word write, with the
/// still picture covering the beat in between.
///
/// LiveContainer itself returning can propagate foreground to a
/// guest sent home (a device-proven wake-up). No hook answers
/// it; this one notification re-writes background once, only
/// where the scene really stands foreground again.
static void LCSceneRegisterBackgroundHeld(FBScene *scene) {
    static NSHashTable<FBScene *> *scenes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        scenes = [NSHashTable weakObjectsHashTable];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            NSArray<FBScene *> *snapshot;
            @synchronized(scenes) { snapshot = scenes.allObjects; }
            for(FBScene *held in snapshot) {
                if(!LCSceneIsBackgroundHeld(held)) continue;
                id current = [held settings];
                if([current respondsToSelector:@selector(isForeground)] && [current isForeground]) {
                    NSUInteger deactivation = 0;
                    BOOL has = LCSceneCurrentDeactivation(held, &deactivation);
                    LCNavLogF(@"[LCNav] scene background re-written on return scene=%p", held);
                    LCSceneWriteOnce(held, NO, has, deactivation);
                }
            }
        }];
    });
    @synchronized(scenes) { [scenes addObject:scene]; }
}

void LCSceneHoldBackground(FBScene *scene) {
    if(!scene) return;
    LCSceneState *state = LCSceneStateForScene(scene, YES);
    @synchronized(state) {
        state.backgroundHeld = YES;
        state.foregroundHoldActive = NO;
        state.foregroundGeneration++;
        if(state.foregroundGeneration == 0) state.foregroundGeneration++;
    }
    NSUInteger deactivation = 0;
    BOOL hasDeactivation = LCSceneCurrentDeactivation(scene, &deactivation);
    LCNavLogF(@"[LCNav] scene background written once scene=%p deactivationReasons=%lu",
              scene, (unsigned long)deactivation);
    LCSceneWriteOnce(scene, NO, hasDeactivation, deactivation);
    LCSceneRegisterBackgroundHeld(scene);
}

BOOL LCSceneIsBackgroundHeld(FBScene *scene) {
    LCSceneState *state = LCSceneStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) { return state.backgroundHeld; }
}

BOOL LCSceneIsForegroundHoldActive(FBScene *scene) {
    LCSceneState *state = LCSceneStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) { return state.foregroundHoldActive; }
}

BOOL LCSceneReleaseForegroundHold(FBScene *scene, NSUInteger generation) {
    LCSceneState *state = LCSceneStateForScene(scene, NO);
    if(!state || generation == 0) return NO;
    @synchronized(state) {
        if(state.backgroundHeld || state.foregroundGeneration != generation) return NO;
        state.foregroundHoldActive = NO;
        state.foregroundGeneration++;
        if(state.foregroundGeneration == 0) state.foregroundGeneration++;
    }
    return YES;
}

/// A reopen taking off what a trip home left. Nothing was
/// swallowed, so nothing is repaid: unhiding earns the hosting
/// controller's own activation, as upstream.
BOOL LCSceneClearHold(FBScene *scene) {
    LCSceneState *state = LCSceneStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) {
        if(!state.backgroundHeld) return NO;
        state.backgroundHeld = NO;
        state.foregroundHoldActive = NO;
        state.foregroundGeneration++;
        if(state.foregroundGeneration == 0) state.foregroundGeneration++;
    }
    LCNavLogF(@"[LCNav] scene background flag cleared scene=%p", scene);
    return YES;
}

void LCSceneWriteBackgroundOnce(FBScene *scene) {
    if(!scene) return;
    NSUInteger deactivation = 0;
    BOOL hasDeactivation = LCSceneCurrentDeactivation(scene, &deactivation);
    LCSceneWriteOnce(scene, NO, hasDeactivation, deactivation);
}

/// Hook to fix safe area scaling and orientation. We use superview's safeAreaInsets because self one tends to bug out with certain scaling, and also allows us to customize safe area while in PiP mode later on.
/// This hook applies across 18.0-27.0. 17.4+ is uncertain.
/// The one door upstream hooks, and the only one left here.
API_AVAILABLE(ios(17.0))
void hook_FBScene_performUpdateWithoutActivation(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    // We don't wanna mess up system extensions on iOS 26+
    if(LCHasRemoteSheetProviderSelector && self.ui_viewServiceComponent) {
        [self hook__performUpdateWithoutActivation:updateBlock];
        return;
    }
    if(!updateBlock) {
        [self hook__performUpdateWithoutActivation:updateBlock];
        return;
    }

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
    }];
}

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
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
        LCNavLogF(@"[LCNav] scene safe-area hook installed (official level, no lifecycle interception)");
    }
}
