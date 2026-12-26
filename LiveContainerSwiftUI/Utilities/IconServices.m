//
//  IconServices.m
//  LiveContainer
//
//  Created by s s on 2026/1/15.
//

@import UIKit;
@import ObjectiveC;
@import UniformTypeIdentifiers;
#include <dlfcn.h>
#import "LCUtils.h"

#define PrivClass(name) ((Class)objc_lookUpClass(#name))

@interface IFColor : NSObject
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (instancetype)initWithCGColor:(CGColorRef)color;
@end

@interface IFBundle : NSObject
- (instancetype)initWithURL:(NSURL*)url;
- (NSDictionary*)iconDictionary;
@end

@interface IFImage : NSObject
- (CGImageRef)CGImage;
@end

@interface ISImageDescriptor : NSObject
@property (nonatomic, assign, readwrite) NSInteger appearance;
@property (nonatomic, assign, readwrite) NSInteger appearanceVariant NS_AVAILABLE_IOS(18_0);
@property (nonatomic, assign, readwrite) NSUInteger specialIconOptions NS_AVAILABLE_IOS(18_0);
@property (nonatomic, assign, readwrite) BOOL drawBorder;
@property (nonatomic, assign, readwrite) BOOL shouldApplyMask;
@property (atomic, assign, readwrite) BOOL ignoreCache;
@property (nonatomic, assign) CGFloat scale;
@property (nonatomic, strong, readwrite) IFColor *tintColor;
@property (nonatomic, assign, readwrite) NSUInteger variantOptions;
+ (instancetype)imageDescriptorNamed:(NSString *)name;
@end

@interface ISIcon : NSObject
- (CGImageRef)CGImageForImageDescriptor:(ISImageDescriptor *)imageDescriptor;
- (instancetype)initWithType:(NSString *)type;
- (id)prepareImageForDescriptor:(ISImageDescriptor *)imageDescriptor;
@end

@interface ISImageDescriptor (Sized)
- (instancetype)initWithSize:(CGSize)size scale:(CGFloat)scale;
@end

// What prepareImageForDescriptor: returns.
@interface ISImageResult : NSObject
- (CGImageRef)CGImage;
- (BOOL)placeholder;
@end

@interface ISConcreteIcon : ISIcon
@end

@interface ISBundleIcon : ISIcon

@property (readonly) NSString *tag;
@property (readonly) NSString *tagClass;
@property (readonly) NSString *type;
@property (readonly) NSURL *url;

+ (bool)supportsSecureCoding;

- (double)_aspectRatio;
- (id)_makeAppResourceProvider;
- (id)_makeDocumentResourceProvider;
- (id)description;
- (void)encodeWithCoder:(id)arg1;
- (id)initWithBundleURL:(id)arg1;
- (id)initWithBundleURL:(id)arg1 fileExtension:(id)arg2;
- (id)initWithBundleURL:(id)arg1 type:(id)arg2;
- (id)initWithBundleURL:(id)arg1 type:(id)arg2 tag:(id)arg3 tagClass:(id)arg4;
- (id)initWithCoder:(id)arg1;
- (id)makeResourceProvider;
- (id)tag;
- (id)tagClass;
- (id)type;
- (id)url;

@end

@interface ISGenerationRequest : NSObject
@property (retain) ISConcreteIcon *icon;
@property (retain) ISImageDescriptor *imageDescriptor;
@property unsigned long long lsDatabaseSequenceNumber;
@property (retain) NSUUID *lsDatabaseUUID;

+ (bool)supportsSecureCoding;

- (id)_decorationRecipeKeyFromType:(id)arg1;
- (void)encodeWithCoder:(id)arg1;
- (id)generateImage;
- (id)generateImageReturningRecordIdentifiers:(id*)arg1;
- (id)icon;
- (id)imageDescriptor;
- (id)init;
- (id)initWithCoder:(id)arg1;
- (unsigned long long)lsDatabaseSequenceNumber;
- (id)lsDatabaseUUID;
- (void)setIcon:(ISConcreteIcon*)arg1;
- (void)setImageDescriptor:(ISImageDescriptor*)arg1;
- (void)setLsDatabaseSequenceNumber:(unsigned long long)arg1;
- (void)setLsDatabaseUUID:(NSUUID*)arg1;

@end

@interface ISRecordResourceProvider : NSObject
-(id)initWithRecord:(id)arg1 options:(unsigned long long)arg2 ;
-(void)resolveResources;
-(id)suggestedRecipe;
-(void)setSuggestedRecipe:(id)suggestedRecipe;
-(void)setResourceType:(NSUInteger)type;
-(void)setIconShape:(NSUInteger)type; // below ios 17
@end

@interface ISBundleResourceProvider : NSObject
- (id)initWithBundle:(id)arg1 options:(unsigned long long)arg2;
@end

@interface ISiOSAppRecipe : NSObject
- (instancetype)init;
@end


@interface LSApplicationRecordFake : NSObject
@property NSBundle* bundle;
@end

@interface UIImageAsset(private)
+(instancetype)_dynamicAssetNamed:(NSString*)arg1 generator:(UIImage* (^)(UIImageAsset *asset, UIImageConfiguration *config, UIImage *image))arg2 ;
@end

@interface UIImageConfiguration(private)
+(instancetype)_unspecifiedConfiguration;
@end


@implementation LSApplicationRecordFake
- (instancetype)initWithBundle:(NSBundle *)bundle {
    self.bundle = bundle;
    return self;
}
- (BOOL)_is_canProvideIconResources {
    return YES;
}
- (NSDictionary *)iconDictionary {
    Class ifBundleClass = PrivClass(IFBundle);
    if(![ifBundleClass instancesRespondToSelector:@selector(initWithURL:)] ||
       ![ifBundleClass instancesRespondToSelector:@selector(iconDictionary)]) {
        return nil;
    }
    IFBundle* ifBundle = [[ifBundleClass alloc] initWithURL:self.bundle.bundleURL];
    return [ifBundle iconDictionary];
}
- (NSURL *)iconResourceBundleURL {
    return self.bundle.bundleURL;
}
- (NSData *)persistentIdentifier {
    return [NSData data];
}
- (NSUInteger) _IS_platformToIFPlatform {
    return 4;
}
- (id)appClipMetadata {
    return nil;
}

-(BOOL)isKindOfClass:(Class)aClass {
    if(!aClass) return NO;
    const char* className = class_getName(aClass);
    if(strcmp(className, "LSBundleRecord") == 0) {
        return true;
    } else if (strcmp(className, "LSApplicationRecord") == 0) {
        return true;
    } else {
        return [super isKindOfClass:aClass];
    }
}

-(id)initWithURL:(id)arg1 allowPlaceholder:(BOOL)arg2 error:(id*)arg3 {
    return nil;
}

- (int)developerType {
    return 0;
}

@end


NSMutableSet<ISBundleIcon*>* iconsNeedToGenerateOriginalIcon;
@interface ISBundleIconFake : NSObject
@end

@implementation ISBundleIconFake

- (id)makeResourceProvider {
    NSURL* url = [self respondsToSelector:@selector(url)] ? [(ISBundleIcon*)self url] : nil;
    NSBundle* bundle = url ? [[NSBundle alloc] initWithURL:url] : nil;
    
    if([iconsNeedToGenerateOriginalIcon containsObject:(ISBundleIcon *)self]) {
//        return [[PrivClass(ISBundleResourceProvider) alloc] initWithBundle:bundle options:0];
        return [self makeResourceProviderOrignal];
    }
    
    // to make IconServices generate an app icon, we need ISRecordResourceProvider instead of ISBundleResourceProvider, but it requires a LSApplicationRecord, so we create a fake LSApplicationRecordFake with necessary methods to make it initialize correctly
    Class providerClass = PrivClass(ISRecordResourceProvider);
    if(!bundle || ![providerClass instancesRespondToSelector:@selector(initWithRecord:options:)]) {
        // No provider class/method on this iOS: fall back to the original
        // provider rather than crashing inside IconServices.
        return [self makeResourceProviderOrignal];
    }
    LSApplicationRecordFake* record = [[LSApplicationRecordFake alloc] initWithBundle:bundle];
    ISRecordResourceProvider* provider = [[providerClass alloc] initWithRecord:record options:0];
    if(!provider) {
        return [self makeResourceProviderOrignal];
    }

    if(@available(iOS 17.0, *)) {
        // set suggestedRecipe so -[ISRecipeFactory _recipe] skips all checks and directly use ISiOSAppRecipe
        Class recipeClass = PrivClass(ISiOSAppRecipe);
        if(recipeClass && [provider respondsToSelector:@selector(setSuggestedRecipe:)]) {
            [provider setSuggestedRecipe:[[recipeClass alloc] init]];
        }
        if([provider respondsToSelector:@selector(setResourceType:)]) {
            [provider setResourceType:1];
        }
    } else {
        // force IconShape to 7 so a ISiOSAppRecipe will eventually generate in -[ISGenerationRequest generateImageReturningRecordIdentifiers:]
        // 0x1a04c116c(x26, &sel_setShape:, 0x1a04c116c(x0_37, &sel_iconShape))
        // shape - 1 > 5 -> ISiOSAppRecipe
        if([provider respondsToSelector:@selector(setIconShape:)]) {
            [provider setIconShape:7];
        }
    }
    return provider;
}

- (id)makeResourceProviderOrignal {
    return nil;
}

@end

@interface IFBundleFake : NSObject
@end

@implementation IFBundleFake
- (NSUInteger)platform {
    return 4;
}
@end

BOOL saveCGImage(CGImageRef image, NSURL *url) {
    // 1. Define the file type (PNG is lossless)
    // For older systems, use kUTTypePNG
    CFStringRef type = (__bridge CFStringRef)(UTTypePNG.identifier);

    // 2. Create the image destination
    // We specify the URL, the file type, and a count of 1 image
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, type, 1, NULL);
    
    if (!destination) {
        NSLog(@"Failed to create image destination");
        return NO;
    }

    // 3. Add the image to the destination
    // The third parameter is for options (like metadata or compression settings)
    CGImageDestinationAddImage(destination, image, NULL);

    // 4. Finalize the writing process
    BOOL success = CGImageDestinationFinalize(destination);
    
    // 5. Release the destination (Core Foundation objects require manual release)
    CFRelease(destination);
    
    return success;
}

CGImageRef loadCGImageFromURL(NSURL *url) {
    // 1. Create an image source from the URL
    // Passing NULL for options; you can pass a dictionary to hint at the file type
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    
    if (!source) {
        NSLog(@"Failed to create image source at: %@", url);
        return NULL;
    }

    // 2. Create the CGImage from the source at index 0
    // (Index 0 is the standard for single-image files like PNG/JPG)
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    
    // 3. Cleanup the source
    // Even though we created the image, we must release the source reference
    CFRelease(source);
    
    if (!image) {
        NSLog(@"Failed to create image from source");
        return NULL;
    }

    // Note: The caller is responsible for calling CFRelease(image) when finished!
    return image;
}

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString*)identifier;
- (NSURL*)bundleURL;
- (NSData*)iconDataForVariant:(NSUInteger)variant;
@end

@interface UIImage (NCSystemAppIconPrivate)
+ (instancetype)_applicationIconImageForBundleIdentifier:(NSString*)bundleIdentifier format:(NSInteger)format scale:(CGFloat)scale;
@end

// One checked cross-class exchange for the IconServices hooks below: both
// classes and both methods must exist with compatible signatures (the
// utils.h check), and an inherited target method is first copied onto the
// target class so a superclass is never rewritten. Returns NO without
// touching anything when any check fails.
static BOOL LCIconServicesExchange(Class targetClass, SEL targetAction, Class fakeClass, SEL fakeAction) {
    if(!targetClass || !fakeClass || !targetAction || !fakeAction) return NO;
    Method targetMethod = class_getInstanceMethod(targetClass, targetAction);
    Method fakeMethod = class_getInstanceMethod(fakeClass, fakeAction);
    if(!targetMethod || !fakeMethod) return NO;
    if(!lc_method_signatures_compatible(targetMethod, fakeMethod)) return NO;
    if(!lc_class_has_own_method(targetClass, targetAction)) {
        if(!class_addMethod(targetClass, targetAction,
                            method_getImplementation(targetMethod),
                            method_getTypeEncoding(targetMethod))) return NO;
        targetMethod = class_getInstanceMethod(targetClass, targetAction);
        if(!targetMethod) return NO;
    }
    method_exchangeImplementations(targetMethod, fakeMethod);
    return YES;
}

static BOOL LCIconServicesCanExchange(Class targetClass, SEL targetAction, Class fakeClass, SEL fakeAction) {
    if(!targetClass || !fakeClass || !targetAction || !fakeAction) return NO;
    return lc_method_signatures_compatible(class_getInstanceMethod(targetClass, targetAction),
                                           class_getInstanceMethod(fakeClass, fakeAction));
}

@implementation UIImage(LiveContainer)
+ (instancetype)graphicIconOfType:(NSString *)type size:(CGFloat)size dark:(BOOL)dark {
    if(!dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY|RTLD_GLOBAL)) {
        return nil;
    }
    // ISTypeIcon is the icon of a type, as Settings asks for one.
    Class iconClass = PrivClass(ISTypeIcon);
    Class descriptorClass = PrivClass(ISImageDescriptor);
    if(![iconClass instancesRespondToSelector:@selector(initWithType:)] ||
       ![iconClass instancesRespondToSelector:@selector(prepareImageForDescriptor:)] ||
       ![descriptorClass instancesRespondToSelector:@selector(initWithSize:scale:)]) {
        return nil;
    }
    // The type's ISGraphicIconConfiguration in MobileCoreTypes, a symbol on a
    // shaded tile, drawn as Settings draws its rows' icons.
    ISIcon* icon = [[iconClass alloc] initWithType:type];
    ISImageDescriptor* descriptor = [[descriptorClass alloc] initWithSize:CGSizeMake(size, size) scale:UIScreen.mainScreen.scale];
    if(!icon || !descriptor) {
        return nil;
    }
    if(@available(iOS 16.0, *)) {
        if([descriptor respondsToSelector:@selector(setAppearance:)]) {
            descriptor.appearance = dark ? 1 : 0;
        }
    }
    ISImageResult* image = [icon prepareImageForDescriptor:descriptor];
    if(!image || ([image respondsToSelector:@selector(placeholder)] && [image placeholder])) {
        return nil;
    }
    if(![image respondsToSelector:@selector(CGImage)]) {
        return nil;
    }
    CGImageRef imageRef = [image CGImage];
    if(!imageRef) {
        return nil;
    }
    CGFloat scale = [descriptor respondsToSelector:@selector(scale)] ? descriptor.scale : UIScreen.mainScreen.scale;
    return [UIImage imageWithCGImage:imageRef scale:scale orientation:UIImageOrientationUp];
}

+ (instancetype)generateIconForBundleURL:(NSURL*)url style:(GeneratedIconStyle)style hasBorder:(BOOL)hasBorder {
    return [self generateIconForBundleURL:url style:style hasBorder:hasBorder specialIconOptions:2];
}

+ (instancetype)generateIconForBundleURL:(NSURL*)url
                                   style:(GeneratedIconStyle)style
                               hasBorder:(BOOL)hasBorder
                      specialIconOptions:(NSUInteger)specialIconOptions {
    if(!url) {
        return nil;
    }
    // Set once, only when IconServices loaded and all three exchanges
    // below passed their checks. When it stays NO, generation returns nil
    // and callers fall back to their placeholder/system icon path instead
    // of crashing on a missing private class or method.
    static BOOL iconServicesReady = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        iconsNeedToGenerateOriginalIcon = [NSMutableSet new];

        void* handle = dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY|RTLD_GLOBAL);
        if(!handle) {
            return;
        }

        Class isBundleClass = PrivClass(ISBundleIcon);
        Class ifBundleClass = PrivClass(IFBundle);
        Class lsRecordClass = PrivClass(LSApplicationRecord);
        // Pre-check all three exchanges before touching any of them, so a
        // missing/renamed/re-typed private method leaves IconServices
        // exactly as the system shipped it (no half-hooked state).
        if(!LCIconServicesCanExchange(isBundleClass, @selector(makeResourceProvider),
                                      ISBundleIconFake.class, @selector(makeResourceProvider)) ||
           !LCIconServicesCanExchange(ifBundleClass, @selector(platform),
                                      IFBundleFake.class, @selector(platform)) ||
           !LCIconServicesCanExchange(lsRecordClass, @selector(initWithURL:allowPlaceholder:error:),
                                      LSApplicationRecordFake.class, @selector(initWithURL:allowPlaceholder:error:))) {
            return;
        }
        // Keep the original provider reachable for the Original style and
        // for the fallback in -[ISBundleIconFake makeResourceProvider].
        Method originalGetProviderMethod = class_getInstanceMethod(isBundleClass, @selector(makeResourceProvider));
        if(!originalGetProviderMethod ||
           !class_addMethod(isBundleClass, @selector(makeResourceProviderOrignal),
                            method_getImplementation(originalGetProviderMethod),
                            method_getTypeEncoding(originalGetProviderMethod))) {
            return;
        }
        if(!LCIconServicesExchange(isBundleClass, @selector(makeResourceProvider),
                                   ISBundleIconFake.class, @selector(makeResourceProvider))) {
            return;
        }
        // stop IFBundle from trying to connect to lsd database
        if(!LCIconServicesExchange(ifBundleClass, @selector(platform),
                                   IFBundleFake.class, @selector(platform))) {
            return;
        }
        // stop LSBundleIcon from trying to connect to lsd database
        if(!LCIconServicesExchange(lsRecordClass, @selector(initWithURL:allowPlaceholder:error:),
                                   LSApplicationRecordFake.class, @selector(initWithURL:allowPlaceholder:error:))) {
            return;
        }
        iconServicesReady = YES;
    });
    if(!iconServicesReady) {
        return nil;
    }

    if(@available(iOS 18.0, *)) {

    } else {
        style = 0;
    }

    Class isBundleClass = PrivClass(ISBundleIcon);
    Class descriptorClass = PrivClass(ISImageDescriptor);
    Class requestClass = PrivClass(ISGenerationRequest);
    if(![isBundleClass instancesRespondToSelector:@selector(initWithBundleURL:)] ||
       ![descriptorClass respondsToSelector:@selector(imageDescriptorNamed:)] ||
       ![requestClass instancesRespondToSelector:@selector(init)] ||
       ![requestClass instancesRespondToSelector:@selector(setIcon:)] ||
       ![requestClass instancesRespondToSelector:@selector(setImageDescriptor:)] ||
       ![requestClass instancesRespondToSelector:@selector(generateImageReturningRecordIdentifiers:)]) {
        return nil;
    }

    ISBundleIcon* icon = [[isBundleClass alloc] initWithBundleURL:url];
    ISImageDescriptor *descriptor = [descriptorClass imageDescriptorNamed:@"com.apple.IconServices.ImageDescriptor.HomeScreen"];
    ISGenerationRequest* request = [[requestClass alloc] init];
    if(!icon || !descriptor || !request) {
        return nil;
    }
    [request setIcon:(ISConcreteIcon*)icon];
    [request setImageDescriptor:descriptor];

    // Descriptor knobs are private too: set only the ones this iOS has.
    if([descriptor respondsToSelector:@selector(setIgnoreCache:)]) descriptor.ignoreCache = YES;
    if([descriptor respondsToSelector:@selector(setScale:)]) descriptor.scale = UIScreen.mainScreen.scale;
    if([descriptor respondsToSelector:@selector(setVariantOptions:)]) descriptor.variantOptions = 0;

    if (@available(iOS 16.0, *)) {
        // 0 = light mode, 1 = dark mode
        if([descriptor respondsToSelector:@selector(setAppearance:)]) {
            descriptor.appearance = (style == 1) ? 1 : 0;
        }
    }
    if (@available(iOS 18.0, *)) {
        if(@available(iOS 18.2, *)) {
            // 0 = normal, 2 = tinted mode, 3 = liquid glass (gray scale)
            if([descriptor respondsToSelector:@selector(setAppearanceVariant:)]) descriptor.appearanceVariant = 0;
        }
        if([descriptor respondsToSelector:@selector(setSpecialIconOptions:)]) descriptor.specialIconOptions = specialIconOptions;
    }

    if([descriptor respondsToSelector:@selector(setDrawBorder:)]) descriptor.drawBorder = hasBorder;
    if([descriptor respondsToSelector:@selector(setShouldApplyMask:)]) descriptor.shouldApplyMask = hasBorder;

    if(style == Original) {
        [iconsNeedToGenerateOriginalIcon addObject:icon];
    }

    IFImage* ifImage = [request generateImageReturningRecordIdentifiers:nil];
    CGImageRef imageRef = (ifImage && [ifImage respondsToSelector:@selector(CGImage)]) ? [ifImage CGImage] : NULL;

    if(style == Original) {
        [iconsNeedToGenerateOriginalIcon removeObject:icon];
    }

    if(!imageRef) {
        return nil;
    }
    return [UIImage imageWithCGImage:imageRef];
}


@end
