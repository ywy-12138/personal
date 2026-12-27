@import UniformTypeIdentifiers;
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "../LiveContainer/utils.h"
#import "../LiveContainer/FoundationPrivate.h"
#import <objc/message.h>

BOOL fixFilePicker;
static void LCInstallDOCConfigurationHook(void);
__attribute__((constructor))
static void NSFMGuestHooksInit() {
    if(!NSUserDefaults.lcGuestAppId) return;
    fixFilePicker = [NSUserDefaults.guestAppInfo[@"doSymlinkInbox"] boolValue];
    
    swizzle(UIDocumentPickerViewController.class, @selector(initForOpeningContentTypes:asCopy:), @selector(hook_initForOpeningContentTypes:asCopy:));
    swizzle(UIDocumentPickerViewController.class, @selector(initWithDocumentTypes:inMode:), @selector(hook_initWithDocumentTypes:inMode:));
    swizzle(UIDocumentBrowserViewController.class, @selector(initForOpeningContentTypes:), @selector(hook_initForOpeningContentTypes));
    swizzleClassMethod(UTType.class, @selector(typeWithIdentifier:), @selector(hook_typeWithIdentifier:));
    if (fixFilePicker) {
        swizzle(NSURL.class, @selector(startAccessingSecurityScopedResource), @selector(hook_startAccessingSecurityScopedResource));
        swizzle(UIDocumentPickerViewController.class, @selector(setAllowsMultipleSelection:), @selector(hook_setAllowsMultipleSelection:));
    }
    if ([NSUserDefaults.guestAppInfo[@"fixFilePickerNew"] boolValue]) {
        LCInstallDOCConfigurationHook();
    }

}

@implementation UIDocumentPickerViewController(LiveContainerHook)

- (instancetype)hook_initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes asCopy:(BOOL)asCopy {
    
    // prevent crash when selecting only folder
    BOOL shouldMultiselect = NO;
    if (fixFilePicker && [contentTypes count] == 1 && contentTypes[0] == UTTypeFolder) {
        shouldMultiselect = YES;
    }
    
    // if app is going to choose any unrecognized file type, then we replace it with @[UTTypeItem, UTTypeFolder];
    NSArray<UTType *> * contentTypesNew = @[UTTypeItem, UTTypeFolder];
    

    
    if(fixFilePicker) {
        UIDocumentPickerViewController* ans = [self hook_initForOpeningContentTypes:contentTypesNew asCopy:YES];
        if(shouldMultiselect) {
            [ans hook_setAllowsMultipleSelection:YES];
        }
        return ans;
    } else {
        return [self hook_initForOpeningContentTypes:contentTypesNew asCopy:asCopy];
    }
}

- (instancetype)hook_initWithDocumentTypes:(NSArray<UTType *> *)contentTypes inMode:(NSUInteger)mode {
    return [self initForOpeningContentTypes:contentTypes asCopy:(mode == 1 ? NO : YES)];
}

- (void)hook_setAllowsMultipleSelection:(BOOL)allowsMultipleSelection {
    if([self allowsMultipleSelection]) {
        return;
    }
    [self hook_setAllowsMultipleSelection:YES];
}

@end


@implementation UIDocumentBrowserViewController(LiveContainerHook)

- (instancetype)hook_initForOpeningContentTypes:(NSArray<UTType *> *)contentTypes {
    NSArray<UTType *> * contentTypesNew = @[UTTypeItem, UTTypeFolder];
    return [self hook_initForOpeningContentTypes:contentTypesNew];
}

@end


@implementation NSURL(LiveContainerHook)

- (BOOL)hook_startAccessingSecurityScopedResource {
    [self hook_startAccessingSecurityScopedResource];
    return YES;
}

@end

@implementation UTType(LiveContainerHook)

+(instancetype)hook_typeWithIdentifier:(NSString*)identifier {
    UTType* ans = [UTType hook_typeWithIdentifier:identifier];
    // imported / exported TypeWithIdentifier calls ___UTGetDeclarationStatusFromInfoPlist which directly creates types without tags from Info.plist
    if(ans) {
        return ans;
    } else if((ans = [UTType exportedTypeWithIdentifier:identifier])) {
        return ans;
    } else {
        return [UTType importedTypeWithIdentifier:identifier];
    }
}

@end


// DOCConfiguration is private: no direct class reference (a category or
// .class on it links a class symbol that may not exist on a future iOS).
// The hook is installed on the dynamically looked-up class only when the
// class and -setHostIdentifier: exist with the expected shape; when they
// do not, the file picker keeps the system's host identifier and nothing
// crashes. After the exchange, hook_setHostIdentifier: holds the original
// implementation, as with the category form.
static void LC_DOCConfiguration_hook_setHostIdentifier(id self, SEL _cmd, NSString *ignored) {
    void (*original)(id, SEL, NSString *) = (void (*)(id, SEL, NSString *))objc_msgSend;
    CFErrorRef error = NULL;
    void *taskSelf = SecTaskCreateFromSelf ? SecTaskCreateFromSelf(NULL) : NULL;
    CFTypeRef value = (taskSelf && SecTaskCopyValueForEntitlement) ? SecTaskCopyValueForEntitlement(taskSelf, CFSTR("application-identifier"), &error) : NULL;
    if(taskSelf) CFRelease(taskSelf);
    if (value) {
        NSString *entStr = (__bridge NSString *)value;
        CFRelease(value);
        NSRange dotRange = [entStr rangeOfString:@"."];
        if (dotRange.location != NSNotFound) {
            NSString *result = [entStr substringFromIndex:dotRange.location + 1];
            original(self, @selector(hook_setHostIdentifier:), result);
        } else {
            original(self, @selector(hook_setHostIdentifier:), entStr);
        }
    } else {
        if (error) {
            NSLog(@"Error fetching entitlement: %@", error);
            CFRelease(error);
        }
        original(self, @selector(hook_setHostIdentifier:), ignored);
    }
}

static void LCInstallDOCConfigurationHook(void) {
    Class configurationClass = PrivClass(DOCConfiguration);
    if(!configurationClass) return;
    if([configurationClass instancesRespondToSelector:@selector(hook_setHostIdentifier:)]) return;
    Method original = class_getInstanceMethod(configurationClass, @selector(setHostIdentifier:));
    if(!original || method_getNumberOfArguments(original) != 3) return;
    char *returnType = method_copyReturnType(original);
    BOOL returnsVoid = returnType && returnType[0] == 'v';
    free(returnType);
    if(!returnsVoid) return;
    if(!class_addMethod(configurationClass, @selector(hook_setHostIdentifier:),
                        (IMP)LC_DOCConfiguration_hook_setHostIdentifier,
                        method_getTypeEncoding(original))) return;
    swizzle(configurationClass, @selector(setHostIdentifier:), @selector(hook_setHostIdentifier:));
}
