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
- (void)lc_noteGuestToldFrameSize;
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
/// Termination already asked for: the SwiftUI door that
/// asks (show turned false) re-asks on every update, and
/// each ask re-sent SIGTERM and armed another SIGKILL.
@property BOOL lcTerminationRequested;
/// The background-notification state last applied, and
/// whether any has been: re-asking the standing state
/// re-sent the scene settings on the hosting path and
/// re-added the same notification observers on the
/// legacy one, which then delivered each note twice.
@property BOOL lcBackgroundNotificationApplied;
@property BOOL lcBackgroundNotificationEnabled;
@property NSUUID* identifier;
@end

@interface AppSceneViewController()
@property(nonatomic) NSString *sceneID;
@property(nonatomic) NSExtension* extension;
@property(nonatomic) bool isAppTerminationCleanUpCalled;
@property(nonatomic) BOOL lcPresenterSetupFailed;
/// The last scene-probe state tuple logged (see the probe
/// helpers below), so a settings diff that changed nothing
/// the probe reads logs nothing.
@property(nonatomic) NSString *lcLastSceneProbeState;
- (void)lc_beginGuestSpawnWithItem:(NSExtensionItem *)item;
- (void)lc_probeSceneExtensions:(UIApplicationSceneSpecification *)specification
                  hostingConfig:(id)config;
- (void)lc_probeSceneState:(NSString *)where
                  settings:(id)settings
                actionType:(NSInteger)actionType
              onlyOnChange:(BOOL)onlyOnChange;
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
    // Computed once per host process, not per window: the file
    // check and bookmark minting stood in front of every spawn.
    // Only a success is cached; a failed mint retries at the
    // next spawn instead of standing for the process's life.
    static NSData *navLogBookmark;
    @synchronized (AppSceneViewController.class) {
        if(!navLogBookmark) {
            NSString *navLogPath = [LCSharedUtils navLogPath];
            if(![NSFileManager.defaultManager fileExistsAtPath:navLogPath]) {
                [NSFileManager.defaultManager createFileAtPath:navLogPath contents:nil attributes:nil];
            }
            navLogBookmark = [[NSURL fileURLWithPath:navLogPath] bookmarkDataWithOptions:(1<<11) includingResourceValuesForKeys:0 relativeToURL:0 error:0];
        }
    }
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
    // Signing already ran before this window stood (the
    // launch layer's order, official-shaped): the guest
    // spawns at once, and its first frame overlaps the
    // entrance instead of queueing behind it.
    [self lc_beginGuestSpawnWithItem:item];

    return self;
}

/// The spawn itself, the one `beginExtensionRequest` every
/// cold guest takes.
- (void)lc_beginGuestSpawnWithItem:(NSExtensionItem *)item {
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
            // Presenter setup in this breath when already on the
            // main queue; no extra turn between spawn and scene.
            if (NSThread.isMainThread) {
                [self setUpAppPresenter];
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self setUpAppPresenter];
                });
            }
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

/// Scene probe (LCSceneProbeEnabled, off by default; see
/// LCSharedUtils): read-only lines about this guest scene --
/// its extensions, the presenter's active state, and the
/// scene settings' foreground / deactivation / occlusion
/// state -- into LCNav.log beside the guest's own resign
/// lines. Nothing here writes a setting, activates or
/// deactivates anything, or answers a diff: off, each helper
/// is one defaults bool and out; on, it only reads. Private
/// reads that may not stand on this iOS are guarded
/// (respondsToSelector, @try) and log as unavailable rather
/// than failing the setup they stand beside.
- (NSString *)lc_sceneProbeNames:(id)extensions {
    if (!extensions) return @"<none>";
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    @try {
        for (id extension in extensions) {
            if ([extension isKindOfClass:NSString.class]) {
                [names addObject:extension];
                continue;
            }
            // A Class names itself; an instance names its class.
            Class cls = [extension class] == extension
                ? (Class)extension : [extension class];
            [names addObject:NSStringFromClass(cls) ?: @"<?>"];
        }
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"<unreadable %@>",
                NSStringFromClass([extensions class])];
    }
    return names.count ? [names componentsJoinedByString:@","] : @"<empty>";
}

- (void)lc_probeSceneExtensions:(UIApplicationSceneSpecification *)specification
                  hostingConfig:(id)config {
    if (![LCSharedUtils sceneProbeEnabled]) return;
    id defaultExtensions = nil;
    @try {
        if ([specification respondsToSelector:@selector(defaultExtensions)]) {
            defaultExtensions = [specification defaultExtensions];
        }
    } @catch (NSException *exception) {
    }
    // No config is the legacy path, where nothing was added;
    // a config whose additionalExtensions cannot be read
    // (the iOS 27 shape) is unavailable, not empty.
    id additionalExtensions = config ? @[@"<unavailable>"] : nil;
    @try {
        additionalExtensions = [config valueForKey:@"additionalExtensions"];
    } @catch (NSException *exception) {
    }
    // What the scene itself holds, where this iOS lets it be
    // read at all: the specification's list is what was
    // asked for, this is what stands.
    id sceneExtensions = nil;
    NSString *sceneExtensionsKey = @"extensions";
    @try {
        sceneExtensions = [self.presenter.scene valueForKey:sceneExtensionsKey];
    } @catch (NSException *exception) {
        sceneExtensionsKey = @"_extensions";
        @try {
            sceneExtensions = [self.presenter.scene valueForKey:sceneExtensionsKey];
        } @catch (NSException *exception2) {
            sceneExtensions = nil;
            sceneExtensionsKey = @"<unavailable>";
        }
    }
    Class deferringClass = PrivClass(_UISceneHostingEventDeferringExtension);
    LCSceneProbeF(@"[LCSceneProbe] host extensions bundleId=%@ sceneID=%@ hosting=%@ "
                  @"specification=%@ default=[%@] additional=[%@] scene(%@)=[%@] "
                  @"deferringClass=%@ presenter=%@ hostingController=%@",
                  self.bundleId, self.sceneID,
                  self.usesHostingControllerAPI ? @"yes" : @"no",
                  NSStringFromClass([specification class]),
                  [self lc_sceneProbeNames:defaultExtensions],
                  [self lc_sceneProbeNames:additionalExtensions],
                  sceneExtensionsKey,
                  [self lc_sceneProbeNames:sceneExtensions],
                  deferringClass ? NSStringFromClass(deferringClass) : @"<none>",
                  NSStringFromClass([self.presenter class]),
                  NSStringFromClass([self.hostingController class]));
}

- (void)lc_probeSceneState:(NSString *)where
                  settings:(id)settings
                actionType:(NSInteger)actionType
              onlyOnChange:(BOOL)onlyOnChange {
    if (![LCSharedUtils sceneProbeEnabled]) return;
    if (!settings) {
        @try {
            settings = [self.presenter.scene.settings mutableCopy];
        } @catch (NSException *exception) {
        }
    }
    NSString *presenterActive = @"<none>";
    @try {
        if ([self.presenter respondsToSelector:@selector(isActive)]) {
            presenterActive = [self.presenter isActive] ? @"yes" : @"no";
        } else if (self.presenter) {
            presenterActive = @"<unavailable>";
        }
    } @catch (NSException *exception) {
        presenterActive = @"<unavailable>";
    }
    NSString *foreground = @"<unavailable>";
    @try {
        if ([settings respondsToSelector:@selector(isForeground)]) {
            foreground = [settings isForeground] ? @"yes" : @"no";
        }
    } @catch (NSException *exception) {
    }
    id deactivationReasons = nil;
    @try {
        deactivationReasons = [settings valueForKey:@"deactivationReasons"];
    } @catch (NSException *exception) {
    }
    id occlusionReasons = nil;
    @try {
        occlusionReasons = [settings valueForKey:@"occlusionReasons"];
    } @catch (NSException *exception) {
    }
    id ignoreOcclusionReasons = nil;
    @try {
        if ([settings respondsToSelector:@selector(ignoreOcclusionReasons)]) {
            ignoreOcclusionReasons = [settings ignoreOcclusionReasons];
        }
    } @catch (NSException *exception) {
    }
    NSString *tuple = [NSString stringWithFormat:
        @"presenterActive=%@ foreground=%@ deactivationReasons=%@ "
        @"occlusionReasons=%@ ignoreOcclusionReasons=%@",
        presenterActive, foreground,
        deactivationReasons ?: @"<unavailable>",
        occlusionReasons ?: @"<unavailable>",
        ignoreOcclusionReasons ?: @"<unavailable>"];
    if (onlyOnChange && [tuple isEqualToString:self.lcLastSceneProbeState]) {
        return;
    }
    self.lcLastSceneProbeState = tuple;
    LCSceneProbeF(@"[LCSceneProbe] host state where=%@ bundleId=%@ sceneID=%@ "
                  @"hosting=%@ action=%ld %@",
                  where, self.bundleId, self.sceneID,
                  self.usesHostingControllerAPI ? @"yes" : @"no",
                  (long)actionType, tuple);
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
        [self lc_probeSceneExtensions:specification hostingConfig:config];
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
        [self lc_probeSceneExtensions:specification hostingConfig:nil];

        self.contentView = [[UIView alloc] init];
        // The official opaque ground under the remote scene.
        self.contentView.backgroundColor = UIColor.systemBackgroundColor;
        self.contentView.opaque = YES;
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
    [self lc_probeSceneState:@"presenter-setup" settings:nil
                  actionType:-1 onlyOnChange:NO];
}

/// Clips this controller's view and the scene's content
/// view to the stored window corners. The content view may
/// not exist yet when the window first syncs its state;
/// setUpAppPresenter applies this again once it does.
- (void)applySceneCornerLayers {
    // No array built for the two views, and a value already
    // standing writes nothing: this runs behind every
    // corner sync, and re-writing the radius a corner
    // animation is flying to can cut that flight.
    for (NSInteger index = 0; index < 2; index++) {
        UIView *view = index == 0 ? self.view : self.contentView;
        if (!view) continue;
        if (view.layer.cornerRadius != self.sceneLayerCornerRadius) {
            view.layer.cornerRadius = self.sceneLayerCornerRadius;
        }
        if (view.layer.cornerCurve != kCACornerCurveContinuous) {
            view.layer.cornerCurve = kCACornerCurveContinuous;
        }
        if (view.layer.maskedCorners != self.sceneMaskedCorners) {
            view.layer.maskedCorners = self.sceneMaskedCorners;
        }
        if (!view.clipsToBounds) view.clipsToBounds = YES;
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
        // The radii the guest was last pushed; before the
        // first push, the stored target stands in.
        BOOL pushed = self.hasPushedSceneCornerRadii;
        settings.cornerRadiusConfiguration = [[configurationClass alloc]
            initWithTopLeft:pushed ? self.pushedCornerRadiusTopLeft : self.sceneCornerRadiusTopLeft
                 bottomLeft:pushed ? self.pushedCornerRadiusBottomLeft : self.sceneCornerRadiusBottomLeft
                bottomRight:pushed ? self.pushedCornerRadiusBottomRight : self.sceneCornerRadiusBottomRight
                   topRight:pushed ? self.pushedCornerRadiusTopRight : self.sceneCornerRadiusTopRight];
    } @catch (NSException *exception) {
    }
}

- (void)setSceneCornerRadiiTopLeft:(CGFloat)topLeft bottomLeft:(CGFloat)bottomLeft bottomRight:(CGFloat)bottomRight topRight:(CGFloat)topRight maskedCorners:(CACornerMask)maskedCorners layerCornerRadius:(CGFloat)layerCornerRadius {
    // The standing sync asked again -- every layout and
    // settings diff behind a divider drag or a rotation
    // settle does: the layers are re-asserted (a fresh
    // content view may stand unclipped under stored
    // values that never changed) and nothing else runs,
    // where the push owed, if any, already went.
    if (self.sceneCornerRadiusTopLeft == topLeft
        && self.sceneCornerRadiusBottomLeft == bottomLeft
        && self.sceneCornerRadiusBottomRight == bottomRight
        && self.sceneCornerRadiusTopRight == topRight
        && self.sceneMaskedCorners == maskedCorners
        && self.sceneLayerCornerRadius == layerCornerRadius
        && self.hasPushedSceneCornerRadii
        && self.pushedCornerRadiusTopLeft == topLeft
        && self.pushedCornerRadiusBottomLeft == bottomLeft
        && self.pushedCornerRadiusBottomRight == bottomRight
        && self.pushedCornerRadiusTopRight == topRight) {
        [self applySceneCornerLayers];
        return;
    }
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
    if (self.lcTerminationRequested) return;
    LCNavLogF(@"[LCNav] terminate requested bundleId=%@ running=%@",
              self.bundleId, self.isAppRunning ? @"yes" : @"no");
    if(self.isAppRunning) {
        self.lcTerminationRequested = YES;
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
    [self lc_probeSceneState:@"settings-diff" settings:baseSettings
                  actionType:(NSInteger)actionType onlyOnChange:YES];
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
    // A frame transition's block already pushed the
    // guest its size once; a plain sync from a layout
    // pass of that travel would push it again beside
    // the animation. The skip-debounce ask that travel
    // stood is spent by that push, not left standing
    // for the landing to sync a second time.
    if (!block && self.lcWindowFrameTransitionInFlight) {
        _shouldSkipDebounceOnce = NO;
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
/// The guest has just been told this view's size by an
/// explicit settings push (a travel's block, a diff
/// answer): record it as told, the same record the plain
/// frame sync keeps, or the first layout pass after the
/// landing reads the size as untold and pushes it a
/// second time beside the settled window.
- (void)lc_noteGuestToldFrameSize {
    if (_shouldIgnoreSceneUpdates) return;
    _hasQueuedFrame = YES;
    _lastQueuedFrameSize = self.view.frame.size;
    _lastQueuedOrientation =
        self.view.window.windowScene.interfaceOrientation;
    _lastQueuedScaleRatio = self.scaleRatio;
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
        [self lc_noteGuestToldFrameSize];
        return;
    }
    
    /// iOS 18.0 path, most are automatically handled by setting values to _UISceneHostingViewController
    /// This is also reachable on legacy path when contentView is nil during early setup
    UIMutableApplicationSceneSettings *tempSettings = [self.presenter.scene.settings mutableCopy];
    if(!tempSettings) {
        tempSettings = [UIMutableApplicationSceneSettings new];
    }
    if (updateSettingsBlock) updateSettingsBlock(tempSettings);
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
        [self lc_noteGuestToldFrameSize];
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
    // Only here do the temp settings reach anything: above,
    // the content frame is written off the view's bounds
    // and the settings are thrown away, corner
    // configuration included -- allocating one per update
    // for the discard was pure churn on the hot path.
    [self applyCornerRadiusConfigurationToSettings:tempSettings];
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
                [self lc_probeSceneState:@"hosting-invalidate-before" settings:nil
                              actionType:-1 onlyOnChange:NO];
                [self.hostingController invalidate];
                [self.contentView removeFromSuperview];
                if (sceneVC.parentViewController == self) {
                    [sceneVC removeFromParentViewController];
                }
                self.hostingController = nil;
            }
        } else if(self.presenter){
            [self lc_probeSceneState:@"presenter-deactivate-before" settings:nil
                          actionType:-1 onlyOnChange:NO];
            [self.presenter deactivate];
            [self lc_probeSceneState:@"presenter-deactivate-after" settings:nil
                          actionType:-1 onlyOnChange:NO];
            [self.presenter invalidate];
        }
        self.presenter = nil;
        
        [self.delegate appSceneVCAppDidExit:self];
        [MultitaskManager unregisterMultitaskContainerWithContainer:self.dataUUID];
    });
}

- (void)setBackgroundNotificationEnabled:(bool)enabled {
    if (self.lcBackgroundNotificationApplied
        && self.lcBackgroundNotificationEnabled == enabled) {
        return;
    }
    self.lcBackgroundNotificationApplied = YES;
    self.lcBackgroundNotificationEnabled = enabled;
    LCNavLogF(@"[LCNav] background notification %@ bundleId=%@ hosting=%@",
              enabled ? @"on" : @"off", self.bundleId,
              self.usesHostingControllerAPI ? @"yes" : @"no");
    [self lc_probeSceneState:enabled ? @"background-notification-on-before"
                                     : @"background-notification-off-before"
                    settings:nil actionType:-1 onlyOnChange:NO];
    if(self.usesHostingControllerAPI) {
        /// Issue with new API: FBSSceneObserver takes priority over to send UIApplicationWillResignActiveNotification regressed #942,
        /// so here we make it foreground (UIApplicationDidBecomeActiveNotification) again.
        [self.presenter.scene updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            settings.foreground = YES;
            settings.deactivationReasons = 0;
        }];
        [self lc_probeSceneState:@"background-notification-after" settings:nil
                      actionType:-1 onlyOnChange:NO];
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
    [self lc_probeSceneState:@"background-notification-after" settings:nil
                  actionType:-1 onlyOnChange:NO];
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
 
