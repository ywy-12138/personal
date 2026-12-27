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
@property(nonatomic) BOOL lcSentHome;
@property(nonatomic) NSUInteger lcLastNonzeroDeactivationReasons;
@property(nonatomic) id lcBecomeActiveObserver;
@property NSUUID* identifier;
@end

@interface AppSceneViewController()
@property(nonatomic) NSString *sceneID;
@property(nonatomic) NSExtension* extension;
@property(nonatomic) bool isAppTerminationCleanUpCalled;
@property(nonatomic) BOOL lcPresenterSetupFailed;
@end

@implementation AppSceneViewController


- (instancetype)initWithBundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID delegate:(id<AppSceneViewControllerDelegate>)delegate {
    self = [super initWithNibName:nil bundle:nil];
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
            [delegate appSceneVC:self didInitializeWithError:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self setUpAppPresenter];
            });
        } else {
            NSError* error = [NSError errorWithDomain:@"LiveProcess" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Failed to start app. Child process has unexpectedly crashed"}];
            [delegate appSceneVC:self didInitializeWithError:error];
        }
    }];
    
    return self;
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
    _contentView.frame = self.view.bounds;
    [self.view addSubview:_contentView];
    // Live resize, as the reference sets it when the scene
    // activates: the scene view follows this view's bounds,
    // so the guest redraws at each size while a window
    // grows or shrinks instead of stretching until a
    // debounced sync tells it the final size.
    _contentView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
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
        settings.cornerRadiusConfiguration = [[configurationClass alloc] initWithTopLeft:self.sceneCornerRadiusTopLeft bottomLeft:self.sceneCornerRadiusBottomLeft bottomRight:self.sceneCornerRadiusBottomRight topRight:self.sceneCornerRadiusTopRight];
    } @catch (NSException *exception) {
    }
}

- (void)setSceneCornerRadiiTopLeft:(CGFloat)topLeft bottomLeft:(CGFloat)bottomLeft bottomRight:(CGFloat)bottomRight topRight:(CGFloat)topRight maskedCorners:(CACornerMask)maskedCorners layerCornerRadius:(CGFloat)layerCornerRadius {
    self.sceneCornerRadiusTopLeft = topLeft;
    self.sceneCornerRadiusBottomLeft = bottomLeft;
    self.sceneCornerRadiusBottomRight = bottomRight;
    self.sceneCornerRadiusTopRight = topRight;
    self.sceneMaskedCorners = maskedCorners;
    self.sceneLayerCornerRadius = layerCornerRadius;
    [self applySceneCornerLayers];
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

- (void)viewWillLayoutSubviews {
    /// For native window we let iPadOS handle it however it wants, which is usually live resize (autoresizingMask set in appSceneVCWillActivateScene)
    if(_contentView.autoresizingMask != (UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight)) {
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
    if (!block && !_shouldSkipDebounceOnce && _hasQueuedFrame
        && CGSizeEqualToSize(self.view.frame.size, _lastQueuedFrameSize)
        && self.view.window.windowScene.interfaceOrientation == _lastQueuedOrientation
        && self.scaleRatio == _lastQueuedScaleRatio) {
        return;
    }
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
        [self updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            settings.deviceOrientation = UIDevice.currentDevice.orientation;
            settings.interfaceOrientation = self.view.window.windowScene.interfaceOrientation;
            CGRect frame = self.view.frame;
            if(!self.usesHostingControllerAPI) {
                frame.size.width /= self.scaleRatio;
                frame.size.height /= self.scaleRatio;
            }
            if(UIInterfaceOrientationIsLandscape(settings.interfaceOrientation)) {
                CGSize size = frame.size;
                frame.size.width = size.height;
                frame.size.height = size.width;
            }
            settings.frame = frame;
            if(block) {
                block(settings);
            }
        }];
    };
    if(_shouldSkipDebounceOnce) {
        _shouldSkipDebounceOnce = NO;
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
        // The reference write, restored: the content view
        // takes the settings frame in the same pass that
        // writes the window's, inside the caller's
        // animation when there is one, so layout carries
        // the guest with the growing window instead of
        // the hosting controller's diffs arriving after
        // it and stretching the remote layer to catch up.
        CGRect frame = tempSettings.frame;
        if (UIInterfaceOrientationIsLandscape(tempSettings.interfaceOrientation)) {
            frame = CGRectMake(frame.origin.x, frame.origin.y, frame.size.height, frame.size.width);
        }
        if (!CGRectIsEmpty(frame)) {
            self.contentView.frame = frame;
        }
    } else {
        CGRect frame = tempSettings.frame;
        if(UIInterfaceOrientationIsLandscape(tempSettings.interfaceOrientation)) {
            frame = CGRectMake(frame.origin.x, frame.origin.y, frame.size.height, frame.size.width);
        }
        // This method can be called while contentView is nil to set up initial frame
        self.view.frame = frame;
    }
}

- (BOOL)isAppRunning {
    return _pid > 0 && getpgid(_pid) > 0;
}

- (void)appTerminationCleanUp {
    if(_isAppTerminationCleanUpCalled) {
        return;
    }
    _isAppTerminationCleanUpCalled = true;
    _lcSentHome = NO;
    _lcLastNonzeroDeactivationReasons = 0;
    if(_lcBecomeActiveObserver) { [[NSNotificationCenter defaultCenter] removeObserver:_lcBecomeActiveObserver]; _lcBecomeActiveObserver = nil; }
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


- (BOOL)lc_sceneSentHome { return _lcSentHome; }

- (void)lc_writeSceneForeground:(BOOL)foreground deactivation:(NSUInteger)deactivation writeDeactivation:(BOOL)writeDeactivation {
    FBScene *scene = self.presenter.scene;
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

- (BOOL)lc_currentDeactivation:(NSUInteger *)reasons {
    id current = [self.presenter.scene settings];
    if([current respondsToSelector:@selector(deactivationReasons)]
       && [current deactivationReasons] != 0) {
        *reasons = [current deactivationReasons];
        return YES;
    }
    if(_lcLastNonzeroDeactivationReasons != 0) {
        *reasons = _lcLastNonzeroDeactivationReasons;
        return YES;
    }
    *reasons = 0;
    return NO;
}

- (void)lc_noteDeactivationReasons:(NSUInteger)reasons {
    if(reasons != 0) _lcLastNonzeroDeactivationReasons = reasons;
}

- (BOOL)lc_clearSceneSentHome {
    if(!_lcSentHome) return NO;
    _lcSentHome = NO;
    LCNavLogF(@"[LCNav] scene sent-home flag cleared bundleId=%@", self.bundleId);
    return YES;
}

- (void)lc_sendSceneHome {
    if(!self.presenter.scene) return;
    _lcSentHome = YES;
    NSUInteger deactivation = 0;
    BOOL hasDeactivation = [self lc_currentDeactivation:&deactivation];
    LCNavLogF(@"[LCNav] scene background written once bundleId=%@ deactivationReasons=%lu",
              self.bundleId, (unsigned long)deactivation);
    [self lc_writeSceneForeground:NO deactivation:deactivation writeDeactivation:hasDeactivation];
    if(!_lcBecomeActiveObserver) {
        __weak typeof(self) weakSelf = self;
        _lcBecomeActiveObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            typeof(self) strongSelf = weakSelf;
            if(!strongSelf || !strongSelf.lcSentHome) return;
            id current = [strongSelf.presenter.scene settings];
            if([current respondsToSelector:@selector(isForeground)] && [current isForeground]) {
                LCNavLogF(@"[LCNav] scene background re-written on return bundleId=%@", strongSelf.bundleId);
                [strongSelf lc_writeSceneBackgroundOnce];
            }
        }];
    }
}

- (void)lc_writeSceneBackgroundOnce {
    if(!self.presenter.scene) return;
    NSUInteger deactivation = 0;
    BOOL hasDeactivation = [self lc_currentDeactivation:&deactivation];
    [self lc_writeSceneForeground:NO deactivation:deactivation writeDeactivation:hasDeactivation];
}

- (BOOL)lc_pauseSceneDeactivated {
    if(!self.presenter.scene) return NO;
    NSUInteger deactivation = 0;
    if(![self lc_currentDeactivation:&deactivation]) return NO;
    _lcSentHome = NO;
    [self lc_writeSceneForeground:YES deactivation:deactivation writeDeactivation:YES];
    return YES;
}

- (BOOL)prefersStatusBarHidden {
    return LCStatusBarState.shared.hidden;
}

- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation {
    return UIStatusBarAnimationFade;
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
 
