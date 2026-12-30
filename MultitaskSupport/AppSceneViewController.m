//
//  AppSceneView.m
//  LiveContainer
//
//  Created by s s on 2025/5/17.
//
#import "AppSceneViewController.h"
#import "DecoratedAppSceneViewController.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "../LiveContainerSwiftUI/Utilities/LCUtils.h"
#import "PiPManager.h"
#import "Localization.h"
#import "LCSharedUtils.h"
#import "utils.h"
#import "UIKitPrivate+MultitaskSupport.h"

@interface AppSceneViewController()
/// The window corners last set by the decorated window (see
/// setSceneCornerRadiiTopLeft:...), and the radii last
/// actually pushed to the scene, so a state change pushes
/// once and the settings updates that follow do not loop
/// back through the scene-settings diff.
@property(nonatomic) CGFloat sceneCornerRadiusTopLeft;
@property(nonatomic) CGFloat sceneCornerRadiusBottomLeft;
@property(nonatomic) CGFloat sceneCornerRadiusBottomRight;
@property(nonatomic) CGFloat sceneCornerRadiusTopRight;
@property(nonatomic) CACornerMask sceneMaskedCorners;
@property(nonatomic) CGFloat sceneLayerCornerRadius;
@property(nonatomic) BOOL hasPushedSceneCornerRadii;
@property(nonatomic) CGFloat pushedCornerRadiusTopLeft;
@property(nonatomic) CGFloat pushedCornerRadiusBottomLeft;
@property(nonatomic) CGFloat pushedCornerRadiusBottomRight;
@property(nonatomic) CGFloat pushedCornerRadiusTopRight;
- (void)applySceneCornerLayers;
- (void)applyCornerRadiusConfigurationToSettings:(UIMutableApplicationSceneSettings *)settings;
@property int resizeDebounceToken;
/// The frame size, orientation and scale the guest was
/// last told (or is about to be told, debounce pending),
/// so a layout pass at the same size — a window merely
/// moving, its safe area shifting — does not queue
/// another scene sync for a frame the guest already has.
@property CGSize lastQueuedFrameSize;
@property UIInterfaceOrientation lastQueuedOrientation;
@property CGFloat lastQueuedScaleRatio;
@property BOOL hasQueuedFrame;
@property bool isNativeWindow;
/// Reentrancy guard for the hosting frame write below: laying
/// the superview out to learn this view's true bounds can
/// re-enter through viewWillLayoutSubviews.
@property BOOL lcApplyingContentFrame;
@property NSUUID* identifier;
@end

@interface AppSceneViewController()
@property(nonatomic) NSString *sceneID;
@property(nonatomic) NSExtension* extension;
@property(nonatomic) bool isAppTerminationCleanUpCalled;
@property(nonatomic) BOOL lcPresenterSetupFailed;
@property(nonatomic) LCGuestSpawnGate *lcSpawnGate;
@property(nonatomic) NSExtensionItem *lcSpawnItem;
- (void)lc_beginGuestSpawn;
@end

NSString *const LCGuestSpawnGateErrorDomain = @"LCGuestSpawnGate";

@interface LCGuestSpawnGate ()
/// Blocks the calling (background) thread until the gate
/// is released or cancelled; nil where the guest may spawn.
- (NSError * _Nullable)lc_waitForRelease;
@end

@implementation LCGuestSpawnGate {
    dispatch_semaphore_t _semaphore;
    NSLock *_lock;
    NSError *_error;
    BOOL _answered;
}
- (instancetype)init {
    self = [super init];
    _semaphore = dispatch_semaphore_create(0);
    _lock = [NSLock new];
    return self;
}
- (void)lc_answerWithError:(NSError *)error {
    [_lock lock];
    if (_answered) {
        [_lock unlock];
        return;
    }
    _answered = YES;
    _error = error;
    [_lock unlock];
    dispatch_semaphore_signal(_semaphore);
}
- (void)lc_openWithError:(NSError *)error {
    [self lc_answerWithError:error];
}
- (void)cancel {
    [self lc_answerWithError:
        [NSError errorWithDomain:LCGuestSpawnGateErrorDomain
                            code:LCGuestSpawnGateErrorCancelled
                        userInfo:@{NSLocalizedDescriptionKey:
                                   @"The window closed before the app started"}]];
}
- (NSError *)lc_waitForRelease {
    dispatch_semaphore_wait(_semaphore, DISPATCH_TIME_FOREVER);
    [_lock lock];
    NSError *error = _error;
    [_lock unlock];
    return error;
}
@end

@implementation AppSceneViewController


- (instancetype)initWithBundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID delegate:(id<AppSceneViewControllerDelegate>)delegate {
    return [self initWithBundleId:bundleId dataUUID:dataUUID delegate:delegate spawnGate:nil];
}

- (instancetype)initWithBundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID delegate:(id<AppSceneViewControllerDelegate>)delegate spawnGate:(LCGuestSpawnGate *)spawnGate {
    self = [super initWithNibName:nil bundle:nil];
    self.lcSpawnGate = spawnGate;
    self.delegate = delegate;
    self.dataUUID = dataUUID;
    self.bundleId = bundleId;
    self.scaleRatio = 1.0;
    // Floating-window corners until the decorated window
    // syncs the real state in setup, before the scene exists.
    _sceneCornerRadiusTopLeft = _sceneCornerRadiusBottomLeft = _sceneCornerRadiusBottomRight = _sceneCornerRadiusTopRight = 28;
    _sceneLayerCornerRadius = 28;
    _sceneMaskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    self.isAppTerminationCleanUpCalled = false;
    self.isNativeWindow = [NSUserDefaults.lcSharedDefaults integerForKey:@"LCMultitaskMode" ] == 1;
    
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIKitFixesInit();
    });
    
    // init extension
    NSError* error = nil;
    _extension = [NSExtension extensionWithIdentifier:LCUtils.liveProcessBundleIdentifier error:&error];
    if(error) {
        [delegate appSceneVC:self didInitializeWithError:error];
        return nil;
    }
    _extension.preferredLanguages = @[];
    
    NSExtensionItem *item = [NSExtensionItem new];
    NSMutableArray* bookmarks = [NSMutableArray array];
    NSMutableDictionary *userInfo = @{
        @"hostUrlScheme": NSUserDefaults.lcAppUrlScheme,
        @"selected": _bundleId,
        @"selectedContainer": _dataUUID,
        @"bookmarks": bookmarks,
        @"lcHomePath": NSHomeDirectory(),
    }.mutableCopy;
    
    NSString* launchAppUrlScheme = [NSUserDefaults.standardUserDefaults stringForKey:@"launchAppUrlScheme"];
    [NSUserDefaults.lcUserDefaults removeObjectForKey:@"launchAppUrlScheme"];
    if(launchAppUrlScheme) {
        [userInfo setValue:launchAppUrlScheme forKey:@"launchAppUrlScheme"];
    }
    
    NSURL *docURL = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    // The diagnostic log, unconditionally and this one file alone: the
    // guest's [LCNav] lines belong in the same LCNav.log as the host's,
    // whatever the private-data sharing setting says about the rest of
    // Documents. Created here so the bookmark always names a real file;
    // clearing it truncates in place, so the bookmark never goes stale.
    NSString *navLogPath = [LCSharedUtils navLogPath];
    if(![NSFileManager.defaultManager fileExistsAtPath:navLogPath]) {
        [NSFileManager.defaultManager createFileAtPath:navLogPath contents:nil attributes:nil];
    }
    NSData *navLogBookmark = [[NSURL fileURLWithPath:navLogPath] bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
    if(navLogBookmark) {
        [bookmarks addObject:navLogBookmark];
    }
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"LCSharePrivateDataWithLiveProcess"]) {
        NSData* bookmarkData = [docURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
        [bookmarks addObject:bookmarkData];
    } else {
        bool isSharedApp = false;
        NSBundle* bundle = [LCSharedUtils findBundleWithBundleId:bundleId isSharedAppOut:&isSharedApp];
        // when mutlitask with private app, we can restrict its sandbox to only its own container
        if (!isSharedApp) {
            NSURL *dataURL = [docURL URLByAppendingPathComponent:[NSString stringWithFormat:@"Data/Application/%@", dataUUID]];
            NSURL *tweaksURL = [docURL URLByAppendingPathComponent:@"Tweaks"];
            [bookmarks addObject:[bundle.bundleURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0]];
            NSData* containerBookmark = [dataURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
            if(containerBookmark) {
                [bookmarks addObject:containerBookmark];
            }
            [bookmarks addObject:[tweaksURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0]];
        }
    }
    item.userInfo = userInfo;
    self.lcSpawnItem = item;

    if (spawnGate) {
        // The window stands and zooms now; the guest spawns
        // when the gate releases (signing, beside the
        // animation), and never where it answers an error or
        // the window went away first. The wait is a
        // background thread's, never the main thread's.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *error = [spawnGate lc_waitForRelease];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error) {
                    [self.delegate appSceneVC:self didInitializeWithError:error];
                } else {
                    [self lc_beginGuestSpawn];
                }
            });
        });
    } else {
        [self lc_beginGuestSpawn];
    }

    return self;
}

/// The spawn itself, the one `beginExtensionRequest` every
/// cold guest takes, gated or not.
- (void)lc_beginGuestSpawn {
    NSExtensionItem *item = self.lcSpawnItem;
    self.lcSpawnItem = nil;
    __weak typeof(self) weakSelf = self;
    [_extension setRequestCancellationBlock:^(NSUUID *uuid, NSError *error) {
        [weakSelf appTerminationCleanUp];
        [weakSelf.delegate appSceneVC:weakSelf didInitializeWithError:error];
    }];
    [_extension setRequestInterruptionBlock:^(NSUUID *uuid) {
        [weakSelf appTerminationCleanUp];
    }];
    [_extension beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *identifier) {
        if(identifier) {
            [MultitaskManager registerMultitaskContainerWithContainer:self.dataUUID];
            self.identifier = identifier;
            self.pid = [self.extension pidForRequestIdentifier:self.identifier];
            [self.delegate appSceneVC:self didInitializeWithError:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self setUpAppPresenter];
            });
        } else {
            NSError* error = [NSError errorWithDomain:@"LiveProcess" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Failed to start app. Child process has unexpectedly crashed"}];
            [self.delegate appSceneVC:self didInitializeWithError:error];
        }
    }];
}

- (void)lc_failPresenterSetup {
    if (self.lcPresenterSetupFailed) return;
    self.lcPresenterSetupFailed = true;
    [self appTerminationCleanUp];
    NSError *error = [NSError errorWithDomain:@"LiveProcess" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Failed to start app. The guest scene could not be created"}];
    [self.delegate appSceneVC:self didInitializeWithError:error];
}

- (void)setUpAppPresenter {
    if (self.pid <= 0 || !PrivClass(RBSProcessPredicate) || !PrivClass(FBProcessManager) || !PrivClass(RBSProcessHandle)) {
        [self lc_failPresenterSetup];
        return;
    }
    RBSProcessPredicate* predicate = [PrivClass(RBSProcessPredicate) predicateMatchingIdentifier:@(self.pid)];
    FBProcessManager *manager = [PrivClass(FBProcessManager) sharedInstance];
    // At this point, the process is spawned and we're ready to create a scene to render in our app
    RBSProcessHandle* processHandle = [PrivClass(RBSProcessHandle) handleForPredicate:predicate error:nil];
    if (!processHandle || !processHandle.identity || !manager) {
        [self lc_failPresenterSetup];
        return;
    }
    [manager registerProcessForAuditToken:processHandle.auditToken];
    UIApplicationSceneSpecification *specification = [UIApplicationSceneSpecification specification];
    
    void (^updateSceneSettings)(id) = ^void(UIMutableApplicationSceneSettings *settings) {
        settings.canShowAlerts = YES;
        [self applyCornerRadiusConfigurationToSettings:settings];
        settings.displayConfiguration = UIScreen.mainScreen.displayConfiguration;
        settings.foreground = YES;
        //settings.interruptionPolicy = 2; // reconnect
        settings.level = 1;
        settings.persistenceIdentifier = self.dataUUID;
        settings.statusBarDisabled = !self.isNativeWindow;
        //settings.previewMaximumSize =
        //settings.deviceOrientationEventsEnabled = YES;
        if(!self.usesHostingControllerAPI) {
            settings.safeAreaInsetsPortrait = self.view.safeAreaInsets;
        }
    };
    void (^updateSceneClientSettings)(id) = ^void(UIMutableApplicationSceneClientSettings *clientSettings) {
        clientSettings.interfaceOrientation = UIInterfaceOrientationPortrait;
        clientSettings.statusBarStyle = 0;
    };

    if (@available(iOS 18.0, *)) {
        // Use new API for iOS 18+. While some of these APIs are available since 17.0, we're only interested in fixing event deferring issue
        Class configClass = PrivClass(_UISceneHostingControllerAdvancedConfiguration);
        Class hostingClass = PrivClass(_UISceneHostingController);
        if (!configClass || !hostingClass ||
            ![configClass instancesRespondToSelector:@selector(initWithProcessIdentity:)] ||
            ![hostingClass instancesRespondToSelector:@selector(initWithAdvancedConfiguration:)]) {
            [self lc_failPresenterSetup];
            return;
        }
        _UISceneHostingControllerAdvancedConfiguration *config = [[configClass alloc] initWithProcessIdentity:processHandle.identity];
        config.sceneSpecification = specification;
        if (@available(iOS 27.0, *)) {} else {
            // on 27 manually adding this is not need, also setAdditionalExtensions: doesn't exist for some reason
            Class deferringExtensionClass = PrivClass(_UISceneHostingEventDeferringExtension);
            if (deferringExtensionClass) {
                config.additionalExtensions = [NSOrderedSet orderedSetWithArray:@[deferringExtensionClass]];
            }
        }
        self.hostingController = [[hostingClass alloc] initWithAdvancedConfiguration:config];
        /// !! do NOT use self.hostingController.sceneView here as it breaks keyboard focus on iOS 26 below. I have no idea why this happens even though both return the same object. Maybe sceneView didn't initialize its ViewController properly?
        self.contentView = self.hostingController.sceneViewController.view;
        if (!self.hostingController || !self.contentView) {
            [self lc_failPresenterSetup];
            return;
        }
        // _scenePresenter was a property in 26, but made only ivar in 27
        @try {
            self.presenter = [self.contentView valueForKey:@"_scenePresenter"];
        } @catch (NSException *exception) {
            self.presenter = nil;
        }
        self.sceneID = self.presenter.identifier;
        FBScene *scene = self.presenter.scene;
        if (!self.presenter || !self.sceneID.length || !scene) {
            [self lc_failPresenterSetup];
            return;
        }
        [scene configureParameters:^(FBSMutableSceneParameters *parameters) {
            [parameters updateSettingsWithBlock:updateSceneSettings];
            [parameters updateClientSettingsWithBlock:updateSceneClientSettings];
        }];
        
        /// Fix keyboard focus by setting up event deferring extension. Previously we worked around it by changing identifier, but that broke other things
        _UISceneEventDeferringHostComponent *deferringComponent = nil;
        if ([self.hostingController respondsToSelector:@selector(_eventDeferringComponent)]) {
            deferringComponent = self.hostingController._eventDeferringComponent;
        }
        if (deferringComponent && @available(iOS 27.0, *)) { // _UIKeyboardArbiterUsesDeferringGraph()
            /// UIKitCore`__85-[_UIRemoteViewControllerSceneHostingImpl _viewServiceHostSessionDidConnectToClient:]_block_invoke
            /// iOS 27 requires setting up _UISceneEventDeferringHostComponent for keyboard focus to work
            
            /// Replicate these methods since they are made private
            /// -[_UISceneEventDeferringHostComponent setFirstResponderTrackingSelectionPath:]:
            @try {
                [deferringComponent setValue:self forKey:@"_firstResponderTrackingSelectionPath"];
            } @catch (NSException *exception) {
            }
            // if (!deferringComponent->_flags.clientIsInChain) return;
            /// -[_UISceneEventDeferringHostComponent becomeFirstResponderIfNecessary]:
            // if (deferringComponent->_flags.maintainHostFirstResponderWhenClientWantsKeyboard)
            
            if ([deferringComponent respondsToSelector:@selector(setGrantBehavior:)]) {
                deferringComponent.grantBehavior = 2;
            }
            if ([deferringComponent respondsToSelector:@selector(setSelectionRequestBehavior:)]) {
                deferringComponent.selectionRequestBehavior = 2;
            }
        }
        /// UIKitCore`-[_UISceneHostingController createSceneWithConfiguration:]
        /// Lower iOS uses _UISceneHostingEventDeferringExtension, no further setup needed
        
        // Now it's time to get the initial settings from decorated VC
        [self.delegate appSceneVCWillActivateScene:self];
        [self addChildViewController:self.hostingController.sceneViewController];
        
        // For new API, let FBSSceneObserver send host scene events instead of NSExtensionContext
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center removeObserver:self.extension name:UIApplicationDidBecomeActiveNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationWillResignActiveNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationDidEnterBackgroundNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationWillEnterForegroundNotification object:UIApp];
    } else {
        if (!PrivClass(FBSMutableSceneDefinition) || !PrivClass(FBSSceneIdentity) ||
            !PrivClass(FBSSceneClientIdentity) || !PrivClass(FBSMutableSceneParameters) ||
            !PrivClass(FBSceneManager)) {
            [self lc_failPresenterSetup];
            return;
        }
        self.sceneID = [NSString stringWithFormat:@"sceneID:%@-%@", @"LiveProcess", self.dataUUID];
        FBSMutableSceneDefinition *definition = [PrivClass(FBSMutableSceneDefinition) definition];
        definition.identity = [PrivClass(FBSSceneIdentity) identityForIdentifier:self.sceneID];
        definition.clientIdentity = [PrivClass(FBSSceneClientIdentity) identityForProcessIdentity:processHandle.identity];
        definition.specification = specification;
        
        FBSMutableSceneParameters *parameters = [PrivClass(FBSMutableSceneParameters) parametersForSpecification:specification];
        [parameters updateSettingsWithBlock:updateSceneSettings];
        [parameters updateClientSettingsWithBlock:updateSceneClientSettings];
        FBScene *scene = [[PrivClass(FBSceneManager) sharedInstance] createSceneWithDefinition:definition initialParameters:parameters];
        if (!scene || !scene.uiPresentationManager) {
            [self lc_failPresenterSetup];
            return;
        }
        self.presenter = [scene.uiPresentationManager createPresenterWithIdentifier:self.sceneID];
        if (!self.presenter || !self.presenter.presentationView) {
            [self lc_failPresenterSetup];
            return;
        }
        [self.presenter modifyPresentationContext:^(UIMutableScenePresentationContext *context) {
            context.appearanceStyle = 2;
        }];
        [self.presenter activate];
        
        self.contentView = [[UIView alloc] init];
        [self.contentView addSubview:self.presenter.presentationView];
    }
    [self.view addSubview:_contentView];
    // Containment completed in legal order: the scene controller
    // was added as a child above, its view (contentView) is in
    // now, so didMove closes the pair. It was missing, leaving
    // every window formally inconsistent from birth.
    if (@available(iOS 18.0, *)) {
        UIViewController *sceneVC = self.hostingController.sceneViewController;
        if (sceneVC.parentViewController == self) {
            [sceneVC didMoveToParentViewController:self];
        }
    }
    // The scene was just configured with the stored radii
    // above; the view and content view clip to the same
    // corners from the first frame.
    [self applySceneCornerLayers];
    self.hasPushedSceneCornerRadii = YES;
    self.pushedCornerRadiusTopLeft = self.sceneCornerRadiusTopLeft;
    self.pushedCornerRadiusBottomLeft = self.sceneCornerRadiusBottomLeft;
    self.pushedCornerRadiusBottomRight = self.sceneCornerRadiusBottomRight;
    self.pushedCornerRadiusTopRight = self.sceneCornerRadiusTopRight;
    
    // If we have a staging URL scheme, pass it now
    NSString *launchUrl = [NSUserDefaults.standardUserDefaults stringForKey:@"launchAppUrlScheme"];
    if(launchUrl) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"launchAppUrlScheme"];
        [self openURLScheme:launchUrl];
    }
    
    __weak typeof(self) weakSelf = self;
    [self.extension setRequestInterruptionBlock:^(NSUUID *uuid) {
        [weakSelf appTerminationCleanUp];
    }];
    self.contentView.layer.anchorPoint = CGPointMake(0, 0);
    self.contentView.layer.position = CGPointMake(0, 0);
    // This controller owns the content frame (updateSettingsWithBlock:
    // writes it from this view's bounds on every sync). An
    // autoresizing mask left standing -- the hosting controller
    // sets one on its scene view -- resizes by delta when the
    // superview turns, which preserves a transposed size exactly:
    // a portrait content view in a landscape window stayed
    // portrait-sized, anchored top-left, however the host turned.
    // Native windows are iPadOS's to resize, as before.
    if (!self.isNativeWindow) {
        self.contentView.autoresizingMask = UIViewAutoresizingNone;
    }
    
    [self.view.window.windowScene _registerSettingsDiffActionArray:@[self] forKey:self.sceneID];
}

/// Clips this controller's view and the scene's content
/// view to the stored window corners. The content view may
/// not exist yet when the window first syncs its state;
/// setUpAppPresenter applies this again once it does.
- (void)applySceneCornerLayers {
    for (UIView *view in @[self.view, self.contentView ?: [NSNull null]]) {
        if (![view isKindOfClass:UIView.class]) continue;
        view.layer.cornerRadius = self.sceneLayerCornerRadius;
        view.layer.cornerCurve = kCACornerCurveContinuous;
        view.layer.maskedCorners = self.sceneMaskedCorners;
        view.clipsToBounds = YES;
    }
}

/// Writes the stored per-corner radii into scene settings.
/// BSCornerRadiusConfiguration is private; if it is missing
/// or its initializer changes, the guest simply keeps
/// square corners and the layers above still clip.
- (void)applyCornerRadiusConfigurationToSettings:(UIMutableApplicationSceneSettings *)settings {
    @try {
        Class configurationClass = PrivClass(BSCornerRadiusConfiguration);
        if (!configurationClass) return;
        // The radii the guest was last pushed, not the
        // stored target: mid-grow the target is the display
        // corners, deferred to the landing, and a settings
        // update carrying them early would cut the guest's
        // corners out inside the still-small window.
        BOOL pushed = self.hasPushedSceneCornerRadii;
        settings.cornerRadiusConfiguration = [[configurationClass alloc]
            initWithTopLeft:pushed ? self.pushedCornerRadiusTopLeft : self.sceneCornerRadiusTopLeft
                 bottomLeft:pushed ? self.pushedCornerRadiusBottomLeft : self.sceneCornerRadiusBottomLeft
                bottomRight:pushed ? self.pushedCornerRadiusBottomRight : self.sceneCornerRadiusBottomRight
                   topRight:pushed ? self.pushedCornerRadiusTopRight : self.sceneCornerRadiusTopRight];
    } @catch (NSException *exception) {
    }
}

- (void)setSceneCornerRadiiTopLeft:(CGFloat)topLeft bottomLeft:(CGFloat)bottomLeft bottomRight:(CGFloat)bottomRight topRight:(CGFloat)topRight maskedCorners:(CACornerMask)maskedCorners layerCornerRadius:(CGFloat)layerCornerRadius pushToScene:(BOOL)pushToScene {
    self.sceneCornerRadiusTopLeft = topLeft;
    self.sceneCornerRadiusBottomLeft = bottomLeft;
    self.sceneCornerRadiusBottomRight = bottomRight;
    self.sceneCornerRadiusTopRight = topRight;
    self.sceneMaskedCorners = maskedCorners;
    self.sceneLayerCornerRadius = layerCornerRadius;
    [self applySceneCornerLayers];
    // Deferred (the growing window's flight): the layers
    // above stand at the target and interpolate to it, the
    // guest keeps its last pushed radii, and the landing's
    // re-sync -- same values, push asked -- is the push.
    if (!pushToScene) return;
    // Push a real change to the scene now — the hosting
    // path's settings updates never reach it (only the frame
    // is taken from them), so waiting for one would leave
    // the guest drawing the old corners. Unchanged radii
    // push nothing, so the diff this causes cannot loop:
    // the decorated window answering it re-syncs the same
    // values and stops here.
    BOOL unchanged = self.hasPushedSceneCornerRadii
        && self.pushedCornerRadiusTopLeft == topLeft
        && self.pushedCornerRadiusBottomLeft == bottomLeft
        && self.pushedCornerRadiusBottomRight == bottomRight
        && self.pushedCornerRadiusTopRight == topRight;
    if (unchanged || !self.presenter.scene) return;
    self.hasPushedSceneCornerRadii = YES;
    self.pushedCornerRadiusTopLeft = topLeft;
    self.pushedCornerRadiusBottomLeft = bottomLeft;
    self.pushedCornerRadiusBottomRight = bottomRight;
    self.pushedCornerRadiusTopRight = topRight;
    @try {
        [self.presenter.scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [self applyCornerRadiusConfigurationToSettings:settings];
        }];
    } @catch (NSException *exception) {
    }
}

- (void)terminate {
    // A guest still held on its spawn gate never spawns
    // into a window that is going away.
    [self.lcSpawnGate cancel];
    LCNavLogF(@"[LCNav] terminate requested bundleId=%@ running=%@",
              self.bundleId, self.isAppRunning ? @"yes" : @"no");
    if(self.isAppRunning) {
        [self.extension _kill:SIGTERM];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.extension _kill:SIGKILL];
        });
    }
}

- (void)_performActionsForUIScene:(UIScene *)scene withUpdatedFBSScene:(id)fbsScene settingsDiff:(FBSSceneSettingsDiff *)diff fromSettings:(UIApplicationSceneSettings *)settings transitionContext:(id)context lifecycleActionType:(uint32_t)actionType {
    if(!self.isAppRunning) {
        [self appTerminationCleanUp];
    }
    if(!diff) return;
    
    UIMutableApplicationSceneSettings *baseSettings = [diff settingsByApplyingToMutableCopyOfSettings:settings];
    UIApplicationSceneTransitionContext *newContext = [context copy];
    newContext.actions = nil;
    [self.delegate appSceneVC:self didUpdateFromSettings:baseSettings transitionContext:newContext lifecycleActionType:actionType];
}

- (BOOL)lc_rotationNarrowingInFlight {
    // Read off the standing bounds' own class, not a width
    // comparison against the content: after the alongside
    // write the two widths stand equal in either direction,
    // and a widening diff arriving then must still answer.
    return self.lcRotationTransitionInFlight
        && self.view.bounds.size.width <= self.view.bounds.size.height;
}

- (void)viewWillLayoutSubviews {
    // For native windows iPadOS handles the resize itself
    // (live resize). Every other window syncs from here: the
    // content frame is this controller's to write (see
    // setUpAppPresenter), so layout is the one door a host
    // rotation is guaranteed to come through, whether or not
    // the guest sends another settings diff after the turn.
    if (!self.isNativeWindow) {
        [self updateFrameWithSettingsBlock:nil];
    }
}
- (void)updateFrameWithSettingsBlock:(void (^)(UIMutableApplicationSceneSettings *settings))block {
    // A plain frame sync (no extra settings to apply) at
    // the size the guest already has queues nothing: the
    // layout callback above fires for moves and safe-area
    // shifts as well as resizes, and each one used to
    // allocate a block and a 50ms timer only for the
    // debounce to throw it away. A caller carrying its
    // own settings, or demanding the sync now, always
    // runs.
    UIInterfaceOrientation hostOrientation =
        self.view.window.windowScene.interfaceOrientation;
    // The dedup stands only while the content actually stands
    // at the size the guest was last told. A frame written by
    // any other door at a transposed size (the rotation race:
    // guest and host orientations disagreeing mid-turn) left
    // the size and orientation here unchanged, so the dedup
    // suppressed the very sync that would have corrected it,
    // and the guest stayed portrait-sized in a landscape
    // window until some unrelated resize.
    // Frame, not bounds: under the scale transform the
    // content's bounds stand at frame/scale by design.
    BOOL contentStandsAtViewSize = !self.contentView
        || CGSizeEqualToSize(self.contentView.frame.size,
                             self.view.bounds.size);
    // Mid-rotation the transition coordinator owns the
    // geometry: the decorated window is animating this
    // view and the content view to the turned size
    // alongside the turn, and a plain sync from a layout
    // pass of the turn would write that size instantly
    // (and, the standing orientation still naming the old
    // one, send the guest a transposed settings frame).
    // Standing down here leaves _lastQueued* naming the
    // pre-turn size, so the coordinator's completion
    // sync reads as the host turn it is and lands once,
    // at the final size. A caller carrying its own
    // settings still runs: its block is not ours to drop.
    if (!block && self.lcRotationTransitionInFlight) {
        return;
    }
    if (!block && !_shouldSkipDebounceOnce && _hasQueuedFrame
        && contentStandsAtViewSize
        && CGSizeEqualToSize(self.view.frame.size, _lastQueuedFrameSize)
        && hostOrientation == _lastQueuedOrientation
        && self.scaleRatio == _lastQueuedScaleRatio) {
        return;
    }
    // A host turn is a landing, not resize churn: syncing it
    // 50ms late left the old orientation's size anchored
    // top-left in the turned window for those frames (the
    // shrink-to-the-left on the way back to portrait). The
    // debounce still coalesces drags and live resizes, where
    // the orientation stands.
    BOOL hostTurned = _hasQueuedFrame
        && hostOrientation != UIInterfaceOrientationUnknown
        && _lastQueuedOrientation != UIInterfaceOrientationUnknown
        && UIInterfaceOrientationIsLandscape(hostOrientation)
            != UIInterfaceOrientationIsLandscape(_lastQueuedOrientation);
    if (!_shouldIgnoreSceneUpdates) {
        // While scene updates are ignored (picture in
        // picture) the queued sync will not reach the
        // guest, so it must not count as told.
        _hasQueuedFrame = YES;
        _lastQueuedFrameSize = self.view.frame.size;
        _lastQueuedOrientation = self.view.window.windowScene.interfaceOrientation;
        _lastQueuedScaleRatio = self.scaleRatio;
    }
    __block int currentDebounceToken = ++_resizeDebounceToken;
    dispatch_block_t queueBlock = ^{
        if(currentDebounceToken != self.resizeDebounceToken) {
            return;
        }
        // A sync queued before the host turned, firing
        // mid-turn, would hand the guest the turned size
        // under the standing orientation -- the instant
        // narrow that relayouts it responsive while the
        // screen still stands the old way. The rotation
        // coordinator's completion syncs the landed size
        // once; this one simply does not run.
        if (self.lcRotationTransitionInFlight) {
            return;
        }
        [self updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            settings.deviceOrientation = UIDevice.currentDevice.orientation;
            // One class decides the orientation handed over
            // and the frame's axes, and it is the standing
            // bounds' class. The host's standing orientation
            // lags the bounds through a turn (bounds already
            // landscape, orientation still portrait, or the
            // reverse coming back), and keying the pair on
            // it handed the guest a landscape frame under a
            // portrait orientation -- the asymmetric answer
            // a player that sends no diff after the turn
            // (the Mango shape) could never correct, so its
            // fullscreen never committed. Where the classes
            // disagree, the guest's own published ask names
            // the side.
            UIInterfaceOrientation hostOrientation =
                self.view.window.windowScene.interfaceOrientation;
            BOOL boundsLandscape =
                self.view.bounds.size.width > self.view.bounds.size.height;
            // Only where the guest's own ask stands in the
            // bounds' class: a wide small window under a
            // portrait host is windowed geometry, not a
            // turn, and its guest keeps the host's portrait.
            if (boundsLandscape
                && UIInterfaceOrientationIsLandscape(
                       self.lcGuestDesiredOrientation)
                && (hostOrientation == UIInterfaceOrientationUnknown
                    || UIInterfaceOrientationIsLandscape(hostOrientation)
                        != boundsLandscape)) {
                hostOrientation = self.lcGuestDesiredOrientation;
            }
            settings.interfaceOrientation = hostOrientation;
            CGRect frame = self.view.frame;
            if(!self.usesHostingControllerAPI) {
                frame.size.width /= self.scaleRatio;
                frame.size.height /= self.scaleRatio;
            }
            settings.frame = LCFrameTransposedForOrientation(
                frame, settings.interfaceOrientation);
            if(block) {
                block(settings);
            }
        }];
    };
    if(_shouldSkipDebounceOnce || hostTurned) {
        _shouldSkipDebounceOnce = NO;
        if (hostTurned) {
            LCNavLogF(@"[LCNav] frame-sync host turned orientation=%ld view=%@ content=%@ bundleId=%@",
                      (long)hostOrientation,
                      NSStringFromCGSize(self.view.bounds.size),
                      NSStringFromCGSize(self.contentView.frame.size),
                      self.bundleId);
        }
        queueBlock();
    } else {
        dispatch_time_t delay = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC));
        dispatch_after(delay, dispatch_get_main_queue(), queueBlock);
    }
}
- (void)updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))updateSettingsBlock {
    if(_shouldIgnoreSceneUpdates) {
        // Ignore all updates when in PiP mode
        return;
    }
    
    if(!_hostingController && self.contentView) {
        // Legacy path: the caller's block, then the window
        // corners, so every settings update carries the
        // radii the window currently has.
        [self.presenter.scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            if (updateSettingsBlock) updateSettingsBlock(settings);
            [self applyCornerRadiusConfigurationToSettings:settings];
        }];
        return;
    }
    
    /// iOS 18.0 path, most are automatically handled by setting values to _UISceneHostingViewController
    /// This is also reachable on legacy path when contentView is nil during early setup
    UIMutableApplicationSceneSettings *tempSettings = [self.presenter.scene.settings mutableCopy];
    if(!tempSettings) {
        tempSettings = [UIMutableApplicationSceneSettings new];
    }
    if (updateSettingsBlock) updateSettingsBlock(tempSettings);
    [self applyCornerRadiusConfigurationToSettings:tempSettings];
    if (self.contentView) {
        // Mid-rotation, by direction. Narrowing (landscape
        // back to portrait): the guest keeps the size it
        // had -- this frame is its scene size, and writing
        // the turned bounds here, where every settings-diff
        // answer passes through, relayouted it narrow
        // while the screen still stood landscape, shrunk
        // to the left with its responsive sidebar on the
        // right; the decorated window's transform fills
        // the turned scene view meanwhile and the
        // completion syncs the landed size once.
        // Widening (portrait to landscape) is the opposite
        // door and must not stand down: withholding the
        // landscape size for the whole turn left the
        // portrait guest anchored top-left in a landscape
        // scene view, right half white, and a player
        // waiting on the landscape size to commit its
        // fullscreen never committed. A widening diff
        // writes the turned bounds here at once, exactly
        // as it did before the gate existed.
        if ([self lc_rotationNarrowingInFlight]) {
            return;
        }
        // On the hosting path this frame is the guest's size:
        // the settings above never reach the scene. It is
        // therefore read off the one ground truth -- this
        // view's bounds, which the window pins full-bleed in
        // every state -- never derived from tempSettings.frame.
        // That frame is whatever the scene last stood at, and
        // callers that only carry insets (split, genie, drag)
        // leave it untouched, so deriving the content frame
        // from it re-imposed a stale size, transposed by the
        // swap below whenever the host stood landscape: the
        // guest kept its portrait size sideways in the left
        // half of a landscape window, right half black, for
        // any app that sent no further diff after the turn.
        // The block above may have just resized the window
        // (maximize landing, rotation re-pin); lay the
        // superview out so this view's bounds are the landed
        // ones, not the pre-turn ones. Guarded: that layout
        // re-enters here through viewWillLayoutSubviews.
        if (!self.lcApplyingContentFrame && self.view.superview
            && !CGSizeEqualToSize(self.contentView.frame.size,
                                  self.view.bounds.size)) {
            self.lcApplyingContentFrame = YES;
            [self.view.superview layoutIfNeeded];
            self.lcApplyingContentFrame = NO;
        }
        CGRect bounds = self.view.bounds;
        if (!CGRectIsEmpty(bounds)) {
            if (!CGSizeEqualToSize(self.contentView.frame.size,
                                   bounds.size)) {
                LCNavLogF(@"[LCNav] frame-sync content %@ -> %@ host=%ld guestSettings=%@ bundleId=%@",
                          NSStringFromCGSize(self.contentView.frame.size),
                          NSStringFromCGSize(bounds.size),
                          (long)self.view.window.windowScene.interfaceOrientation,
                          NSStringFromCGRect(tempSettings.frame),
                          self.bundleId);
            }
            // Anchor and position stand at the top-left the
            // scale transform grows from, re-asserted before
            // the frame so a hosting-controller reset of
            // either cannot offset the content. Only a real
            // change writes: re-writing the model frame a
            // presentation animation is flying to -- the
            // rotation coordinator animating this view
            // alongside the turn, above all -- can cut the
            // flight and snap the picture to its landed
            // size anchored top-left, which on the way back
            // to portrait read as shrinking to the left
            // with the right side flashing. The log above
            // already stands on the same change check.
            CGRect contentFrame = CGRectMake(0, 0,
                                             bounds.size.width,
                                             bounds.size.height);
            if (!CGRectEqualToRect(self.contentView.frame, contentFrame)
                || !CGPointEqualToPoint(self.contentView.layer.anchorPoint,
                                        CGPointMake(0, 0))
                || !CGPointEqualToPoint(self.contentView.layer.position,
                                        CGPointMake(0, 0))) {
                self.contentView.layer.anchorPoint = CGPointMake(0, 0);
                self.contentView.layer.position = CGPointMake(0, 0);
                self.contentView.frame = contentFrame;
            }
            return;
        }
        // Bounds not laid out yet (early setup): fall through
        // to the settings frame below.
    }
    CGRect frame = tempSettings.frame;
    // The scene frame is in unrotated display coordinates; the
    // content view is in the host's. They differ by a swap
    // exactly when the host stands landscape -- not when the
    // guest merely asks landscape while the host still stands
    // portrait (a full-screen player's geometry request in
    // flight), where swapping by the guest's orientation put a
    // landscape-sized content view in a portrait window.
    frame = LCFrameTransposedForOrientation(
        frame, self.view.window.windowScene.interfaceOrientation);
    if (self.contentView) {
        // Discard position. An unchanged frame writes
        // nothing, for the same reason as the hosting
        // path above: a model re-write can cut a
        // presentation animation flying to that frame.
        frame.origin = CGPointZero;
        if (!CGRectEqualToRect(self.contentView.frame, frame)) {
            self.contentView.frame = frame;
        }
    } else {
        // This method can be called while contentView is nil to set up initial frame
        self.view.frame = frame;
    }
}

- (BOOL)isAppRunning {
    return _pid > 0 && getpgid(_pid) > 0;
}

- (void)appTerminationCleanUp {
    [self.lcSpawnGate cancel];
    if(_isAppTerminationCleanUpCalled) {
        return;
    }
    _isAppTerminationCleanUpCalled = true;
    LCNavLogF(@"[LCNav] app termination cleanup bundleId=%@", self.bundleId);
    dispatch_async(dispatch_get_main_queue(), ^{
        if(self.sceneID) {
            [[PrivClass(FBSceneManager) sharedInstance] destroyScene:self.sceneID withTransitionContext:nil];
        }
        if(self.usesHostingControllerAPI) {
            if(@available(iOS 17.0, *)) {
                // Legal teardown order, view and controller
                // together: willMove, invalidate, view out,
                // removeFromParent. Only removeFromParent stood
                // here, with the content view left in place.
                UIViewController *sceneVC = self.hostingController.sceneViewController;
                if (sceneVC.parentViewController == self) {
                    [sceneVC willMoveToParentViewController:nil];
                }
                [self.hostingController invalidate];
                [self.contentView removeFromSuperview];
                if (sceneVC.parentViewController == self) {
                    [sceneVC removeFromParentViewController];
                }
                self.hostingController = nil;
            }
        } else if(self.presenter){
            [self.presenter deactivate];
            [self.presenter invalidate];
        }
        self.presenter = nil;
        
        [self.delegate appSceneVCAppDidExit:self];
        [MultitaskManager unregisterMultitaskContainerWithContainer:self.dataUUID];
    });
}

- (void)setBackgroundNotificationEnabled:(bool)enabled {
    LCNavLogF(@"[LCNav] background notification %@ bundleId=%@ hosting=%@",
              enabled ? @"on" : @"off", self.bundleId,
              self.usesHostingControllerAPI ? @"yes" : @"no");
    if(self.usesHostingControllerAPI) {
        /// Issue with new API: FBSSceneObserver takes priority over to send UIApplicationWillResignActiveNotification regressed #942,
        /// so here we make it foreground (UIApplicationDidBecomeActiveNotification) again.
        [self.presenter.scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            settings.foreground = YES;
            settings.deactivationReasons = 0;
        }];
        return;
    }
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    if(enabled) {
        // Re-add UIApplicationDidEnterBackgroundNotification
        [center addObserver:self.extension selector:@selector(_hostDidEnterBackgroundNote:) name:UIApplicationDidEnterBackgroundNotification object:UIApp];
        [center addObserver:self.extension selector:@selector(_hostWillResignActiveNote:) name:UIApplicationWillResignActiveNotification object:UIApp];
    } else {
        // Remove UIApplicationDidEnterBackgroundNotification so apps like YouTube can continue playing video
        [center removeObserver:self.extension name:UIApplicationDidEnterBackgroundNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationWillResignActiveNotification object:UIApp];
    }
}

- (void)lc_pinSceneForeground {
    // No presenter (the guest has exited, or has not landed yet):
    // nothing to pin, and no scene to wake.
    if(!self.presenter.scene) return;
    // Already foreground and active: nothing to pin, and no diff
    // sent for it. A window switch calls this at every step of the
    // swap (adopted, cleaned up, settled), and under the hold the
    // scene is already standing there at each of them — three
    // settings updates for nothing, in the turns the guest is
    // relaying itself out at a new size, read on device as part of
    // the switch's hitch. A scene really left in the background or
    // deactivated still gets the write, which is the case this
    // exists for.
    id current = [self.presenter.scene settings];
    if([current respondsToSelector:@selector(isForeground)] && [current isForeground]
       && (![current respondsToSelector:@selector(deactivationReasons)]
           || [current deactivationReasons] == 0)) {
        return;
    }
    if(![self.presenter.scene respondsToSelector:@selector(updateSettingsWithBlock:)]) return;
    [self.presenter.scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        if([settings respondsToSelector:@selector(setForeground:)]) settings.foreground = YES;
        if([settings respondsToSelector:@selector(setDeactivationReasons:)]) settings.deactivationReasons = 0;
    }];
    LCNavLogF(@"[LCNav] scene pinned foreground bundleId=%@", self.bundleId);
}

- (void)viewDidMoveToWindow:(UIWindow *)newWindow shouldAppearOrDisappear:(BOOL)appear {
    [super viewDidMoveToWindow:newWindow shouldAppearOrDisappear:appear];
    if(!newWindow) {
        if(self.sceneID) {
            [self.view.window.windowScene _unregisterSettingsDiffActionArrayForKey:self.sceneID];
        }
        self.delegate = nil;
    }
}

- (void)openURLScheme:(NSString *)urlString {
    [self.presenter.scene updateSettingsWithTransitionBlock:^(id settings) {
        // pull from UserDefaults.standard.setValue(launchURLStr, forKey: "launchAppUrlScheme")
        UIApplicationSceneTransitionContext *context = [UIApplicationSceneTransitionContext new];
        NSURL *url = [NSURL URLWithString:urlString];
        context.payload = @{UIApplicationLaunchOptionsURLKey: urlString};
        context.actions = [NSSet setWithObject:[[UIOpenURLAction alloc] initWithURL:url]];
        return context;
    }];
}

- (void)handleStatusBarTapAction:(UIAction *)action {
    [self.presenter.scene updateSettingsWithTransitionBlock:^(id settings) {
        UIApplicationSceneTransitionContext *context = [UIApplicationSceneTransitionContext new];
        context.actions = [NSSet setWithObject:action];
        return context;
    }];
}

- (BOOL)usesHostingControllerAPI {
    return _hostingController != nil;
}

@end
 
