//
//  UIKitHooks.m
//  LiveContainer
//
//  Created by Duy Tran on 25/6/26.
//
//  Official LiveContainer's shape: the safe-area/orientation fix on
//  _performUpdateWithoutActivation: and the fluid-slider fix.
//  Nothing here holds, pins or rewrites a guest scene's foreground
//  state: minimizing a maximized guest only hides its window, the
//  scene controller stays in that window, and the scene settings
//  stand as the system and official LiveContainer leave them.
//
@import ObjectiveC;
#import <string.h>
#import "utils.h"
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
    id wrappedBlock = ^(UIMutableApplicationSceneSettings *settings, FBSSceneTransitionContext *context) {
        updateBlock(settings, context);
        CGAffineTransform transform = view.transform;
        UIEdgeInsets orig = view.superview.safeAreaInsets;
        if(LCHasRemoteSheetProviderSelector && UIInterfaceOrientationIsLandscape(settings.interfaceOrientation)) {
            // apps with glass has an extra top safe area space, so clear it (will it cause inconsistencies?)
            orig.top = 0;
        }
        UIEdgeInsets insets = UIEdgeInsetsMake(orig.top / transform.d, orig.left / transform.a, orig.bottom / transform.d, orig.right / transform.a);
        // The standing values write nothing: this runs on
        // every scene update, and re-writing the insets it
        // already carries marks the settings changed for a
        // diff that then has to travel.
        if(@available(iOS 19.0, *)) {
            if (!UIEdgeInsetsEqualToEdgeInsets(settings.safeAreaEdgeInsets, insets)) {
                settings.safeAreaEdgeInsets = insets;
            }
            // fix orientation
            UIEdgeInsets portrait = LCUIEdgeInsetsRotateToOrientation(insets, settings.interfaceOrientation);
            if (!UIEdgeInsetsEqualToEdgeInsets(settings.safeAreaInsetsPortrait, portrait)) {
                settings.safeAreaInsetsPortrait = portrait;
            }
        } else if (!UIEdgeInsetsEqualToEdgeInsets(settings.safeAreaInsetsPortrait, insets)) {
            settings.safeAreaInsetsPortrait = insets;
        }
    };
    [self hook__performUpdateWithoutActivation:wrappedBlock];
}

void UIKitFixesInit(void) {
    if (@available(iOS 17.0, *)) {
        LCInstallFluidSliderInteractionFix();
        Class FBSceneClass = PrivClass(FBScene);
        if(!FBSceneClass) return;
        LCHasRemoteSheetProviderSelector = [FBSceneClass instancesRespondToSelector:@selector(ui_viewServiceComponent)];
        class_addMethod(FBSceneClass, @selector(hook__performUpdateWithoutActivation:), (IMP)hook_FBScene_performUpdateWithoutActivation, "v@:@");
        swizzle(FBSceneClass, @selector(_performUpdateWithoutActivation:), @selector(hook__performUpdateWithoutActivation:));
    }
}
