#import "LCSidebarView.h"
#import "LCHomeButtonView.h"
#import "Localization.h"

// The strip's width, and the icon and row sizes inside it. The icon is the
// Home button's diameter, so the strip reads as the button grown tall.
static const CGFloat LCSidebarStripWidth = 84;
static const CGFloat LCSidebarIconSize = 52;
static const CGFloat LCSidebarRowHeight = 78;
static const CGFloat LCSidebarCornerRadius = 28;
// How white the material's rim is, as the Home button's own
// (HomeDesign.homeButtonRim).
static const CGFloat LCSidebarRim = 0.22;
// Rows built per runloop turn when a list is applied. The first chunk
// covers the visible strip; the rest follow a frame apart, so building
// every installed app's row (button, icon view, label, layers) is never
// one main-thread burst stacked on the strip's first full-size render.
static const NSUInteger LCSidebarRowChunk = 8;
static const NSTimeInterval LCSidebarRowChunkDelay = 0.016;

// The material both the strip and its handle are made of: a plain solid
// dark fill with a light rim, drawn here. `radius` rounds it; a capsule
// passes half its smaller side.
//
// Deliberately no UIVisualEffectView, on any iOS, in either form. This
// code is injected into a guest app's process and the strip lives in an
// alert-level, never-key window over the guest's own windows: a blur (or
// Liquid Glass) backdrop there has to sample another window's content,
// and the strip's first slide-out is the first time that backdrop would
// render at full size (84pt wide, most of the screen tall) while moving.
// The handle's 6pt pill and the 52pt Home button rendering fine does not
// clear that surface; they are two orders of magnitude smaller and never
// slide. A solid fill renders identically in every guest on every iOS,
// samples nothing, and costs one layer. The Home row's icon is the
// same solid material at the button's size (LCHomeButtonView's
// solidMaterial), rings and rim kept: no backdrop anywhere in the
// strip, the Home row included.
static UIView *LCSidebarMaterial(CGFloat radius) {
    UIView *materialView = [[UIView alloc] initWithFrame:CGRectZero];
    materialView.userInteractionEnabled = NO;
    materialView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    materialView.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
    materialView.layer.cornerRadius = radius;
    materialView.clipsToBounds = YES;
    materialView.layer.borderWidth = 1;
    materialView.layer.borderColor = [UIColor colorWithWhite:1 alpha:LCSidebarRim].CGColor;
    return materialView;
}

// The lock badge on a locked app's row, looked up once. A missing symbol
// costs the badge, not the strip: the lookup is isolated and its result
// (or nil) is kept for every row after.
static UIImage *LCSidebarLockImage(void) {
    static UIImage *lockImage;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @try {
            lockImage = [UIImage systemImageNamed:@"lock.fill"];
        } @catch (NSException *exception) {
            LCSidebarLogF(@"[LCSidebar] lock symbol unavailable: %@", exception.name);
            lockImage = nil;
        }
        LCSidebarLogF(@"[LCSidebar] lock symbol %@",
              lockImage ? @"loaded" : @"missing, badge skipped");
    });
    return lockImage;
}

@interface LCSidebarView ()
@property (nonatomic) UIScrollView *scrollView;
// Named apart from the public setApps: below on purpose: a property
// called `apps` would make setApps: its setter, and assigning
// self.apps inside it would recurse until the stack blows -- which is
// exactly the crash the strip died with at apply time.
@property (nonatomic) NSArray<LCSidebarApp *> *appliedApps;
// The app rows built so far, in list order, and each row's current icon
// view (letter tile until its icon lands). Rows are appended in chunks,
// so these grow to the list's size over a few frames.
@property (nonatomic) NSMutableArray<UIButton *> *appRows;
@property (nonatomic) NSMutableArray<UIView *> *appRowIcons;
// Counts list applications, so a chunk or icon belonging to a list that
// has been replaced or cleared does nothing when it lands.
@property (nonatomic) NSUInteger generation;
@property (nonatomic, nullable) LCSidebarIconLoad *iconLoad;
// The size the shadow path was last set for. Rows are fixed-width and
// never rebuilt for a size change: turning the device only changes the
// scroll viewport, not a single row frame.
@property (nonatomic) CGSize shadowSize;
@end

@implementation LCSidebarView

+ (CGFloat)stripWidth {
    return LCSidebarStripWidth;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _appliedApps = @[];
        _appRows = [NSMutableArray array];
        _appRowIcons = [NSMutableArray array];
        UIView *material = LCSidebarMaterial(LCSidebarCornerRadius);
        material.frame = self.bounds;
        [self addSubview:material];
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.25;
        self.layer.shadowRadius = 16;
        self.layer.shadowOffset = CGSizeMake(0, 4);
        // layoutSubviews gives the shadow its path; without one Core
        // Animation derives it from the whole subtree's alpha, scroll
        // content included, and re-derives it while the strip slides.

        _scrollView = [[UIScrollView alloc] initWithFrame:self.bounds];
        _scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.alwaysBounceVertical = YES;
        [self addSubview:_scrollView];

        [self buildChrome];

        self.isAccessibilityElement = NO;
        self.accessibilityLabel = @"nc.guestTweak.sidebar".loc;
        LCSidebarLogF(@"[LCSidebar] strip created (solid material, no backdrop, home row only)");
    }
    return self;
}

// The Home item and the divider under it, built once and kept: they are
// the whole strip until a list lands, and they stay when the list is
// cleared on close. App rows are appended below them and taken back out
// without touching these.
- (void)buildChrome {
    CGFloat y = 10;
    // Solid material, never the button's blur: the strip's own rule
    // (LCSidebarMaterial) is that nothing in it samples the guest's
    // windows through a backdrop, and the Home row is inside the
    // strip that slides -- its first slide-out would be that
    // backdrop's first full-size render while moving. The rings and
    // rim are the button's; only the material under them is solid.
    LCHomeButtonView *homeIcon = [[LCHomeButtonView alloc]
        initWithFrame:CGRectZero solidMaterial:YES];
    UIButton *homeRow = [self rowWithIcon:homeIcon name:@"nc.home.homeButton".loc
                                  current:NO locked:NO action:@selector(homeTapped)];
    homeRow.frame = CGRectMake(0, y, LCSidebarStripWidth, LCSidebarRowHeight);
    homeRow.accessibilityHint = @"nc.guestTweak.homeButtonHint".loc;
    [self.scrollView addSubview:homeRow];
    y += LCSidebarRowHeight;

    // The hairline's thickness from this view's own display scale, not
    // UIScreen.mainScreen: the strip lives in a scene's overlay window in
    // a guest process, and its trait collection is the scale it renders
    // at.
    CGFloat scale = self.traitCollection.displayScale;
    UIView *divider = [[UIView alloc] initWithFrame:
        CGRectMake(16, y + 2, LCSidebarStripWidth - 32, 1 / (scale > 0 ? scale : 2))];
    divider.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    [self.scrollView addSubview:divider];
    self.scrollView.contentSize = CGSizeMake(LCSidebarStripWidth, [self chromeHeight]);
    LCSidebarLogF(@"[LCSidebar] strip chrome built: home row and divider");
}

// The height the Home item and divider take, where app rows begin.
- (CGFloat)chromeHeight {
    return 10 + LCSidebarRowHeight + 6;
}

- (void)setApps:(NSArray<LCSidebarApp *> *)apps {
    NSUInteger generation = ++self.generation;
    [self.iconLoad cancel];
    self.iconLoad = nil;
    [self removeAppRows];
    self.appliedApps = apps ?: @[];
    self.scrollView.contentOffset = CGPointZero;
    // The full height is set before any row exists, so the scroll range
    // never jumps as chunks land below the fold.
    self.scrollView.contentSize = CGSizeMake(LCSidebarStripWidth,
        [self chromeHeight] + self.appliedApps.count * LCSidebarRowHeight + 10);
    LCSidebarLogF(@"[LCSidebar] applying %lu apps: building rows in chunks of %lu",
          (unsigned long)self.appliedApps.count, (unsigned long)LCSidebarRowChunk);
    LCSidebarLogFootprint(@"row building start");
    if (self.appliedApps.count == 0) {
        LCSidebarLogF(@"[LCSidebar] strip applied with no apps");
        return;
    }
    // Rows first, icons after: icon decoding does not start until every
    // row exists (startIconLoadForGeneration:, called from the last row
    // chunk), so decoding never runs concurrently with row building or
    // with the strip's slide. Each stage is then alone on the log: if the
    // process dies, the last stage line names the only work that was
    // running.
    [self buildRowChunkForGeneration:generation];
}

// Starts decoding this list's icons, one at a time, once its rows are
// all built. A list replaced or cleared since does nothing.
- (void)startIconLoadForGeneration:(NSUInteger)generation {
    if (generation != self.generation || self.appliedApps.count == 0) {
        LCSidebarLogF(@"[LCSidebar] icon load dropped, list replaced or empty");
        return;
    }
    LCSidebarLogF(@"[LCSidebar] rows done, starting icon load for %lu apps",
          (unsigned long)self.appliedApps.count);
    LCSidebarLogFootprint(@"icon load start (rows done)");
    __weak LCSidebarView *weakSelf = self;
    self.iconLoad = [LCSidebarAppList loadIconsForApps:self.appliedApps
        displayScale:self.traitCollection.displayScale
        progress:^(NSUInteger index, UIImage *icon) {
            LCSidebarView *strip = weakSelf;
            if (!strip || strip.generation != generation) {
                LCSidebarLogF(@"[LCSidebar] icon %lu dropped, list replaced",
                      (unsigned long)(index + 1));
                return;
            }
            [strip showIcon:icon atIndex:index];
        }
        completion:^(NSUInteger loaded, NSUInteger missing, BOOL cancelled) {
            LCSidebarLogF(@"[LCSidebar] strip icons settled: loaded=%lu missing=%lu cancelled=%d",
                  (unsigned long)loaded, (unsigned long)missing, cancelled);
            LCSidebarLogFootprint(@"icons settled");
        }];
}

- (void)clearApps {
    self.generation += 1;
    [self.iconLoad cancel];
    self.iconLoad = nil;
    NSUInteger rows = self.appRows.count;
    [self removeAppRows];
    self.appliedApps = @[];
    self.scrollView.contentOffset = CGPointZero;
    self.scrollView.contentSize = CGSizeMake(LCSidebarStripWidth, [self chromeHeight]);
    LCSidebarLogF(@"[LCSidebar] strip cleared: %lu app rows and icons released",
          (unsigned long)rows);
    LCSidebarLogFootprint(@"strip cleared");
}

- (void)removeAppRows {
    for (UIButton *row in self.appRows) {
        [row removeFromSuperview];
    }
    [self.appRows removeAllObjects];
    [self.appRowIcons removeAllObjects];
}

// Builds the next chunk of app rows, then schedules the one after a frame
// later. Each row is isolated: a row that throws while being built is
// logged and skipped (its place is held by an empty row so indexes and
// heights stay true), never the whole strip.
- (void)buildRowChunkForGeneration:(NSUInteger)generation {
    if (generation != self.generation) {
        LCSidebarLogF(@"[LCSidebar] row chunk dropped, list replaced");
        return;
    }
    NSUInteger start = self.appRows.count;
    if (start >= self.appliedApps.count) {
        // Rows already whole (a chunk that landed after the last
        // one built them): the list is finished, not a range to
        // build backwards from.
        LCSidebarLogF(@"[LCSidebar] row chunk found %lu rows for %lu apps, finishing",
              (unsigned long)start, (unsigned long)self.appliedApps.count);
        if (self.appliedApps.count > 0) {
            [self startIconLoadForGeneration:generation];
        }
        return;
    }
    NSUInteger end = MIN(start + LCSidebarRowChunk, self.appliedApps.count);
    LCSidebarLogF(@"[LCSidebar] building rows %lu-%lu of %lu",
          (unsigned long)(start + 1), (unsigned long)end,
          (unsigned long)self.appliedApps.count);
    for (NSUInteger index = start; index < end; index++) {
        LCSidebarApp *app = self.appliedApps[index];
        LCSidebarLogF(@"[LCSidebar] building row %lu/%lu: %@ locked=%d current=%d",
                      (unsigned long)(index + 1), (unsigned long)self.appliedApps.count,
                      app.relativeBundlePath, app.isLocked, app.isCurrentApp);
        UIButton *row = nil;
        UIView *icon = nil;
        @try {
            icon = [self iconViewForApp:app];
            row = [self rowWithIcon:icon name:app.displayName
                            current:app.isCurrentApp locked:app.isLocked
                             action:@selector(appTapped:)];
        } @catch (NSException *exception) {
            LCSidebarLogF(@"[LCSidebar] row %lu (%@) failed to build: %@, placeholder kept",
                  (unsigned long)(index + 1), app.relativeBundlePath,
                  exception.name);
            row = [UIButton buttonWithType:UIButtonTypeCustom];
            icon = [[UIView alloc] initWithFrame:
                CGRectMake((LCSidebarStripWidth - LCSidebarIconSize) / 2, 6,
                           LCSidebarIconSize, LCSidebarIconSize)];
            icon.userInteractionEnabled = NO;
            [row addSubview:icon];
        }
        row.frame = CGRectMake(0, [self chromeHeight] + index * LCSidebarRowHeight,
                               LCSidebarStripWidth, LCSidebarRowHeight);
        row.tag = (NSInteger)index;
        if (app.isCurrentApp) {
            row.accessibilityHint = @"nc.guestTweak.sidebarCurrentApp".loc;
        }
        [self.scrollView addSubview:row];
        [self.appRows addObject:row];
        [self.appRowIcons addObject:icon];
    }
    LCSidebarLogF(@"[LCSidebar] rows %lu-%lu built",
          (unsigned long)(start + 1), (unsigned long)end);
    if (end < self.appliedApps.count) {
        __weak LCSidebarView *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(LCSidebarRowChunkDelay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf buildRowChunkForGeneration:generation];
        });
    } else {
        LCSidebarLogF(@"[LCSidebar] strip built with %lu apps",
              (unsigned long)self.appliedApps.count);
        LCSidebarLogFootprint(@"rows built");
        [self startIconLoadForGeneration:generation];
    }
}

// The icon view a row starts with: the name's first letter on a
// dark tile, as the desktop draws an app whose icon hasn't been
// drawn yet. Decoding starts only after every row exists, and a
// landed icon replaces the tile in showIcon:atIndex:.
- (UIView *)iconViewForApp:(LCSidebarApp *)app {
    UILabel *tile = [[UILabel alloc] init];
    // The first composed character, whole: a name starting with an
    // emoji or a combining mark cut at one UTF-16 unit is a lone
    // surrogate, which no label should be handed.
    tile.text = app.displayName.length > 0
        ? [app.displayName substringWithRange:
              [app.displayName rangeOfComposedCharacterSequenceAtIndex:0]].uppercaseString
        : @"?";
    tile.font = [UIFont systemFontOfSize:24 weight:UIFontWeightSemibold];
    tile.textColor = UIColor.whiteColor;
    tile.textAlignment = NSTextAlignmentCenter;
    tile.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
    tile.layer.cornerRadius = LCSidebarIconSize * 0.2237;
    tile.clipsToBounds = YES;
    return tile;
}

- (UIImageView *)imageViewForIcon:(UIImage *)icon {
    UIImageView *imageView = [[UIImageView alloc] initWithImage:icon];
    imageView.contentMode = UIViewContentModeScaleAspectFill;
    imageView.layer.cornerRadius = LCSidebarIconSize * 0.2237;
    imageView.clipsToBounds = YES;
    return imageView;
}

// Puts a landed icon into its row, replacing the letter tile under the
// ring, lock badge and name. A row not built yet reads the icon from the
// app when its chunk comes; a missing icon leaves the tile.
- (void)showIcon:(UIImage *)icon atIndex:(NSUInteger)index {
    if (!icon) {
        LCSidebarLogF(@"[LCSidebar] row %lu keeps its letter tile",
              (unsigned long)(index + 1));
        return;
    }
    if (index >= self.appRows.count || index >= self.appRowIcons.count) {
        LCSidebarLogF(@"[LCSidebar] icon %lu arrived before its row, held on the app",
              (unsigned long)(index + 1));
        return;
    }
    LCSidebarLogF(@"[LCSidebar] showing icon in row %lu", (unsigned long)(index + 1));
    @try {
        UIButton *row = self.appRows[index];
        UIView *oldIcon = self.appRowIcons[index];
        UIImageView *imageView = [self imageViewForIcon:icon];
        imageView.frame = oldIcon.frame;
        imageView.userInteractionEnabled = NO;
        [row insertSubview:imageView atIndex:0];
        [oldIcon removeFromSuperview];
        self.appRowIcons[index] = imageView;
        LCSidebarLogF(@"[LCSidebar] row %lu icon shown", (unsigned long)(index + 1));
    } @catch (NSException *exception) {
        LCSidebarLogF(@"[LCSidebar] row %lu icon swap failed: %@, tile kept",
              (unsigned long)(index + 1), exception.name);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGSizeEqualToSize(self.bounds.size, self.shadowSize)) {
        self.shadowSize = self.bounds.size;
        LCSidebarLogF(@"[LCSidebar] strip layout %.0fx%.0f, shadow path updated, rows kept",
              self.bounds.size.width, self.bounds.size.height);
        self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                            cornerRadius:LCSidebarCornerRadius].CGPath;
    }
}

// One row: an icon centered over its name, the whole row one button. The
// Home item's icon is the Home button itself, drawn by its own view with
// touches off so the row takes the tap.
- (UIButton *)rowWithIcon:(UIView *)icon name:(NSString *)name
                  current:(BOOL)current locked:(BOOL)locked action:(SEL)action {
    UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
    row.accessibilityLabel = name;
    row.accessibilityTraits = UIAccessibilityTraitButton |
        (current ? UIAccessibilityTraitSelected : 0);
    [row addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];

    icon.frame = CGRectMake((LCSidebarStripWidth - LCSidebarIconSize) / 2, 6,
                            LCSidebarIconSize, LCSidebarIconSize);
    icon.userInteractionEnabled = NO;
    [row addSubview:icon];

    if (current) {
        UIView *ring = [[UIView alloc] initWithFrame:CGRectInset(icon.frame, -3, -3)];
        ring.layer.cornerRadius = (LCSidebarIconSize + 6) * 0.28;
        ring.layer.borderWidth = 2;
        ring.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.9].CGColor;
        ring.userInteractionEnabled = NO;
        [row addSubview:ring];
    }
    UIImage *lockImage = locked ? LCSidebarLockImage() : nil;
    if (lockImage) {
        UIImageView *lock = [[UIImageView alloc] initWithImage:lockImage];
        lock.tintColor = UIColor.whiteColor;
        lock.frame = CGRectMake(CGRectGetMaxX(icon.frame) - 14, CGRectGetMaxY(icon.frame) - 14, 14, 14);
        lock.layer.shadowColor = UIColor.blackColor.CGColor;
        lock.layer.shadowOpacity = 0.5;
        lock.layer.shadowRadius = 2;
        lock.layer.shadowOffset = CGSizeZero;
        lock.userInteractionEnabled = NO;
        [row addSubview:lock];
    }

    UILabel *label = [[UILabel alloc] initWithFrame:
        CGRectMake(4, 6 + LCSidebarIconSize + 2, LCSidebarStripWidth - 8, 14)];
    label.text = name;
    label.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    label.textColor = [UIColor colorWithWhite:1 alpha:0.92];
    label.textAlignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.userInteractionEnabled = NO;
    [row addSubview:label];
    return row;
}

- (void)homeTapped {
    LCSidebarLogF(@"[LCSidebar] home row tapped");
    @try {
        if (@available(iOS 17.0, *)) {
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight view:self] impactOccurred];
        } else {
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        }
    } @catch (NSException *exception) {
        LCSidebarLogF(@"[LCSidebar] haptic failed: %@", exception.name);
    }
    if (self.homeHandler) {
        self.homeHandler();
    }
}

- (void)appTapped:(UIButton *)row {
    if (row.tag < 0 || row.tag >= (NSInteger)self.appliedApps.count) {
        LCSidebarLogF(@"[LCSidebar] app row tap ignored, tag %ld of %lu apps",
              (long)row.tag, (unsigned long)self.appliedApps.count);
        return;
    }
    LCSidebarApp *app = self.appliedApps[row.tag];
    LCSidebarLogF(@"[LCSidebar] app row tapped: %@ current=%d locked=%d",
          app.relativeBundlePath, app.isCurrentApp, app.isLocked);
    @try {
        if (@available(iOS 17.0, *)) {
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight view:self] impactOccurred];
        } else {
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        }
    } @catch (NSException *exception) {
        LCSidebarLogF(@"[LCSidebar] haptic failed: %@", exception.name);
    }
    if (self.appHandler) {
        self.appHandler(app);
    }
}

@end

@implementation LCSidebarHandleView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        // The visible pill is narrower than the frame that takes touches,
        // and sits against the edge side of it; the controller flips the
        // frame's alignment by setting the pill's autoresizing. Here it is
        // centered, and the controller insets the frame to the edge.
        UIView *material = LCSidebarMaterial(3);
        material.frame = CGRectMake((frame.size.width - 6) / 2, 0, 6, frame.size.height);
        material.autoresizingMask = UIViewAutoresizingFlexibleHeight |
            UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [self addSubview:material];
        LCSidebarLogF(@"[LCSidebar] handle created (solid material, no backdrop)");
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"nc.guestTweak.sidebar".loc;
        self.accessibilityHint = @"nc.guestTweak.sidebarHandleHint".loc;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

@end
