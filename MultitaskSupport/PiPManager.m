//
//  PiPManager.m
//  LiveContainer
//
//  Created by s s on 2025/6/3.
//
#include "PiPManager.h"
#include "AppSceneViewController.h"
#include "DecoratedAppSceneViewController.h"
#include "../LiveContainer/utils.h"
#import "LiveContainerSwiftUI-Swift.h"

API_AVAILABLE(ios(16.0))
@interface PiPManager()
@property(nonatomic, strong) UIView *pipVideoCallContentView;
@property(nonatomic, strong) AVPictureInPictureVideoCallViewController *pipVideoCallViewController;
@property(nonatomic, strong) AVPictureInPictureController *pipController;
// Weak: the window owns its scene VC, and a PiP request must never
// keep a closed window's VC alive or message it after it is gone
// (these were assign, which dangles).
@property(nonatomic, weak) AppSceneViewController* displayingVC;
@property(nonatomic, weak) AppSceneViewController* pendingVC;
// The layer the bounds KVO below stands on, so it can be taken off
// before that layer (and its view controller) goes away. Weak for
// the same reason; the observation itself is removed in didStop /
// failedToStart, while the layer is still there to remove it from.
@property(nonatomic, weak) CALayer* observedBoundsLayer;
// Whether willStart minimized the window, so a failed start only
// undoes what willStart actually did.
@property(nonatomic) BOOL didMinimizeForPiP;
// Whether this stop began as a restore tap, which already
// unminimized and raised the window for the system's return
// animation, so willStop must not unminimize it a second time.
@property(nonatomic) BOOL didRestoreForPiPStop;
@property(nonatomic) BOOL audioSessionActivated;
@end


@implementation PiPManager
API_AVAILABLE(ios(16.0))
static PiPManager* sharedInstance = nil;

+ (instancetype)shared {
    if(!sharedInstance)
        sharedInstance = [[self alloc] init];
    return sharedInstance;
}

+ (instancetype)sharedIfCreated {
    return sharedInstance;
}

- (DecoratedAppSceneViewController *)displayingDecoratedVC {
    return (id)self.displayingVC.delegate;
}

- (BOOL)isPiP {
    return self.pipController.isPictureInPictureActive;
}

- (BOOL)isPiPWithVC:(AppSceneViewController*)vc {
    return self.pipController.isPictureInPictureActive && self.displayingVC == vc;
}

- (BOOL)isPiPWithDecoratedVC:(UIViewController*)vc {
    return self.pipController.isPictureInPictureActive && self.displayingDecoratedVC == vc;
}

- (void)startPiPWithVC:(AppSceneViewController*)vc {
    if (!vc) return;
    // No PiP on this device: create no controller, and do not
    // touch the audio session for a window that can never stand.
    if (![AVPictureInPictureController isPictureInPictureSupported]) return;
    // PiP needs the playback audio session, set up when PiP
    // first starts rather than when PiPManager.shared is
    // first used. Mix with others: activating it must not
    // stop music another app (or a guest) is playing -- the
    // PiP window's own audio joins it instead of taking the
    // session whole.
    if(!self.audioSessionActivated) {
        self.audioSessionActivated = YES;
        NSError* error = nil;
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback
                                         withOptions:AVAudioSessionCategoryOptionMixWithOthers
                                               error:&error];
        [[AVAudioSession sharedInstance] setActive:YES error:&error];
    }
    if (self.pipController.isPictureInPictureActive && self.displayingVC == vc) {
        // Already the PiP window: asking again (the traffic-light
        // toggle checks isPiPWithVC first, other callers may not)
        // must not stop and restart it through pendingVC.
        self.pendingVC = nil;
        return;
    }
    if (self.pipController.isPictureInPictureActive) {
        // The old PiP stops first; the delegate's didStop
        // starts this one, no timed wait.
        self.pendingVC = vc;
        [self.pipController stopPictureInPicture];
        return;
    }
    if (self.displayingVC) {
        [self.displayingDecoratedVC unminimizeWindowPiP];
        [self pictureInPictureControllerDidStopPictureInPicture:self.pipController];
    }
    self.displayingVC = vc;
    self.pipVideoCallViewController = [AVPictureInPictureVideoCallViewController new];
    self.pipVideoCallViewController.preferredContentSize = vc.view.bounds.size;
    if (vc.usesHostingControllerAPI) {
        self.pipVideoCallContentView = [[UIView alloc] initWithFrame:self.pipVideoCallViewController.view.bounds];
        self.pipVideoCallContentView.layer.anchorPoint = CGPointMake(0, 0);
        self.pipVideoCallContentView.layer.position = CGPointMake(0, 0);
        [self.pipVideoCallViewController.view addSubview:self.pipVideoCallContentView];
    } else {
        self.pipVideoCallContentView = vc.contentView;
    }
    AVPictureInPictureControllerContentSource* contentSource = [[AVPictureInPictureControllerContentSource alloc] initWithActiveVideoCallSourceView:vc.view contentViewController:self.pipVideoCallViewController];
    self.pipController = [[AVPictureInPictureController alloc] initWithContentSource:contentSource];
    self.pipController.canStartPictureInPictureAutomaticallyFromInline = YES;
    self.pipController.delegate = self;
    @try {
        [self.pipController setValue:@1 forKey:@"controlsStyle"];
    } @catch (NSException *exception) {
        // controlsStyle is private; losing it only loses the PiP
        // control style, never the window.
    }
    [self.pipVideoCallViewController.view layoutIfNeeded];
    [self.pipController startPictureInPicture];
}

- (void)stopPiP {
    // A stop asked for by hand also cancels a queued start: without
    // this, didStop would start the pending window right after the
    // person asked for PiP to end.
    self.pendingVC = nil;
    [self.pipController stopPictureInPicture];
}

- (void)stopObservingBounds {
    if (self.observedBoundsLayer) {
        [self.observedBoundsLayer removeObserver:self forKeyPath:@"bounds"];
        self.observedBoundsLayer = nil;
    }
}

// PIP delegate
- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    self.didMinimizeForPiP = YES;
    self.didRestoreForPiPStop = NO;
    [self.displayingDecoratedVC minimizeWindowPiP];
    if(self.displayingVC.usesHostingControllerAPI) {
        self.pipVideoCallContentView.frame = CGRectMake(0, 0, self.displayingVC.view.bounds.size.width, self.displayingVC.view.bounds.size.height);
        self.pipVideoCallViewController.additionalSafeAreaInsets = self.displayingVC.view.safeAreaInsets;
        [self.pipVideoCallContentView addSubview:self.displayingVC.contentView];
    } else {
        self.displayingVC.contentView.frame = CGRectMake(0, 0, self.displayingVC.view.bounds.size.width, self.displayingVC.view.bounds.size.height);
    }
    [self.pipVideoCallViewController.view addSubview:self.pipVideoCallContentView];
    // One observation at a time: willStart can run again for a new
    // controller while the old layer still stands, and an observer
    // left on a layer that deallocates is a crash.
    [self stopObservingBounds];
    self.observedBoundsLayer = self.pipVideoCallViewController.view.layer;
    [self.observedBoundsLayer addObserver:self
                                forKeyPath:@"bounds"
                                   options:NSKeyValueObservingOptionNew
                                   context:NULL];
    self.pipVideoCallViewController.preferredContentSize = self.displayingVC.view.bounds.size;
    [self.displayingVC setBackgroundNotificationEnabled:false];
    self.displayingVC.shouldIgnoreSceneUpdates = YES;
}



- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    // PiP standing changes the keep-awake answer; no
    // other door said so before.
    [[MultitaskDockManager shared] noteKeepAwakeInputsChanged];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL restored))completionHandler {
    // The person tapped PiP's restore control: the window
    // itself has to stand again, frontmost, before the system
    // animates the picture back into it. willStop's unminimize
    // runs too late for that -- its target would still be a
    // hidden window behind the others -- so the restore does
    // the unminimize and the raise here, through the same
    // doors every other return uses, and willStop then leaves
    // the landing alone (didRestoreForPiPStop).
    DecoratedAppSceneViewController *decoratedVC = self.displayingDecoratedVC;
    if (!decoratedVC || !decoratedVC.view.superview) {
        // The window is gone (closed under PiP): nothing to
        // restore into, said plainly so the system just ends
        // PiP instead of animating into a window that is not
        // there.
        completionHandler(NO);
        return;
    }
    self.didRestoreForPiPStop = YES;
    [decoratedVC unminimizeWindowPiP];
    // After unminimize: its animation block unhides the view
    // synchronously, and raiseWindowForTouch rightly refuses
    // a hidden window.
    [decoratedVC raiseWindowForTouch];
    completionHandler(YES);
}

- (void)pictureInPictureControllerWillStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    [[MultitaskDockManager shared] noteKeepAwakeInputsChanged];
    self.displayingVC.shouldIgnoreSceneUpdates = NO;
    // A restore tap already unminimized and raised the window;
    // unminimizing again here would re-run its landing (split
    // divider, zoom sync, open-settled report) a second time.
    // A plain stop -- PiP's close control, stopPiP -- never
    // restored, so it still unminimizes here as before.
    if (!self.didRestoreForPiPStop) {
        [self.displayingDecoratedVC unminimizeWindowPiP];
    }
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController {
    [self stopObservingBounds];
    self.didMinimizeForPiP = NO;
    self.didRestoreForPiPStop = NO;
    [self.displayingVC.view insertSubview:self.displayingVC.contentView atIndex:0];
    [self.displayingVC setBackgroundNotificationEnabled:true];
    // resize if needed (eg orientation differs)
    [self.displayingDecoratedVC updateVerticalConstraints];
    
    self.pipVideoCallContentView.transform = CGAffineTransformIdentity;
    if([NSUserDefaults.lcSharedDefaults boolForKey:@"LCAutoEndPiP"]) {
        self.pipController = nil;
        self.pipVideoCallViewController = nil;
    }
    if (self.pendingVC) {
        AppSceneViewController* pending = self.pendingVC;
        self.pendingVC = nil;
        self.displayingVC = nil;
        [self startPiPWithVC:pending];
    }
    // FIXME: HostingController path causes a tiny flicker during transition to and from PiP.
}

- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController failedToStartPictureInPictureWithError:(NSError *)error {
    [[MultitaskDockManager shared] noteKeepAwakeInputsChanged];
    self.pendingVC = nil;
    [self stopObservingBounds];
    // Undo willStart when it ran: without this the window stays
    // minimized, its content view stays in the PiP controller, and
    // scene updates stay ignored, with no PiP standing to stop.
    if (self.didMinimizeForPiP) {
        self.didMinimizeForPiP = NO;
        self.displayingVC.shouldIgnoreSceneUpdates = NO;
        [self.displayingVC.view insertSubview:self.displayingVC.contentView atIndex:0];
        [self.displayingVC setBackgroundNotificationEnabled:true];
        [self.displayingDecoratedVC unminimizeWindowPiP];
        self.pipVideoCallContentView.transform = CGAffineTransformIdentity;
    }
    self.displayingVC = nil;
    NSLog(@"%@", error.description);
}

- (void)observeValueForKeyPath:(NSString*)keyPath ofObject:(NSObject*)object change:(NSDictionary<NSString *,id> *) change context:(void *) context {
    if (![keyPath isEqualToString:@"bounds"] || !self.displayingVC) return;
    CGRect rect = [change[@"new"] CGRectValue];
    if (CGRectIsEmpty(rect) || CGRectIsEmpty(self.displayingVC.contentView.bounds)) return;
    CGFloat scale = self.displayingVC.usesHostingControllerAPI ? self.displayingVC.scaleRatio : 1;
    CGAffineTransform transform1 = CGAffineTransformScale(CGAffineTransformIdentity, rect.size.width / self.displayingVC.contentView.bounds.size.width/scale,rect.size.height /self.displayingVC.contentView.bounds.size.height/scale);
    self.pipVideoCallContentView.transform = transform1;
}

@end
