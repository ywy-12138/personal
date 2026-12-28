#import "LCHomeButtonController.h"
#import "LCAppDeparture.h"
#import "LCSidebarAppList.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import "Localization.h"
#import "LCHomeButtonViewController.h"
#import "LCHomeButtonWindow.h"
#import "LCSharedUtils.h"
#import "../../LiveContainer/utils.h"

// How long the app gets to finish what it does on entering the background,
// such as saving, before Ncontainer opens and the app's process ends.
static const NSTimeInterval LCHomeButtonSaveTime = 0.3;
// How long to wait for Ncontainer to open before giving the app back.
static const NSTimeInterval LCHomeButtonLeaveTimeout = 4;

@interface LCHomeButtonController ()
@property (nonatomic, nullable) LCHomeButtonWindow *window;
@property (nonatomic, nullable) LCHomeButtonViewController *buttonController;
@property (nonatomic) LCAppDeparture *departure;
@property (nonatomic) BOOL isLeaving;
// Whether the round button and the sidebar each show, decided once when
// TweakLoader starts this controller, from their settings.
@property (nonatomic) BOOL showsHomeButton;
@property (nonatomic) BOOL showsSidebar;
@end

@implementation LCHomeButtonController

+ (LCHomeButtonController *)sharedController {
    static LCHomeButtonController *controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        controller = [[LCHomeButtonController alloc] init];
    });
    return controller;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _departure = [[LCAppDeparture alloc] init];
    }
    return self;
}

- (void)start {
    NSLog(@"[LCSidebar] controller starting: homeButton=%d sidebar=%d",
          self.showsHomeButton, self.showsSidebar);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(sceneDidActivate:) name:UISceneDidActivateNotification object:nil];
    [center addObserver:self selector:@selector(windowDidBecomeVisible:) name:UIWindowDidBecomeVisibleNotification object:nil];
}

// The button moves to the screen the person is using.
- (void)sceneDidActivate:(NSNotification *)notification {
    if ([notification.object isKindOfClass:UIWindowScene.class] && [self isOwnScreen:notification.object]) {
        [self showSoonInScene:notification.object];
    }
}

// Whether a scene is on the iPhone's or iPad's own screen, rather than an
// external display an app shows video or slides on, where the button would
// leave the iPhone with no way back to Ncontainer.
- (BOOL)isOwnScreen:(UIWindowScene *)scene {
    return [scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication];
}

// Screens often come up before the app has put its window on them, so the
// button waits for the app's first window before it shows.
- (void)windowDidBecomeVisible:(NSNotification *)notification {
    UIWindow *window = notification.object;
    if (![window isKindOfClass:UIWindow.class] || window == self.window || self.window.windowScene) {
        return;
    }
    UIWindowScene *scene = window.windowScene;
    if (scene && [self isOwnScreen:scene] && (scene.activationState == UISceneActivationStateForegroundActive ||
                  scene.activationState == UISceneActivationStateForegroundInactive)) {
        [self showSoonInScene:scene];
    }
}

// Shows the button once the app is done with the change it is making to its
// windows, rather than in the middle of it.
- (void)showSoonInScene:(UIWindowScene *)scene {
    __weak LCHomeButtonController *weakSelf = self;
    __weak UIWindowScene *weakScene = scene;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindowScene *laterScene = weakScene;
        if (laterScene) {
            [weakSelf showInScene:laterScene];
        }
    });
}

// Whether the app has put a window with content on the screen. The button's
// window takes its orientation and status bar from that window. The windows
// UIKit keeps for the keyboard sit far above the app's and don't count.
- (BOOL)appHasWindowInScene:(UIWindowScene *)scene {
    for (UIWindow *window in scene.windows) {
        if (window != self.window && !window.hidden && window.rootViewController &&
            window.windowLevel < UIWindowLevelStatusBar) {
            return YES;
        }
    }
    return NO;
}

- (void)showInScene:(UIWindowScene *)scene {
    @try {
        if (self.window.windowScene == scene || ![self appHasWindowInScene:scene]) {
            return;
        }
        if (self.window) {
            self.window.windowScene = scene;
            self.window.hidden = NO;
            NSLog(@"[LCSidebar] overlay window moved to the active scene");
            return;
        }

        LCHomeButtonViewController *buttonController = [[LCHomeButtonViewController alloc] init];
        buttonController.showsHomeButton = self.showsHomeButton;
        buttonController.showsSidebar = self.showsSidebar;
        __weak LCHomeButtonController *weakSelf = self;
        buttonController.pressHandler = ^{
            [weakSelf goBackToNcontainer];
        };
        buttonController.appHandler = ^(LCSidebarApp *app) {
            [weakSelf switchToApp:app];
        };
        LCHomeButtonWindow *window = [[LCHomeButtonWindow alloc] initWithWindowScene:scene];
        window.windowLevel = UIWindowLevelAlert + 1;
        window.backgroundColor = UIColor.clearColor;
        window.rootViewController = buttonController;
        self.buttonController = buttonController;
        self.window = window;
        window.hidden = NO;
        NSLog(@"[LCSidebar] overlay window shown: level=%.0f homeButton=%d sidebar=%d",
              window.windowLevel, self.showsHomeButton, self.showsSidebar);
    } @catch (NSException *exception) {
        NSLog(@"[LC] The Home button couldn't show: %@", exception);
    }
}

// Opens Ncontainer again with no app chosen, which its launch takes as a
// request for its own screens.
- (void)goBackToNcontainer {
    [self leaveWithOpenBlock:^{
        NSUserDefaults *defaults = NSUserDefaults.lcUserDefaults;
        [defaults removeObjectForKey:@"selected"];
        [defaults removeObjectForKey:@"selectedContainer"];
        [defaults synchronize];
        [NSClassFromString(@"LCSharedUtils") launchToGuestAppWithClassicMode:0];
    }];
}

// Switching to another app from the sidebar is the same leaving as going
// Home, with a different opening at the end of it: the launch link the
// desktop and Add to Home Screen use, carried out by LCSharedUtils'
// launchToGuestAppWithURL:, which restarts this process into the chosen
// app (through Ncontainer's own screens first when the app needs JIT).
// Choosing the app in the strip is the asking, so there is no switch
// confirmation; a locked app still asks for Face ID / the passcode first,
// as a launch link to it does.
- (void)switchToApp:(LCSidebarApp *)app {
    if (!app || self.isLeaving || app.isCurrentApp) {
        return;
    }
    NSLog(@"[LCSidebar] switch requested: %@ locked=%d", app.relativeBundlePath, app.isLocked);
    if (app.isLocked) {
        [self authenticateWithCompletion:^(BOOL success) {
            if (success) {
                [self leaveToApp:app];
            } else {
                NSLog(@"[LCSidebar] authentication refused for %@", app.relativeBundlePath);
            }
        }];
    } else {
        [self leaveToApp:app];
    }
}

- (void)leaveToApp:(LCSidebarApp *)app {
    NSString *scheme = NSUserDefaults.lcAppUrlScheme;
    if (scheme.length == 0 || app.relativeBundlePath.length == 0) {
        NSLog(@"[LCSidebar] no launch scheme or bundle name for %@", app.relativeBundlePath);
        return;
    }
    NSURLComponents *components = [[NSURLComponents alloc] init];
    components.scheme = scheme;
    components.host = @"ncontainer-launch";
    NSMutableArray<NSURLQueryItem *> *query = [NSMutableArray arrayWithObject:
        [NSURLQueryItem queryItemWithName:@"bundle-name" value:app.relativeBundlePath]];
    if (app.containerFolderName) {
        [query addObject:[NSURLQueryItem queryItemWithName:@"container-folder-name"
                                                      value:app.containerFolderName]];
    }
    components.queryItems = query;
    NSURL *url = components.URL;
    if (!url) {
        NSLog(@"[LCSidebar] couldn't build a launch link for %@", app.relativeBundlePath);
        return;
    }
    if (![NSClassFromString(@"LCSharedUtils") respondsToSelector:@selector(launchToGuestAppWithURL:)]) {
        NSLog(@"[LCSidebar] LCSharedUtils can't open a launch link");
        return;
    }
    [self leaveWithOpenBlock:^{
        BOOL launched = [NSClassFromString(@"LCSharedUtils") launchToGuestAppWithURL:url];
        NSLog(@"[LCSidebar] launchToGuestAppWithURL %@ -> %d", url, launched);
    }];
}

- (void)authenticateWithCompletion:(void (^)(BOOL success))completion {
    if (!completion) {
        return;
    }
    LAContext *context = [[LAContext alloc] init];
    NSError *error = nil;
    if ([context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error]) {
        NSString *reason = @"lc.utils.requireAuthentication".loc;
        [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
                localizedReason:reason
                          reply:^(BOOL success, NSError *evaluationError) {
            // The reply keeps the context alive until the system answers;
            // a context released while its evaluation is standing can
            // take the reply (and the switch) with it.
            (void)context;
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(success);
            });
        }];
    } else {
        completion(error.code == LAErrorPasscodeNotSet);
    }
}

// Covers the app in black, tells it that it is going to the background as
// pressing Home would so it can save, then runs `open` to open Ncontainer
// again, with its own screens or turned into another app. The opening ends
// this process as soon as iOS has it open; if it's still here a few
// seconds later, opening didn't work, so the app comes back.
- (void)leaveWithOpenBlock:(void (^)(void))open {
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    if (self.isLeaving || ![sharedUtils respondsToSelector:@selector(launchToGuestAppWithClassicMode:)]) {
        return;
    }
    self.isLeaving = YES;
    __weak LCHomeButtonController *weakSelf = self;
    [self.buttonController fadeOutWithCompletion:^{
        [weakSelf.departure leave];
        // The app's background work runs on the main queue too, so it gets a
        // turn before Ncontainer opens.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LCHomeButtonSaveTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf openWithBlock:open];
        });
    }];
}

- (void)openWithBlock:(void (^)(void))open {
    @try {
        open();
    } @catch (NSException *exception) {
        NSLog(@"[LC] Ncontainer couldn't open: %@", exception);
    }
    __weak LCHomeButtonController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LCHomeButtonLeaveTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LCHomeButtonController *controller = weakSelf;
        if (!controller.isLeaving) {
            return;
        }
        controller.isLeaving = NO;
        NSLog(@"[LCSidebar] still here after opening; bringing the app back");
        [controller.departure comeBack];
        [controller.buttonController fadeBackIn];
    });
}

@end

// Shows the Home button and/or the sidebar in apps Ncontainer runs itself
// (direct open, full screen, no multitask window around them). The button
// is Settings > Appearance's LCShowHomeButtonInApps, off until turned on,
// and an app's own settings can hide it. The sidebar is Settings >
// Advanced's LCShowSidebarInApps, also off until turned on, and stands on
// its own: with the button off, the sidebar's handle and its Home item are
// the way back, and hiding the button for one app doesn't hide the strip.
// Both settings are in Ncontainer's own defaults, which this process reads
// as lcUserDefaults. TweakLoader also loads into Ncontainer's own screens
// when tweaks are set to load there, which have no app chosen and keep
// their own Home button, and into multitask windows (LiveProcess), which
// Ncontainer's windows already frame; neither gets either.
__attribute__((constructor))
static void LCHomeButtonInit(void) {
    if (!NSUserDefaults.lcGuestAppId || NSUserDefaults.isLiveProcess) {
        return;
    }
    BOOL showsSidebar = [NSUserDefaults.lcUserDefaults boolForKey:@"LCShowSidebarInApps"];
    id hideHomeButton = NSUserDefaults.guestAppInfo[@"hideHomeButton"];
    BOOL showsHomeButton = [NSUserDefaults.lcUserDefaults boolForKey:@"LCShowHomeButtonInApps"] &&
        !(([hideHomeButton isKindOfClass:NSNumber.class] ||
           [hideHomeButton isKindOfClass:NSString.class]) && [hideHomeButton boolValue]);
    if (!showsHomeButton && !showsSidebar) {
        return;
    }
    LCHomeButtonController *controller = LCHomeButtonController.sharedController;
    controller.showsHomeButton = showsHomeButton;
    controller.showsSidebar = showsSidebar;
    [controller start];
}
