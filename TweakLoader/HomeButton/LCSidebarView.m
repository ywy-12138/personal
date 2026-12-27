#import "LCSidebarView.h"
#import "LCHomeButtonView.h"
#import "Localization.h"

// The strip's width, and the icon and row sizes inside it. The icon is the
// Home button's diameter, so the strip reads as the button grown tall.
static const CGFloat LCSidebarStripWidth = 84;
static const CGFloat LCSidebarIconSize = 52;
static const CGFloat LCSidebarRowHeight = 78;
static const CGFloat LCSidebarCornerRadius = 28;
// How dark the glass is tinted and how white its rim is, as the Home
// button's own (HomeDesign.homeButtonTint / homeButtonRim).
static const CGFloat LCSidebarTint = 0.32;
static const CGFloat LCSidebarRim = 0.22;

// The glass both the strip and its handle are made of, exactly as
// LCHomeButtonView makes the button's: Liquid Glass when the app runs with
// it, a dark blur with a tint, a light rim and a soft shadow otherwise.
// `radius` rounds it; a capsule passes half its smaller side.
static UIVisualEffectView *LCSidebarGlass(CGFloat radius) {
    UIVisualEffect *effect = nil;
    if (@available(iOS 26.0, *)) {
        if (LCHomeButtonView.appUsesLiquidGlass) {
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
            glass.tintColor = [UIColor colorWithWhite:0 alpha:LCSidebarTint];
            effect = glass;
        }
    }
    UIVisualEffectView *glassView = [[UIVisualEffectView alloc] initWithEffect:effect];
    glassView.userInteractionEnabled = NO;
    glassView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    if (effect) {
        if (@available(iOS 26.0, *)) {
            glassView.cornerConfiguration =
                [UICornerConfiguration configurationWithRadius:[UICornerRadius fixedRadius:radius]];
        }
    } else {
        glassView.effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        glassView.layer.cornerRadius = radius;
        glassView.clipsToBounds = YES;
        glassView.layer.borderWidth = 1;
        glassView.layer.borderColor = [UIColor colorWithWhite:1 alpha:LCSidebarRim].CGColor;
        UIView *tint = [[UIView alloc] initWithFrame:glassView.contentView.bounds];
        tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        tint.backgroundColor = [UIColor colorWithWhite:0 alpha:LCSidebarTint];
        [glassView.contentView addSubview:tint];
    }
    return glassView;
}

@interface LCSidebarView ()
@property (nonatomic) UIScrollView *scrollView;
@property (nonatomic) NSArray<LCSidebarApp *> *apps;
// The size the rows were last built for, so laying out again at the same
// size (the strip sliding, the keyboard) doesn't rebuild them and lose
// the scroll place.
@property (nonatomic) CGSize builtSize;
@end

@implementation LCSidebarView

+ (CGFloat)stripWidth {
    return LCSidebarStripWidth;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        UIVisualEffectView *glass = LCSidebarGlass(LCSidebarCornerRadius);
        glass.frame = self.bounds;
        [self addSubview:glass];
        if (!glass.effect || [glass.effect isKindOfClass:UIBlurEffect.class]) {
            self.layer.shadowColor = UIColor.blackColor.CGColor;
            self.layer.shadowOpacity = 0.25;
            self.layer.shadowRadius = 16;
            self.layer.shadowOffset = CGSizeMake(0, 4);
        }

        _scrollView = [[UIScrollView alloc] initWithFrame:self.bounds];
        _scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.alwaysBounceVertical = YES;
        [self addSubview:_scrollView];

        self.isAccessibilityElement = NO;
        self.accessibilityLabel = @"nc.guestTweak.sidebar".loc;
    }
    return self;
}

- (void)setApps:(NSArray<LCSidebarApp *> *)apps {
    self.apps = apps ?: @[];
    self.builtSize = CGSizeZero;
    [self rebuildItems];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGSizeEqualToSize(self.bounds.size, self.builtSize)) {
        [self rebuildItems];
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
    UIImage *lockImage = locked ? [UIImage systemImageNamed:@"lock.fill"] : nil;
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

- (void)rebuildItems {
    if (CGRectIsEmpty(self.bounds)) {
        return;
    }
    self.builtSize = self.bounds.size;
    for (UIView *subview in self.scrollView.subviews) {
        [subview removeFromSuperview];
    }
    CGFloat y = 10;
    LCHomeButtonView *homeIcon = [[LCHomeButtonView alloc] initWithFrame:CGRectZero];
    UIButton *homeRow = [self rowWithIcon:homeIcon name:@"nc.home.homeButton".loc
                                  current:NO locked:NO action:@selector(homeTapped)];
    homeRow.frame = CGRectMake(0, y, LCSidebarStripWidth, LCSidebarRowHeight);
    homeRow.accessibilityHint = @"nc.guestTweak.homeButtonHint".loc;
    [self.scrollView addSubview:homeRow];
    y += LCSidebarRowHeight;

    UIView *divider = [[UIView alloc] initWithFrame:
        CGRectMake(16, y + 2, LCSidebarStripWidth - 32, 1 / UIScreen.mainScreen.scale)];
    divider.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    [self.scrollView addSubview:divider];
    y += 6;

    NSUInteger index = 0;
    for (LCSidebarApp *app in self.apps) {
        UIView *icon;
        if (app.icon) {
            UIImageView *imageView = [[UIImageView alloc] initWithImage:app.icon];
            imageView.contentMode = UIViewContentModeScaleAspectFill;
            imageView.layer.cornerRadius = LCSidebarIconSize * 0.2237;
            imageView.clipsToBounds = YES;
            icon = imageView;
        } else {
            // No icon anywhere: the name's first letter on a dark tile, as
            // the desktop draws an app whose icon hasn't been drawn yet.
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
            icon = tile;
        }
        UIButton *row = [self rowWithIcon:icon name:app.displayName
                                  current:app.isCurrentApp locked:app.isLocked
                                   action:@selector(appTapped:)];
        row.frame = CGRectMake(0, y, LCSidebarStripWidth, LCSidebarRowHeight);
        row.tag = (NSInteger)index;
        index += 1;
        if (app.isCurrentApp) {
            row.accessibilityHint = @"nc.guestTweak.sidebarCurrentApp".loc;
        }
        [self.scrollView addSubview:row];
        y += LCSidebarRowHeight;
    }
    self.scrollView.contentSize = CGSizeMake(LCSidebarStripWidth, y + 10);
    NSLog(@"[LCSidebar] strip built with %lu apps", (unsigned long)self.apps.count);
}

- (void)homeTapped {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.homeHandler) {
        self.homeHandler();
    }
}

- (void)appTapped:(UIButton *)row {
    if (row.tag < 0 || row.tag >= (NSInteger)self.apps.count) {
        return;
    }
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.appHandler) {
        self.appHandler(self.apps[row.tag]);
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
        UIVisualEffectView *glass = LCSidebarGlass(3);
        glass.frame = CGRectMake((frame.size.width - 6) / 2, 0, 6, frame.size.height);
        glass.autoresizingMask = UIViewAutoresizingFlexibleHeight |
            UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [self addSubview:glass];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"nc.guestTweak.sidebar".loc;
        self.accessibilityHint = @"nc.guestTweak.sidebarHandleHint".loc;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

@end
