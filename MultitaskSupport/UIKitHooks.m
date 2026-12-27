//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  The per-scene lifecycle hold, whole: foreground, deactivated
//  and background holds over one state machine, guarded by the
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
- (void)hook_configureParameters:(void (^)(FBSMutableSceneParameters *parameters))parametersBlock;
- (void)activate;
- (void)hook_activate;
- (void)activateWithTransitionContext:(id)context;
- (void)hook_activateWithTransitionContext:(id)context;
/// The activation this system really has (device log, iOS 27:
/// activate:(v24@0:8@?16) — there is no bare activate, which is
/// why the old hold logged "has no activate" and guarded nothing).
/// Its block is the same (settings, context) update block the
/// neighbouring performUpdate: takes; the generic door machinery
/// below hooks it by its runtime encoding, and this declaration is
/// only for repaying a suppressed activation with an empty block.
- (void)activate:(void (^)(id settings, id context))updateBlock;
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
/// An activation arrived under a background hold and was swallowed:
/// clearing the hold owes the scene one, or a window reopened after
/// it would sit in whatever half state the swallowed activation was
/// meant to finish.
@property(nonatomic) BOOL suppressedActivation;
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
/// The didBecomeActive reassert's own two-step write is in flight:
/// the inactive step (foreground, real deactivation reasons) must
/// reach the guest as a real diff, not be forced straight back to
/// background by the very hold it serves.
@property(nonatomic) BOOL bypassingHold;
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

/// The standing hold, if any. NO when none stands.
static BOOL LCSceneHoldInfo(FBScene *scene, BOOL *foreground, BOOL *hasDeactivation, NSUInteger *deactivation) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) {
        if(!state.holdActive) return NO;
        if(foreground) *foreground = state.holdForeground;
        if(hasDeactivation) *hasDeactivation = state.holdHasDeactivation;
        if(deactivation) *deactivation = state.holdDeactivationReasons;
        return YES;
    }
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
        if(!state.holdActive || state.bypassingHold) return;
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
        // The one door the parked scene exists to silence
        // (lc_parkSceneVC): an activating updateSettings:
        // forced under a BACKGROUND hold. It should no longer
        // arrive on a trip home or into the cards at all, so
        // if one still does, the log names who sent it -- the
        // first eight frames, this case only, never per update
        // and never under a foreground or deactivated hold.
        if(!state.holdForeground && [via isEqualToString:@"updateSettings:"]) {
            NSArray<NSString *> *stack = NSThread.callStackSymbols;
            LCNavLogF(@"[LCNav] scene hold forced via=updateSettings: under background hold, caller:\n%@",
                      [[stack subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, stack.count))]
                          componentsJoinedByString:@"\n"]);
        }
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
    // Already standing exactly there: no write at all. Opening a
    // foreground hold over a window that is foreground and active
    // used to send the guest a settings update for nothing, in the
    // same turn as the corner and resize diffs of a green-dot
    // switch — one more layout pass in a guest that was already
    // hitching. A mismatch (the watchdog, a reassert, a trip home)
    // still writes, which is every case that needs the diff.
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

/// The scene as it actually stands once a hooked update has
/// returned, against the hold — and the hold written straight back
/// if they disagree. Applying the hold inside an update only governs
/// what that update carries; an activating update can flip the scene
/// foreground *after* its block has run, inside the same call, which
/// is how a hosting controller reattached under a background hold
/// set a video playing at home with every hooked door showing the
/// hold applied. The watchdog caught that a fifth of a second later
/// and pushed it back, by which time the guest had been told, in
/// full, that it was in front. This asks in the same turn instead.
/// One push only: the push is itself a hooked update, and the flag
/// is what keeps its return from asking again.
static void LCSceneReassertHold(FBScene *scene, NSString *via) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!scene || !state) return;
    BOOL holdForeground, hasDeactivation;
    NSUInteger deactivation;
    @synchronized(state) {
        // Mid-update (an inner door, a completion run inside one):
        // the settings may not be committed yet, and the outermost
        // door reasserts on its way out.
        if(!state.holdActive || state.reasserting || state.bypassingHold || state.doorDepth > 0) return;
        holdForeground = state.holdForeground;
        hasDeactivation = state.holdHasDeactivation;
        deactivation = state.holdDeactivationReasons;
    }
    id settings = [scene settings];
    if(![settings respondsToSelector:@selector(isForeground)]) return;
    BOOL foreground = [settings isForeground];
    NSUInteger currentDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
        ? [settings deactivationReasons] : 0;
    BOOL deactivationAgrees = !hasDeactivation
        || ![settings respondsToSelector:@selector(deactivationReasons)]
        || currentDeactivation == deactivation;
    if(foreground == holdForeground && deactivationAgrees) return;
    @synchronized(state) {
        // Still the same hold, and nobody else already answering it:
        // updates are not promised to arrive on one queue.
        if(!state.holdActive || state.reasserting || state.holdForeground != holdForeground) return;
        state.reasserting = YES;
    }
    LCNavLogF(@"[LCNav] scene hold reassert after %@ scene=%p sceneClass=%@ foreground %d->%d deactivationReasons %lu->%lu",
              via, scene, NSStringFromClass([scene class]), foreground, holdForeground,
              (unsigned long)currentDeactivation,
              (unsigned long)(hasDeactivation ? deactivation : currentDeactivation));
    LCScenePushSettings(scene, holdForeground, hasDeactivation, deactivation);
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

/// A hold guards the doors we know; a diff that reaches the scene by
/// one we do not — or lands after the hold's own push and is never
/// followed by another update — would stand unanswered, and a video
/// would play on at home (or stay paused in front) with the log
/// showing a hold that did everything right. So the scene as it
/// actually stands is checked a beat, a moment and a second and a
/// half after the hold opens, and a foreground that disagrees is
/// written straight back. Generation-checked at every look: a newer
/// hold, a release or a clear stops this watchdog where it stands.
static void LCSceneScheduleHoldWatchdogCheck(FBScene *scene, NSUInteger generation, NSInteger attempt, NSTimeInterval elapsed) {
    // +0.2 / +0.6 / +1.5 / +3.0 always, then a second at a time for
    // as long as it keeps disagreeing, to about eighteen seconds.
    // The old three looks ended at +1.5s whatever they found, and on
    // device all three found the same thing — a background hold the
    // hosting controller had flipped straight back to foreground
    // after every write-back (generation 16, MISMATCH at +0.2, +0.6
    // and +1.5) — so the last write-back was also the last word
    // nobody checked, and the video played on at home. The doors
    // below are the fix; this is the net under a door no name or
    // pattern here knows, and it only outlives +3s while the scene
    // is really standing against the hold.
    NSTimeInterval intervals[] = {0.2, 0.4, 0.9, 1.5};
    NSTimeInterval delay = attempt < 4 ? intervals[attempt] : 1.0;
    __weak FBScene *weakScene = scene;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        FBScene *scene = weakScene;
        LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
        if(!scene || !state) return;
        NSTimeInterval at = elapsed + delay;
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
                      at, NSStringFromClass([settings class]), NSStringFromClass([scene class]));
            return;
        }
        BOOL foreground = [settings isForeground];
        NSUInteger currentDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
            ? [settings deactivationReasons] : 0;
        BOOL deactivationAgrees = !hasDeactivation
            || ![settings respondsToSelector:@selector(deactivationReasons)]
            || currentDeactivation == deactivation;
        BOOL agrees = foreground == holdForeground && deactivationAgrees;
        if(agrees) {
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs ok scene=%p foreground=%d deactivationReasons=%lu generation=%lu",
                      at, scene, foreground, (unsigned long)currentDeactivation,
                      (unsigned long)generation);
        } else {
            LCNavLogF(@"[LCNav] scene hold watchdog +%.1fs MISMATCH scene=%p sceneClass=%@ foreground %d->%d deactivationReasons %lu->%lu generation=%lu; writing it back directly",
                      at, scene, NSStringFromClass([scene class]), foreground, holdForeground,
                      (unsigned long)currentDeactivation,
                      (unsigned long)(hasDeactivation ? deactivation : currentDeactivation),
                      (unsigned long)generation);
            LCScenePushSettings(scene, holdForeground, hasDeactivation, deactivation);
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
        state.holdForeground = YES;
        // Activations pass under a foreground hold, so one swallowed
        // by an earlier background hold is no longer owed anything
        // this hold's own push does not already say.
        state.suppressedActivation = NO;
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

NSUInteger LCSceneHoldDeactivated(FBScene *scene) {
    if(!scene) return 0;
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, YES);
    UIMutableApplicationSceneSettings *current = [scene.settings mutableCopy];
    NSUInteger deactivation = 0;
    NSString *source = nil;
    // No real nonzero reasons ever seen: no deactivated hold. An
    // invented bit could mean occlusion, a call or the lock screen
    // to the guest, so the caller falls back to the background hold,
    // which is allowed to force foreground alone.
    if(!LCSceneBackgroundDeactivation(state, current, &deactivation, &source)
       || deactivation == 0) {
        LCNavLogF(@"[LCNav] scene deactivated hold refused: no observed deactivationReasons (%@) scene=%p", source, scene);
        return 0;
    }
    NSUInteger generation;
    @synchronized(state) {
        state.holdActive = YES;
        // Foreground with reasons standing is exactly FBScene's
        // inactive: the doors already guard it whole — updates are
        // forced back to these values, a deactivation door under a
        // foreground hold is swallowed (the guest is deactivated
        // already), and an activation that slips through is answered
        // by the door-exit reassert pushing the reasons back.
        state.holdForeground = YES;
        state.holdHasDeactivation = YES;
        state.holdDeactivationReasons = deactivation;
        state.generation++;
        if(state.generation == 0) state.generation++;
        generation = state.generation;
    }
    LCNavLogF(@"[LCNav] scene deactivated hold on scene=%p deactivationReasons=%lu (%@) generation=%lu",
              scene, (unsigned long)deactivation, source, (unsigned long)generation);
    LCScenePushSettings(scene, YES, YES, deactivation);
    LCSceneScheduleHoldWatchdog(scene, generation);
    return generation;
}

#pragma mark - Background holds across LiveContainer's own return

/// The watchdog only watches three seconds after a hold opens, and
/// nothing used to ask again when LiveContainer itself came back to
/// the front: the hosting controller's foreground propagation (and
/// the guest's own app-level activation notice, which no FBScene
/// door ever sees) could set a held guest playing again while the
/// local settings still read background, whole and agreeing — audio
/// at home with every log line showing the hold standing. So every
/// background-held scene is weakly registered here, and on
/// didBecomeActive each one is reasserted with a REAL diff, the one
/// thing a guest cannot argue with: local foreground already YES is
/// pushed straight to background; local NO with real nonzero
/// deactivation reasons takes two steps, inactive (foreground with
/// those reasons, never active) then background, because a write
/// of the values already standing is no diff at all and reaches
/// nobody. Asked at +0.1s (after the system's own return work),
/// again at +0.5 and +1.5 for a hosting propagation that lands
/// late, every ask generation-guarded so a window reopened in
/// between — its hold cleared, generation moved — is never touched.
/// Small and split windows carry no background hold and are never
/// registered, so nothing here can pause a window on stage.
static NSHashTable<FBScene *> *LCBackgroundHeldScenes(void) {
    static NSHashTable<FBScene *> *scenes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ scenes = [NSHashTable weakObjectsHashTable]; });
    return scenes;
}

static void LCSceneReassertBackgroundOnReturn(FBScene *scene, NSUInteger generation, NSTimeInterval at) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!scene || !state) return;
    BOOL hasDeactivation;
    NSUInteger deactivation;
    @synchronized(state) {
        if(!state.holdActive || state.holdForeground || state.generation != generation) return;
        hasDeactivation = state.holdHasDeactivation;
        deactivation = state.holdDeactivationReasons;
    }
    id settings = [scene settings];
    if(![settings respondsToSelector:@selector(isForeground)]) return;
    BOOL foreground = [settings isForeground];
    NSUInteger currentDeactivation = [settings respondsToSelector:@selector(deactivationReasons)]
        ? [settings deactivationReasons] : 0;
    NSUInteger reasons = (hasDeactivation && deactivation != 0) ? deactivation : currentDeactivation;
    if(foreground) {
        // The local scene really was flipped: one direct diff home.
        LCNavLogF(@"[LCNav] scene hold return +%.1fs scene=%p localForeground=1 deactivationReasons=%lu generation=%lu action=direct-background",
                  at, scene, (unsigned long)currentDeactivation, (unsigned long)generation);
        LCScenePushSettings(scene, NO, hasDeactivation, deactivation);
        return;
    }
    if(reasons == 0) {
        // No real reasons ever observed: an inactive step would
        // need an invented bit, which this file never writes. The
        // held values are pushed (a no-op where they already
        // stand) and the log says plainly why no diff was made.
        LCNavLogF(@"[LCNav] scene hold return +%.1fs scene=%p localForeground=0 deactivationReasons=0 generation=%lu action=none-no-real-reasons",
                  at, scene, (unsigned long)generation);
        LCScenePushSettings(scene, NO, hasDeactivation, deactivation);
        return;
    }
    // Local background, guest possibly woken by a door no hook
    // sees: inactive, then background, back to back. The bypass
    // flag keeps the hold itself from eating the first step (and
    // the door-exit reassert from answering it); it is cleared
    // before the second, so the background write is the hold's own.
    LCNavLogF(@"[LCNav] scene hold return +%.1fs scene=%p localForeground=0 deactivationReasons=%lu generation=%lu action=two-step-inactive-background",
              at, scene, (unsigned long)reasons, (unsigned long)generation);
    @synchronized(state) {
        if(!state.holdActive || state.holdForeground || state.generation != generation) return;
        state.bypassingHold = YES;
    }
    LCScenePushSettings(scene, YES, YES, reasons);
    @synchronized(state) { state.bypassingHold = NO; }
    @synchronized(state) {
        if(!state.holdActive || state.holdForeground || state.generation != generation) return;
    }
    LCScenePushSettings(scene, NO, YES, reasons);
}

static void LCSceneRegisterBackgroundHeld(FBScene *scene) {
    NSHashTable<FBScene *> *scenes = LCBackgroundHeldScenes();
    @synchronized(scenes) { [scenes addObject:scene]; }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            NSHashTable<FBScene *> *held = LCBackgroundHeldScenes();
            NSArray<FBScene *> *snapshot;
            @synchronized(held) { snapshot = held.allObjects; }
            for(FBScene *heldScene in snapshot) {
                LCSceneHoldState *state = LCSceneHoldStateForScene(heldScene, NO);
                if(!state) continue;
                NSUInteger generation;
                @synchronized(state) {
                    if(!state.holdActive || state.holdForeground) continue;
                    generation = state.generation;
                }
                for(NSNumber *delay in @[@0.1, @0.5, @1.5]) {
                    NSTimeInterval at = delay.doubleValue;
                    __weak FBScene *weakScene = heldScene;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(at * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        LCSceneReassertBackgroundOnReturn(weakScene, generation, at);
                    });
                }
            }
        }];
    });
}

BOOL LCSceneIsBackgroundHeld(FBScene *scene) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!state) return NO;
    @synchronized(state) { return state.holdActive && !state.holdForeground; }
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
    LCSceneRegisterBackgroundHeld(scene);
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
    BOOL owesActivation;
    @synchronized(state) {
        // A background hold only. Clearing is a reopen taking off
        // what a trip home left; a foreground hold standing here is
        // a switch still in flight — the green dot's, whose cover
        // open passes this way with the animation just landed — and
        // lifting it left the snapshot, the strips and the swap's
        // first steps unguarded until the cover opened its own.
        // Its own timer releases it.
        if(!state.holdActive || state.holdForeground) return NO;
        state.holdActive = NO;
        state.generation++;
        if(state.generation == 0) state.generation++;
        owesActivation = state.suppressedActivation;
        state.suppressedActivation = NO;
    }
    LCNavLogF(@"[LCNav] scene hold cleared scene=%p suppressedActivation=%d", scene, owesActivation);
    // The activation a background hold swallowed, repaid now that
    // nothing stands over the scene — through the hooked selector on
    // purpose: with no hold active the hook passes it straight on,
    // and if this system has no activate at all there is nothing to
    // repay. The caller's own foreground pin follows, so whatever
    // settings the activation carries are not the last word.
    if(owesActivation && [scene respondsToSelector:@selector(activate)]) {
        [scene activate];
    } else if(owesActivation) {
        // This system has no bare activate (the device log said so
        // in so many words), so the repayment above never landed and
        // a reopened window stood on the caller's foreground pin
        // alone. What it has is activate: with an update block;
        // an empty block activates and changes nothing of ours, and
        // it is only called when the runtime encoding really is a
        // void method taking one block.
        Method method = class_getInstanceMethod([scene class], @selector(activate:));
        NSArray<NSString *> *tokens = method ? LCParseTypeEncoding(method_getTypeEncoding(method)) : @[];
        if([tokens isEqualToArray:@[@"v", @"@", @":", @"@?"]]) {
            LCNavLogF(@"[LCNav] scene hold cleared: repaying suppressed activation through activate: scene=%p", scene);
            [scene activate:^(id settings, id context) {}];
        } else {
            LCNavLogF(@"[LCNav] scene hold cleared: no activation door to repay through (activate: tokens=%@) scene=%p",
                      tokens, scene);
        }
    }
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

/// The activating doors, which the hold never guarded. Everything
/// above governs updates that leave activation alone; a hosting
/// controller hung back on the host activates its scene a beat
/// later, on its own, and that activation — an activating update,
/// a parameters reconfigure, or activate in so many words — is what
/// put a held-background guest in front and its video back on, with
/// the watchdog only ever answering after the fact. The update and
/// the reconfigure get the hold inside their own blocks and the
/// reassert on return, like every other door. Activation itself is
/// swallowed only under a background hold — under a foreground one,
/// or none, it passes untouched — and remembered, so clearing the
/// hold repays it (see LCSceneClearHold).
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

void hook_FBScene_configureParameters(FBScene* self, SEL _cmd, void (^parametersBlock)(FBSMutableSceneParameters *)) {
    LCSceneDoorEnter(self);
    if(!parametersBlock) {
        [self hook_configureParameters:parametersBlock];
        LCSceneDoorExitAndReassert(self, @"configureParameters");
        return;
    }
    __weak FBScene *weakScene = self;
    [self hook_configureParameters:^(FBSMutableSceneParameters *parameters) {
        parametersBlock(parameters);
        // Settings in place: the mutable parameters' own settings
        // object, which ApplyHold leaves exactly as it came if this
        // system shapes it without the foreground accessors. Only
        // under a hold, unlike the update doors: a reconfigure is
        // also how a scene is born, and its initial settings are
        // not an observation of the system backgrounding anything —
        // recording them could hand a later background hold an
        // invented deactivation value to force.
        if(LCSceneHasActiveHold(weakScene)) {
            LCSceneApplyHold(weakScene, parameters.settings, @"configureParameters");
        }
    }];
    LCSceneDoorExitAndReassert(self, @"configureParameters");
}

/// YES when this activation is the hold's to swallow: a
/// background hold, or the gesture's deactivated pause
/// (foreground with real deactivation reasons standing).
/// Logged every time: activations under a hold are rare, and
/// which door the hosting controller really uses is the
/// question a device log should answer outright.
///
/// The deactivated half is the card replay (2026-12-20 device,
/// twice: paused under the moving finger, playing again for a
/// beat as the card formed, then paused -- and still so under
/// ff13322, which took the background hold before the driver
/// cancelled). That ordering could not close it whole, read
/// off the paths: the background hold is taken inside the
/// release handler, but UIKit may already have moved the
/// synthetic recognizer on and started the system's
/// spring-back -- cover reappearing, hosting controller
/// activating the scene in so many words -- before that
/// handler ever ran, and the switcher's own window goes up
/// before the hold besides. Every one of those activations
/// landed under the DEACTIVATED pause, which this door used
/// to wave through: the settings still read inactive, so the
/// door-exit reassert pushed no diff, the guest had been told
/// active by the activation itself, and only the teardown's
/// background diff, a spring later, paused it again. An
/// activation under a pause the finger is still holding is
/// nobody's to grant, whenever it arrives: swallowed here,
/// its update block run without activation by the generic
/// door, exactly as under a background hold. A real rebound
/// is untouched -- the resume releases the pause BEFORE it
/// pins the scene foreground, so no hold stands when that
/// activation is asked for -- and an opening's foreground
/// hold carries no reasons, so it never matches. The
/// swallowed activation is remembered, and a later background
/// hold's clear repays it on reopen as before.
static BOOL LCSceneSuppressActivation(FBScene *scene, NSString *via) {
    LCSceneHoldState *state = LCSceneHoldStateForScene(scene, NO);
    if(!scene || !state) return NO;
    BOOL deactivated = NO;
    @synchronized(state) {
        if(!state.holdActive) return NO;
        deactivated = state.holdForeground && state.holdHasDeactivation
            && state.holdDeactivationReasons != 0;
        if(state.holdForeground && !deactivated) return NO;
        state.suppressedActivation = YES;
    }
    LCNavLogF(@"[LCNav] scene activation suppressed under %@ hold via=%@ scene=%p sceneClass=%@",
              deactivated ? @"deactivated-pause" : @"background",
              via, scene, NSStringFromClass([scene class]));
    return YES;
}

void hook_FBScene_activate(FBScene* self, SEL _cmd) {
    LCSceneDoorEnter(self);
    if(!LCSceneSuppressActivation(self, @"activate")) [self hook_activate];
    LCSceneDoorExitAndReassert(self, @"activate");
}

void hook_FBScene_activateWithTransitionContext(FBScene* self, SEL _cmd, id context) {
    LCSceneDoorEnter(self);
    if(!LCSceneSuppressActivation(self, @"activateWithTransitionContext:")) {
        [self hook_activateWithTransitionContext:context];
    }
    LCSceneDoorExitAndReassert(self, @"activateWithTransitionContext:");
}

#pragma mark - Every other door, found at runtime

/// The named doors above were a list somebody wrote from headers,
/// and on this system the list is wrong. The device log that
/// proved it: "FBScene has no activate on this system" beside an
/// inventory carrying activate:(v24@0:8@?16), pb_activate:,
/// pb_update:, updateUISettingsWithBlock: and updateSettings: —
/// none of them hooked. UIKit's hosting controller writes through
/// its own UI-settings door, so a hold guarding only the header
/// list was never consulted at all: going home, the controller
/// flipped the scene back to foreground after every watchdog
/// write-back (+0.2, +0.6, +1.5s, generation 16); switching a
/// window by the green dot, its background diff landed unanswered
/// and the pin after the swap resumed the video — paused, then
/// playing again, every time.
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
typedef NS_ENUM(NSInteger, LCSceneDoorKind) {
    LCSceneDoorUpdate,
    LCSceneDoorActivate,
    LCSceneDoorDeactivate,
};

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

/// The mirror of LCSceneSuppressActivation: a deactivation under a
/// foreground hold is the hosting controller answering a window
/// changing parents, and letting it land is the video pausing
/// mid-switch. Nothing is owed back — the hold lifts with the
/// window standing in front, and a real backgrounding of
/// LiveContainer itself is written by the release.
static BOOL LCSceneSuppressDeactivation(FBScene *scene, NSString *via) {
    BOOL foreground = NO;
    if(!LCSceneHoldInfo(scene, &foreground, NULL, NULL) || !foreground) return NO;
    LCNavLogF(@"[LCNav] scene deactivation suppressed under foreground hold via=%@ scene=%p sceneClass=%@",
              via, scene, NSStringFromClass([scene class]));
    return YES;
}

/// The teardown replay is NOT answered here any more, and
/// this is why, in full. d5c4888 (run #66) rerouted an
/// outermost updateSettings: under a background hold through
/// _performUpdateWithoutActivation:, so the activation half
/// UIKit runs after the block could never tell the guest it
/// was in front for one turn. On device that same guest then
/// took the whole host down entering the cards: the log shows
/// the rerouted call, the block asking for the front, the
/// hold forcing 1->0, the reassert finding 1 and forcing it
/// again, teardown done, cards live, the guest publishing
/// state 0 -- and the host a new process under two seconds
/// later. The reroute was the only scene change in that
/// build, and a private call answered in a shape its caller
/// never asked for is exactly the kind of thing UIKit may
/// only punish a turn or two later, when the hosting
/// controller next reads a scene it believes it activated.
/// That cannot be proven safe from here, so it is gone
/// whole: updateSettings: is an ordinary update door again,
/// its block wrapped and the hold applied inside it, the
/// door-exit reassert answering whatever UIKit flipped
/// after -- the behaviour every build before #66 shipped.
/// Said plainly: the one-turn foreground telling is back
/// with it, so a video may play a beat as the card settles.
/// A beat of video against the host dying is not a close
/// call, and no other private path is invented to press it
/// down: if the replay is to go, it goes by a route whose
/// safety can be shown, not by rerouting UIKit's own calls.

/// What a generic door does before its original: nil when the hold
/// swallows the call, the arguments to pass on otherwise (blocks
/// wrapped, settings already forced).
///
/// A swallowed activation or deactivation is not simply dropped
/// when it carries the usual (settings, context) update block:
/// that block also carries the geometry, so it runs through
/// _performUpdateWithoutActivation: instead — the same update with
/// the activation taken out of it, under the hold. A bare
/// completion block is called, so nothing waiting on it wedges.
/// Any other shape is dropped and logged: a hidden window's next
/// reopen syncs its frame anyway, and inventing arguments for a
/// private block is how a hold becomes a crash.
static NSArray *LCScenePrepareDoor(FBScene *scene, NSString *name, LCSceneDoorKind kind, NSArray *arguments) {
    BOOL suppressed = (kind == LCSceneDoorActivate && LCSceneSuppressActivation(scene, name))
        || (kind == LCSceneDoorDeactivate && LCSceneSuppressDeactivation(scene, name));
    if(suppressed) {
        id block = nil;
        for(id argument in arguments) {
            if(LCObjectIsBlock(argument)) { block = argument; break; }
        }
        if(block) {
            const char *signature = LCBlockSignature(block);
            NSArray<NSString *> *tokens = signature ? LCParseTypeEncoding(signature) : @[];
            NSArray<NSString *> *blockArguments = tokens.count >= 2
                ? [tokens subarrayWithRange:NSMakeRange(2, tokens.count - 2)] : @[];
            BOOL objectsOnly = YES;
            for(NSString *token in blockArguments) {
                if(![token isEqualToString:@"@"] && ![token isEqualToString:@"@?"]) objectsOnly = NO;
            }
            if(tokens.count >= 2 && [tokens[0] isEqualToString:@"v"] && blockArguments.count == 2
               && objectsOnly && [scene respondsToSelector:@selector(_performUpdateWithoutActivation:)]) {
                LCNavLogF(@"[LCNav] scene door %@ suppressed; its update block run without activation scene=%p", name, scene);
                [scene _performUpdateWithoutActivation:LCWrapSceneBlock(scene, block, name)];
            } else if(tokens.count >= 2 && [tokens[0] isEqualToString:@"v"] && blockArguments.count == 0) {
                void (^completion)(void) = (void (^)(void))block;
                dispatch_async(dispatch_get_main_queue(), ^{ completion(); });
            } else {
                LCNavLogF(@"[LCNav] scene door %@ suppressed; block %s dropped scene=%p",
                          name, signature ?: "(no signature)", scene);
            }
        }
        return nil;
    }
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
static IMP LCSceneGenericDoorIMP(NSString *name, LCSceneDoorKind kind, SEL hook, NSUInteger argumentCount) {
    switch(argumentCount) {
        case 0:
            return imp_implementationWithBlock(^(FBScene *scene) {
                LCSceneDoorEnter(scene);
                if(LCScenePrepareDoor(scene, name, kind, @[])) {
                    ((void (*)(id, SEL))objc_msgSend)(scene, hook);
                }
                LCSceneDoorExitAndReassert(scene, name);
            });
        case 1:
            return imp_implementationWithBlock(^(FBScene *scene, id a) {
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name, kind, @[a ?: NSNull.null]);
                if(arguments) ((void (*)(id, SEL, id))objc_msgSend)(scene, hook, LCDoorArgument(arguments, 0));
                LCSceneDoorExitAndReassert(scene, name);
            });
        case 2:
            return imp_implementationWithBlock(^(FBScene *scene, id a, id b) {
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name, kind,
                    @[a ?: NSNull.null, b ?: NSNull.null]);
                if(arguments) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(scene, hook,
                        LCDoorArgument(arguments, 0), LCDoorArgument(arguments, 1));
                }
                LCSceneDoorExitAndReassert(scene, name);
            });
        case 3:
            return imp_implementationWithBlock(^(FBScene *scene, id a, id b, id c) {
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name, kind,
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
                LCSceneDoorEnter(scene);
                NSArray *arguments = LCScenePrepareDoor(scene, name, kind,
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

/// For a candidate whose encoding the installer itself already
/// verified (the scalar setters, whose one argument is not an
/// object and so cannot pass the named doors' shape check).
static void LCSwizzleSceneMethodPreverified(Class sceneClass, SEL original, SEL hook, IMP implementation) {
    LCSwizzleSceneMethodCore(sceneClass, original, hook, implementation, 1, NO);
}

/// Is this name a door, and which kind? Activations and
/// deactivations by their verb, whatever prefix a framework put in
/// front of it (activate:, pb_activate:, _activate…); settings
/// writes by a writing verb beside "settings" (updateUISettings…,
/// _setSettings…, transitionToSettings…), plus the bare update
/// doors (pb_update:, performUpdate…). Client settings are the
/// guest's own and carry no foreground; callbacks, observers and
/// stored handlers are not doors and wrapping one would outlive
/// the call it was found in.
static BOOL LCSceneDoorKindForName(NSString *name, LCSceneDoorKind *kind) {
    NSString *lower = name.lowercaseString;
    if([lower hasPrefix:@"hook_"] || [lower hasPrefix:@"lc_hold_"]) return NO;
    for(NSString *excluded in @[@"clientsettings", @"didupdate", @"willupdate", @"observer",
                                @"handler", @"delegate", @"callback", @"snapshot", @"provider"]) {
        if([lower containsString:excluded]) return NO;
    }
    if([lower hasPrefix:@"deactivate"] || [lower containsString:@"_deactivate"]) {
        *kind = LCSceneDoorDeactivate;
        return YES;
    }
    if([lower hasPrefix:@"activate"] || [lower containsString:@"_activate"]
       || [lower hasPrefix:@"reactivate"] || [lower containsString:@"_reactivate"]) {
        *kind = LCSceneDoorActivate;
        return YES;
    }
    BOOL settings = [lower containsString:@"settings"];
    BOOL verb = [lower containsString:@"update"] || [lower containsString:@"apply"]
        || [lower containsString:@"perform"] || [lower containsString:@"transition"]
        || [lower containsString:@"commit"] || [lower containsString:@"configure"];
    if((settings && verb)
       || [lower containsString:@"performupdate"]
       || [lower hasPrefix:@"pb_update"] || [lower containsString:@"_pb_update"]
       || [lower isEqualToString:@"update:"] || [lower isEqualToString:@"_update:"]
       || [lower hasPrefix:@"updatewith"] || [lower hasPrefix:@"_updatewith"]
       || [lower containsString:@"configureparameters"]
       || [lower containsString:@"setsettings"] || [lower containsString:@"setscenesettings"]
       || [lower containsString:@"tosettings"]) {
        *kind = LCSceneDoorUpdate;
        return YES;
    }
    return NO;
}

/// A scalar setter straight on the scene, if this system has one:
/// the one door shape the object-only generic hooks refuse, and
/// the shortest way past a hold there is. Swallowed only while it
/// disagrees with a standing hold.
static void LCInstallSceneScalarSetters(Class sceneClass) {
    for(NSString *name in @[@"setForeground:", @"_setForeground:"]) {
        Method method = class_getInstanceMethod(sceneClass, NSSelectorFromString(name));
        NSArray<NSString *> *tokens = method ? LCParseTypeEncoding(method_getTypeEncoding(method)) : @[];
        if(tokens.count != 4 || ![tokens[0] isEqualToString:@"v"]
           || (![tokens[3] isEqualToString:@"B"] && ![tokens[3] isEqualToString:@"c"])) continue;
        SEL hook = NSSelectorFromString([@"lc_hold_" stringByAppendingString:name]);
        LCSwizzleSceneMethodPreverified(sceneClass, NSSelectorFromString(name), hook,
            imp_implementationWithBlock(^(FBScene *scene, BOOL foreground) {
                BOOL held = NO;
                if(LCSceneHoldInfo(scene, &held, NULL, NULL) && foreground != held) {
                    LCNavLogF(@"[LCNav] scene door %@ %d swallowed under hold scene=%p", name, foreground, scene);
                    return;
                }
                ((void (*)(id, SEL, BOOL))objc_msgSend)(scene, hook, foreground);
            }));
    }
    for(NSString *name in @[@"setDeactivationReasons:", @"_setDeactivationReasons:"]) {
        Method method = class_getInstanceMethod(sceneClass, NSSelectorFromString(name));
        NSArray<NSString *> *tokens = method ? LCParseTypeEncoding(method_getTypeEncoding(method)) : @[];
        if(tokens.count != 4 || ![tokens[0] isEqualToString:@"v"]
           || ![@[@"Q", @"q", @"L", @"l", @"I", @"i"] containsObject:tokens[3]]) continue;
        SEL hook = NSSelectorFromString([@"lc_hold_" stringByAppendingString:name]);
        LCSwizzleSceneMethodPreverified(sceneClass, NSSelectorFromString(name), hook,
            imp_implementationWithBlock(^(FBScene *scene, NSUInteger reasons) {
                BOOL hasDeactivation = NO;
                NSUInteger held = 0;
                if(LCSceneHoldInfo(scene, NULL, &hasDeactivation, &held)
                   && hasDeactivation && reasons != held) {
                    LCNavLogF(@"[LCNav] scene door %@ %lu swallowed under hold scene=%p",
                              name, (unsigned long)reasons, scene);
                    return;
                }
                ((void (*)(id, SEL, NSUInteger))objc_msgSend)(scene, hook, reasons);
            }));
    }
}

/// Every door the named list did not have, installed from the
/// class as it really stands on this system. Collected whole
/// before anything is swizzled, so no hook selector of ours is
/// ever mistaken for a door; a candidate whose encoding is not
/// void-and-objects is logged with that encoding instead of
/// hooked on a hope.
static void LCInstallGenericSceneHooks(Class sceneClass) {
    NSSet<NSString *> *named = [NSSet setWithArray:@[
        @"_performUpdateWithoutActivation:", @"updateSettingsWithBlock:",
        @"updateSettings:withTransitionContext:completion:",
        @"updateSettings:withTransitionContext:", @"updateSettingsWithTransitionBlock:",
        @"performUpdate:", @"configureParameters:", @"activate",
        @"activateWithTransitionContext:",
    ]];
    NSMutableDictionary<NSString *, NSString *> *encodings = [NSMutableDictionary dictionary];
    for(Class cls = sceneClass; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        for(unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            if(encodings[name]) continue; // the subclass's own stands
            const char *encoding = method_getTypeEncoding(methods[i]);
            encodings[name] = encoding ? @(encoding) : @"";
        }
        free(methods);
    }
    NSMutableArray<NSString *> *installed = [NSMutableArray array];
    NSMutableArray<NSString *> *skipped = [NSMutableArray array];
    for(NSString *name in [encodings.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if([named containsObject:name]) continue;
        LCSceneDoorKind kind;
        if(!LCSceneDoorKindForName(name, &kind)) continue;
        NSArray<NSString *> *tokens = LCParseTypeEncoding(encodings[name].UTF8String);
        NSArray<NSString *> *arguments = tokens.count >= 3
            ? [tokens subarrayWithRange:NSMakeRange(3, tokens.count - 3)] : @[];
        BOOL objectsOnly = tokens.count >= 3 && [tokens[0] isEqualToString:@"v"] && arguments.count <= 4;
        for(NSString *token in arguments) {
            if(![token isEqualToString:@"@"] && ![token isEqualToString:@"@?"]) objectsOnly = NO;
        }
        if(!objectsOnly) {
            [skipped addObject:[NSString stringWithFormat:@"%@(%@)", name, encodings[name]]];
            continue;
        }
        SEL hook = NSSelectorFromString([@"lc_hold_" stringByAppendingString:name]);
        LCSwizzleSceneMethod(sceneClass, NSSelectorFromString(name), hook,
                             LCSceneGenericDoorIMP(name, kind, hook, arguments.count),
                             arguments.count);
        if(class_getInstanceMethod(sceneClass, hook)) {
            [installed addObject:[NSString stringWithFormat:@"%@%@", name,
                kind == LCSceneDoorActivate ? @"[activate]"
                : kind == LCSceneDoorDeactivate ? @"[deactivate]" : @""]];
        }
    }
    LCInstallSceneScalarSetters(sceneClass);
    LCNavLogF(@"[LCNav] scene hold generic doors installed (%lu): %@",
              (unsigned long)installed.count, [installed componentsJoinedByString:@" "]);
    if(skipped.count) {
        LCNavLogF(@"[LCNav] scene hold door candidates skipped, encoding not void-and-objects (%lu): %@",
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
        LCSwizzleSceneMethod(FBSceneClass, @selector(configureParameters:),
                             @selector(hook_configureParameters:),
                             (IMP)hook_FBScene_configureParameters, 1);
        LCSwizzleSceneMethod(FBSceneClass, @selector(activate),
                             @selector(hook_activate),
                             (IMP)hook_FBScene_activate, 0);
        LCSwizzleSceneMethod(FBSceneClass, @selector(activateWithTransitionContext:),
                             @selector(hook_activateWithTransitionContext:),
                             (IMP)hook_FBScene_activateWithTransitionContext, 1);
        // Then every door that list never had — on this system
        // activate: itself, pb_activate:, pb_update:,
        // updateUISettingsWithBlock:, updateSettings: and whatever
        // else the class really carries (see the generic machinery
        // above). After the named hooks, so theirs stand and only
        // the rest is found.
        LCInstallGenericSceneHooks(FBSceneClass);
    }
}
