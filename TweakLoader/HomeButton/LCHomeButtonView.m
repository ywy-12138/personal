#import "LCHomeButtonView.h"
#import "Localization.h"

static const CGFloat LCHomeButtonDiameter = 52;
// The rings from the outside in, as HomeDesign.homeButtonRings: each one's
// width and how white it is.
static const CGFloat LCHomeButtonRings[][2] = {{40, 0.12}, {32, 0.22}, {24, 0.92}};
// How dark the material is tinted, as HomeDesign.homeButtonTint.
static const CGFloat LCHomeButtonTint = 0.32;
// How white the rim is, as HomeDesign.homeButtonRim.
static const CGFloat LCHomeButtonRim = 0.22;
// How much the button shrinks while pressed, as HomeDesign.homeButtonPressedScale.
static const CGFloat LCHomeButtonPressedScale = 0.9;

@interface LCHomeButtonView ()
// The material and the rings, which shrink while the button is pressed. The
// button itself is left alone, since the controller dims it when idle.
@property (nonatomic) UIView *face;
@end

@implementation LCHomeButtonView

+ (CGFloat)diameter {
    return LCHomeButtonDiameter;
}

- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame solidMaterial:NO];
}

- (instancetype)initWithFrame:(CGRect)frame solidMaterial:(BOOL)solidMaterial {
    self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, LCHomeButtonDiameter, LCHomeButtonDiameter)];
    if (self) {
        _face = [[UIView alloc] initWithFrame:self.bounds];
        _face.userInteractionEnabled = NO;
        [self addSubview:_face];
        if (solidMaterial) {
            [self addSolidMaterial];
        } else {
            [self addMaterial];
        }
        [self addRings];

        self.isAccessibilityElement = YES;
        self.accessibilityLabel = @"nc.home.homeButton".loc;
        self.accessibilityHint = @"nc.guestTweak.homeButtonHint".loc;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

// A dark blur with a dark tint and a light rim, and a soft shadow to lift
// it off light screens. Drawn the same in every guest on every iOS rather
// than as Liquid Glass: this view is injected into the guest's process,
// where Liquid Glass availability follows the guest's linked (or spoofed)
// SDK and design-compatibility setting, and its backdrop would sample
// another window's content from an alert-level, never-key window. The
// sidebar's strip and handle are made of the same material
// (LCSidebarMaterial in LCSidebarView.m).
- (void)addMaterial {
    UIVisualEffectView *materialView = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    materialView.frame = self.face.bounds;
    materialView.userInteractionEnabled = NO;
    materialView.layer.cornerRadius = LCHomeButtonDiameter / 2;
    materialView.clipsToBounds = YES;
    materialView.layer.borderWidth = 1;
    materialView.layer.borderColor = [UIColor colorWithWhite:1 alpha:LCHomeButtonRim].CGColor;

    UIView *tint = [[UIView alloc] initWithFrame:materialView.contentView.bounds];
    tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tint.backgroundColor = [UIColor colorWithWhite:0 alpha:LCHomeButtonTint];
    [materialView.contentView addSubview:tint];

    self.face.layer.shadowColor = UIColor.blackColor.CGColor;
    self.face.layer.shadowOpacity = 0.2;
    self.face.layer.shadowRadius = 8;
    self.face.layer.shadowOffset = CGSizeMake(0, 2);
    self.face.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.face.bounds].CGPath;
    [self.face addSubview:materialView];
}

// The sidebar strip's material (LCSidebarMaterial) at the button's
// size: solid dark fill, light rim, the face's soft shadow. Samples
// nothing, so the strip's slide renders it identically in every guest.
- (void)addSolidMaterial {
    UIView *materialView = [[UIView alloc] initWithFrame:self.face.bounds];
    materialView.userInteractionEnabled = NO;
    materialView.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
    materialView.layer.cornerRadius = LCHomeButtonDiameter / 2;
    materialView.clipsToBounds = YES;
    materialView.layer.borderWidth = 1;
    materialView.layer.borderColor = [UIColor colorWithWhite:1 alpha:LCHomeButtonRim].CGColor;
    self.face.layer.shadowColor = UIColor.blackColor.CGColor;
    self.face.layer.shadowOpacity = 0.2;
    self.face.layer.shadowRadius = 8;
    self.face.layer.shadowOffset = CGSizeMake(0, 2);
    self.face.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.face.bounds].CGPath;
    [self.face addSubview:materialView];
}

- (void)addRings {
    CGPoint middle = CGPointMake(LCHomeButtonDiameter / 2, LCHomeButtonDiameter / 2);
    for (size_t index = 0; index < sizeof(LCHomeButtonRings) / sizeof(LCHomeButtonRings[0]); index++) {
        CGFloat size = LCHomeButtonRings[index][0];
        UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
        ring.center = middle;
        ring.backgroundColor = [UIColor colorWithWhite:1 alpha:LCHomeButtonRings[index][1]];
        ring.layer.cornerRadius = size / 2;
        ring.userInteractionEnabled = NO;
        [self.face addSubview:ring];
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    BOOL changed = highlighted != self.highlighted;
    [super setHighlighted:highlighted];
    if (!changed) {
        return;
    }
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    UIView *face = self.face;
    [UIView animateWithDuration:0.3
                          delay:0
         usingSpringWithDamping:0.7
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        if (reduceMotion) {
            face.alpha = highlighted ? 0.7 : 1;
        } else {
            CGFloat scale = highlighted ? LCHomeButtonPressedScale : 1;
            face.transform = CGAffineTransformMakeScale(scale, scale);
        }
    } completion:nil];
}

@end
