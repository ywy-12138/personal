//
//  LCUITweakHelper.h
//  LiveContainer
//
//  Created by s s on 2026/12/26.
//

@import Foundation;
@import UIKit;

NS_ASSUME_NONNULL_BEGIN

NS_SWIFT_UI_ACTOR
@protocol LCURLHandler <NSObject>
- (void)handleURL:(NSURL*)url;
@end

// Implemented by LCUITweakHelper. AddOns can look up the class at runtime without linking the host.
NS_SWIFT_UI_ACTOR
@protocol LCUITabSelection <NSObject>
@property(class, nonatomic, readonly) NSString *selectedTab;
// Returns NO for unregistered or unavailable tabs.
+ (BOOL)selectTab:(NSString *)tag;
// Set a registered tab's badge for this session, even while hidden. Pass nil to clear it.
// Returns NO if the tag is unknown.
+ (BOOL)setBadge:(nullable NSString *)text forTab:(NSString *)tag;
@end

// Posted on the main thread with the newly selected tag as the object.
static NSNotificationName const LCUITabSelectionDidChangeNotification = @"LCUITabSelectionDidChangeNotification";
static NSNotificationName const LCUIAppListDidChangeNotification = @"LCUIAppListDidChangeNotification";

@interface LCUITweakTabBarItem : NSObject
@property UIViewController* (^vcBuilder)(void);
@property (nonatomic, copy) NSString* tag;
@property NSString* tabBarText;
@property NSString* tabBarSystemImage;
/// Which AddOn registered the tab, in the host's own terms,
/// read from the registering image as a whole page's owner
/// is. The host's to say; an AddOn never sets it. It is what
/// lets the tab stand on the desktop as a whole page (see
/// LCUIAddOnPage.tabTag) and leave with its AddOn's switch.
@property (nonatomic, copy) NSString* ownerIdentifier;

@end

typedef UIViewController * _Nonnull (^LCUISettingsPageBuilder)(void);

/// One whole page an AddOn stands on the Home Screen, as a
/// built-in screen (Settings, Sources) stands: its own desktop
/// icon, opened full-screen from it. The host owns the icon,
/// the opening, the switcher card and the keeping; the AddOn
/// owns the page itself. A dylib has no plist the host can
/// read, so everything the icon needs is said here.
@interface LCUIAddOnPage : NSObject
/// The page's stable id, chosen by the AddOn and kept across
/// its versions: the icon's place on the Home Screen is saved
/// under it, so changing it moves the icon to a new place.
/// Reverse-DNS under the AddOn's own name ("com.example.page")
/// keeps two AddOns from ever choosing the same one.
@property (nonatomic, copy) NSString *pageID;
/// The name under the icon, and on its switcher card.
@property (nonatomic, copy) NSString *title;
/// The icon's artwork as PNG data, square, at least 180x180.
/// Nil stands a generic puzzle-piece tile instead.
@property (nonatomic, copy, nullable) NSData *iconData;
/// Builds the page. Called once, the first time the page
/// opens; the controller it returns is kept between opens, as
/// Settings and Sources are kept, and dropped when the card
/// is swiped away or the AddOn is switched off, so the next
/// open builds it fresh. It may be a navigation controller.
@property (nonatomic, copy) LCUISettingsPageBuilder builder;
/// Which AddOn registered the page, in the host's own terms
/// ("external.<file name>"), read from the registering image
/// the way the settings page's owner is. The host's to say;
/// an AddOn never sets it.
@property (nonatomic, copy) NSString *ownerIdentifier;
/// The SF Symbol name the icon stands where the page
/// registered no artwork of its own: a page mapped from an
/// official tab registration (below) carries the tab's
/// `tabBarSystemImage` here. Nil where there is none, and
/// the generic puzzle-piece tile stands instead. The host's
/// to say; an AddOn never sets it.
@property (nonatomic, copy, nullable) NSString *systemImageName;
/// The official tab tag this page was mapped from, where the
/// AddOn registered a tab (`registerTabBarItem:...`) and no
/// whole page: this desktop has no tab bar, so the tab
/// stands as a whole page under the id `tab.<tag>`, its icon
/// the tab's system image, its title the tab's text, its
/// badge the tab's badge. Nil for a page registered whole.
/// The host's to say; an AddOn never sets it.
@property (nonatomic, copy, nullable) NSString *tabTag;

/// Builds the page, or nil where the builder handed back
/// nothing: the host stands its plain named screen then,
/// rather than letting one AddOn's empty answer take the
/// desktop down with it. The host's to call.
- (nullable UIViewController *)pageViewController;
@end

/// Which screen stands over the Home Screen now, for an
/// AddOn whose own overlay must not float over a page it
/// does not own: the host's own presented screens, and a
/// maximized guest's cover -- the desktop is not in sight
/// under either, and an overlay or timer standing over the
/// guest was the desktop never standing down.
typedef NS_ENUM(NSInteger, LCUIHostSurface) {
    /// The host has not said yet (before its desktop stands).
    LCUIHostSurfaceUnknown = 0,
    /// The Home Screen itself, nothing presented over it.
    LCUIHostSurfaceHome,
    LCUIHostSurfaceSettings,
    LCUIHostSurfaceSources,
    /// An AddOn's whole page (any AddOn's, this one included).
    LCUIHostSurfaceAddOnPage,
    /// One app's settings page.
    LCUIHostSurfaceAppSettings,
    /// A maximized guest app's cover over the desktop.
    LCUIHostSurfaceGuestCover,
};

/// Posted on the main thread when the surface above changes;
/// the object is the new surface as an NSNumber. Query
/// `+hostSurface` for the standing answer.
static NSNotificationName const LCUIHostSurfaceDidChangeNotification = @"LCUIHostSurfaceDidChangeNotification";

/// Posted on the main thread when an AddOn's enabled state may
/// have changed: its own switch, the master switch, a deletion,
/// or its page's Home Screen icon shown or hidden in Settings.
/// The object is nil; each AddOn re-asks `+isCurrentAddOnEnabled`
/// (and a page's icon follows the host's own reconcile). Posted
/// also where nothing in fact changed, as on the host coming to
/// the front after files were moved under it, so the answer is
/// always re-read rather than remembered from the last post.
static NSNotificationName const LCUIAddOnEnabledStateDidChangeNotification = @"LCUIAddOnEnabledStateDidChangeNotification";

/// The AddOn constructor contract. AddOns are dlopen'ed by the
/// host at cold start (LCBootstrap, through TweakLoader) BEFORE
/// UIApplicationMain runs: there is no UIApplication, no window
/// and no scene yet, and UIKit is not ready to be touched. From
/// a constructor (or +load), an AddOn may only register itself
/// through the doors below and read its own files. In
/// particular, a constructor must not:
///   - draw or render anything (UIGraphics, CALayer rendering,
///     UIImage drawing) -- there is no screen to draw for yet;
///   - read UIScreen (bounds, scale, nativeBounds) or create
///     views, view controllers or windows;
///   - present, or wait on the main run loop.
/// The page icon is the usual trap: hand the host PNG bytes
/// read from the AddOn's own bundle or files
/// (`[NSData dataWithContentsOfFile:]` on a PNG shipped in the
/// framework), never an image rendered in the constructor.
/// Everything UIKit belongs in the builder blocks, which the
/// host calls later, on the main thread, when the user opens
/// the page -- or behind UIApplicationDidFinishLaunching.
/// A constructor that crashes or hangs the host is remembered:
/// the host writes a marker before each AddOn's dlopen and
/// clears it when the dlopen returns, so an AddOn whose marker
/// survives to the next launch is skipped that launch and the
/// user is told. Keep constructors short and crash-free.
@interface LCUITweakHelper : NSObject

// Call once from the AddOn constructor (see the contract above).
// The host builds the page when the user opens it.
+ (void)registerSettingsPage:(LCUISettingsPageBuilder)builder;

/// Whether the calling AddOn is switched on now: the master
/// switch on, and its own file in UIAddOns present and not
/// `.disabled`. Read from the calling image the way a
/// registration's owner is, so call it directly from the
/// AddOn's own code. An AddOn switched off stays loaded until
/// the host restarts; this, with the notification above, is
/// how it stands its overlay, timers and playback down in the
/// same breath instead. A caller no image answers for is told
/// YES: the host never silences what it cannot name.
+ (BOOL)isCurrentAddOnEnabled;

/// The host screen standing over the Home Screen now (see
/// LCUIHostSurface).
+ (LCUIHostSurface)hostSurface;

/// The host's to say, as its presented screen changes; an
/// AddOn never sets it.
+ (void)setHostSurface:(LCUIHostSurface)surface;

+ (nullable LCUISettingsPageBuilder)settingsPageForAddOn:(NSString *)identifier NS_SWIFT_NAME(settingsPage(forAddOn:));

/// Registers a whole Home Screen page (see LCUIAddOnPage).
/// Call once from the AddOn constructor, as the settings page
/// is registered, under the constructor contract above: the
/// icon is PNG data read from the AddOn's own bundle, not
/// drawn there, and the builder is not called until the page
/// first opens. The first registration of an id stands: a
/// second one, from any AddOn, is refused, so one page can
/// never take another's icon or its saved place. The icon
/// shows while the AddOn and the master switch are on, and
/// leaves with them; the page itself is built on first open.
+ (void)registerAddOnPageWithID:(NSString *)pageID
                          title:(NSString *)title
                       iconData:(nullable NSData *)iconData
                        builder:(LCUISettingsPageBuilder)builder;

/// The whole-page interface's version, for an AddOn deciding
/// what it may ask of the host it finds itself in: 1 is the
/// registration above. An older host has neither this nor the
/// registration, so ask `respondsToSelector:` first, as for
/// every door here; the number only tells apart hosts that
/// answer the same selector differently.
+ (NSInteger)addOnPageAPIVersion;

/// Every registered page, in registration order.
+ (NSArray<LCUIAddOnPage *> *)addOnPages;
+ (nullable LCUIAddOnPage *)addOnPageForID:(NSString *)pageID NS_SWIFT_NAME(addOnPage(forID:));

+ (void)registerURLHandlerForHost:(NSString*)host handler:(NSObject<LCURLHandler>*)handler;
+ (void)handleURL:(NSURL*)url;

/// The official tab registration, signature and meaning
/// unchanged. This desktop has no tab bar for the tab to
/// stand in, so the host maps it to a whole page instead
/// (see LCUIAddOnPage.tabTag): a desktop icon under the id
/// `tab.<tag>`, opened, carded and kept as any whole page,
/// its icon switch in the AddOn's detail page in Settings.
/// An AddOn that also registers a whole page of its own
/// stands that page alone, whichever registration comes
/// first: the explicit page is the AddOn speaking this
/// desktop's own language, and one entry on the desktop is
/// what either registration asked for.
+ (void)registerTabBarItem:(UIViewController* (^)(void))vcBuilder tag:(NSString*)tag tabBarText:(NSString*)tabBarText tabBarSystemImage:(NSString*)tabBarSystemImage;
+ (NSArray<LCUITweakTabBarItem*>*)tabBarItems;
@end

NS_ASSUME_NONNULL_END
