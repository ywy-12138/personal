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
@property NSUUID* identifier;
@end

@interface AppSceneViewController()
@property(nonatomic) UIWindowScene *hostScene;
@property(nonatomic) NSString *sceneID;
@property(nonatomic) NSExtension* extension;
@property(nonatomic) bool isAppTerminationCleanUpCalled;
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
    if(!_extension && !error) {
        error = [NSError errorWithDomain:@"LiveProcess" code:3 userInfo:@{NSLocalizedDescriptionKey: @"LiveProcess extension not found"}];
    }
    if(error) {
        [delegate appSceneVC:self didInitializeWithError:error];
        return nil;
    }
    _extension.preferredLanguages = @[];
    
    NSExtensionItem *item = [NSExtensionItem new];
    NSMutableArray* bookmarks = [NSMutableArray array];
    // A nil value in a dictionary literal is an instant crash
    // before the window even stands; blank strings fail later
    // and visibly instead.
    NSMutableDictionary *userInfo = @{
        @"hostUrlScheme": NSUserDefaults.lcAppUrlScheme ?: @"",
        @"selected": _bundleId ?: @"",
        @"selectedContainer": _dataUUID ?: @"",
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
        if(bookmarkData) {
            [bookmarks addObject:bookmarkData];
        }
    } else {
        bool isSharedApp = false;
        NSBundle* bundle = [LCSharedUtils findBundleWithBundleId:bundleId isSharedAppOut:&isSharedApp];
        // when mutlitask with private app, we can restrict its sandbox to only its own container
        if (!isSharedApp) {
            NSURL *dataURL = [docURL URLByAppendingPathComponent:[NSString stringWithFormat:@"Data/Application/%@", dataUUID]];
            NSURL *tweaksURL = [docURL URLByAppendingPathComponent:@"Tweaks"];
            NSData* bundleBookmark = [bundle.bundleURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
            if(bundleBookmark) {
                [bookmarks addObject:bundleBookmark];
            }
            NSData* containerBookmark = [dataURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
            if(containerBookmark) {
                [bookmarks addObject:containerBookmark];
            }
            NSData* tweaksBookmark = [tweaksURL bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
            if(tweaksBookmark) {
                [bookmarks addObject:tweaksBookmark];
            }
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

- (void)setUpAppPresenter {
    LCNavLogF(@"[LCNav] small-window audit: setUpAppPresenter begin pid=%d bundleId=%@", self.pid, self.bundleId ?: @"(nil)");
    RBSProcessPredicate* predicate = [PrivClass(RBSProcessPredicate) predicateMatchingIdentifier:@(self.pid)];
    FBProcessManager *manager = [PrivClass(FBProcessManager) sharedInstance];
    // At this point, the process is spawned and we're ready to create a scene to render in our app
    RBSProcessHandle* processHandle = [PrivClass(RBSProcessHandle) handleForPredicate:predicate error:nil];
    if(!processHandle || !processHandle.identity) {
        // No identity to host a scene for: report it the way a
        // failed launch is reported instead of handing nil to
        // the hosting configuration, where it can only assert.
        LCNavLogF(@"[LCNav] small-window audit: setUpAppPresenter NO processHandle/identity pid=%d bundleId=%@", self.pid, self.bundleId ?: @"(nil)");
        NSError *error = [NSError errorWithDomain:@"LiveProcess" code:4 userInfo:@{NSLocalizedDescriptionKey: @"Failed to start app. Guest process not found"}];
        [self.delegate appSceneVC:self didInitializeWithError:error];
        return;
    }
    [manager registerProcessForAuditToken:processHandle.auditToken];
    UIApplicationSceneSpecification *specification = [UIApplicationSceneSpecification specification];
    
    void (^updateSceneSettings)(id) = ^void(UIMutableApplicationSceneSettings *settings) {
        settings.canShowAlerts = YES;
        [self applyCornerRadiusConfigurationToSettings:settings];
        if([settings respondsToSelector:@selector(setDisplayConfiguration:)]) {
            settings.displayConfiguration = UIScreen.mainScreen.displayConfiguration;
        }
        settings.foreground = YES;
        //settings.interruptionPolicy = 2; // reconnect
        settings.level = 1;
        settings.persistenceIdentifier = self.dataUUID;
        settings.statusBarDisabled = !self.isNativeWindow;
        //settings.previewMaximumSize =
        //settings.deviceOrientationEventsEnabled = YES;
        if(!self.usesHostingControllerAPI
           && [settings respondsToSelector:@selector(setSafeAreaInsetsPortrait:)]) {
            settings.safeAreaInsetsPortrait = self.view.safeAreaInsets;
        }
    };
    void (^updateSceneClientSettings)(id) = ^void(UIMutableApplicationSceneClientSettings *clientSettings) {
        clientSettings.interfaceOrientation = UIInterfaceOrientationPortrait;
        clientSettings.statusBarStyle = 0;
    };

    if (@available(iOS 18.0, *)) {
        // Use new API for iOS 18+. While some of these APIs are available since 17.0, we're only interested in fixing event deferring issue
        _UISceneHostingControllerAdvancedConfiguration *config = [[_UISceneHostingControllerAdvancedConfiguration alloc] initWithProcessIdentity:processHandle.identity];
        config.sceneSpecification = specification;
        if (@available(iOS 27.0, *)) {} else {
            // on 27 manually adding this is not need, also setAdditionalExtensions: doesn't exist for some reason
            Class deferringExtension = PrivClass(_UISceneHostingEventDeferringExtension);
            if(deferringExtension && [config respondsToSelector:@selector(setAdditionalExtensions:)]) {
                config.additionalExtensions = [NSOrderedSet orderedSetWithArray:@[deferringExtension]];
            }
        }
        self.hostingController = [[_UISceneHostingController alloc] initWithAdvancedConfiguration:config];
        LCNavLogF(@"[LCNav] small-window audit: hostingController=%@ sceneVC=%@ bundleId=%@",
                  self.hostingController ? @"yes" : @"NO",
                  self.hostingController.sceneViewController ? @"yes" : @"NO",
                  self.bundleId ?: @"(nil)");
        /// !! do NOT use self.hostingController.sceneView here as it breaks keyboard focus on iOS 26 below. I have no idea why this happens even though both return the same object. Maybe sceneView didn't initialize its ViewController properly?
        self.contentView = self.hostingController.sceneViewController.view;
        // _scenePresenter was a property in 26, but made only ivar in 27.
        // KVC on a private ivar a point release renames throws
        // NSUnknownKeyException -- the window dies the instant it
        // opens, small or full. Guarded: no presenter degrades
        // (no scene pinning/keyboard deferring), it does not crash.
        self.presenter = nil;
        for(NSString *key in @[@"_scenePresenter", @"scenePresenter"]) {
            @try {
                id candidate = [self.contentView valueForKey:key];
                if(candidate) {
                    self.presenter = candidate;
                    break;
                }
            } @catch (NSException *exception) {
            }
        }
        LCNavLogF(@"[LCNav] small-window audit: presenter=%@ contentView=%@ bundleId=%@",
                  self.presenter ? NSStringFromClass(self.presenter.class) : @"NO",
                  self.contentView ? NSStringFromClass(self.contentView.class) : @"NO",
                  self.bundleId ?: @"(nil)");
        self.sceneID = self.presenter.identifier;
        FBScene *scene = self.presenter.scene;
        [scene configureParameters:^(FBSMutableSceneParameters *parameters) {
            [parameters updateSettingsWithBlock:updateSceneSettings];
            [parameters updateClientSettingsWithBlock:updateSceneClientSettings];
        }];
        
        /// Fix keyboard focus by setting up event deferring extension. Previously we worked around it by changing identifier, but that broke other things
        _UISceneEventDeferringHostComponent *deferringComponent = nil;
        if([self.hostingController respondsToSelector:@selector(_eventDeferringComponent)]) {
            deferringComponent = self.hostingController._eventDeferringComponent;
        }
        // Was an NSAssert: in a build without NS_BLOCK_ASSERTIONS
        // a nil component here is a crash on window open, and
        // even with assertions off the KVC below is the risk.
        // Keyboard focus degrades without it; the window stands.
        LCNavLogF(@"[LCNav] small-window audit: deferringComponent=%@ bundleId=%@",
                  deferringComponent ? NSStringFromClass(deferringComponent.class) : @"NO",
                  self.bundleId ?: @"(nil)");
        if (deferringComponent) { if (@available(iOS 27.0, *)) { // _UIKeyboardArbiterUsesDeferringGraph()
            /// UIKitCore`__85-[_UIRemoteViewControllerSceneHostingImpl _viewServiceHostSessionDidConnectToClient:]_block_invoke
            /// iOS 27 requires setting up _UISceneEventDeferringHostComponent for keyboard focus to work
            
            /// Replicate these methods since they are made private
            /// -[_UISceneEventDeferringHostComponent setFirstResponderTrackingSelectionPath:]:
            @try {
                [deferringComponent setValue:self forKey:@"_firstResponderTrackingSelectionPath"];
            } @catch (NSException *exception) {
                LCNavLogF(@"[LCNav] small-window audit: _firstResponderTrackingSelectionPath KVC refused: %@", exception.reason ?: @"");
            }
            // if (!deferringComponent->_flags.clientIsInChain) return;
            /// -[_UISceneEventDeferringHostComponent becomeFirstResponderIfNecessary]:
            // if (deferringComponent->_flags.maintainHostFirstResponderWhenClientWantsKeyboard)
            
            if([deferringComponent respondsToSelector:@selector(setGrantBehavior:)]) {
                deferringComponent.grantBehavior = 2;
            }
            if([deferringComponent respondsToSelector:@selector(setSelectionRequestBehavior:)]) {
                deferringComponent.selectionRequestBehavior = 2;
            }
        } }
        /// UIKitCore`-[_UISceneHostingController createSceneWithConfiguration:]
        /// Lower iOS uses _UISceneHostingEventDeferringExtension, no further setup needed
        
        // Now it's time to get the initial settings from decorated VC
        [self.delegate appSceneVCWillActivateScene:self];
        if(self.hostingController.sceneViewController) {
            [self addChildViewController:self.hostingController.sceneViewController];
        }
        
        // For new API, let FBSSceneObserver send host scene events instead of NSExtensionContext
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center removeObserver:self.extension name:UIApplicationDidBecomeActiveNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationWillResignActiveNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationDidEnterBackgroundNotification object:UIApp];
        [center removeObserver:self.extension name:UIApplicationWillEnterForegroundNotification object:UIApp];
    } else {
        self.sceneID = [NSString stringWithFormat:@"sceneID:%@-%@", @"LiveProcess", self.dataUUID];
        FBSMutableSceneDefinition *definition = [PrivClass(FBSMutableSceneDefinition) definition];
        definition.identity = [PrivClass(FBSSceneIdentity) identityForIdentifier:self.sceneID];
        definition.clientIdentity = [PrivClass(FBSSceneClientIdentity) identityForProcessIdentity:processHandle.identity];
        definition.specification = specification;
        
        FBSMutableSceneParameters *parameters = [PrivClass(FBSMutableSceneParameters) parametersForSpecification:specification];
        [parameters updateSettingsWithBlock:updateSceneSettings];
        [parameters updateClientSettingsWithBlock:updateSceneClientSettings];
        FBScene *scene = [[PrivClass(FBSceneManager) sharedInstance] createSceneWithDefinition:definition initialParameters:parameters];
        self.presenter = [scene.uiPresentationManager createPresenterWithIdentifier:self.sceneID];
        [self.presenter modifyPresentationContext:^(UIMutableScenePresentationContext *context) {
            context.appearanceStyle = 2;
        }];
        [self.presenter activate];
        
        self.contentView = [[UIView alloc] init];
        if(self.presenter.presentationView) {
            [self.contentView addSubview:self.presenter.presentationView];
        }
    }
    if(_contentView) {
        [self.view addSubview:_contentView];
    } else {
        LCNavLogF(@"[LCNav] small-window audit: setUpAppPresenter NO contentView bundleId=%@", self.bundleId ?: @"(nil)");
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
    
    UIScene *hostScene = self.view.window.windowScene;
    if(hostScene && self.sceneID
       && [hostScene respondsToSelector:@selector(_registerSettingsDiffActionArray:forKey:)]) {
        [hostScene _registerSettingsDiffActionArray:@[self] forKey:self.sceneID];
    } else {
        LCNavLogF(@"[LCNav] small-window audit: settings-diff NOT registered hostScene=%@ sceneID=%@ responds=%@ bundleId=%@",
                  hostScene ? @"yes" : @"NO", self.sceneID ?: @"(nil)",
                  [hostScene respondsToSelector:@selector(_registerSettingsDiffActionArray:forKey:)] ? @"yes" : @"NO",
                  self.bundleId ?: @"(nil)");
    }
    LCNavLogF(@"[LCNav] small-window audit: setUpAppPresenter done bundleId=%@", self.bundleId ?: @"(nil)");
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
    CGRect frame = tempSettings.frame;
    if(UIInterfaceOrientationIsLandscape(tempSettings.interfaceOrientation)) {
        frame = CGRectMake(frame.origin.x, frame.origin.y, frame.size.height, frame.size.width);
    }
    
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)
        || frame.size.width < 0 || frame.size.height < 0) {
        // An inf/NaN frame written to a view/layer is an
        // exception, and the settings that produced it (a bad
        // scale ratio, a renamed inset key) must not take the
        // window down with it.
        LCNavLogF(@"[LCNav] small-window audit: updateSettings refused non-finite frame %.0f,%.0f %.0fx%.0f bundleId=%@",
                  frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                  self.bundleId ?: @"(nil)");
        return;
    }
    if (self.contentView) {
        BOOL isiOS26 = NO;
        if(@available(iOS 19.0, *)) { if(@available(iOS 27.0, *)) {} else isiOS26 = YES; }
        // Discard position
        frame.origin = CGPointZero;
        self.contentView.frame = frame;
    } else {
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
    dispatch_async(dispatch_get_main_queue(), ^{
        if(self.sceneID) {
            [[PrivClass(FBSceneManager) sharedInstance] destroyScene:self.sceneID withTransitionContext:nil];
        }
        if(self.usesHostingControllerAPI) {
            if(@available(iOS 17.0, *)) {
                [self.hostingController invalidate];
                [self.hostingController.sceneViewController removeFromParentViewController];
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
    [self.presenter.scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        settings.foreground = YES;
        settings.deactivationReasons = 0;
    }];
    LCNavLogF(@"[LCNav] scene pinned foreground bundleId=%@", self.bundleId);
}

- (void)viewDidMoveToWindow:(UIWindow *)newWindow shouldAppearOrDisappear:(BOOL)appear {
    [super viewDidMoveToWindow:newWindow shouldAppearOrDisappear:appear];
    if(!newWindow) {
        UIScene *hostScene = self.view.window.windowScene;
        if(self.sceneID && hostScene
           && [hostScene respondsToSelector:@selector(_unregisterSettingsDiffActionArrayForKey:)]) {
            [hostScene _unregisterSettingsDiffActionArrayForKey:self.sceneID];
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
 
