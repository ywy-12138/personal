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
//  Ncontainer, which never intercept the scene, open fine.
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
@end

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
        LCNavLogF(@"[LCNav] scene safe-area hook installed (official level, no lifecycle interception)");
    }
}
