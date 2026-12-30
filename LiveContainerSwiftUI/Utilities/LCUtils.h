#import <Foundation/Foundation.h>
#import "LCMachOUtils.h"
#import "utils.h"
@class LCGuestSpawnGate; // MultitaskSupport/AppSceneViewController.h
@import UIKit;

/// How this copy was installed, shown as the installation method in the
/// JIT-less diagnosis and read by the certificate import row: SideStore and
/// AltStore keep a signing certificate this app can take, while a copy
/// signed with a developer certificate (ADP) was put here by neither.
typedef NS_ENUM(NSInteger, NCInstalledStore){
    NCInstalledStoreNone = -1,
    NCInstalledStoreSideStore = 0,
    NCInstalledStoreAltStore = 1,
    NCInstalledStoreDeveloperCertificate = 2
};

int dyld_get_program_sdk_version(void);
uint32_t dyld_get_sdk_version(const struct mach_header* mh);

@interface UIDevice(private)
@property(readonly) NSString* buildVersion;
@end

/// Own window registry: a window view knows its controller without
/// UIKit's private _viewDelegate. Registered once when the window
/// view is created; weak, so a closed window drops out by itself.
@interface UIView (LCWindowRegistry)
- (void)lc_registerWindowController:(UIViewController *)controller;
- (UIViewController *)lc_windowController;
@end

@interface LCUtils : NSObject

+ (void)validateJITLessSetupWithCompletionHandler:(void (^)(BOOL success, NSError *error))completionHandler;
+ (NSData *)certificateData;
+ (void)launchMultitaskGuestApp:(NSString *)displayName completionHandler:(void (^)(NSNumber *pid, NSError *error))completionHandler API_AVAILABLE(ios(16.0));
/// Same, with the frame of the icon the user tapped (window coordinates). A
/// full-screen multitask window zooms open out of it and shrinks back into it.
+ (void)launchMultitaskGuestApp:(NSString *)displayName sourceRect:(CGRect)sourceRect completionHandler:(void (^)(NSNumber *pid, NSError *error))completionHandler API_AVAILABLE(ios(16.0));
/// Same, with the guest's spawn held on `spawnGate`: the
/// window and its zoom entrance stand at once on the tap,
/// signing runs beside the animation, and the guest
/// process starts when the gate releases. The completion
/// answers once, with the pid or with the error the spawn
/// ended on (signing's, the spawn's, or the gate's
/// cancelled where the window closed first).
+ (void)launchMultitaskGuestApp:(NSString *)displayName sourceRect:(CGRect)sourceRect spawnGate:(LCGuestSpawnGate * _Nullable)spawnGate completionHandler:(void (^)(NSNumber *pid, NSError *error))completionHandler API_AVAILABLE(ios(16.0));


+ (NSProgress *)signAppBundleWithURL:(NSURL *)path completionHandler:(void (^)(BOOL success, NSError *error))completionHandler;
+ (NSProgress *)signFilesWithURLs:(NSArray<NSURL*>*)urls completionHandler:(void (^)(BOOL success, NSError *error))completionHandler;
+ (NSString*)getCertTeamIdWithKeyData:(NSData*)keyData password:(NSString*)password;
+ (void)validateCertificateWithCompletionHandler:(void(^)(int status, NSDate *expirationDate, NSString *organizationalUnitName, NSError *error))completionHandler;

+ (BOOL)isTXMScriptRequired;
+ (NSString *)base64EncodedUniversalJITScript;

+ (NSString *)appUrlScheme;
+ (NSString *)getVersionInfo;
+ (NSString *)liveProcessBundleIdentifier;
+ (NSData*)bookmarkForURL:(NSURL*) url;

+ (NCInstalledStore)installedStore;
+ (NSURL *)archiveIPAWithBundleName:(NSString *)newBundleName includingExtraInfoDict:(NSDictionary *)extraInfoDict error:(NSError **)error;

@end

typedef NS_ENUM(NSInteger, GeneratedIconStyle){
    Original = -1,
    Light = 0,
    Dark = 1
};

@interface UIImage(LiveContainer)
+ (instancetype)generateIconForBundleURL:(NSURL*)url style:(GeneratedIconStyle)style hasBorder:(BOOL)hasBorder;
/// One of the graphic icons the Settings app draws beside its rows, such as
/// com.apple.graphic-icon.gear for General, drawn by IconServices `size`
/// points square, or nil where the system has no such icon.
+ (instancetype)graphicIconOfType:(NSString *)type size:(CGFloat)size dark:(BOOL)dark;
@end
BOOL saveCGImage(CGImageRef image, NSURL *url);
CGImageRef loadCGImageFromURL(NSURL *url);
NSNumber *LCGetDefaultClassicMode(NSURL *appURL);
