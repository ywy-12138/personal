//
//  LCUITweakHelper.m
//  LiveContainer
//
//  Created by s s on 2026/12/26.
//

#include "LCUITweakHelper.h"
#include <dlfcn.h>
@import UIKit;
#import "../../LiveContainer/LCSharedUtils.h"

/// [LCAddOn] diagnostic lines, synchronously to Documents/LCNav.log
/// (LCSharedUtils.appendNavLogLine, one O_APPEND write) so a line
/// written from an AddOn constructor is on disk even if the next
/// AddOn takes the host down. Readable from Settings > Advanced.
static void LCAddOnLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void LCAddOnLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    [LCSharedUtils appendNavLogLine:line];
}

/// An AddOn-supplied string as one log line may hold it: no
/// newlines of its own breaking the line (or forging the next).
static NSString *LCAddOnLogSafe(NSString *value) {
    if (!value) {
        return @"(nil)";
    }
    return [[value componentsSeparatedByCharactersInSet:
             NSCharacterSet.newlineCharacterSet]
            componentsJoinedByString:@" "];
}

static NSMutableDictionary<NSString *, LCUISettingsPageBuilder> *settingsPages;
static NSMutableArray<LCUIAddOnPage *> *addOnPages;

static NSMutableDictionary<NSString*, NSObject<LCURLHandler>*>* handlers;
static NSMutableArray<LCUITweakTabBarItem*>* tabBarItems;
static LCUIHostSurface hostSurface;

@implementation LCUIAddOnPage

- (UIViewController *)pageViewController {
    return self.builder ? self.builder() : nil;
}

@end

@implementation LCUITweakHelper

/// Which AddOn a builder belongs to, read from the image the
/// builder (or its caller) lives in: an external AddOn is
/// named by its file in UIAddOns, as LCAddOn names it, so the
/// host can tell whose page or settings page this is when the
/// AddOn is switched off. Nil where no image answers.
+ (nullable NSString *)ownerIdentifierForBuilder:(LCUISettingsPageBuilder)builder
                                          caller:(const void *)caller {
    // Global blocks live in the AddOn image. For captured blocks, use the caller.
    Dl_info info;
    if (!builder || (!dladdr((__bridge const void *)builder, &info) && !dladdr(caller, &info))) {
        return nil;
    }
    return [self ownerIdentifierForImagePath:@(info.dli_fname)];
}

/// An image's owner identifier, by where the image lives: in
/// a framework in UIAddOns, loose in UIAddOns, or anywhere
/// else, which is the host's own.
+ (NSString *)ownerIdentifierForImagePath:(NSString *)path {
    NSString *parent = path.stringByDeletingLastPathComponent.lastPathComponent;
    if ([parent.pathExtension isEqualToString:@"framework"]) {
        return [@"external." stringByAppendingString:parent];
    } else if ([parent isEqualToString:@"UIAddOns"]) {
        return [@"external." stringByAppendingString:path.lastPathComponent];
    } else {
        return [@"builtin." stringByAppendingString:path.lastPathComponent.stringByDeletingPathExtension];
    }
}

/// The owner identifier for a plain caller's image, where
/// `ownerIdentifierForBuilder:caller:` wants a builder: the
/// same naming, read from the return address alone.
+ (nullable NSString *)ownerIdentifierForCaller:(const void *)caller {
    Dl_info info;
    if (!caller || !dladdr(caller, &info)) {
        return nil;
    }
    return [self ownerIdentifierForImagePath:@(info.dli_fname)];
}

+ (BOOL)isCurrentAddOnEnabled {
    // The master switch, under the key NCSourceStore and the
    // Settings switches read, defaulting on as they do.
    NSNumber *master = [NSUserDefaults.standardUserDefaults objectForKey:@"LCAddOnsEnabled"];
    if (master && !master.boolValue) {
        return NO;
    }
    NSString *owner = [self ownerIdentifierForCaller:__builtin_return_address(0)];
    if (![owner hasPrefix:@"external."]) {
        // A built-in image has no file to switch, and a caller
        // no image answers for is never silenced (see the header).
        return YES;
    }
    // The AddOn's own switch is its file's name in UIAddOns, as
    // LCAddOn keeps it: present plain is on, `.disabled` or
    // gone (deleted under the loaded code) is off.
    NSString *name = [owner substringFromIndex:@"external.".length];
    NSString *folder = [NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"Tweaks/UIAddOns"];
    NSFileManager *files = NSFileManager.defaultManager;
    return [files fileExistsAtPath:[folder stringByAppendingPathComponent:name]]
        && ![files fileExistsAtPath:[folder stringByAppendingPathComponent:
                                     [name stringByAppendingString:@".disabled"]]];
}

+ (LCUIHostSurface)hostSurface {
    return hostSurface;
}

+ (void)setHostSurface:(LCUIHostSurface)surface {
    if (surface == hostSurface) {
        return;
    }
    hostSurface = surface;
    [NSNotificationCenter.defaultCenter
        postNotificationName:LCUIHostSurfaceDidChangeNotification
                      object:@(surface)];
}

+ (void)registerSettingsPage:(LCUISettingsPageBuilder)builder {
    NSString *identifier = [self ownerIdentifierForBuilder:builder
                                                    caller:__builtin_return_address(0)];
    if (!identifier) {
        return;
    }
    settingsPages[identifier] = [builder copy];
}

+ (void)registerAddOnPageWithID:(NSString *)pageID
                          title:(NSString *)title
                       iconData:(NSData *)iconData
                        builder:(LCUISettingsPageBuilder)builder {
    LCAddOnLog(@"[LCAddOn] registerAddOnPage received id=%@ title=%@ iconBytes=%lu builder=%@",
               LCAddOnLogSafe(pageID), LCAddOnLogSafe(title),
               (unsigned long)iconData.length, builder ? @"yes" : @"nil");
    if (!pageID.length || !title.length || !builder) {
        LCAddOnLog(@"[LCAddOn] registerAddOnPage rejected id=%@: empty id/title or nil builder",
                   LCAddOnLogSafe(pageID));
        return;
    }
    NSString *owner = [self ownerIdentifierForBuilder:builder
                                               caller:__builtin_return_address(0)];
    if (!owner) {
        LCAddOnLog(@"[LCAddOn] registerAddOnPage rejected id=%@: no owner image answers for the builder/caller",
                   LCAddOnLogSafe(pageID));
        return;
    }
    for (LCUIAddOnPage *existing in addOnPages) {
        if ([existing.pageID isEqualToString:pageID]) {
            // The first registration stands, whoever asks again:
            // the id names an icon and its saved place, and a
            // second page under it could only take both over.
            LCAddOnLog(@"[LCAddOn] registerAddOnPage rejected id=%@ owner=%@: already registered by %@ (title=%@)",
                       LCAddOnLogSafe(pageID), owner,
                       existing.ownerIdentifier, LCAddOnLogSafe(title));
            return;
        }
    }
    LCUIAddOnPage *page = [LCUIAddOnPage new];
    page.pageID = pageID;
    page.title = title;
    page.iconData = iconData;
    page.builder = builder;
    page.ownerIdentifier = owner;
    // An explicit whole page supersedes the same AddOn's
    // tab-mapped page, whichever registered first (the tab
    // door refuses to map where an explicit page stands):
    // one desktop entry is what either registration asked
    // for, and the explicit page carries the icon and title
    // the AddOn chose for this desktop.
    for (LCUIAddOnPage *mapped in [addOnPages copy]) {
        if (mapped.tabTag && [mapped.ownerIdentifier isEqualToString:owner]) {
            [addOnPages removeObject:mapped];
            LCAddOnLog(@"[LCAddOn] tab page id=%@ owner=%@ superseded by explicit page id=%@",
                       LCAddOnLogSafe(mapped.pageID), owner,
                       LCAddOnLogSafe(pageID));
        }
    }
    [addOnPages addObject:page];
    LCAddOnLog(@"[LCAddOn] registerAddOnPage accepted id=%@ title=%@ iconBytes=%lu owner=%@",
               LCAddOnLogSafe(pageID), LCAddOnLogSafe(title),
               (unsigned long)iconData.length, owner);
}

+ (NSInteger)addOnPageAPIVersion {
    return 1;
}

/// Why each registered page does or does not stand on the Home
/// Screen, in the terms LCAddOnPages.enabledPageIDs() filters
/// by -- the master switch, the icon hidden in Settings, the
/// owning AddOn's file present and enabled -- read from the
/// same places it reads them. enabledPageIDs() reaches the
/// registry through +addOnPages below, so the reasons are
/// logged here, once per change of answer: the desktop asks
/// often, and a line per ask would bury the rest of the log.
+ (void)logPageVisibility:(NSArray<LCUIAddOnPage *> *)pages {
    if (!pages.count) {
        return;
    }
    NSNumber *master = [NSUserDefaults.standardUserDefaults objectForKey:@"LCAddOnsEnabled"];
    BOOL masterOn = !master || master.boolValue;
    NSSet<NSString *> *hidden = [NSSet setWithArray:
        [NSUserDefaults.standardUserDefaults stringArrayForKey:@"NCAddOnPageHiddenIDs"] ?: @[]];
    NSString *folder = [NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"Tweaks/UIAddOns"];
    NSFileManager *files = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *parts = [NSMutableArray new];
    for (LCUIAddOnPage *page in pages) {
        NSString *verdict;
        if (!masterOn) {
            verdict = @"excluded (master switch off)";
        } else if ([hidden containsObject:page.pageID]) {
            verdict = @"excluded (icon hidden in Settings)";
        } else if ([page.ownerIdentifier hasPrefix:@"builtin."]) {
            verdict = @"included (built-in owner)";
        } else {
            NSString *name = [page.ownerIdentifier hasPrefix:@"external."]
                ? [page.ownerIdentifier substringFromIndex:@"external.".length]
                : (page.ownerIdentifier ?: @"");
            BOOL present = folder.length && name.length && [files fileExistsAtPath:
                            [folder stringByAppendingPathComponent:name]];
            BOOL disabled = folder.length && name.length && [files fileExistsAtPath:
                             [folder stringByAppendingPathComponent:
                              [name stringByAppendingString:@".disabled"]]];
            verdict = (present && !disabled)
                ? @"included (owner enabled)"
                : [NSString stringWithFormat:
                   @"excluded (owner file %@)", disabled ? @"disabled" : @"missing"];
        }
        [parts addObject:[NSString stringWithFormat:@"%@ owner=%@ %@",
                          LCAddOnLogSafe(page.pageID),
                          page.ownerIdentifier, verdict]];
    }
    NSString *line = [NSString stringWithFormat:
                      @"[LCAddOn] enabledPageIDs filter: %@",
                      [parts componentsJoinedByString:@"; "]];
    static NSString *lastVisibilityLine;
    @synchronized (self) {
        if ([line isEqualToString:lastVisibilityLine]) {
            return;
        }
        lastVisibilityLine = [line copy];
    }
    LCAddOnLog(@"%@", line);
}

+ (NSArray<LCUIAddOnPage *> *)addOnPages {
    NSArray<LCUIAddOnPage *> *pages = [addOnPages copy];
    [self logPageVisibility:pages];
    return pages;
}

+ (LCUIAddOnPage *)addOnPageForID:(NSString *)pageID {
    for (LCUIAddOnPage *page in addOnPages) {
        if ([page.pageID isEqualToString:pageID]) {
            return page;
        }
    }
    return nil;
}

+ (LCUISettingsPageBuilder)settingsPageForAddOn:(NSString *)identifier {
    return settingsPages[identifier];
}

+ (void)registerURLHandlerForHost:(NSString*)host handler:(NSObject<LCURLHandler>*)handler {
    handlers[host.lowercaseString] = handler;
}

+ (void)handleURL:(NSURL*)url {
    NSString* host = url.host.lowercaseString;
    if (host) {
        [handlers[host] handleURL:url];
    }
}

+ (void)registerTabBarItem:(UIViewController* (^)(void))vcBuilder tag:(NSString*)tag tabBarText:(NSString*)tabBarText tabBarSystemImage:(NSString*)tabBarSystemImage {
    // "sources" stands with the built-ins here: official's
    // built-in source manager registers that tag itself, so
    // an external AddOn asking for it is refused there by
    // the duplicate rule, and here by name, Sources being
    // part of the host rather than an AddOn.
    if (!tag.length || !vcBuilder || [@[@"apps", @"tweaks", @"settings", @"sources"] containsObject:tag]) {
        return;
    }
    for (LCUITweakTabBarItem *existing in tabBarItems) {
        if ([existing.tag isEqualToString:tag]) {
            return;
        }
    }
    NSString *owner = [self ownerIdentifierForBuilder:vcBuilder
                                               caller:__builtin_return_address(0)];
    LCUITweakTabBarItem* item = [LCUITweakTabBarItem new];
    item.vcBuilder = vcBuilder;
    item.tag = tag;
    item.tabBarText = tabBarText;
    item.tabBarSystemImage = tabBarSystemImage;
    item.ownerIdentifier = owner;
    [tabBarItems addObject:item];
    // No tab bar on this desktop: the tab stands as a whole
    // page instead (see the header), under a namespaced id
    // no explicit registration is likely to have chosen, so
    // the icon, zoom, card, keeping and Settings icon switch
    // are the whole-page ones whole. Two answers refuse the
    // mapping and leave the tab registered alone: the AddOn
    // already stands an explicit page (one desktop entry is
    // what either registration asked for), or some page
    // already holds the namespaced id. No owner answering
    // for the builder refuses it too -- a page the host
    // cannot attribute could never leave with its switch.
    NSString *pageID = [@"tab." stringByAppendingString:tag];
    if (!owner) {
        LCAddOnLog(@"[LCAddOn] tab tag=%@ registered, no desktop page: no owner image answers for the builder/caller",
                   LCAddOnLogSafe(tag));
        return;
    }
    for (LCUIAddOnPage *existing in addOnPages) {
        if ([existing.pageID isEqualToString:pageID]) {
            LCAddOnLog(@"[LCAddOn] tab tag=%@ owner=%@ registered, no desktop page: id=%@ already held by %@",
                       LCAddOnLogSafe(tag), owner,
                       LCAddOnLogSafe(pageID), existing.ownerIdentifier);
            return;
        }
        if (!existing.tabTag && [existing.ownerIdentifier isEqualToString:owner]) {
            LCAddOnLog(@"[LCAddOn] tab tag=%@ owner=%@ registered, no desktop page: explicit page id=%@ stands for this AddOn",
                       LCAddOnLogSafe(tag), owner,
                       LCAddOnLogSafe(existing.pageID));
            return;
        }
    }
    LCUIAddOnPage *page = [LCUIAddOnPage new];
    page.pageID = pageID;
    page.title = tabBarText.length ? tabBarText : tag;
    page.builder = vcBuilder;
    page.ownerIdentifier = owner;
    page.systemImageName = tabBarSystemImage;
    page.tabTag = tag;
    [addOnPages addObject:page];
    LCAddOnLog(@"[LCAddOn] tab tag=%@ mapped to desktop page id=%@ title=%@ systemImage=%@ owner=%@",
               LCAddOnLogSafe(tag), LCAddOnLogSafe(pageID),
               LCAddOnLogSafe(page.title),
               LCAddOnLogSafe(tabBarSystemImage), owner);
}

+ (NSArray<LCUITweakTabBarItem*>*)tabBarItems {
    return tabBarItems;
}

+ (void)load {
    settingsPages = [NSMutableDictionary new];
    addOnPages = [NSMutableArray new];
    handlers = [NSMutableDictionary new];
    tabBarItems = [NSMutableArray new];
}

@end

@implementation LCUITweakTabBarItem


@end
