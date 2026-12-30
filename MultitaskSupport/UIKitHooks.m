//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  The per-scene foreground hold, whole: one hold keeping a guest
//  scene foreground-active while its window is swapped or stands
//  minimized, guarded by the
//  named doors, the generic doors found on the class at runtime
//  (updateUISettingsWithBlock:, updateSettings:, pb_update: and
//  whatever else this system really carries -- the header list
//  alone was never the wall the hosting controller writes
//  through), the door-exit reassert, and the watchdog behind
//  them. Every door is verified before it is exchanged: it must
//  exist on this system and its type encoding must be the
//  void-and-objects shape the hook is written for (the generic
//  and scalar installers verify their own candidates' encodings
//  the same way), or it is logged and left alone. The one piece
//  never restored is the updateSettings: reroute through
//  _performUpdateWithoutActivation:, which took the host down
//  on device (see LCScenePrepareDoor). _performUpdateWithout-
//  Activation: is also the door upstream hooks for the
//  safe-area fix; the hold stands in that same wrapped block.
//
@import ObjectiveC;
#import <objc/message.h>
#import <ctype.h>
#import <string.h>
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

@interface FBScene(hooks)
- (void)hook__performUpdateWithoutActivation:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context completion:(id)completion;
- (void)hook_updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
- (void)hook_updateSettings:(UIMutableApplicationSceneSettings *)settings withTransitionContext:(id)context;
- (void)hook_updateSettingsWithTransitionBlock:(UIApplicationSceneTransitionContext *(^)(id settings))transitionBlock;
/// The activating update, same block shape as the without-activation
/// one beside it in the class (mutable settings, transition context);
/// the introspection line at init logs this system's own type
/// encoding for it, so a device log can say if that ever stops being
/// true. Declared here, not in the private header: only the hold
/// names these, and every one is swizzled only if it exists.
- (void)performUpdate:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
- (void)hook_performUpdate:(void (^)(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context))updateBlock;
@end

#pragma mark - Per-scene lifecycle hold

/// See the declaration in UIKitPrivate+MultitaskSupport.h. One of
/// these rides each FBScene as an associated object: the standing
/// foreground hold, if any. There is no background or deactivated
/// hold any more: minimizing is visual only, the scene stays
/// foreground, and the guest keeps running (see utils.h).
@interface LCSceneHoldState : NSObject
@property(nonatomic) BOOL holdActive;
@property(nonatomic) NSUInteger generation;
/// The reassert's own push is in flight; its update must not start
/// another (see LCSceneReassertHold).
@property(nonatomic) BOOL reasserting;
/// Hooked doors currently on the stack for this scene. One update
/// funnels through several (an outer update block, an inner
/// settings setter), and the scene's settings need not be committed
/// until the outermost returns — a reassert from an inner door
/// could push a second update into a scene mid-transaction. Only
/// the door that brings the depth back to zero reasserts.
@property(nonatomic) NSInteger doorDepth;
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

#pragma mark - Runtime encodings (the doors are private; nothing is guessed)

/// One type out of an Objective-C encoding, as a short token:
/// "v", "@", "@?" (block), ":", "B", "Q", "{" (struct), "^", ...
/// Qualifiers are skipped, class names and struct bodies with them.
static const char *LCSkipTypeEncoding(const char *p, NSString **token) {
    while(*p && strchr("rnNoORVA", *p)) p++;
    if(!*p) { *token = nil; return p; }
    char c = *p;
    if(c == '@') {
        if(p[1] == '?') { *token = @"@?"; return p + 2; }
        if(p[1] == '"') {
            const char *end = strchr(p + 2, '"');
            *token = @"@";
            return end ? end + 1 : p + 1;
        }
        *token = @"@";
        return p + 1;
    }
    if(c == '{' || c == '(' || c == '[') {
        char close = c == '{' ? '}' : c == '(' ? ')' : ']';
        int depth = 0;
        while(*p) {
            if(*p == c) depth++;
            else if(*p == close && --depth == 0) { p++; break; }
            p++;
        }
        *token = [NSString stringWithFormat:@"%c", c];
        return p;
    }
    if(c == '^') {
        NSString *ignored = nil;
        const char *end = LCSkipTypeEncoding(p + 1, &ignored);
        *token = @"^";
        return end;
    }
    if(c == 'b') { // bitfield, width follows
        p++;
        while(isdigit((unsigned char)*p)) p++;
        *token = @"b";
        return p;
    }
    *token = [NSString stringWithFormat:@"%c", c];
    return p + 1;
}

/// "v24@0:8@?16" -> [v, @, :, @?]. Offsets are dropped; a method's
/// tokens are return, self, _cmd, then its arguments, and a block's
/// are return, the block itself, then its arguments.
static NSArray<NSString *> *LCParseTypeEncoding(const char *encoding) {
    if(!encoding) return @[];
    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    const char *p = encoding;
    while(*p) {
        while(*p && (isdigit((unsigned char)*p) || *p == ' ')) p++;
        if(!*p) break;
        NSString *token = nil;
        p = LCSkipTypeEncoding(p, &token);
        if(token) [tokens addObject:token];
    }
    return tokens;
}

static BOOL LCObjectIsBlock(id object) {
    static Class blockClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ blockClass = NSClassFromString(@"NSBlock"); });
    return object && blockClass && [object isKindOfClass:blockClass];
}

/// A block's own signature, from its descriptor (the public block
/// ABI), or NULL when it carries none. This is what lets a private
/// door's block be wrapped in its real shape instead of a guessed
/// one: a (settings, context) mutator, a completion and a
/// context-returning transition block all arrive as @? and only the
/// signature tells them apart.
static const char *LCBlockSignature(id block) {
    if(!LCObjectIsBlock(block)) return NULL;
    struct { void *isa; int flags; int reserved; void *invoke; void *descriptor; } *literal =
        (__bridge void *)block;
    enum { LCBlockHasCopyDispose = 1 << 25, LCBlockHasSignature = 1 << 30 };
    if(!(literal->flags & LCBlockHasSignature) || !literal->descriptor) return NULL;
    char *descriptor = (char *)literal->descriptor + sizeof(uintptr_t) * 2;
    if(literal->flags & LCBlockHasCopyDispose) descriptor += sizeof(void *) * 2;
    return *(const char **)descriptor;
}

/// While a hold stands, forces this update back to foreground-
/// active: foreground YES, deactivation reasons none. Writes only
/// what differs, so an update already agreeing with the hold (every
/// resize frame, in the normal case) gains no diff and no log line.
/// Idempotent, which it must be: one update can pass through more
/// than one hooked entry point on its way out. Geometry,
/// orientation, safe area and everything else pass through
/// untouched, so a resize under a hold still resizes.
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
        if(!state.holdActive) return;
        BOOL foreground = [settings isForeground];
        NSUInteger deactivation = hasDeactivation ? settings.deactivationReasons : 0;
        if(foreground && deactivation == 0) return;
        [settings setForeground:YES];
        if(hasDeactivation) settings.deactivationReasons = 0;
        LCNavLogF(@"[LCNav] scene hold forced scene=%p via=%@ foreground %d->1 deactivationReasons %lu->0",
              scene, via, foreground, (unsigned long)deactivation);
    }
}

static BOOL LCSceneHasActiveHold(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) { return state.holdActive; }
}

/// The held values written straight to the scene, where they do
/// not already stand: opening a hold over a window that is
/// foreground-active sends the guest no settings update for
/// nothing, in the same turn as the corner and resize diffs of a
/// switch. A mismatch (the watchdog, a reassert, a minimize whose
/// hosting controller already wrote background) still writes,
/// which is every case that needs the diff.
static void LCScenePushForeground(FBScene *scene) {
    if(![scene respondsToSelector:@selector(updateSettingsWithBlock:)]) return;
    id current = [scene settings];
    if([current respondsToSelector:@selector(isForeground)]
       && [current isForeground]
       && (![current respondsToSelector:@selector(deactivationReasons)]
           || [current deactivationReasons] == 0)) {
        return;
    }
    [scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        [settings setForeground:YES];
        if([settings respondsToSelector:@selector(setDeactivationReasons:)]) {
            settings.deactivationReasons = 0;
        }
    }];
}

/// The scene as it actually stands once a hooked update has
/// returned, against the hold — and the hold written straight back
/// if they disagree. Applying the hold inside an update only governs
/// what that update carries; an update can flip the scene after
/// its block has run, inside the same call. This asks in the same
/// turn instead. One push only: the push is itself a hooked
/// update, and the flag is what keeps its return from asking again.
static void LCSceneReassertHold(FBScene *scene, NSString *via) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!scene || !state) return;
    @synchronized(state) {
        // Mid-update (an inner door, a completion run inside one):
        // the settings may not be committed yet, and the outermost
        // door reasserts on its way out.
        if(!state.holdActive || state.reasserting || state.doorDepth > 0) return;
    }
    id settings = [scene settings];
    if(![settings respondsToSelector:@selector(isForeground)]) return;
    BOOL foreground = [settings isForeground];
    NSUInteger deactivation = [settings respondsToSelector:@selector(deactivationReasons)]
        ? [settings deactivationReasons] : 0;
    if(foreground && deactivation == 0) return;
    @synchronized(state) {
        // Still the same hold, and nobody else already answering it:
        // updates are not promised to arrive on one queue.
        if(!state.holdActive || state.reasserting) return;
        state.reasserting = YES;
    }
    LCNavLogF(@"[LCNav] scene hold reassert after %@ scene=%p foreground %d->1 deactivationReasons %lu->0",
              via, scene, foreground, (unsigned long)deactivation);
    LCScenePushForeground(scene);
    @synchronized(state) { state.reasserting = NO; }
}

static void LCSceneDoorEnter(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    if(!state) return;
    @synchronized(state) { state.doorDepth++; }
}

/// Every hooked door leaves through here: the outermost one asks
/// whether the scene as committed agrees with the hold, inner ones
/// (the setter an update block funnels into) do not push into a
/// transaction still in flight.
static void LCSceneDoorExitAndReassert(FBScene *scene, NSString *via) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(state) {
        @synchronized(state) { if(state.doorDepth > 0) state.doorDepth--; }
    }
    LCSceneReassertHold(scene, via);
}

/// A hold guards the doors we know; a diff that reaches the scene
/// by one we do not — or lands after the hold's own push and is
/// never followed by another update — would stand unanswered, and
/// a minimized guest would be told it left after all. So the scene
/// as it actually stands is checked a beat, a moment and a second
/// and a half after the hold opens, and a foreground that disagrees
/// is written straight back. Generation-checked at every look: a
/// newer hold or a release stops this watchdog where it stands.
/// Only a mismatch logs; a hold simply standing is not news.
static void LCSceneScheduleHoldWatchdogCheck(FBScene *scene, NSUInteger generation, NSInteger attempt, NSTimeInterval elapsed) {
    NSTimeInterval intervals[] = {0.2, 0.4, 0.9, 1.5};
    NSTimeInterval delay = attempt < 4 ? intervals[attempt] : 1.0;
    __weak FBScene *weakScene = scene;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        FBScene *scene = weakScene;
        LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
        if(!scene || !state) return;
        NSTimeInterval at = elapsed + delay;
        @synchronized(state) {
            if(!state.holdActive || state.generation != generation) return;
        }
        id settings = [scene settings];
        if(![settings respondsToSelector:@selector(isForeground)]) return;
        BOOL foreground = [settings isForeground];
        NSUInteger deactivation = [settings respondsToSelector:@selector(deactivationReasons)]
            ? [settings deactivationReasons] : 0;
        BOOL agrees = foreground && deactivation == 0;
        if(!agrees) {
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs MISMATCH scene=%p foreground %d->1 deactivationReasons %lu->0 generation=%lu; writing it back directly",
                      at, scene, foreground, (unsigned long)deactivation,
                      (unsigned long)generation);
            LCScenePushForeground(scene);
        }
        if(attempt < 3 || (!agrees && attempt < 18)) {
            LCSceneScheduleHoldWatchdogCheck(scene, generation, attempt + 1, at);
        } else if(!agrees) {
            LCNavLogF(@"[LCNav] scene hold watchdog giving up after +%.1fs scene=%p generation=%lu: something below FBScene keeps rewriting it",
                      at, scene, (unsigned long)generation);
        }
    });
}

static void LCSceneScheduleHoldWatchdog(FBScene *scene, NSUInteger generation) {
    LCSceneScheduleHoldWatchdogCheck(scene, generation, 0, 0);
}

NSUInteger LCSceneHoldForeground(FBScene *scene) {
    if(!scene) return 0;
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    NSUInteger generation;
    @synchronized(state) {
        state.holdActive = YES;
        state.generation++;
        if(state.generation == 0) state.generation++;
        generation = state.generation;
    }
    // The hold stands before the push, so the push itself — and
    // anything the hosting controller answers it with — is already
    // under it.
    LCNavLogF(@"[LCNav] scene foreground hold on scene=%p generation=%lu",
              scene, (unsigned long)generation);
    LCScenePushForeground(scene);
    LCSceneScheduleHoldWatchdog(scene, generation);
    return generation;
}

BOOL LCSceneReleaseForegroundHold(FBScene *scene, NSUInteger generation) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state || generation == 0) return NO;
    @synchronized(state) {
        if(!state.holdActive || state.generation != generation) return NO;
        state.holdActive = NO;
    }
    LCNavLogF(@"[LCNav] scene foreground hold released scene=%p generation=%lu", scene, (unsigned long)generation);
    return YES;
}

/// Hook to fix safe area scaling and orientation. We use superview's safeAreaInsets because self one tends to bug out with certain scaling, and also allows us to customize safe area while in PiP mode later on.
/// This hook applies across 18.0-27.0. 17.4+ is uncertain.
API_AVAILABLE(ios(17.0))
void hook_FBScene_performUpdateWithoutActivation(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    LCSceneDoorEnter(self);
    // We don't wanna mess up system extensions on iOS 26+
    if(LCHasRemoteSheetProviderSelector && self.ui_viewServiceComponent) {
        if(!LCSceneHasActiveHold(self) || !updateBlock) {
            [self hook__performUpdateWithoutActivation:updateBlock];
            LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
            return;
        }
        // A held scene is ours whatever else it carries: no safe-area
        // work here, only the hold after the update's own block.
        __weak FBScene *weakScene = self;
        [self hook__performUpdateWithoutActivation:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
            updateBlock(settings, context);
            LCSceneApplyHold(weakScene, settings, @"_performUpdateWithoutActivation");
        }];
        LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
        return;
    }

    if(!updateBlock) {
        [self hook__performUpdateWithoutActivation:updateBlock];
        LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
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
    LCSceneDoorExitAndReassert(self, @"_performUpdateWithoutActivation");
}

/// The other two doors into the same scene, hooked for the hold
/// alone: which of the three the hosting controller uses for a given
/// diff is its own business, and a hold that guards only one of them
/// is the one-shot write again with extra steps. Applying the hold
/// is idempotent, so an update that passes through two doors is
/// forced once and then already agrees.
void hook_FBScene_updateSettingsWithBlock(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *)) {
    LCSceneDoorEnter(self);
    if(!updateBlock) {
        [self hook_updateSettingsWithBlock:updateBlock];
        LCSceneDoorExitAndReassert(self, @"updateSettingsWithBlock");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        updateBlock(settings);
        LCSceneApplyHold(weakScene, settings, @"updateSettingsWithBlock");
    }];
    LCSceneDoorExitAndReassert(self, @"updateSettingsWithBlock");
}

void hook_FBScene_updateSettingsWithTransitionContext(FBScene* self, SEL _cmd, UIMutableApplicationSceneSettings *settings, id context, id completion) {
    LCSceneDoorEnter(self);
    // Settings arrive already filled here, so the hold lands before
    // the original ever sees them.
    LCSceneApplyHold(self, settings, @"updateSettings:withTransitionContext:");
    [self hook_updateSettings:settings withTransitionContext:context completion:completion];
    LCSceneDoorExitAndReassert(self, @"updateSettings:withTransitionContext:completion:");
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
    LCSceneDoorEnter(self);
    LCSceneApplyHold(self, settings, @"updateSettings:withTransitionContext: (no completion)");
    [self hook_updateSettings:settings withTransitionContext:context];
    LCSceneDoorExitAndReassert(self, @"updateSettings:withTransitionContext:");
}

void hook_FBScene_updateSettingsWithTransitionBlock(FBScene* self, SEL _cmd, UIApplicationSceneTransitionContext *(^transitionBlock)(id settings)) {
    LCSceneDoorEnter(self);
    if(!transitionBlock) {
        [self hook_updateSettingsWithTransitionBlock:transitionBlock];
        LCSceneDoorExitAndReassert(self, @"updateSettingsWithTransitionBlock");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_updateSettingsWithTransitionBlock:^UIApplicationSceneTransitionContext *(id settings) {
        UIApplicationSceneTransitionContext *context = transitionBlock(settings);
        LCSceneApplyHold(weakScene, settings, @"updateSettingsWithTransitionBlock");
        return context;
    }];
    LCSceneDoorExitAndReassert(self, @"updateSettingsWithTransitionBlock");
}

/// The activating update. Everything above governs updates
/// that leave activation alone; a hosting controller hung
/// back on the host activates its scene a beat later, on its
/// own. It gets the hold
/// inside its own block and the reassert on return, like
/// every other door. Nothing here swallows an activation:
/// the bare-activate hooks that claimed to were never
/// installed, and are gone.
void hook_FBScene_performUpdate(FBScene* self, SEL _cmd, void (^updateBlock)(UIMutableApplicationSceneSettings *, FBSSceneTransitionContext *)) {
    LCSceneDoorEnter(self);
    if(!updateBlock) {
        [self hook_performUpdate:updateBlock];
        LCSceneDoorExitAndReassert(self, @"performUpdate");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_performUpdate:^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
        LCSceneApplyHold(weakScene, settings, @"performUpdate");
    }];
    // The whole point of this door: whatever the activation half of
    // the call did after the block, asked about in the same turn.
    LCSceneDoorExitAndReassert(self, @"performUpdate");
}

#pragma mark - Every other door, found at runtime

/// The named doors above were a list somebody wrote from headers,
/// and on this system the list is wrong. The device log that
/// proved it: "FBScene has no activate on this system" beside an
/// inventory carrying activate:(v24@0:8@?16), pb_activate:,
/// pb_update:, updateUISettingsWithBlock: and updateSettings: —
/// none of them hooked. UIKit's hosting controller writes through
/// its own UI-settings door, so a hold guarding only the header
/// list was never consulted at all: the controller flipped the
/// scene after every watchdog write-back, and a background diff
/// landed unanswered in the middle of a window switch.
///
/// So the remaining doors are not named here at all. At init the
/// class and its superclasses are walked, every void method whose
/// name says it activates, deactivates or writes settings and
/// whose runtime encoding is objects and blocks only gets the same
/// hold, and what was installed and what was skipped (with its
/// encoding) goes in the log. A renamed door on the next system is
/// then either caught by the pattern or named in the log, never
/// guessed at from a playing video. Blocks are wrapped in the
/// shape their own signature declares, settings objects are forced
/// before the original sees them, and the outermost door reasserts
/// on the way out — the named hooks' behaviour, for doors nobody
/// had to list.
/// The hold, applied to whatever a door carried: a settings object
/// in so many words, or — under a hold only, as with
/// configureParameters: — an object carrying one. Anything else
/// (a transition context, an error, a client-settings object with
/// no foreground) is left exactly as it came.
static void LCSceneApplyHoldToObject(FBScene *scene, id object, NSString *via) {
    if(!scene || !object || object == NSNull.null || LCObjectIsBlock(object)) return;
    if([object respondsToSelector:@selector(isForeground)]
       && [object respondsToSelector:@selector(setForeground:)]) {
        LCSceneApplyHold(scene, object, via);
        return;
    }
    if(LCSceneHasActiveHold(scene) && [object respondsToSelector:@selector(settings)]) {
        id settings = ((id (*)(id, SEL))objc_msgSend)(object, @selector(settings));
        if(settings && settings != object
           && [settings respondsToSelector:@selector(isForeground)]
           && [settings respondsToSelector:@selector(setForeground:)]) {
            LCSceneApplyHold(scene, settings, via);
        }
    }
}

static void LCSceneLogDoorOnce(NSString *key, NSString *line) {
    static NSMutableSet<NSString *> *logged;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ logged = [NSMutableSet set]; });
    @synchronized(logged) {
        if([logged containsObject:key]) return;
        [logged addObject:key];
    }
    LCNavLogF(@"%@", line);
}

/// A private door's block, wrapped so the hold lands after its own
/// work — in the block's real shape, read from its signature. A
/// shape this does not cover (a scalar argument, no signature at
/// all) passes through unwrapped and is logged once; the door's
/// reassert on return is what covers it then.
static id LCWrapSceneBlock(FBScene *scene, id block, NSString *via) {
    const char *signature = LCBlockSignature(block);
    NSArray<NSString *> *tokens = signature ? LCParseTypeEncoding(signature) : @[];
    if(tokens.count < 2) {
        LCSceneLogDoorOnce([via stringByAppendingString:@"|nosig"],
            [NSString stringWithFormat:@"[LCNav] scene door %@ block has no signature; left unwrapped, reassert covers it", via]);
        return block;
    }
    NSArray<NSString *> *arguments = [tokens subarrayWithRange:NSMakeRange(2, tokens.count - 2)];
    BOOL objectsOnly = YES;
    for(NSString *token in arguments) {
        if(![token isEqualToString:@"@"] && ![token isEqualToString:@"@?"]) objectsOnly = NO;
    }
    BOOL returnsVoid = [tokens[0] isEqualToString:@"v"];
    BOOL returnsObject = [tokens[0] isEqualToString:@"@"] || [tokens[0] isEqualToString:@"@?"];
    if(!objectsOnly || arguments.count > 3 || (!returnsVoid && !returnsObject)) {
        LCSceneLogDoorOnce([NSString stringWithFormat:@"%@|%s", via, signature],
            [NSString stringWithFormat:@"[LCNav] scene door %@ block shape %s not wrapped; reassert covers it", via, signature]);
        return block;
    }
    LCSceneLogDoorOnce([NSString stringWithFormat:@"%@|%s", via, signature],
        [NSString stringWithFormat:@"[LCNav] scene door %@ block %s wrapped under the hold", via, signature]);
    __weak FBScene *weakScene = scene;
    id wrapper = nil;
    if(returnsVoid) {
        switch(arguments.count) {
            case 0: {
                void (^original)(void) = (void (^)(void))block;
                // A completion: whatever the update did after its
                // door returned is standing by now, so ask again.
                wrapper = ^void(void) { original(); LCSceneReassertHold(weakScene, via); };
                break;
            }
            case 1: {
                void (^original)(id) = (void (^)(id))block;
                wrapper = ^void(id a) { original(a); LCSceneApplyHoldToObject(weakScene, a, via); };
                break;
            }
            case 2: {
                void (^original)(id, id) = (void (^)(id, id))block;
                wrapper = ^void(id a, id b) {
                    original(a, b);
                    LCSceneApplyHoldToObject(weakScene, a, via);
                    LCSceneApplyHoldToObject(weakScene, b, via);
                };
                break;
            }
            default: {
                void (^original)(id, id, id) = (void (^)(id, id, id))block;
                wrapper = ^void(id a, id b, id c) {
                    original(a, b, c);
                    LCSceneApplyHoldToObject(weakScene, a, via);
                    LCSceneApplyHoldToObject(weakScene, b, via);
                    LCSceneApplyHoldToObject(weakScene, c, via);
                };
                break;
            }
        }
    } else {
        switch(arguments.count) {
            case 0: {
                id (^original)(void) = (id (^)(void))block;
                wrapper = ^id(void) { return original(); };
                break;
            }
            case 1: {
                id (^original)(id) = (id (^)(id))block;
                wrapper = ^id(id a) {
                    id result = original(a);
                    LCSceneApplyHoldToObject(weakScene, a, via);
                    return result;
                };
                break;
            }
            case 2: {
                id (^original)(id, id) = (id (^)(id, id))block;
                wrapper = ^id(id a, id b) {
                    id result = original(a, b);
                    LCSceneApplyHoldToObject(weakScene, a, via);
                    LCSceneApplyHoldToObject(weakScene, b, via);
                    return result;
                };
                break;
            }
            default: {
                id (^original)(id, id, id) = (id (^)(id, id, id))block;
                wrapper = ^id(id a, id b, id c) {
                    id result = original(a, b, c);
                    LCSceneApplyHoldToObject(weakScene, a, via);
                    LCSceneApplyHoldToObject(weakScene, b, via);
                    LCSceneApplyHoldToObject(weakScene, c, via);
                    return result;
                };
                break;
            }
        }
    }
    return wrapper ? [wrapper copy] : block;
}

/// No door is ever rerouted through
/// _performUpdateWithoutActivation:: that reroute (run #66) took
/// the host down on device entering the cards, and a private call
/// answered in a shape its caller never asked for is exactly the
/// kind of thing UIKit may only punish a turn or two later. Every
/// door is an ordinary update door, its block wrapped and the hold
/// applied inside it, the door-exit reassert answering whatever
/// UIKit flipped after.

/// What a generic door does before its original: the
/// arguments to pass on, blocks wrapped so the hold lands
/// inside their own work, settings objects already forced.
/// It never swallows, reroutes or drops the call.
static NSArray *LCScenePrepareDoor(FBScene *scene, NSString *name, NSArray *arguments) {
    // No hold, no intervention: the original arguments go on
    // exactly as they came -- no block wrapped, no object probed,
    // nothing recorded. Scene birth and every ordinary launch
    // update take this path, which is the shape build 204 shipped
    // without crashing; the full-enumeration machinery that
    // wrapped every block on every matching private method is
    // what 205 added and what launch died on.
    if(!LCSceneHasActiveHold(scene)) return arguments;
    // A standing hold never swallows, reroutes or drops a call
    // either: activation and deactivation pass through with their
    // blocks wrapped (so the hold lands inside the update), and
    // the door-exit reassert answers any flip UIKit makes after
    // its own block. Rerouting an update block through
    // _performUpdateWithoutActivation: is the run #66 operation
    // that took the host down; it is not used in any direction.
    NSMutableArray *prepared = [NSMutableArray arrayWithCapacity:arguments.count];
    for(id argument in arguments) {
        if(argument == NSNull.null) {
            [prepared addObject:argument];
        } else if(LCObjectIsBlock(argument)) {
            [prepared addObject:LCWrapSceneBlock(scene, argument, name) ?: argument];
        } else {
            LCSceneApplyHoldToObject(scene, argument, name);
            [prepared addObject:argument];
        }
    }
    return prepared;
}

static id LCDoorArgument(NSArray *arguments, NSUInteger index) {
    id argument = arguments[index];
    return argument == NSNull.null ? nil : argument;
}

/// One implementation per arity, objects and blocks only — the
/// installer has already refused every other encoding, so no
/// scalar is ever read out of a register it was not passed in.
static IMP LCSceneGenericDoorIMP(NSString *name, SEL hook, NSUInteger argumentCount) {
    switch(argumentCount) {
        case 0:
            return imp_implementationWithBlock(^(FBScene *scene) {
                if(!LCSceneHasActiveHold(scene)) {
                    ((void (*)(id, SEL))objc_msgSend)(scene, hook);
                    return;
                }
                LCSceneDoorEnter(scene);
                if(LCScenePrepareDoor(scene, name, @[])) {
                    ((void (*)(id, SEL))objc_msgSend)(scene, hook);
                }
                LCSceneDoorExitAndReassert(scene, name);
            });
        case 1:
            return imp_implementationWithBlock(^(FBScene *scene, id a) {
                if(!LCSceneHasActiveHold(scene)) {
                    ((void (*)(id, SEL, id))objc_msgSend)(scene, hook, a);
                    return;
                }
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name, @[a ?: NSNull.null]);
                if(arguments) ((void (*)(id, SEL, id))objc_msgSend)(scene, hook, LCDoorArgument(arguments, 0));
                LCSceneDoorExitAndReassert(scene, name);
            });
        case 2:
            return imp_implementationWithBlock(^(FBScene *scene, id a, id b) {
                if(!LCSceneHasActiveHold(scene)) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(scene, hook, a, b);
                    return;
                }
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name,
                    @[a ?: NSNull.null, b ?: NSNull.null]);
                if(arguments) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(scene, hook,
                        LCDoorArgument(arguments, 0), LCDoorArgument(arguments, 1));
                }
                LCSceneDoorExitAndReassert(scene, name);
            });
        case 3:
            return imp_implementationWithBlock(^(FBScene *scene, id a, id b, id c) {
                if(!LCSceneHasActiveHold(scene)) {
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(scene, hook, a, b, c);
                    return;
                }
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name,
                    @[a ?: NSNull.null, b ?: NSNull.null, c ?: NSNull.null]);
                if(arguments) {
                    ((void (*)(id, SEL, id, id, id))objc_msgSend)(scene, hook,
                        LCDoorArgument(arguments, 0), LCDoorArgument(arguments, 1),
                        LCDoorArgument(arguments, 2));
                }
                LCSceneDoorExitAndReassert(scene, name);
            });
        default:
            return imp_implementationWithBlock(^(FBScene *scene, id a, id b, id c, id d) {
                if(!LCSceneHasActiveHold(scene)) {
                    ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(scene, hook, a, b, c, d);
                    return;
                }
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name,
                    @[a ?: NSNull.null, b ?: NSNull.null, c ?: NSNull.null, d ?: NSNull.null]);
                if(arguments) {
                    ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(scene, hook,
                        LCDoorArgument(arguments, 0), LCDoorArgument(arguments, 1),
                        LCDoorArgument(arguments, 2), LCDoorArgument(arguments, 3));
                }
                LCSceneDoorExitAndReassert(scene, name);
            });
    }
}

/// What this system's FBScene really offers, one line at init: every
/// method of the class and its superclasses naming an update, an
/// activation, settings or parameters, with its type encoding. The
/// hold has now been beaten twice by a door nobody had listed; the
/// next device log should carry the whole wall instead of leaving
/// the next round to guess private names from a playing video.
static void LCLogSceneMethodInventory(Class sceneClass) {
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    for(Class cls = sceneClass; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        for(unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            NSString *lower = name.lowercaseString;
            if(![lower containsString:@"update"] && ![lower containsString:@"activate"]
               && ![lower containsString:@"settings"] && ![lower containsString:@"parameter"]) continue;
            if([seen containsObject:name]) continue;
            [seen addObject:name];
            const char *encoding = method_getTypeEncoding(methods[i]);
            [entries addObject:[NSString stringWithFormat:@"%@(%s)", name, encoding ?: "?"]];
        }
        free(methods);
    }
    [entries sortUsingSelector:@selector(compare:)];
    LCNavLogF(@"[LCNav] FBScene methods update/activate/settings/parameter (%lu): %@",
              (unsigned long)entries.count, [entries componentsJoinedByString:@" "]);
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
static void LCSwizzleSceneMethodCore(Class sceneClass, SEL original, SEL hook, IMP implementation, NSUInteger argumentCount, BOOL verifyObjectShape) {
    Method method = class_getInstanceMethod(sceneClass, original);
    if(!method) {
        LCNavLogF(@"[LCNav] FBScene has no %@ on this system; scene hold guards the remaining entry points",
                  NSStringFromSelector(original));
        return;
    }
    if(class_getInstanceMethod(sceneClass, hook)) return;
    const char *encoding = method_getTypeEncoding(method);
    // The scalar installer has already verified its candidate's
    // encoding token by token before naming it here (its one
    // argument is not an object); the named and generic doors
    // get the shape asked here.
    BOOL shapeMatches = !verifyObjectShape;
    if(verifyObjectShape) @try {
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

static void LCSwizzleSceneMethod(Class sceneClass, SEL original, SEL hook, IMP implementation, NSUInteger argumentCount) {
    LCSwizzleSceneMethodCore(sceneClass, original, hook, implementation, argumentCount, YES);
}

/// The doors beyond the named list that the hosting controller
/// really writes through, by exact name only -- the four the
/// device inventory proved (see the generic-machinery comment
/// above). This used to be a runtime enumeration of every method
/// whose name merely contained update/activate/settings, which
/// hooked an unknown set of private methods, wrapped every block
/// they carried even with no hold standing, and is the surface
/// multitask launch started crashing on in build 205 (204, with
/// only the six named doors, launched fine). An exact allowlist
/// is enumerable in the log and in review; a renamed door on a
/// future system is named by the inventory line and added here
/// in so many words, never guessed by substring.
static void LCInstallGenericSceneHooks(Class sceneClass) {
    NSString *doors[] = {
        @"updateUISettingsWithBlock:",
        @"updateSettings:",
        @"pb_update:",
        @"activate:",
    };
    NSMutableArray<NSString *> *installed = [NSMutableArray array];
    NSMutableArray<NSString *> *skipped = [NSMutableArray array];
    for(NSUInteger d = 0; d < sizeof(doors) / sizeof(doors[0]); d++) {
        NSString *name = doors[d];
        Method method = class_getInstanceMethod(sceneClass, NSSelectorFromString(name));
        if(!method) {
            [skipped addObject:[NSString stringWithFormat:@"%@(absent)", name]];
            continue;
        }
        const char *encoding = method_getTypeEncoding(method);
        NSArray<NSString *> *tokens = LCParseTypeEncoding(encoding);
        // Strict shape: void return, self, _cmd, then 1-2 object
        // or block arguments, and the selector's colon count must
        // agree with the argument count (a variadic or otherwise
        // differently-shaped private method is left alone).
        NSUInteger colons = [[name componentsSeparatedByString:@":"] count] - 1;
        NSArray<NSString *> *arguments = tokens.count >= 3
            ? [tokens subarrayWithRange:NSMakeRange(3, tokens.count - 3)] : @[];
        BOOL shape = tokens.count >= 4 && [tokens[0] isEqualToString:@"v"]
            && [tokens[1] isEqualToString:@"@"] && [tokens[2] isEqualToString:@":"]
            && arguments.count >= 1 && arguments.count <= 2
            && arguments.count == colons;
        for(NSString *token in arguments) {
            if(![token isEqualToString:@"@"] && ![token isEqualToString:@"@?"]) shape = NO;
        }
        if(!shape) {
            [skipped addObject:[NSString stringWithFormat:@"%@(%s)", name, encoding ?: "?"]];
            continue;
        }
        SEL hook = NSSelectorFromString([@"lc_hold_" stringByAppendingString:name]);
        LCSwizzleSceneMethod(sceneClass, NSSelectorFromString(name), hook,
                             LCSceneGenericDoorIMP(name, hook, arguments.count),
                             arguments.count);
        if(class_getInstanceMethod(sceneClass, hook)) {
            [installed addObject:name];
        } else {
            [skipped addObject:[NSString stringWithFormat:@"%@(install-failed)", name]];
        }
    }
    LCNavLogF(@"[LCNav] scene hold generic doors installed (%lu): %@",
              (unsigned long)installed.count, [installed componentsJoinedByString:@" "]);
    if(skipped.count) {
        LCNavLogF(@"[LCNav] scene hold door candidates skipped, absent or encoding not void-and-objects (%lu): %@",
                  (unsigned long)skipped.count, [skipped componentsJoinedByString:@" "]);
    }
}

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        LCInstallFluidSliderInteractionFix();
        Class FBSceneClass = PrivClass(FBScene);
        if(!FBSceneClass) return;
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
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
        // Before the activating doors are swizzled, so the inventory
        // is the system's own list, hook selectors aside.
        LCLogSceneMethodInventory(FBSceneClass);
        LCSwizzleSceneMethod(FBSceneClass, @selector(performUpdate:),
                             @selector(hook_performUpdate:),
                             (IMP)hook_FBScene_performUpdate, 1);
        // configureParameters: and the bare activate doors are
        // deliberately not hooked: configureParameters: is a
        // scene-birth door, and neither it nor
        // activateWithTransitionContext: is a proven hosting
        // write door -- both were new in the build multitask
        // launch started crashing on. The activation this system
        // really has, activate: with its update block, is in the
        // allowlist below.
        // Then every door that list never had — on this system
        // activate: itself, pb_activate:, pb_update:,
        // updateUISettingsWithBlock:, updateSettings: and whatever
        // else the class really carries (see the generic machinery
        // above). After the named hooks, so theirs stand and only
        // the rest is found.
        LCInstallGenericSceneHooks(FBSceneClass);
    }
}
